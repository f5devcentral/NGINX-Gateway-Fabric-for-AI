# NGINX Gateway Fabric for AI

[![NGINX Gateway Fabric](https://img.shields.io/badge/NGINX_Gateway_Fabric-2.9%2B_(NGINX_Plus)-009639?logo=nginx&logoColor=white)](https://docs.nginx.com/nginx-gateway-fabric/)
[![Kubernetes](https://img.shields.io/badge/Kubernetes-1.35%2B-326CE5?logo=kubernetes&logoColor=white)](https://kubernetes.io/)
[![Gateway API Inference Extension](https://img.shields.io/badge/GAIE-v1_InferencePool-326CE5?logo=kubernetes&logoColor=white)](https://docs.nginx.com/nginx-gateway-fabric/how-to/gateway-api-inference-extension/)
[![NVIDIA Dynamo](https://img.shields.io/badge/NVIDIA-Dynamo_%26_EPP-76B900?logo=nvidia&logoColor=white)](https://github.com/ai-dynamo/dynamo)
[![F5 AI Guardrails](https://img.shields.io/badge/Security-F5_AI_Guardrails-E4002B?logo=f5&logoColor=white)](https://www.f5.com/)
[![Observability](https://img.shields.io/badge/Observability-ELK_8.15_%2B_OTel-005571?logo=elastic&logoColor=white)](https://www.elastic.co/)
[![License](https://img.shields.io/badge/License-Apache_2.0-blue.svg)](./LICENSE)

A complete, portable, GPU-free Kubernetes reference architecture showcasing **F5 NGINX Gateway Fabric (NGF) 2.9+ with NGINX Plus** as an enterprise **Zero-Trust AI Inference Gateway**.

> **Runs Anywhere (Standard Kubernetes + Linux Client VM):** Zero cloud-provider, GPU, or LoadBalancer lock-in. Deploy end-to-end on any **Kubernetes `1.35+` cluster** (`1` control plane node + `3` CPU worker nodes) matching the [documented sizing](./docs/00-architecture-and-sizing.md) from a **Linux client VM**.
>

If you need examples of individual NGINX Gateway Fabric use cases, check the [NGINX Gateway Fabric Lab](https://github.com/f5devcentral/NGINX-Gateway-Fabric-Lab)

---

## Table of Contents

- [Key Capabilities Showcased](#key-capabilities-showcased)
- [Lab Architecture & Request Outcome Matrix](#lab-architecture--request-outcome-matrix)
- [Live Kibana Dashboards](#live-kibana-dashboards)
- [Prerequisites & Cluster Sizing](#prerequisites--cluster-sizing)
- [Quickstart](#quickstart)
- [Automated Verification & Demo Suite](#automated-verification--demo-suite)
- [Repository Structure](#repository-structure)
- [Step-by-Step Documentation](#step-by-step-documentation)
- [Clean Teardown](#clean-teardown)

---

## Key Capabilities Showcased

1. **Multi-Tenant API Key Authentication & Tiered Per-Key Rate Limiting (`AuthenticationFilter` + `RateLimitPolicy`)**
   - Native NGINX Plus API Key validation via NGF 2.9+ `AuthenticationFilter` (`type: APIKey`) supporting both `X-API-Key` HTTP headers and `?api_key=` query parameters (`HTTP 401` when missing, `HTTP 403` when invalid or unauthorized for the tier).
   - **Differentiated Per-Key SLA Tiers (`RateLimitPolicy`):** Enforces independent shared-memory rate-limit buckets (`key: "$http_x_api_key$arg_api_key"`, `rejectCode: 429`) across three non-overlapping virtual-host tiers:
     - **Sandbox Tier (`sandbox.ai.ngf.local`):** `6r/m`, `burst: 2` (`sandbox-trial`)
     - **Retail Department Tier (`retail.ai.ngf.local`):** `20r/m`, `burst: 5` (`team-retail`)
     - **Enterprise Tier (`ai.ngf.local`):** `120r/m`, `burst: 30` per key (`team-finops`, `platform-admin`)
   - Reference: [NGINX Gateway Fabric 2.9 Announcement](https://blog.nginx.org/blog/nginx-gateway-fabric-2-9-api-key-authentication-availability-on-nutanix-kubernetes-platform-and-snippets-for-tcp-and-udp-traffic).
2. **Inline Bidirectional AI Security (`PayloadProcessor` + F5 AI Guardrails SaaS)**
   - Zero-sidecar inspection of OpenAI-compatible `/v1/chat/completions` traffic directly from NGINX Plus over HTTPS (`ExternalName` Service + dynamic CoreDNS resolution).
   - **Inbound Prompts:** Blocks prompt injections, jailbreaks, toxic inputs, and restricted topics (`HTTP 403`) *before* any LLM CPU resources are consumed.
   - **Outbound Completions:** Inspects model responses for PII, credentials, and sensitive data leakage prior to client delivery.
3. **KV-Cache & Queue-Aware Model Pod Selection (GAIE `InferencePool` + Endpoint Picker `EPP`)**
   - Uses the official [NGINX Gateway Fabric Gateway API Inference Extension (GAIE)](https://docs.nginx.com/nginx-gateway-fabric/how-to/gateway-api-inference-extension/) `InferencePool` (`v1`) paired with **GAIE / NVIDIA Dynamo Endpoint Picker (`EPP`)**.
   - Instead of blind round-robin load balancing, NGF queries `EPP` over `ext_proc` gRPC (`:9002`) to score candidate pods by **KV-cache prefix affinity**, **KV-cache utilization**, and **in-flight queue depth**.
4. **Fast, CPU-Only Dual-Model Serving (`<1B` Parameters, Zero GPUs Required)**
   - **`Qwen/Qwen2.5-0.5B-Instruct`** (`494M` params, `Q4_K_M` GGUF) — General-purpose chat & instruction pool (`2` replicas across worker nodes).
   - **`HuggingFaceTB/SmolLM2-360M-Instruct`** (`360M` params, `Q8_0` GGUF) — Ultra-fast lightweight triage & summarization pool (`2` replicas across worker nodes).
   - Powered by `llama.cpp` (`--cache-reuse 64 --metrics`), delivering responsive token generation purely on standard x86_64/ARM64 worker CPUs.
5. **Turnkey Observability & Pre-Built Dashboards (ELK Stack 8.15 + OpenTelemetry)**
   - **Zero-Touch Kibana Experience:** Automated Data View creation, Saved Object import, and `defaultRoute` setup — opening `http://<WORKER_IP>:30561` lands immediately on live, populated dashboards with `10s` auto-refresh.
   - **Unified Telemetry Pipeline:** Combines NGINX Plus Syslog JSON access logs (`:5140`), `ObservabilityPolicy` OpenTelemetry traces (`:4317` -> `ngf-ai-traces` & Logstash `:8080`), worker completion telemetry (`upstream_pod`, model pool, end-to-end latency), and Filebeat container/JSON error logs (`:5044`).

---

## Lab Architecture & Request Outcome Matrix

```mermaid
flowchart LR
    subgraph ClientVM["Linux Test Client VM"]
        CLI["curl / python3 / kubectl"]
        Browser["Browser (Kibana UI)"]
    end

    subgraph SaaS["F5 Cloud"]
        Guardrails["F5 AI Guardrails SaaS\n(Prompt & Response Scanner)"]
    end

    subgraph K8s["Kubernetes 1.35+ Cluster (1 Control Plane + 3 CPU Worker Nodes)"]
        subgraph NS_NGF["Namespace: nginx-gateway"]
            NGF_CP["NGF 2.9+ Control Plane"]
            NGF_DP["NGINX Plus Data Plane\n(NodePort :30080)"]
        end

        subgraph NS_AI["Namespace: ai-inference"]
            Auth["AuthenticationFilter\n(APIKey)"]
            RL["RateLimitPolicy\n(Per-Key SLA Tiers)"]
            PP["PayloadProcessor\n(F5 AI Guardrails)"]
            OP["ObservabilityPolicy\n(100% OTel Tracing)"]

            subgraph Pool1["InferencePool: qwen-05b-pool"]
                EPP1["Endpoint Picker (EPP)\n(KV-Cache & Queue Scorer)"]
                Q1["Qwen2.5-0.5B Pod 1"]
                Q2["Qwen2.5-0.5B Pod 2"]
            end

            subgraph Pool2["InferencePool: smollm2-360m-pool"]
                EPP2["Endpoint Picker (EPP)\n(KV-Cache & Queue Scorer)"]
                S1["SmolLM2-360M Pod 1"]
                S2["SmolLM2-360M Pod 2"]
            end
        end

        subgraph NS_ELK["Namespace: logging"]
            OTel["OTel Collector\n(:4317)"]
            FB["Filebeat DaemonSet\n(JSON Error & Pod Logs)"]
            LS["Logstash\n(:5140 / :5044 / :8080)"]
            ES[("Elasticsearch 8.15")]
            KB["Kibana 8.15\n(NodePort :30561)"]
        end
    end

    CLI -->|"1. POST /v1/chat/completions\n+ X-API-Key + X-AI-Model"| NGF_DP
    NGF_DP -.->|"2a. Validate API Key"| Auth
    NGF_DP -.->|"2b. Enforce Per-Key Quota"| RL
    NGF_DP -.->|"2c. Emit Trace Span"| OP
    NGF_DP <-->|"3. Inspect Prompt & Response\n(HTTPS :443)"| Guardrails
    NGF_DP <-->|"4a. Pick Optimal Qwen Pod (gRPC :9002)"| EPP1
    NGF_DP -->|"5a. Route to Chosen Pod (:8000)"| Q1
    NGF_DP -->|"5a. Route to Chosen Pod (:8000)"| Q2
    NGF_DP <-->|"4b. Pick Optimal SmolLM2 Pod (gRPC :9002)"| EPP2
    NGF_DP -->|"5b. Route to Chosen Pod (:8000)"| S1
    NGF_DP -->|"5b. Route to Chosen Pod (:8000)"| S2

    NGF_DP -->|"Syslog JSON (:5140)"| LS
    NGF_DP -->|"OTLP gRPC (:4317)"| OTel
    FB -->|"Beats (:5044)"| LS
    OTel --> ES
    OTel -->|"HTTP JSON (:8080)"| LS
    LS --> ES
    Q1 & Q2 & S1 & S2 -->|"Completion Telemetry"| ES
    ES --> KB
    Browser -->|"HTTP :30561"| KB
```

### Policy Enforcement & Routing Outcome Matrix

Every AI request processed by NGINX Gateway Fabric is classified into one of five deterministic security and routing outcomes in Elasticsearch (`ai_security_outcome`):

| Scenario | Enforcement Layer | HTTP Status | `ai_security_outcome` | LLM Compute Consumed? |
| :--- | :--- | :---: | :--- | :---: |
| Missing `X-API-Key` / `api_key` | NGF `AuthenticationFilter` | **`401`** | `denied_missing_api_key` | No (`0%`) |
| Invalid or wrong-tier API key | NGF `AuthenticationFilter` | **`403`** | `denied_invalid_api_key` | No (`0%`) |
| Quota exceeded for caller's API key | NGF `RateLimitPolicy` | **`429`** | `rate_limited_apikey_quota` | No (`0%`) |
| Prompt injection, jailbreak, or PII leak | NGF `PayloadProcessor` (F5 AI Guardrails) | **`403`** | `blocked_by_f5_guardrails` | Blocked pre-LLM (inbound) / pre-client (outbound) |
| Valid key, within quota, clean payload | GAIE `InferencePool` + `EPP` | **`200`** | `allowed_and_routed` | Routed to optimal CPU worker pod |

---

## Live Kibana Dashboards

Both Kibana dashboards are automatically imported during `./scripts/02-deploy-elk.sh` (or refreshed anytime via `./scripts/import-kibana-dashboards.sh`). Simply open **`http://<WORKER_NODE_IP>:30561`** in your browser — no manual Data View setup is required, and running any script under [`scripts/test/`](./scripts/test/) immediately populates the charts.

### Dashboard 1 — Security, Rate Limiting & F5 AI Guardrails

![Kibana Dashboard 1: Security, Rate Limiting & F5 AI Guardrails](./docs/images/kibana-dashboard-1-security-guardrails.jpg)

- **Compact KPI Scorecards:** Real-time totals for **Total AI Requests**, **Allowed & Routed (`HTTP 200`)**, **F5 Guardrails Blocked (`HTTP 403`)**, and **Rate-Limited (`429`) & Auth Denied (`401`/`403`)**.
- **Policy Enforcement Timeline & Breakdown:** Stacked histogram and proportional donuts separating clean completions (`allowed_and_routed`), F5 AI Guardrails blocks (`blocked_by_f5_guardrails`), per-key quota throttling (`rate_limited_apikey_quota`), and auth rejections.
- **Multi-Tenant SLA Tier Comparison:** Horizontal stacked bar chart contrasting traffic and `429` throttling across `ai.ngf.local`, `retail.ai.ngf.local`, and `sandbox.ai.ngf.local`, paired with a live security enforcement audit table at the bottom.

### Dashboard 2 — LLM Inference Routing, EPP & Platform Operations

![Kibana Dashboard 2: LLM Inference Routing, EPP & Platform Operations](./docs/images/kibana-dashboard-2-inference-epp-ops.png)

- **GAIE Endpoint Picker (`EPP`) Pod Selection:** Donut and stacked timeline visualizing exact per-pod traffic distribution (`upstream_pod`) across all four CPU worker replicas (`qwen-05b-worker` x2 and `smollm2-360m-worker` x2).
- **End-to-End Inference Latency (`Avg` & `p95`):** Dual-series line chart tracking completion latency in seconds across CPU inference pools.
- **Model Pool Split, Pod Log Volume & OTel Traces:** Horizontal bar charts comparing `smollm2` vs `qwen` completion volume, Kubernetes pod log throughput (`ai-gateway-nginx`, workers, EPPs, Dynamo operator), OpenTelemetry trace spans (`ngf-ai-traces`), and side-by-side access & NGINX Plus JSON error log tables.

---

## Prerequisites & Cluster Sizing

| Node / VM Role | OS | Count | Recommended Sizing | Purpose |
| :--- | :--- | :---: | :--- | :--- |
| **K8s Control Plane** | Ubuntu 26.04 LTS | `1` | `4 vCPU`, `8 GB RAM`, `40 GB disk` | Kubernetes `1.35+` API server, `etcd`, scheduler, CNI |
| **K8s CPU Workers** | Ubuntu 26.04 LTS | `3` | `6–8 vCPU`, `16 GB RAM`, `50 GB disk` *(min `4 vCPU` / `12 GB`)* | NGF NGINX Plus data plane, 4 CPU LLM pods, EPPs, ELK + OTel |
| **Linux Client VM** | Ubuntu 26.04 LTS | `1` | `2–4 vCPU`, `4 GB RAM`, `30 GB disk` | `kubectl`, `helm`, `curl`, `jq`, `python3`, deployment & test runner |

**Credentials You Bring:**
1. **NGINX Plus JWT License** (`./license.jwt`) with entitlement to pull `private-registry.nginx.com/nginx-gateway-fabric/nginx-plus`.
2. **F5 AI Guardrails SaaS** tenant hostname (e.g., `us1.calypsoai.app`) and **API Token**.

---

## Quickstart

Run all commands from your **Linux Test Client VM** (`client-vm`):

```bash
# 1. Clone the repository
git clone https://github.com/F5DevCentral/NGINX-Gateway-Fabric-for-AI.git
cd NGINX-Gateway-Fabric-for-AI

# 2. Configure credentials
cp .env.example .env
# Save your NGINX Plus JWT to ./license.jwt and set F5_GUARDRAILS_HOST + F5_GUARDRAILS_TOKEN in .env
chmod +x scripts/*.sh scripts/test/*.sh

# 3. Deploy the entire stack in one command (NGF 2.9+ -> ELK/OTel/Kibana -> LLMs/EPP -> Security/Routes)
./scripts/deploy-all.sh
```

Prefer deploying phase by phase? Run the numbered scripts individually:

```bash
./scripts/00-check-prereqs.sh
./scripts/01-deploy-ngf.sh
./scripts/02-deploy-elk.sh
./scripts/03-deploy-llm-dynamo.sh
./scripts/04-deploy-security-and-routes.sh
```

---

## Automated Verification & Demo Suite

Every test script exercises live traffic through NGINX Gateway Fabric (`NodePort 30080`) and **automatically writes structured logs and traces into Elasticsearch** so you can inspect the results immediately in Kibana (`http://<WORKER_NODE_IP>:30561`):

```bash
# Test 1: NGF 2.9 API Key Authentication (401 missing, 403 invalid/wrong-tier, 200 valid header & query)
./scripts/test/test-01-api-key-auth.sh

# Test 2: GAIE + Endpoint Picker (EPP) routing across Qwen2.5-0.5B & SmolLM2-360M CPU pools
./scripts/test/test-02-dynamo-epp-routing.sh

# Test 3: Live F5 AI Guardrails SaaS prompt-injection & PII blocking (200 clean vs 403 blocked)
./scripts/test/test-03-f5-ai-guardrails.sh

# Test 4: Per-API-key tiered rate limiting (sandbox-trial 429 burst vs enterprise 200)
./scripts/test/test-04-apikey-rate-limiting.sh

# Optional: Continuous multi-tenant traffic generator for live Kibana demos
python3 ./scripts/test/generate-traffic-for-kibana.py
```

---

## Repository Structure

```text
.
├── README.md                                  # Project overview, architecture, dashboards & quickstart
├── LICENSE                                    # Apache License 2.0
├── .env.example                               # Environment & credential template
├── docs/                                      # Step-by-step architecture & operational guides
│   ├── README.md                              # Documentation index & reading order
│   ├── 00-architecture-and-sizing.md          # Cluster sizing, NodePort map & request sequence diagram
│   ├── 01-client-vm-prerequisites.md          # Ubuntu 26.04 LTS client VM & K8s 1.35+ setup
│   ├── 02-ngf-installation.md                 # NGF 2.9+ (NGINX Plus), Gateway API & GAIE CRDs
│   ├── 03-llm-and-nvidia-dynamo.md            # Qwen2.5-0.5B, SmolLM2-360M, Dynamo & GAIE EPP
│   ├── 04-api-key-authentication.md           # AuthenticationFilter (APIKey) & tiered RateLimitPolicy
│   ├── 05-f5-ai-guardrails.md                 # Bidirectional F5 AI Guardrails SaaS via PayloadProcessor
│   ├── 06-elk-logging-and-telemetry.md        # ELK 8.15, OTel Collector & Kibana dashboard walkthrough
│   ├── 07-testing-and-demo-scenarios.md       # Live demo runbook, curl examples & troubleshooting
│   └── images/                                # Live Kibana dashboard screenshots
├── manifests/                                 # Declarative Kubernetes & NGF YAML manifests
│   ├── README.md                              # Manifest directory & CRD reference
│   ├── 00-namespaces/                         # Cluster namespaces (nginx-gateway, ai-inference, logging, dynamo-system)
│   ├── 01-ngf/                                # Helm values, NginxProxy (NodePort/Syslog/DNS/OTel) & Gateway
│   ├── 02-llm-dynamo/                         # GAIE InferencePools, DynamoGraphDeployments & CPU worker/EPP pools
│   ├── 03-security-and-routing/               # AuthenticationFilter, RateLimitPolicy, PayloadProcessor, ObservabilityPolicy & HTTPRoutes
│   └── 04-elk-observability/                  # Elasticsearch, Logstash, Filebeat, OTel Collector & Kibana NDJSON objects
└── scripts/                                   # Idempotent deployment, dashboard import & test automation
    ├── README.md                              # Automation script guide
    ├── 00-check-prereqs.sh                    # Client VM, cluster & credential pre-flight validator
    ├── 01-deploy-ngf.sh                       # Phase 1: Gateway/GAIE CRDs + NGINX Plus + NGF 2.9+ + Gateway
    ├── 02-deploy-elk.sh                       # Phase 2: Elasticsearch, Logstash, Filebeat, OTel & Kibana dashboards
    ├── 03-deploy-llm-dynamo.sh                # Phase 3: Dual CPU LLM pools + GAIE EPP + InferencePools
    ├── 04-deploy-security-and-routes.sh       # Phase 4: API Keys, Rate Limits, Guardrails, OTel Policy & HTTPRoutes
    ├── import-kibana-dashboards.sh            # Standalone Kibana Data View & dashboard importer/refresher
    ├── deploy-all.sh                          # Single-command full deployment orchestrator
    ├── teardown.sh                            # Clean removal of all lab namespaces & CRDs
    └── test/                                  # Automated E2E verification & traffic generation suite
        ├── README.md                          # Test scripts & expected results reference
        ├── test-01-api-key-auth.sh
        ├── test-02-dynamo-epp-routing.sh
        ├── test-03-f5-ai-guardrails.sh
        ├── test-04-apikey-rate-limiting.sh
        └── generate-traffic-for-kibana.py
```

---

## Step-by-Step Documentation

| Guide | Topic |
| :--- | :--- |
| **[00 — Architecture & Sizing](./docs/00-architecture-and-sizing.md)** | Node sizing, `NodePort` port matrix (`30080`, `30561`), and end-to-end sequence diagram |
| **[01 — Client VM Prerequisites](./docs/01-client-vm-prerequisites.md)** | Preparing Ubuntu 26.04 LTS `client-vm` (`kubectl`, `helm`, `jq`, `.env`, and K8s `1.35+` notes) |
| **[02 — NGF 2.9+ Installation](./docs/02-ngf-installation.md)** | Installing Gateway API & GAIE CRDs, NGINX Plus secrets, `NginxProxy`, and `Gateway` |
| **[03 — LLMs & Endpoint Picker](./docs/03-llm-and-nvidia-dynamo.md)** | Deploying `Qwen2.5-0.5B` & `SmolLM2-360M` on CPU, NVIDIA Dynamo, GAIE `EPP`, and `InferencePool`s |
| **[04 — API Key Auth & Rate Limiting](./docs/04-api-key-authentication.md)** | Multi-tenant NGF 2.9 `AuthenticationFilter` (`APIKey`) and per-key `RateLimitPolicy` tiers |
| **[05 — F5 AI Guardrails](./docs/05-f5-ai-guardrails.md)** | Inline prompt & response inspection with NGF `PayloadProcessor` and F5 AI Guardrails SaaS |
| **[06 — ELK Logging & Telemetry](./docs/06-elk-logging-and-telemetry.md)** | Elasticsearch, Logstash, Filebeat, OpenTelemetry Collector, and Kibana dashboard guide |
| **[07 — Testing & Demo Scenarios](./docs/07-testing-and-demo-scenarios.md)** | Interactive `curl` scenarios, automated test suite walkthrough, and troubleshooting matrix |

---

## Clean Teardown

To remove all lab workloads, Helm releases, and namespaces cleanly from your cluster:

```bash
./scripts/teardown.sh
```

---

## License

Licensed under the [Apache License 2.0](./LICENSE).
