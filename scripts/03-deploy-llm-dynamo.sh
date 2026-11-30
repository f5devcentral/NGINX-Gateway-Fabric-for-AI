#!/usr/bin/env bash
# ==============================================================================
# 03-deploy-llm-dynamo.sh
# Deploys NVIDIA Dynamo Platform (when applicable), two lightweight CPU-only LLM
# pools (Qwen2.5-0.5B-Instruct & SmolLM2-360M-Instruct, 2 replicas each), GAIE
# Endpoint Picker (EPP) configured for llama.cpp KV-cache & queue metrics, and
# GAIE v1 InferencePools.
# ==============================================================================
set -euo pipefail
export PATH="/usr/local/bin:${PATH}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "${REPO_ROOT}/.env"

DYNAMO_VER="${DYNAMO_RELEASE_VERSION:-1.5.0}"
if [[ "${DYNAMO_VER}" == "1.1.0" ]]; then
  DYNAMO_VER="1.5.0"
fi

echo "=== [03] Deploying CPU LLM Models & Endpoint Picker (Mode: ${DYNAMO_DEPLOY_MODE}) ==="

kubectl apply -f "${REPO_ROOT}/manifests/00-namespaces/namespaces.yaml"

# Ensure full GAIE v1.0.0 CRDs (including experimental InferenceObjective required by EPP) are registered
echo "-> Ensuring full GAIE CRDs (including InferenceObjective v1alpha2 for EPP) are installed..."
kubectl apply -f https://github.com/kubernetes-sigs/gateway-api-inference-extension/releases/download/v1.0.0/manifests.yaml

# Create GAIE v1 InferencePools first so EPP pods immediately discover their target pools on startup
echo "-> Applying GAIE v1 InferencePools (qwen-05b-pool & smollm2-360m-pool)..."
kubectl apply -f "${REPO_ROOT}/manifests/02-llm-dynamo/inference-pools.yaml"

GPU_COUNT="$(kubectl get nodes -o json | jq '[.items[].status.allocatable["nvidia.com/gpu"] // "0" | tonumber] | add // 0')"

if [[ "${DYNAMO_DEPLOY_MODE}" == "operator" ]]; then
  echo "-> Installing NVIDIA Dynamo Platform Operator (${DYNAMO_VER}) in 'dynamo-system'..."
  if ! helm upgrade --install dynamo-platform \
      "https://helm.ngc.nvidia.com/nvidia/ai-dynamo/charts/dynamo-platform-${DYNAMO_VER}.tgz" \
      --namespace dynamo-system --create-namespace --wait --timeout 5m; then
    echo "[WARN] NVIDIA Dynamo Helm chart pull/install skipped or unavailable; proceeding with GAIE EPP."
  fi

  if (( GPU_COUNT > 0 )); then
    echo "-> Detected ${GPU_COUNT} GPU(s); applying DynamoGraphDeployments..."
    kubectl apply -f "${REPO_ROOT}/manifests/02-llm-dynamo/qwen-05b-dgd.yaml"
    kubectl apply -f "${REPO_ROOT}/manifests/02-llm-dynamo/smollm2-360m-dgd.yaml"
  else
    echo "-> Cluster has 0 GPUs (CPU-only nodes); deploying CPU llama.cpp worker pools + GAIE KV-cache EPP..."
    kubectl apply -f "${REPO_ROOT}/manifests/02-llm-dynamo/standalone-cpu-fallback/cpu-models-and-epp.yaml"
  fi
else
  echo "-> Deploying standalone CPU worker pools + GAIE KV-cache EPP..."
  kubectl apply -f "${REPO_ROOT}/manifests/02-llm-dynamo/standalone-cpu-fallback/cpu-models-and-epp.yaml"
fi

echo "-> Waiting for LLM CPU workers and EPP pods to pass readiness checks..."
for epp_deploy in qwen-05b-epp smollm2-360m-epp; do
  if ! kubectl rollout status "deployment/${epp_deploy}" -n ai-inference --timeout=120s; then
    echo "ERROR: ${epp_deploy} failed readiness check. Recent logs:"
    kubectl logs -n ai-inference "deployment/${epp_deploy}" --tail=40 || true
    exit 1
  fi
done
kubectl rollout status deployment/qwen-05b-worker -n ai-inference --timeout=360s
kubectl rollout status deployment/smollm2-360m-worker -n ai-inference --timeout=360s

kubectl get pods -n ai-inference -o wide
kubectl get inferencepools -n ai-inference
echo "=== [03] LLM Models & Endpoint Picker Ready ==="
