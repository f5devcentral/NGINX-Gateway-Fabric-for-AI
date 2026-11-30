# Deployment & Management Scripts

Idempotent Bash automation designed to run from your **Linux Test Client VM** (`client-vm`) with `.env` and `./license.jwt` configured in the repository root.

## Orchestration & Lifecycle

| Script | Purpose |
| :--- | :--- |
| [`deploy-all.sh`](./deploy-all.sh) | Executes `00` → `01` → `02` → `03` → `04` end-to-end and prints the live AI Gateway (`:30080`) and Kibana (`:30561`) endpoints |
| [`00-check-prereqs.sh`](./00-check-prereqs.sh) | Validates `kubectl`, `helm` (auto-healing broken `/snap/bin/helm` stubs if detected), `curl`, `jq`, `python3`, `.env`, `./license.jwt`, and Kubernetes worker readiness |
| [`01-deploy-ngf.sh`](./01-deploy-ngf.sh) | Installs Gateway API & GAIE CRDs, creates NGINX Plus registry/license secrets, installs NGF `2.9.0+` via Helm, links `GatewayClass/nginx` to `NginxProxy`, and provisions `Gateway/ai-gateway` |
| [`02-deploy-elk.sh`](./02-deploy-elk.sh) | Deploys Elasticsearch, OTel Collector, Logstash, Filebeat, and Kibana, then automatically runs `import-kibana-dashboards.sh` |
| [`03-deploy-llm-dynamo.sh`](./03-deploy-llm-dynamo.sh) | Deploys `InferencePool`s, NVIDIA Dynamo Operator (if enabled), and the two 2-replica CPU LLM worker pools (`Qwen2.5-0.5B` & `SmolLM2-360M`) + GAIE Endpoint Pickers (`EPP`) |
| [`04-deploy-security-and-routes.sh`](./04-deploy-security-and-routes.sh) | Creates per-tier API Key secrets and F5 AI Guardrails token secret, and applies `AuthenticationFilter`s, `RateLimitPolicy` tiers, `PayloadProcessor`s, `ObservabilityPolicy`, and `HTTPRoute`s |
| [`import-kibana-dashboards.sh`](./import-kibana-dashboards.sh) | Provisions Kibana 8 Data Views (`ngf-ai-logs-*`, `ngf-ai-traces*`), imports all 21 Saved Objects with `overwrite=true`, and sets Kibana's default landing page to Dashboard 1 |
| [`teardown.sh`](./teardown.sh) | Cleanly uninstalls Helm releases, namespaces (`ai-inference`, `nginx-gateway`, `dynamo-system`, `logging`), and GAIE CRDs |

## Verification Suite

See [`test/README.md`](./test/README.md) for the automated end-to-end test scripts (`test-01`..`test-04`) and the multi-tenant Kibana traffic generator (`generate-traffic-for-kibana.py`).
