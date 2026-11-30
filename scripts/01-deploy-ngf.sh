#!/usr/bin/env bash
# ==============================================================================
# 01-deploy-ngf.sh
# Installs Kubernetes Gateway API CRDs, Gateway API Inference Extension (GAIE)
# CRDs, NGINX Plus secrets, NGINX Gateway Fabric 2.9+, NginxProxy, and Gateway.
# ==============================================================================
set -euo pipefail
export PATH="/usr/local/bin:${PATH}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "${REPO_ROOT}/.env"

JWT_PATH="${NGINX_PLUS_JWT_FILE}"
if [[ "${JWT_PATH}" != /* ]]; then
  JWT_PATH="${REPO_ROOT}/${JWT_PATH#./}"
fi

echo "=== [01] Deploying NGINX Gateway Fabric ${NGF_VERSION} (NGINX Plus + GAIE + PayloadProcessor) ==="

# 1. Create lab namespaces
kubectl apply -f "${REPO_ROOT}/manifests/00-namespaces/namespaces.yaml"

# 2. Install standard Kubernetes Gateway API CRDs (v1.2.1) & NGF CRDs (experimental/GAIE compatible)
echo "-> Installing Kubernetes Gateway API CRDs..."
kubectl kustomize "https://github.com/nginx/nginx-gateway-fabric/config/crd/gateway-api/standard?ref=v${NGF_VERSION}" | kubectl apply -f -

# 3. Install Gateway API Inference Extension (InferencePool) CRDs from NGF config/crd/inference-extension
#    Ref: https://docs.nginx.com/nginx-gateway-fabric/how-to/gateway-api-inference-extension/
echo "-> Installing Gateway API Inference Extension (InferencePool) CRDs..."
kubectl kustomize "https://github.com/nginx/nginx-gateway-fabric/config/crd/inference-extension/?ref=v${NGF_VERSION}" | kubectl apply -f -

# 4. Create NGINX Plus Docker Registry & JWT License Secrets in nginx-gateway namespace
echo "-> Configuring NGINX Plus registry and license secrets in 'nginx-gateway'..."
# shellcheck disable=SC2006
kubectl create secret docker-registry nginx-plus-registry-secret --docker-server=private-registry.nginx.com --docker-username=`cat "${JWT_PATH}"` --docker-password=none -n nginx-gateway \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl create secret generic nplus-license \
  --from-file=license.jwt="${JWT_PATH}" \
  -n nginx-gateway \
  --dry-run=client -o yaml | kubectl apply -f -

# 5. Install or upgrade NGINX Gateway Fabric via OCI Helm chart
echo "-> Installing NGINX Gateway Fabric Helm release..."
helm upgrade --install ngf oci://ghcr.io/nginx/charts/nginx-gateway-fabric \
  --version "${NGF_VERSION}" \
  -n nginx-gateway \
  -f "${REPO_ROOT}/manifests/01-ngf/helm-values-ngf-plus.yaml" \
  --wait --timeout 5m

# 6. Render CoreDNS ClusterIP into NginxProxy and apply Gateway resources
COREDNS_CLUSTER_IP="$(kubectl get svc -n kube-system kube-dns -o jsonpath='{.spec.clusterIP}')"
export COREDNS_CLUSTER_IP
echo "-> Applying NginxProxy (CoreDNS=${COREDNS_CLUSTER_IP}, NodePort=${AI_GATEWAY_NODEPORT}) and Gateway..."
envsubst '${COREDNS_CLUSTER_IP}' < "${REPO_ROOT}/manifests/01-ngf/nginx-proxy.yaml" | kubectl apply -f -
kubectl patch gatewayclass nginx --type=merge \
  -p '{"spec":{"parametersRef":{"group":"gateway.nginx.org","kind":"NginxProxy","name":"ngf-ai-proxy-config","namespace":"nginx-gateway"}}}'
kubectl apply -f "${REPO_ROOT}/manifests/01-ngf/gateway.yaml"

echo "-> Waiting for NGINX Plus data-plane pods for 'ai-gateway' to become Ready..."
sleep 5
kubectl wait --for=condition=Ready pod \
  -l gateway.networking.k8s.io/gateway-name=ai-gateway \
  -n nginx-gateway --timeout=180s

kubectl get gateway -n nginx-gateway
kubectl get svc -n nginx-gateway
echo "=== [01] NGINX Gateway Fabric Ready ==="
