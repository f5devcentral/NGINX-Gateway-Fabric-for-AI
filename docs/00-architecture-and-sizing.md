# 00 — Architecture & Cluster Sizing

This document details the infrastructure topology, node resource sizing, network port matrix, and end-to-end request lifecycle for **NGINX Gateway Fabric for AI**.

The lab runs on **any standard Kubernetes environment** paired with a **Linux client VM** — no GPU hardware and no external LoadBalancer controllers are required.

---

## 1. Target Topology (4-Node K8s Cluster + 1 Linux Client VM on Ubuntu 26.04 LTS)

| Node / VM Role | OS | Hostname Example | Recommended vCPU | Recommended RAM | Disk | Workloads Hosted |
| :--- | :--- | :--- | :---: | :---: | :---: | :--- |
| **K8s Control Plane** | Ubuntu 26.04 LTS | `k8s-cp-1` | 4 vCPU | 8 GB | 40 GB | `kube-apiserver`, `etcd`, scheduler, CNI, Filebeat |
| **K8s Worker 1** | Ubuntu 26.04 LTS | `k8s-worker-1` | 6–8 vCPU | 16 GB | 50 GB | NGF Data Plane #1, Qwen2.5-0.5B Pod #1, Dynamo Operator, Filebeat |
| **K8s Worker 2** | Ubuntu 26.04 LTS | `k8s-worker-2` | 6–8 vCPU | 16 GB | 50 GB | NGF Data Plane #2, Qwen2.5-0.5B Pod #2, SmolLM2-360M Pod #1, Dynamo EPPs, Filebeat |
| **K8s Worker 3** | Ubuntu 26.04 LTS | `k8s-worker-3` | 6–8 vCPU | 16 GB | 50 GB | SmolLM2-360M Pod #2, Elasticsearch, Logstash, Kibana, OTel Collector, Filebeat |
| **Test Client VM** | Ubuntu 26.04 LTS | `client-vm` | 2–4 vCPU | 4 GB | 30 GB | `kubectl`, `helm`, `curl`, `jq`, `python3`, deployment & test scripts |

> [!TIP]
> Even on smaller `4 vCPU` / `12 GB RAM` worker nodes, the entire stack fits comfortably because both LLMs (`Qwen2.5-0.5B-Instruct` at ~398 MB and `SmolLM2-360M-Instruct` at ~386 MB) use quantized GGUF weights requiring `< 1.5 GB` RAM per replica, and Elasticsearch is capped at a `1 GB` JVM heap.

---

## 2. End-to-End AI Request & Observability Lifecycle

```mermaid
sequenceDiagram
    autonumber
    actor Client as Linux Client VM
    participant NGF as NGINX Plus Data Plane<br/>(NodePort :30080)
    participant Guard as F5 AI Guardrails SaaS<br/>(HTTPS :443)
    participant EPP as NVIDIA Dynamo EPP<br/>(gRPC ext_proc :9002)
    participant LLM as Selected CPU LLM Pod<br/>(Qwen-0.5B / SmolLM2-360M)
    participant ELK as Logstash / OTel / ES / Kibana<br/>(NodePort :30561)

    Client->>NGF: POST /v1/chat/completions (X-API-Key, X-AI-Model)
    Note over NGF: 1a. AuthenticationFilter (APIKey)<br/>Rejects missing key (401) or invalid/wrong-tier key (403)
    Note over NGF: 1b. RateLimitPolicy (Per-API-Key Tier)<br/>Rejects excess requests per key with HTTP 429
    NGF->>Guard: 2. PayloadProcessor (Inbound Prompt Scan)
    alt Prompt Injection / Restricted Topic Detected
        Guard-->>NGF: Block Verdict
        NGF-->>Client: HTTP 403 Forbidden
        NGF--)ELK: OTel Span + Access Log (ai_security_outcome=blocked_by_f5_guardrails, upstream_pod=guardrails-api:443)
    else Prompt Clean
        Guard-->>NGF: Allow Verdict
        NGF->>EPP: 3. GAIE InferencePool Lookup (Tokenize & Score Pods)
        Note over EPP: Evaluates KV-cache prefix affinity,<br/>KV utilization & active queue depth
        EPP-->>NGF: Target Pod IP:8000 (e.g., 10.244.2.86:8000)
        NGF->>LLM: 4. Direct Forward to Chosen Worker Pod (:8000 -> :8081)
        LLM-->>NGF: Generated Completion Payload
        NGF->>Guard: 5. PayloadProcessor (Outbound Response Scan for PII/Leaks)
        Guard-->>NGF: Sanitized / Allowed Verdict
        NGF-->>Client: HTTP 200 OK (OpenAI Chat Completion JSON)
        LLM--)ELK: Completion Access & Runtime Telemetry (upstream_pod, epp_model, request_time_s)
        NGF--)ELK: OTLP Distributed Trace Span (:4317 -> ngf-ai-traces)
    end
```

---

## 3. Port & Service Reference Matrix

| Service | Namespace | K8s Service Type | Internal Port | External `NodePort` | Protocol & Purpose |
| :--- | :--- | :--- | :---: | :---: | :--- |
| **AI Gateway (`ai-gateway`)** | `nginx-gateway` | `NodePort` | `80` | **`30080`** | HTTP OpenAI-compatible AI Gateway entrypoint |
| **Kibana UI (`kibana`)** | `logging` | `NodePort` | `5601` | **`30561`** | Web UI for logs, KQL queries, and OTel traces |
| **Qwen Dynamo EPP** | `ai-inference` | `ClusterIP` | `9002` | — | gRPC `ext_proc` endpoint picker for `qwen-05b-pool` |
| **SmolLM2 Dynamo EPP** | `ai-inference` | `ClusterIP` | `9002` | — | gRPC `ext_proc` endpoint picker for `smollm2-360m-pool` |
| **F5 AI Guardrails (`guardrails-api`)** | `ai-inference` | `ExternalName` | `443` | — | Outbound HTTPS connection from NGINX Plus to F5 SaaS |
| **Logstash** | `logging` | `ClusterIP` | `5140` / `5044` / `8080` | — | Syslog (`5140`), Filebeat (`5044`), and OTLP HTTP bridge (`8080`) |
| **OpenTelemetry Collector** | `logging` | `ClusterIP` | `4317` / `4318` | — | OTLP gRPC (`4317`) trace ingestion from `NginxProxy` |
| **Elasticsearch** | `logging` | `ClusterIP` | `9200` | — | Search & analytics storage backing Kibana |

Next step: **[01 — Client VM Prerequisites](./01-client-vm-prerequisites.md)**.
