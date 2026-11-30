#!/usr/bin/env bash
# ==============================================================================
# 02-deploy-elk.sh
# Deploys Elasticsearch, Logstash, Filebeat, OpenTelemetry Collector, and Kibana
# in the 'logging' namespace, then imports saved Data Views and Dashboards.
# ==============================================================================
set -euo pipefail
export PATH="/usr/local/bin:${PATH}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "${REPO_ROOT}/.env"

echo "=== [02] Deploying ELK Stack + OpenTelemetry Collector ==="

kubectl apply -f "${REPO_ROOT}/manifests/00-namespaces/namespaces.yaml"
kubectl apply -f "${REPO_ROOT}/manifests/04-elk-observability/elasticsearch.yaml"

echo "-> Waiting for Elasticsearch to become Ready..."
kubectl rollout status deployment/elasticsearch -n logging --timeout=240s

echo "-> Deploying Logstash, Filebeat, OpenTelemetry Collector, and Kibana..."
kubectl apply -f "${REPO_ROOT}/manifests/04-elk-observability/logstash.yaml"
kubectl apply -f "${REPO_ROOT}/manifests/04-elk-observability/filebeat.yaml"
kubectl apply -f "${REPO_ROOT}/manifests/04-elk-observability/otel-collector.yaml"
kubectl apply -f "${REPO_ROOT}/manifests/04-elk-observability/kibana.yaml"

if ! kubectl rollout status deployment/logstash -n logging --timeout=300s; then
  echo "ERROR: Logstash rollout timed out. Recent pod events and logs:"
  kubectl describe pod -l app=logstash -n logging | tail -n 25 || true
  kubectl logs -l app=logstash -n logging --tail=40 || true
  exit 1
fi
kubectl rollout status deployment/otel-collector -n logging --timeout=120s
kubectl rollout status deployment/kibana -n logging --timeout=240s

# Ensure NGINX Plus data-plane pods resolve Service/logstash for UDP Syslog if NGF was deployed before ELK
if kubectl get deployment -n nginx-gateway -l gateway.networking.k8s.io/gateway-name=ai-gateway -o name 2>/dev/null | grep -q .; then
  echo "-> Refreshing NGINX Plus data-plane pods to bind Syslog DNS (logstash.logging.svc.cluster.local:5140)..."
  kubectl rollout restart deployment -n nginx-gateway -l gateway.networking.k8s.io/gateway-name=ai-gateway
  kubectl rollout status deployment -n nginx-gateway -l gateway.networking.k8s.io/gateway-name=ai-gateway --timeout=120s
fi

# Detect a worker Node IP if K8S_NODE_IP is not explicitly set
NODE_IP="${K8S_NODE_IP:-}"
if [[ -z "${NODE_IP}" ]]; then
  NODE_IP="$(kubectl get nodes -l '!node-role.kubernetes.io/control-plane' -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}' 2>/dev/null || true)"
  if [[ -z "${NODE_IP}" ]]; then
    NODE_IP="$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')"
  fi
fi

"${REPO_ROOT}/scripts/import-kibana-dashboards.sh" || \
  echo "WARN: Automatic Kibana Saved Objects import skipped; run ./scripts/import-kibana-dashboards.sh once Kibana is reachable."

echo "=== [02] ELK Stack Ready — Open Kibana directly at: http://${NODE_IP}:${KIBANA_NODEPORT} ==="
