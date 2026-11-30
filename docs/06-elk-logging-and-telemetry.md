# 06 — Centralized Logging, Telemetry & Kibana Dashboards (ELK + OpenTelemetry)

This guide explains how **access logs, F5 AI Guardrails enforcement events, GAIE Endpoint Picker (`EPP`) pod-selection completions, NGINX Plus JSON error logs, and OpenTelemetry distributed traces** are collected, enriched, and visualized in **Elasticsearch, Logstash, and Kibana (`8.15.3`)** — and walks step by step through both **pre-built Kibana dashboards**.

> **Automated shortcuts:**
> - Full ELK + dashboard deployment: `./scripts/02-deploy-elk.sh`
> - Re-import or refresh dashboards anytime on a running cluster: `./scripts/import-kibana-dashboards.sh`

---

## 1. Unified Telemetry Architecture into Elasticsearch

```mermaid
flowchart TD
    NGF_DP["NGINX Plus Data Plane\n(NginxProxy + ObservabilityPolicy)"]
    WORKERS["CPU LLM Workers x4\n(telemetry-proxy :8000 -> llama.cpp :8081)"]
    CONTAINERS["NGF + NGINX JSON Error + EPP Logs\n(/var/log/containers/*.log)"]

    FB["Filebeat DaemonSet"]
    LS["Logstash\n(:5140 Syslog / :5044 Beats / :8080 OTLP HTTP)"]
    OTEL["OpenTelemetry Collector\n(:4317 OTLP gRPC)"]
    ES[("Elasticsearch 8.15\nngf-ai-logs-* & ngf-ai-traces")]
    KB["Kibana Dashboards\n(NodePort :30561)"]

    NGF_DP -->|"1. Auth & Rate-Limit JSON Access Logs\n(Syslog :5140)"| LS
    NGF_DP -->|"2. OTLP Distributed Traces & Guardrails Blocks\n(gRPC :4317)"| OTEL
    WORKERS -->|"3. EPP Pod Selection & Latency Telemetry\n(HTTP :9200)"| ES
    CONTAINERS -->|"4. JSON Error, Rate-Limit Warn & Pod Logs"| FB
    FB -->|"Beats :5044"| LS
    OTEL -->|"Traces"| ES
    OTEL -->|"OTLP JSON (:8080)"| LS
    LS --> ES
    ES --> KB
```

Every AI request across all 5 gateway outcomes is indexed cleanly without duplication into `ngf-ai-logs-*` (`ai_security_outcome`):
1. **Edge Auth & Quota Rejections (`NginxProxy` Syslog `:5140` → Logstash):**
   - `denied_missing_api_key` (`HTTP 401` — missing `X-API-Key` header and `api_key` query param)
   - `denied_invalid_api_key` (`HTTP 403` — invalid or wrong-tier API key rejected locally by `AuthenticationFilter`)
   - `rate_limited_apikey_quota` (`HTTP 429` — throttled per key by NGF `RateLimitPolicy`)
2. **F5 AI Guardrails Blocks (`ObservabilityPolicy` → OTel Collector `:4317` → `ngf-ai-traces` & Logstash `:8080`):**
   - [`observability-policy.yaml`](../manifests/03-security-and-routing/observability-policy.yaml) (`ratio: 100`) exports every route transaction via NGINX Plus's native OTel module (`1s` batch interval). When `PayloadProcessor` blocks a malicious prompt or sensitive response (`HTTP 403`), Logstash enriches the record as `blocked_by_f5_guardrails` with `upstream_pod: "guardrails-api:443"`.
3. **Permitted Completions & EPP Pod Selection (`worker-telemetry-proxy` `:8000` → Elasticsearch):**
   - Every `POST /v1/*` `HTTP 200` completion routed by GAIE `EPP` records `allowed_and_routed`, exact `upstream_pod` (`<POD_IP>:8000 (<POD_NAME>)`), `epp_model` (`qwen` vs `smollm2`), `virtual_host`, and `request_time_s` into both `ngf-ai-logs-access-*` and `ngf-ai-logs-runtime-*`.
4. **NGINX Plus JSON Error Logs & Platform Logs (Filebeat → Logstash `:5044`):**
   - `errorLogFormat: json` (an NGINX Plus capability) emits structured JSON error/warn logs (including `limiting requests, excess...` rate-limit warnings) alongside NGF controller, GAIE `EPP`, and Dynamo operator pod logs.

---

## 2. Zero-Touch Kibana Provisioning & Walkthrough

[`scripts/import-kibana-dashboards.sh`](../scripts/import-kibana-dashboards.sh) (executed automatically during `./scripts/02-deploy-elk.sh`) configures Kibana completely via its REST APIs so **zero manual setup is needed**:
- Creates native Kibana 8 Data Views (`ngf-ai-logs-*` and `ngf-ai-traces*`) via `/api/data_views/data_view` and sets `NGF AI Gateway Logs` as the default Data View.
- Imports **21 Saved Objects** (3 Saved Searches, 16 Visualizations including Vega-Lite v5 time-series and categorical charts, and 2 Dashboards) from [`kibana-saved-objects.ndjson`](../manifests/04-elk-observability/kibana-saved-objects.ndjson).
- Sets Kibana's `defaultRoute` directly to **Dashboard 1**, so opening `http://<WORKER_NODE_IP>:30561` lands immediately on live visualizations without any *"Create a data view"* onboarding screens.

### Quick Browser Steps

1. **Run Any Test Script or the Multi-Tenant Traffic Generator:**
   ```bash
   ./scripts/test/test-01-api-key-auth.sh
   ./scripts/test/test-02-dynamo-epp-routing.sh
   ./scripts/test/test-03-f5-ai-guardrails.sh
   ./scripts/test/test-04-apikey-rate-limiting.sh
   # Or run a full multi-round simulation:
   python3 ./scripts/test/generate-traffic-for-kibana.py
   ```
2. **Open Kibana in Your Browser:**
   - Navigate to **`http://<WORKER_NODE_IP>:30561`** (for example, `http://10.1.1.5:30561`).
   - Kibana opens directly on **Dashboard 1** (`Last 7 days`, `10s` live auto-refresh).
   - Click the **"Switch to Dashboard 2"** link in the compact top banner (or open **☰ → Analytics → Dashboards**) to toggle between dashboards.

---

### Dashboard 1: `NGF AI Gateway - 1. Security, Rate Limiting & Guardrails`

Direct URL: `http://<WORKER_NODE_IP>:30561/app/dashboards#/view/ngf-ai-security-dashboard`

![Kibana Dashboard 1: Security, Rate Limiting & F5 AI Guardrails](./images/kibana-dashboard-1-security-guardrails.jpg)

Use this dashboard to demonstrate **Zero-Trust AI Ingress Governance**:
- **Compact Top KPI Scorecards:** Single-glance counters for **Total AI Requests**, **Allowed & Routed (`HTTP 200`)**, **F5 Guardrails Blocked (`HTTP 403`)**, and **Rate-Limited (`429`) & Auth Denied**.
- **AI Traffic & Policy Enforcement Over Time (Stacked Bar Chart) & Outcome Donut:** Visually separates clean completions (`allowed_and_routed`, teal) from F5 AI Guardrails blocks (`blocked_by_f5_guardrails`, red), per-key rate-limit bursts (`rate_limited_apikey_quota`, gold), and missing/invalid API keys.
- **Traffic & Throttling by API Key SLA Tier (`virtual_host` Horizontal Stacked Bar Chart):** Contrasts enterprise traffic on `ai.ngf.local` (`120r/m` + inline Guardrails enforcement) against `retail.ai.ngf.local` (`20r/m`) and `sandbox.ai.ngf.local` (`6r/m` hitting `429` quota caps).
- **HTTP Status Code Distribution (`200` / `401` / `403` / `429`) & Live Policy Audit Table:** Inspect individual blocked requests (`status`, `ai_security_outcome`, `ai_model_header`, `virtual_host`, `uri`) at the bottom of the screen.
- **Interactive Drill-Down Tip:** Click any slice of the **Policy Enforcement Outcome Breakdown** donut (e.g., `blocked_by_f5_guardrails`) to filter every KPI card, chart, and log row across the entire dashboard.

---

### Dashboard 2: `NGF AI Gateway - 2. LLM Inference Routing, EPP & Operations`

Direct URL: `http://<WORKER_NODE_IP>:30561/app/dashboards#/view/ngf-ai-inference-ops-dashboard`

![Kibana Dashboard 2: LLM Inference Routing, EPP & Operations](./images/kibana-dashboard-2-inference-epp-ops.png)

Click **"Switch to Dashboard 2: LLM Inference Routing, EPP & Operations →"** in the top banner to demonstrate **Model-Aware Routing & Platform Observability**:
- **EPP Upstream Worker Pod Selection Share (Donut) & Requests Routed Per Worker Pod Over Time (Stacked Bar Chart):** Tracks `upstream_pod` across `HTTP 200` completions — proving visually that GAIE Endpoint Picker (`EPP`) distributes load across all four CPU worker pod IPs (`qwen-05b-worker` x2 and `smollm2-360m-worker` x2) while respecting KV-cache locality and queue depth.
- **End-to-End Inference Latency Over Time (`Avg` & `p95` Seconds):** Dual-line time-series chart tracking mean (blue) and 95th-percentile (pink) `request_time_s` across CPU completions.
- **Completions by AI Model Pool (`Qwen2.5-0.5B` vs `SmolLM2-360M`):** Horizontal bar chart comparing completions served by the `smollm2` and `qwen` model pools.
- **Platform & Component Log Volume by Kubernetes Pod + OpenTelemetry Distributed Trace Spans Over Time:** Correlates container log throughput across `ai-gateway-nginx`, model workers, `EPP` pods, and Dynamo operator pods alongside OTLP trace spans ingested into `ngf-ai-traces*`.
- **Side-by-Side Live Operational Tables:**
  - **Left (`1. NGF AI Access Logs & EPP Pod Selection`):** Shows every gateway request with `virtual_host`, `status`, `ai_security_outcome`, `ai_model_header`, `upstream_pod` (`<PodIP>:8000 (<PodName>)` or `guardrails-api:443`), and `request_time_s`.
  - **Right (`2. NGF Error Logs, Rate-Limit Warnings & EPP Events`):** Streams structured NGINX Plus JSON logs and `EPP` / platform events.

---

## 3. Useful Ad-Hoc Kibana KQL Queries (`Analytics → Discover`)

In **Analytics → Discover** (`NGF AI Gateway Logs` Data View), run any of these KQL filters for deep-dive inspection:

| What You Want to Inspect | Kibana KQL Query |
| :--- | :--- |
| **All AI Gateway Access Logs** | `log_stream : "ngf-access-log"` |
| **Which Pod Did GAIE EPP Pick?** | `log_stream : "ngf-access-log" and status : 200` *(inspect `upstream_pod`)* |
| **Blocked by F5 AI Guardrails (`HTTP 403`)** | `ai_security_outcome : "blocked_by_f5_guardrails"` |
| **Per-API-Key Rate Limit Rejections (`HTTP 429`)** | `ai_security_outcome : "rate_limited_apikey_quota"` *(or `status : 429`)* |
| **Missing / Invalid API Key Attempts** | `status : 401 or ai_security_outcome : "denied_invalid_api_key"` |
| **NGINX Plus Rate-Limit Excess JSON Warnings** | `message : "limiting requests"` |
| **Endpoint Picker (EPP) Controller Logs** | `kubernetes.pod.name : *epp*` |

Next step: **[07 — Testing & Live Demo Runbook](./07-testing-and-demo-scenarios.md)**.
