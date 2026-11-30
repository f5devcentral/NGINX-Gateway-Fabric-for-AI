#!/usr/bin/env bash
# ==============================================================================
# teardown.sh
# Cleanly removes all lab workloads, Helm releases, and namespaces.
# ==============================================================================
set -euo pipefail
export PATH="/usr/local/bin:${PATH}"

echo "=== Tearing down NGINX Gateway Fabric AI Lab ==="

kubectl delete namespace ai-inference --ignore-not-found
helm uninstall dynamo-platform -n dynamo-system 2>/dev/null || true
kubectl delete namespace dynamo-system --ignore-not-found

helm uninstall ngf -n nginx-gateway 2>/dev/null || true
kubectl delete namespace nginx-gateway --ignore-not-found

kubectl delete clusterrolebinding filebeat-log-reader-binding --ignore-not-found
kubectl delete clusterrole filebeat-log-reader --ignore-not-found
kubectl delete namespace logging --ignore-not-found

echo "=== Teardown Complete ==="
