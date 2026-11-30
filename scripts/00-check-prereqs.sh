#!/usr/bin/env bash
# ==============================================================================
# 00-check-prereqs.sh
# Validates tools on the Linux client VM, Kubernetes cluster health (1 CP + 3
# workers recommended), CoreDNS discovery, and .env credentials.
# ==============================================================================
set -euo pipefail

# Prefer /usr/local/bin ahead of /snap/bin so broken snap stubs never shadow real binaries
export PATH="/usr/local/bin:${PATH}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${REPO_ROOT}/.env"

echo "=== [00] Pre-Flight Check: NGINX Gateway Fabric for AI ==="

if [[ -f /etc/os-release ]]; then
  # shellcheck disable=SC1091
  OS_PRETTY="$(. /etc/os-release && echo "${PRETTY_NAME:-Linux}")"
  echo "[OK] Client VM OS: ${OS_PRETTY}"
fi

# 1. Verify required CLI tools on the Linux client VM
for cmd in kubectl curl jq python3 envsubst; do
  if ! command -v "${cmd}" >/dev/null 2>&1; then
    echo "ERROR: Required command '${cmd}' is not installed on this client VM."
    echo "       See docs/01-client-vm-prerequisites.md for installation instructions."
    exit 1
  fi
done

# Validate that 'helm' actually executes (catches broken /snap/bin/helm -> /usr/bin/snap stubs)
if ! helm version --short >/dev/null 2>&1; then
  echo "[WARN] 'helm' is missing or points to a broken snap stub ($(command -v helm 2>/dev/null || echo 'not found'))."
  echo "       Installing official Helm binary to /usr/local/bin/helm..."
  curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 \
    | env PATH="/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" USE_SUDO=true HELM_INSTALL_DIR=/usr/local/bin bash
  hash -r
fi

if ! helm version --short >/dev/null 2>&1; then
  echo "ERROR: 'helm' failed execution check even after installation attempt. Check /usr/local/bin/helm."
  exit 1
fi
echo "[OK] Client CLI tools verified: kubectl, helm ($(helm version --short)), curl, jq, python3, envsubst"

# 2. Check .env file
if [[ ! -f "${ENV_FILE}" ]]; then
  echo "ERROR: ${ENV_FILE} not found. Run 'cp .env.example .env' and populate credentials."
  exit 1
fi
# shellcheck disable=SC1090
source "${ENV_FILE}"

# 3. Validate NGINX Plus JWT file
JWT_PATH="${NGINX_PLUS_JWT_FILE}"
if [[ "${JWT_PATH}" != /* ]]; then
  JWT_PATH="${REPO_ROOT}/${JWT_PATH#./}"
fi
if [[ ! -s "${JWT_PATH}" ]]; then
  echo "ERROR: NGINX Plus JWT license file not found or empty at '${JWT_PATH}'."
  echo "       Save your NGINX Plus JWT to ${JWT_PATH} before deploying."
  exit 1
fi
echo "[OK] NGINX Plus JWT license file present: ${JWT_PATH}"

# 4. Validate F5 AI Guardrails SaaS variables
if [[ -z "${F5_GUARDRAILS_HOST:-}" || "${F5_GUARDRAILS_TOKEN:-}" == "replace-with-your-f5-ai-guardrails-api-token" ]]; then
  echo "ERROR: Set F5_GUARDRAILS_HOST and a valid F5_GUARDRAILS_TOKEN in .env."
  exit 1
fi
echo "[OK] F5 AI Guardrails SaaS host configured: ${F5_GUARDRAILS_HOST}"

# 5. Validate Kubernetes cluster connectivity & nodes
if ! kubectl cluster-info >/dev/null 2>&1; then
  echo "ERROR: Cannot reach Kubernetes API server. Verify ~/.kube/config."
  exit 1
fi

K8S_SERVER_VER="$(kubectl version -o json 2>/dev/null | jq -r '.serverVersion.gitVersion // "unknown"')"
READY_NODES=$(kubectl get nodes --no-headers | awk '$2 == "Ready" {count++} END {print count+0}')
echo "[OK] Connected to Kubernetes ${K8S_SERVER_VER} cluster (${READY_NODES} Ready node(s)):"
kubectl get nodes -o wide

# 6. Verify CoreDNS Service IP (required for NginxProxy dnsResolver)
COREDNS_IP=$(kubectl get svc -n kube-system kube-dns -o jsonpath='{.spec.clusterIP}' 2>/dev/null || true)
if [[ -z "${COREDNS_IP}" ]]; then
  echo "ERROR: Could not detect kube-dns Service ClusterIP in kube-system."
  exit 1
fi
echo "[OK] Detected CoreDNS ClusterIP: ${COREDNS_IP}"
echo "=== Pre-Flight Check Passed ==="
