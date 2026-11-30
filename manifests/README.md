# Kubernetes & NGINX Gateway Fabric Manifests

Declarative Kubernetes, Gateway API, GAIE, and NGINX Gateway Fabric manifests organized in deployment order.

| Directory | Manifests | Key Resources & CRDs |
| :--- | :--- | :--- |
| [`00-namespaces/`](./00-namespaces/) | `namespaces.yaml` | `nginx-gateway`, `dynamo-system`, `ai-inference`, `logging` |
| [`01-ngf/`](./01-ngf/) | `helm-values-ngf-plus.yaml`<br/>`nginx-proxy.yaml`<br/>`gateway.yaml` | NGF 2.9+ NGINX Plus Helm values (`gwAPIInferenceExtension` + `payloadProcessor`), `NginxProxy` (`NodePort 30080`, Syslog JSON `:5140`, OTel `:4317`, CoreDNS `dnsResolver`), `Gateway`, `ClientSettingsPolicy`, `ProxySettingsPolicy` |
| [`02-llm-dynamo/`](./02-llm-dynamo/) | `inference-pools.yaml`<br/>`qwen-05b-dgd.yaml`<br/>`smollm2-360m-dgd.yaml`<br/>`standalone-cpu-fallback/cpu-models-and-epp.yaml` | GAIE `v1` `InferencePool`s (`qwen-05b-pool`, `smollm2-360m-pool`), `DynamoGraphDeployment`s, and CPU-only `llama.cpp` + `telemetry-proxy` + GAIE `EPP` (`EndpointPickerConfig`) deployments |
| [`03-security-and-routing/`](./03-security-and-routing/) | `authentication-filter.yaml`<br/>`rate-limit-policy.yaml`<br/>`payload-processor.yaml`<br/>`observability-policy.yaml`<br/>`httproutes.yaml`<br/>`guardrails-external-service.yaml`<br/>`*.example.yaml` | NGF `AuthenticationFilter` (`APIKey`), per-key tiered `RateLimitPolicy` (`429`), `PayloadProcessor` (F5 AI Guardrails SaaS via `ExternalName` Service), `ObservabilityPolicy` (`100%` OTel tracing), and non-overlapping `HTTPRoute`s |
| [`04-elk-observability/`](./04-elk-observability/) | `elasticsearch.yaml`<br/>`logstash.yaml`<br/>`filebeat.yaml`<br/>`otel-collector.yaml`<br/>`kibana.yaml`<br/>`kibana-saved-objects.ndjson` | Single-node Elasticsearch `8.15.3`, Logstash (`:5140` Syslog / `:5044` Beats / `:8080` OTLP HTTP), Filebeat DaemonSet, OpenTelemetry Collector (`0.114.0`), Kibana (`NodePort 30561`), and 21 pre-built Saved Objects (2 Dashboards, 16 Visualizations, 3 Saved Searches) |

> [!NOTE]
> Files using `${COREDNS_CLUSTER_IP}`, `${F5_GUARDRAILS_HOST}`, or `${AI_GATEWAY_HOSTNAME}` placeholders (`nginx-proxy.yaml`, `guardrails-external-service.yaml`, `httproutes.yaml`) are rendered automatically in-memory with `envsubst` by [`scripts/01-deploy-ngf.sh`](../scripts/01-deploy-ngf.sh) and [`scripts/04-deploy-security-and-routes.sh`](../scripts/04-deploy-security-and-routes.sh) so no cluster-specific IPs or secrets are ever written to disk.
