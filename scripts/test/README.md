# Automated Verification & Kibana Traffic Suite

End-to-end test scripts executed from the **Linux Test Client VM** against the NGINX Gateway Fabric `NodePort` (`30080`).

> **Automatic Elasticsearch & Kibana Indexing:** Every request sent by these scripts is automatically logged into Elasticsearch (`ngf-ai-logs-*` and `ngf-ai-traces*`), updating both Kibana dashboards (`http://<WORKER_NODE_IP>:30561`) within seconds.

| Script | What It Verifies | Expected HTTP Outcomes |
| :--- | :--- | :--- |
| [`test-01-api-key-auth.sh`](./test-01-api-key-auth.sh) | NGF 2.9 `AuthenticationFilter` (`type: APIKey`) via `X-API-Key` header and `?api_key=` query parameter | `401` (missing key)<br/>`403` (invalid or wrong-tier key)<br/>`200` (valid key via header & query) |
| [`test-02-dynamo-epp-routing.sh`](./test-02-dynamo-epp-routing.sh) | GAIE `InferencePool` + Endpoint Picker (`EPP`) routing across `Qwen2.5-0.5B-Instruct` and `SmolLM2-360M-Instruct` (`X-AI-Model` header & `/smollm2` path) plus concurrent burst distribution | `200` completions across both CPU model pools & multiple worker pod IPs |
| [`test-03-f5-ai-guardrails.sh`](./test-03-f5-ai-guardrails.sh) | NGF `PayloadProcessor` inline inspection against live **F5 AI Guardrails SaaS** | `200` (benign prompt)<br/>`403` (prompt injection / jailbreak)<br/>`403` (PII / credential exfiltration) |
| [`test-04-apikey-rate-limiting.sh`](./test-04-apikey-rate-limiting.sh) | NGF `RateLimitPolicy` per-key SLA isolation (`sandbox.ai.ngf.local` `6r/m` burst `2` vs `ai.ngf.local` `120r/m` burst `30`) | `200` then `429` for `sandbox-trial`, while `platform-admin` stays `200` |
| [`generate-traffic-for-kibana.py`](./generate-traffic-for-kibana.py) | Multi-round Python 3 standard-library traffic generator mixing `Qwen` & `SmolLM2` completions, `401`/`403` auth denials, `429` rate-limit bursts, and `403` F5 Guardrails blocks | Populates all KPIs, charts, traces, and log tables across Kibana Dashboards 1 & 2 |

## Quick Run

```bash
./scripts/test/test-01-api-key-auth.sh
./scripts/test/test-02-dynamo-epp-routing.sh
./scripts/test/test-03-f5-ai-guardrails.sh
./scripts/test/test-04-apikey-rate-limiting.sh

# Optional: run additional traffic rounds (default: 3 rounds)
TRAFFIC_ROUNDS=5 python3 ./scripts/test/generate-traffic-for-kibana.py
```
