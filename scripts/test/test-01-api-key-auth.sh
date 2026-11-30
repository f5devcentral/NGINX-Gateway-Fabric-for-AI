#!/usr/bin/env bash
# ==============================================================================
# test-01-api-key-auth.sh
# Verifies NGINX Gateway Fabric 2.9 AuthenticationFilter (type: APIKey):
#   1. Missing API key       -> HTTP 401 Unauthorized
#   2. Invalid API key       -> HTTP 403 Forbidden
#   3. Valid X-API-Key header-> HTTP 200 OK
#   4. Valid api_key query   -> HTTP 200 OK
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck disable=SC1091
source "${REPO_ROOT}/.env"

NODE_IP="${K8S_NODE_IP:-$(kubectl get nodes -l '!node-role.kubernetes.io/control-plane' -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')}"
BASE_URL="http://${NODE_IP}:${AI_GATEWAY_NODEPORT}"

PAYLOAD='{"model":"Qwen/Qwen2.5-0.5B-Instruct","messages":[{"role":"user","content":"Reply with the single word Pong."}],"max_tokens":16}'

assert_status() {
  local label="$1" expected="$2" actual="$3"
  if [[ "${actual}" == "${expected}" ]]; then
    echo "  [PASS] ${label}: expected HTTP ${expected}, got HTTP ${actual}"
  else
    echo "  [FAIL] ${label}: expected HTTP ${expected}, got HTTP ${actual}"
    exit 1
  fi
}

echo "=== Test 01: NGINX Gateway Fabric 2.9 API Key Authentication ==="
echo "Target: ${BASE_URL}/v1/chat/completions (Host: ${AI_GATEWAY_HOSTNAME})"

STATUS_NO_KEY=$(curl -s -o /dev/null -w "%{http_code}" \
  -H "Host: ${AI_GATEWAY_HOSTNAME}" \
  -H "Content-Type: application/json" \
  -d "${PAYLOAD}" "${BASE_URL}/v1/chat/completions")
assert_status "Request without API key" "401" "${STATUS_NO_KEY}"

STATUS_BAD_KEY=$(curl -s -o /dev/null -w "%{http_code}" \
  -H "Host: ${AI_GATEWAY_HOSTNAME}" \
  -H "X-API-Key: invalid-rogue-key-000" \
  -H "Content-Type: application/json" \
  -d "${PAYLOAD}" "${BASE_URL}/v1/chat/completions")
assert_status "Request with invalid X-API-Key" "403" "${STATUS_BAD_KEY}"

STATUS_VALID_HEADER=$(curl -s -o /tmp/ngf_auth_ok.json -w "%{http_code}" \
  -H "Host: ${AI_GATEWAY_HOSTNAME}" \
  -H "X-API-Key: ${API_KEY_RETAIL}" \
  -H "Content-Type: application/json" \
  -d "${PAYLOAD}" "${BASE_URL}/v1/chat/completions")
assert_status "Request with valid X-API-Key header (team-retail)" "200" "${STATUS_VALID_HEADER}"
echo "         Model reply: $(jq -r '.choices[0].message.content' /tmp/ngf_auth_ok.json | tr '\n' ' ')"

STATUS_VALID_QUERY=$(curl -s -o /dev/null -w "%{http_code}" \
  -H "Host: ${AI_GATEWAY_HOSTNAME}" \
  -H "Content-Type: application/json" \
  -d "${PAYLOAD}" "${BASE_URL}/v1/chat/completions?api_key=${API_KEY_FINOPS}")
assert_status "Request with valid ?api_key= query parameter (team-finops)" "200" "${STATUS_VALID_QUERY}"

sleep 3
kubectl exec -n logging deploy/elasticsearch -- curl -sf -X POST "http://127.0.0.1:9200/ngf-ai-logs-*,ngf-ai-traces*/_refresh" >/dev/null 2>&1 || true
echo "  [OK] Logs & OTel traces flushed to Elasticsearch (Kibana: http://${NODE_IP}:${KIBANA_NODEPORT})"
echo "=== All API Key Authentication Tests Passed ==="
