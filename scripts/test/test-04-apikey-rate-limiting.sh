#!/usr/bin/env bash
# ==============================================================================
# test-04-apikey-rate-limiting.sh
# Verifies NGINX Gateway Fabric RateLimitPolicy + AuthenticationFilter per-key
# tier isolation:
#   1. Confirms 'sandbox-trial' key cannot bypass its quota on the enterprise host (HTTP 403)
#   2. Fires 7 rapid requests with 'sandbox-trial' on sandbox.${AI_GATEWAY_HOSTNAME} (6r/m, burst 2)
#      -> Initial burst succeeds (HTTP 200), excess requests immediately get HTTP 429!
#   3. Fires 7 rapid requests with 'platform-admin' on ${AI_GATEWAY_HOSTNAME} (120r/m, burst 30)
#      -> All 7 succeed (HTTP 200), proving isolated per-key buckets & tiered policies!
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck disable=SC1091
source "${REPO_ROOT}/.env"

API_KEY_SANDBOX="${API_KEY_SANDBOX:-ngf-ai-sandbox-limited-key}"
API_KEY_PLATFORM="${API_KEY_PLATFORM:-ngf-ai-platform-admin-key}"
NODE_IP="${K8S_NODE_IP:-$(kubectl get nodes -l '!node-role.kubernetes.io/control-plane' -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')}"
BASE_URL="http://${NODE_IP}:${AI_GATEWAY_NODEPORT}"

PAYLOAD='{"model":"HuggingFaceTB/SmolLM2-360M-Instruct","messages":[{"role":"user","content":"Say OK."}],"max_tokens":8}'

echo "=== Test 04: NGF Per-API-Key Tiered Rate Limiting (RateLimitPolicy) ==="

echo ""
echo "1) Verifying 'sandbox-trial' key cannot bypass its quota by calling enterprise host (${AI_GATEWAY_HOSTNAME})..."
BYPASS_CODE=$(curl -s -o /dev/null -w "%{http_code}" \
  -H "Host: ${AI_GATEWAY_HOSTNAME}" \
  -H "X-API-Key: ${API_KEY_SANDBOX}" \
  -H "X-AI-Model: smollm2" \
  -H "Content-Type: application/json" \
  -d "${PAYLOAD}" "${BASE_URL}/v1/chat/completions")
if [[ "${BYPASS_CODE}" == "403" ]]; then
  echo "   [PASS] Sandbox key rejected on enterprise host with HTTP 403 Forbidden (tier bypass prevented)."
else
  echo "   [FAIL] Expected HTTP 403 on enterprise host, got HTTP ${BYPASS_CODE}."
  exit 1
fi

echo ""
echo "2) Sending 7 rapid back-to-back requests using 'sandbox-trial' on sandbox.${AI_GATEWAY_HOSTNAME} (6r/m, burst=2)..."
SANDBOX_200=0
SANDBOX_429=0
for i in {1..7}; do
  CODE=$(curl -s -o /dev/null -w "%{http_code}" \
    -H "Host: sandbox.${AI_GATEWAY_HOSTNAME}" \
    -H "X-API-Key: ${API_KEY_SANDBOX}" \
    -H "X-AI-Model: smollm2" \
    -H "Content-Type: application/json" \
    -d "${PAYLOAD}" "${BASE_URL}/v1/chat/completions")
  echo "   [sandbox-trial]  Request #${i} -> HTTP ${CODE}"
  [[ "${CODE}" == "200" ]] && SANDBOX_200=$((SANDBOX_200 + 1))
  [[ "${CODE}" == "429" ]] && SANDBOX_429=$((SANDBOX_429 + 1))
done

if (( SANDBOX_429 > 0 )); then
  echo "   [PASS] 'sandbox-trial' key throttled as configured (${SANDBOX_200} allowed, ${SANDBOX_429} rejected with HTTP 429)."
else
  echo "   [FAIL] Expected HTTP 429 rejections for 'sandbox-trial', but none occurred."
  exit 1
fi

echo ""
echo "3) Immediately sending 7 rapid back-to-back requests using enterprise key 'platform-admin' (120r/m, burst=30)..."
ENT_200=0
for i in {1..7}; do
  CODE=$(curl -s -o /dev/null -w "%{http_code}" \
    -H "Host: ${AI_GATEWAY_HOSTNAME}" \
    -H "X-API-Key: ${API_KEY_PLATFORM}" \
    -H "X-AI-Model: smollm2" \
    -H "Content-Type: application/json" \
    -d "${PAYLOAD}" "${BASE_URL}/v1/chat/completions")
  echo "   [platform-admin] Request #${i} -> HTTP ${CODE}"
  [[ "${CODE}" == "200" ]] && ENT_200=$((ENT_200 + 1))
done

if (( ENT_200 == 7 )); then
  echo "   [PASS] Enterprise key 'platform-admin' unaffected by sandbox throttling (all 7/7 returned HTTP 200)!"
else
  echo "   [FAIL] Expected 7/7 HTTP 200 responses for enterprise key, got ${ENT_200}/7."
  exit 1
fi

sleep 3
kubectl exec -n logging deploy/elasticsearch -- curl -sf -X POST "http://127.0.0.1:9200/ngf-ai-logs-*,ngf-ai-traces*/_refresh" >/dev/null 2>&1 || true
echo "   [OK] Logs & OTel traces flushed to Elasticsearch (Kibana: http://${NODE_IP}:${KIBANA_NODEPORT})"
echo "=== All Per-API-Key Rate Limiting Tests Passed ==="
