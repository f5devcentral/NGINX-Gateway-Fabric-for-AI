# 02 — Installing NGINX Gateway Fabric 2.9+ (NGINX Plus + GAIE + PayloadProcessor)

This guide walks through deploying **NGINX Gateway Fabric (NGF) 2.9+** backed by **NGINX Plus**, enabling both the **Kubernetes Gateway API Inference Extension (GAIE)** and **`PayloadProcessor`** for F5 AI Guardrails, and exposing the gateway via a deterministic `NodePort` (`30080`).

> **Automated shortcut:** Run `./scripts/01-deploy-ngf.sh` from the client VM to perform all steps below automatically.

---

## 1. Create Lab Namespaces

```bash
kubectl apply -f manifests/00-namespaces/namespaces.yaml
```

This creates:
- `nginx-gateway`: NGF control plane, NGINX Plus secrets, `NginxProxy`, and `Gateway`
- `dynamo-system`: NVIDIA Dynamo Operator & platform services
- `ai-inference`: LLM worker pods, Dynamo EPPs, `InferencePool`s, `AuthenticationFilter`, `PayloadProcessor`, and `HTTPRoute`s
- `logging`: Elasticsearch, Logstash, Filebeat, OTel Collector, and Kibana

---

## 2. Install Gateway API & Inference Extension (GAIE) CRDs

Following the official [NGINX Gateway Fabric Gateway API Inference Extension guide](https://docs.nginx.com/nginx-gateway-fabric/how-to/gateway-api-inference-extension/), apply both the standard Kubernetes Gateway API CRDs and the NGF-bundled Inference Extension CRDs (`inference.networking.k8s.io`) matching your NGF version:

```bash
# 1. Standard Kubernetes Gateway API CRDs bundled for NGF 2.9.0
kubectl kustomize "https://github.com/nginx/nginx-gateway-fabric/config/crd/gateway-api/standard?ref=v2.9.0" | kubectl apply -f -

# 2. Gateway API Inference Extension (InferencePool) CRDs bundled for NGF 2.9.0
kubectl kustomize "https://github.com/nginx/nginx-gateway-fabric/config/crd/inference-extension/?ref=v2.9.0" | kubectl apply -f -
```

Verify the `InferencePool` CRD is registered:

```bash
kubectl get crd inferencepools.inference.networking.k8s.io
```

---

## 3. Create NGINX Plus Secrets in `nginx-gateway`

NGINX Plus requires two secrets inside the `nginx-gateway` control-plane namespace:
1. `nginx-plus-registry-secret`: Docker registry credentials to pull `private-registry.nginx.com/nginx-gateway-fabric/nginx-plus`.
2. `nplus-license`: Generic secret containing `license.jwt` for NGINX Plus runtime entitlement verification.

```bash
kubectl create secret docker-registry nginx-plus-registry-secret --docker-server=private-registry.nginx.com --docker-username=`cat <nginx-one-eval.jwt>` --docker-password=none -n nginx-gateway

kubectl create secret generic nplus-license \
  --from-file=license.jwt=<nginx-one-eval.jwt> \
  -n nginx-gateway
```

---

## 4. Install NGINX Gateway Fabric 2.9+ via Helm

Inspect [`manifests/01-ngf/helm-values-ngf-plus.yaml`](../manifests/01-ngf/helm-values-ngf-plus.yaml):
- `nginx.plus: true` activates NGINX Plus data-plane features (including native `errorLogFormat: json` and dynamic upstream resolution).
- `nginxGateway.gwAPIInferenceExtension.enable: true` enables watching `InferencePool` backends and querying Endpoint Pickers (`EPP`).
- `nginxGateway.payloadProcessor.enable: true` enables the `PayloadProcessor` CRD for F5 AI Guardrails inspection.

Install the chart:

```bash
helm upgrade --install ngf oci://ghcr.io/nginx/charts/nginx-gateway-fabric \
  --version 2.9.0 \
  -n nginx-gateway \
  -f manifests/01-ngf/helm-values-ngf-plus.yaml \
  --wait
```

---

## 5. Configure `NginxProxy` and `Gateway` (`NodePort 30080`)

In NGF 2.x, data-plane pods are dynamically provisioned per `Gateway` using settings defined in an [`NginxProxy`](../manifests/01-ngf/nginx-proxy.yaml) resource:

- **`NodePort` Exposure:** Maps listener port `80` -> `NodePort 30080` across all Kubernetes nodes (no LoadBalancer controller needed).
- **`dnsResolver`:** Injects the cluster's `kube-dns` ClusterIP so NGINX Plus can dynamically resolve external F5 AI Guardrails SaaS hostnames (`ExternalName` services).
- **Logging & Telemetry:** Enables `errorLogFormat: json` (NGINX Plus), ships JSON access logs via `syslog` to `logstash.logging.svc.cluster.local:5140`, and exports OpenTelemetry spans to `otel-collector.logging.svc.cluster.local:4317`.
- **LLM Streaming Policies ([`gateway.yaml`](../manifests/01-ngf/gateway.yaml)):** Attaches `ClientSettingsPolicy` (`10m` max body size for long RAG prompts) and `ProxySettingsPolicy` (`buffering.disable: true` for real-time token streaming).

Apply both resources and link the `nginx` `GatewayClass` to `ngf-ai-proxy-config` (so `ObservabilityPolicy` OpenTelemetry tracing is active across all routes):

```bash
export COREDNS_CLUSTER_IP="$(kubectl get svc -n kube-system kube-dns -o jsonpath='{.spec.clusterIP}')"
envsubst '${COREDNS_CLUSTER_IP}' < manifests/01-ngf/nginx-proxy.yaml | kubectl apply -f -
kubectl patch gatewayclass nginx --type=merge \
  -p '{"spec":{"parametersRef":{"group":"gateway.nginx.org","kind":"NginxProxy","name":"ngf-ai-proxy-config","namespace":"nginx-gateway"}}}'
kubectl apply -f manifests/01-ngf/gateway.yaml
```

Verify the Gateway is `Programmed: True` and listening on `NodePort 30080`:

```bash
kubectl describe gateway ai-gateway -n nginx-gateway
kubectl get svc -n nginx-gateway
```

Next step: **[03 — Deploying CPU LLMs & NVIDIA Dynamo EPP](./03-llm-and-nvidia-dynamo.md)**.
