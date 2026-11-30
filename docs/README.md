# Documentation Index

Step-by-step architecture, deployment, security, observability, and demo guides for **NGINX Gateway Fabric for AI**.

| Order | Guide | Summary | Corresponding Script |
| :---: | :--- | :--- | :--- |
| **00** | [Architecture & Cluster Sizing](./00-architecture-and-sizing.md) | 4-node K8s + 1 Linux client VM topology, CPU/RAM sizing, `NodePort` map, and request sequence diagram | — |
| **01** | [Client VM Prerequisites](./01-client-vm-prerequisites.md) | Setting up `kubectl`, `helm`, `jq`, `.env`, and `license.jwt` on Ubuntu 26.04 LTS against Kubernetes `1.35+` | [`scripts/00-check-prereqs.sh`](../scripts/00-check-prereqs.sh) |
| **02** | [NGINX Gateway Fabric 2.9+ Installation](./02-ngf-installation.md) | Gateway API & GAIE CRDs, NGINX Plus secrets, `NginxProxy` (Syslog, CoreDNS, OTel, `NodePort 30080`), and `Gateway` | [`scripts/01-deploy-ngf.sh`](../scripts/01-deploy-ngf.sh) |
| **03** | [CPU LLMs & Endpoint Picker (GAIE / Dynamo)](./03-llm-and-nvidia-dynamo.md) | Deploying `Qwen2.5-0.5B-Instruct` & `SmolLM2-360M-Instruct` on CPU (`2` replicas each) + KV-cache/queue-aware `EPP` | [`scripts/03-deploy-llm-dynamo.sh`](../scripts/03-deploy-llm-dynamo.sh) |
| **04** | [API Key Authentication & Rate Limiting](./04-api-key-authentication.md) | Multi-tenant NGF 2.9 `AuthenticationFilter` (`APIKey`) and tiered per-key `RateLimitPolicy` (`401` / `403` / `429`) | [`scripts/04-deploy-security-and-routes.sh`](../scripts/04-deploy-security-and-routes.sh) |
| **05** | [F5 AI Guardrails Integration](./05-f5-ai-guardrails.md) | Inline prompt-injection & PII blocking via NGF `PayloadProcessor` and F5 AI Guardrails SaaS (`HTTP 403`) | [`scripts/04-deploy-security-and-routes.sh`](../scripts/04-deploy-security-and-routes.sh) |
| **06** | [ELK Logging, OpenTelemetry & Kibana Dashboards](./06-elk-logging-and-telemetry.md) | Logstash, Filebeat, OTel Collector, Elasticsearch indices, and visual walkthrough of both Kibana dashboards | [`scripts/02-deploy-elk.sh`](../scripts/02-deploy-elk.sh) |
| **07** | [Testing & Live Demo Runbook](./07-testing-and-demo-scenarios.md) | Interactive `curl` scenarios, automated test verification, Kibana traffic generation, and troubleshooting | [`scripts/test/`](../scripts/test/) |

## Visual Assets

- [`images/kibana-dashboard-1-security-guardrails.jpg`](./images/kibana-dashboard-1-security-guardrails.jpg) — **Dashboard 1:** *Security, Rate Limiting & F5 AI Guardrails*
- [`images/kibana-dashboard-2-inference-epp-ops.png`](./images/kibana-dashboard-2-inference-epp-ops.png) — **Dashboard 2:** *LLM Inference Routing, EPP & Platform Operations*
