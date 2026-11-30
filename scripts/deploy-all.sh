#!/usr/bin/env bash
# ==============================================================================
# deploy-all.sh
# Master installer executing all lab deployment phases in order from the client VM.
# ==============================================================================
set -euo pipefail
export PATH="/usr/local/bin:${PATH}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "${SCRIPT_DIR}/../.env"

"${SCRIPT_DIR}/00-check-prereqs.sh"
"${SCRIPT_DIR}/02-deploy-elk.sh"
"${SCRIPT_DIR}/01-deploy-ngf.sh"
"${SCRIPT_DIR}/03-deploy-llm-dynamo.sh"
"${SCRIPT_DIR}/04-deploy-security-and-routes.sh"

NODE_IP="${K8S_NODE_IP:-}"
if [[ -z "${NODE_IP}" ]]; then
  NODE_IP="$(kubectl get nodes -l '!node-role.kubernetes.io/control-plane' -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}' 2>/dev/null || true)"
  [[ -z "${NODE_IP}" ]] && NODE_IP="$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')"
fi

echo ""
echo "=============================================================================="
echo " NGINX Gateway Fabric for AI — Deployment Complete!"
echo "=============================================================================="
echo " AI Gateway Endpoint : http://${NODE_IP}:${AI_GATEWAY_NODEPORT}/v1/chat/completions"
echo " Virtual Host Header : ${AI_GATEWAY_HOSTNAME} (plus sandbox.${AI_GATEWAY_HOSTNAME} & retail.${AI_GATEWAY_HOSTNAME})"
echo " Kibana UI (Direct)  : http://${NODE_IP}:${KIBANA_NODEPORT}"
echo "   1) Security/Auth  : http://${NODE_IP}:${KIBANA_NODEPORT}/app/dashboards#/view/ngf-ai-security-dashboard"
echo "   2) EPP/Inference  : http://${NODE_IP}:${KIBANA_NODEPORT}/app/dashboards#/view/ngf-ai-inference-ops-dashboard"
echo ""
echo " Run verification suites:"
echo "   ./scripts/test/test-01-api-key-auth.sh"
echo "   ./scripts/test/test-02-dynamo-epp-routing.sh"
echo "   ./scripts/test/test-03-f5-ai-guardrails.sh"
echo "   ./scripts/test/test-04-apikey-rate-limiting.sh"
echo "=============================================================================="
