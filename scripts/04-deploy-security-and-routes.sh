#!/usr/bin/env bash
# ==============================================================================
# 04-deploy-security-and-routes.sh
# Creates per-tier API Key & F5 AI Guardrails Secrets from .env, configures the
# external Guardrails SaaS Service, and attaches AuthenticationFilters, tiered
# per-API-key RateLimitPolicies, PayloadProcessors, ObservabilityPolicy, and HTTPRoutes.
# ==============================================================================
set -euo pipefail
export PATH="/usr/local/bin:${PATH}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "${REPO_ROOT}/.env"

API_KEY_SANDBOX="${API_KEY_SANDBOX:-ngf-ai-sandbox-limited-key}"
API_KEY_PLATFORM="${API_KEY_PLATFORM:-ngf-ai-platform-admin-key}"

echo "=== [04] Applying API Key Auth, Per-Key Rate Limits, F5 AI Guardrails, Tracing & GAIE HTTPRoutes ==="

# Clean up any legacy overlapping route/policy names from earlier lab revisions
kubectl delete httproute qwen-llm-route smollm2-llm-route qwen-sandbox-key-route smollm2-sandbox-key-route qwen-retail-key-route smollm2-retail-key-route -n ai-inference --ignore-not-found >/dev/null 2>&1 || true
kubectl delete payloadprocessor qwen-f5-guardrails smollm2-f5-guardrails qwen-retail-f5-guardrails smollm2-retail-f5-guardrails qwen-sandbox-f5-guardrails smollm2-sandbox-f5-guardrails -n ai-inference --ignore-not-found >/dev/null 2>&1 || true
kubectl delete ratelimitpolicy sandbox-apikey-ratelimit retail-apikey-ratelimit enterprise-apikey-ratelimit -n ai-inference --ignore-not-found >/dev/null 2>&1 || true

# 1. Create per-tier API Key Secrets for NGF 2.9 AuthenticationFilters
echo "-> Creating API Key Secrets in 'ai-inference' (sandbox, retail, and enterprise tiers)..."
cat <<EOF | kubectl apply -f -
apiVersion: v1
kind: Secret
metadata:
  name: sandbox-api-keys
  namespace: ai-inference
type: Opaque
stringData:
  auth: |
    sandbox-trial:${API_KEY_SANDBOX}
---
apiVersion: v1
kind: Secret
metadata:
  name: retail-api-keys
  namespace: ai-inference
type: Opaque
stringData:
  auth: |
    team-retail:${API_KEY_RETAIL}
---
apiVersion: v1
kind: Secret
metadata:
  name: api-keys
  namespace: ai-inference
type: Opaque
stringData:
  auth: |
    team-retail:${API_KEY_RETAIL}
    team-finops:${API_KEY_FINOPS}
    platform-admin:${API_KEY_PLATFORM}
EOF

# 2. Apply AuthenticationFilters
kubectl apply -f "${REPO_ROOT}/manifests/03-security-and-routing/authentication-filter.yaml"

# 3. Create F5 AI Guardrails SaaS Token Secret & ExternalName Service
echo "-> Creating 'guardrails-token' Secret and ExternalName Service (-> ${F5_GUARDRAILS_HOST})..."
kubectl create secret generic guardrails-token \
  --from-literal=token="${F5_GUARDRAILS_TOKEN}" \
  -n ai-inference \
  --dry-run=client -o yaml | kubectl apply -f -

export F5_GUARDRAILS_HOST AI_GATEWAY_HOSTNAME
envsubst '${F5_GUARDRAILS_HOST}' < "${REPO_ROOT}/manifests/03-security-and-routing/guardrails-external-service.yaml" | kubectl apply -f -

# 4. Link GatewayClass 'nginx' to 'ngf-ai-proxy-config' (required by NGF ObservabilityPolicy)
#    and apply non-overlapping HTTPRoutes, RateLimitPolicies, PayloadProcessors & ObservabilityPolicy
echo "-> Linking GatewayClass 'nginx' to NginxProxy 'ngf-ai-proxy-config' for OpenTelemetry tracing..."
kubectl patch gatewayclass nginx --type=merge \
  -p '{"spec":{"parametersRef":{"group":"gateway.nginx.org","kind":"NginxProxy","name":"ngf-ai-proxy-config","namespace":"nginx-gateway"}}}'

echo "-> Applying tiered HTTPRoutes, RateLimitPolicies, PayloadProcessors, and ObservabilityPolicy..."
envsubst '${AI_GATEWAY_HOSTNAME}' < "${REPO_ROOT}/manifests/03-security-and-routing/httproutes.yaml" | kubectl apply -f -
kubectl apply -f "${REPO_ROOT}/manifests/03-security-and-routing/rate-limit-policy.yaml"
kubectl apply -f "${REPO_ROOT}/manifests/03-security-and-routing/payload-processor.yaml"
kubectl apply -f "${REPO_ROOT}/manifests/03-security-and-routing/observability-policy.yaml"

sleep 3
echo "-> Verifying HTTPRoute, AuthenticationFilter, RateLimitPolicy, PayloadProcessor & ObservabilityPolicy status..."
kubectl get httproute,authenticationfilter,ratelimitpolicy,payloadprocessor,observabilitypolicy,inferencepool -n ai-inference
echo "-> Checking Policy Accepted conditions..."
kubectl get payloadprocessor,ratelimitpolicy,observabilitypolicy -n ai-inference -o custom-columns='KIND:.kind,NAME:.metadata.name,ACCEPTED:.status.ancestors[0].conditions[?(@.type=="Accepted")].status,REASON:.status.ancestors[0].conditions[?(@.type=="Accepted")].reason'
echo "=== [04] Security, Per-Key Rate Limiting, Tracing & AI Routing Active ==="
