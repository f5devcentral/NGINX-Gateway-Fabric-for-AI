#!/usr/bin/env bash
# ==============================================================================
# import-kibana-dashboards.sh
# Configures native Kibana 8 Data Views, binds exact Data View IDs into all
# Searches & Visualizations, provisions both AI Gateway Dashboards via Kibana's
# Saved Objects API, and sets Kibana's defaultRoute directly to Dashboard 1.
# ==============================================================================
set -euo pipefail
export PATH="/usr/local/bin:${PATH}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "${REPO_ROOT}/.env"

NODE_IP="${K8S_NODE_IP:-}"
if [[ -z "${NODE_IP}" ]]; then
  NODE_IP="$(kubectl get nodes -l '!node-role.kubernetes.io/control-plane' -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}' 2>/dev/null || true)"
  [[ -z "${NODE_IP}" ]] && NODE_IP="$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')"
fi

export KIBANA_URL="http://${NODE_IP}:${KIBANA_NODEPORT}"
export NDJSON_FILE="${REPO_ROOT}/manifests/04-elk-observability/kibana-saved-objects.ndjson"

echo "-> Waiting for Kibana API at ${KIBANA_URL}..."
for _ in {1..25}; do
  if curl -sf "${KIBANA_URL}/api/status" | jq -e '.status.overall.level == "available"' >/dev/null 2>&1; then
    break
  fi
  sleep 3
done

python3 - <<'PYEOF'
import json
import os
import sys
import urllib.error
import urllib.request
from pathlib import Path

kibana_url = os.environ["KIBANA_URL"].rstrip("/")
ndjson_path = Path(os.environ["NDJSON_FILE"])

def kbn_req(method: str, path: str, payload: dict | None = None, ignore_404: bool = False) -> dict:
    data = json.dumps(payload).encode("utf-8") if payload is not None else None
    headers = {"kbn-xsrf": "true"}
    if data is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(f"{kibana_url}{path}", data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            body = resp.read().decode("utf-8")
            return json.loads(body) if body else {}
    except urllib.error.HTTPError as err:
        if ignore_404 and err.code == 404:
            return {}
        err_body = err.read().decode("utf-8", errors="replace")
        print(f"ERROR: {method} {path} returned HTTP {err.code}: {err_body}", file=sys.stderr)
        sys.exit(1)

# 1. Clean any legacy index-pattern stubs and create native Kibana 8 Data Views,
#    recording the exact IDs returned by Kibana.
print("-> Registering Kibana 8 Data Views ('ngf-ai-logs-*' and 'ngf-ai-traces*')...")
resolved_dv_ids = {}
for dv_id, name, title in [
    ("ngf-ai-logs-dataview", "NGF AI Gateway Logs", "ngf-ai-logs-*"),
    ("ngf-ai-traces-dataview", "NGF AI Gateway OTel Traces", "ngf-ai-traces*,traces-*"),
]:
    kbn_req("DELETE", f"/api/data_views/data_view/{dv_id}", ignore_404=True)
    kbn_req("DELETE", f"/api/saved_objects/index-pattern/{dv_id}", ignore_404=True)
    resp = kbn_req("POST", "/api/data_views/data_view", {
        "data_view": {"id": dv_id, "name": name, "title": title, "timeFieldName": "@timestamp"},
        "override": True,
    })
    actual_id = resp.get("data_view", {}).get("id", dv_id)
    resolved_dv_ids[dv_id] = actual_id

logs_dv_id = resolved_dv_ids["ngf-ai-logs-dataview"]
kbn_req("POST", "/api/data_views/default", {"data_view_id": logs_dv_id, "force": True})

# 2. Create/overwrite every Search, Visualization, and Dashboard with exact Data View IDs
lines = [ln.strip() for ln in ndjson_path.read_text(encoding="utf-8").splitlines() if ln.strip()]
print(f"-> Provisioning {len(lines)} Kibana Searches, Visualizations & Dashboards...")
for line in lines:
    obj = json.loads(line)
    so_type = obj["type"]
    so_id = obj["id"]
    refs = obj.get("references", [])
    for r in refs:
        if r.get("id") in resolved_dv_ids:
            r["id"] = resolved_dv_ids[r["id"]]
    body = {
        "attributes": obj["attributes"],
        "references": refs,
    }
    kbn_req("DELETE", f"/api/saved_objects/{so_type}/{so_id}", ignore_404=True)
    kbn_req("POST", f"/api/saved_objects/{so_type}/{so_id}", body)

# 3. Set defaultIndex and defaultRoute so opening http://<NODE_IP>:30561 lands directly on Dashboard 1
kbn_req("POST", "/api/kibana/settings", {
    "changes": {
        "defaultIndex": logs_dv_id,
        "defaultRoute": "/app/dashboards#/view/ngf-ai-security-dashboard",
    }
})

# 4. Verify dashboards are registered and discoverable
found = kbn_req("GET", "/api/saved_objects/_find?type=dashboard")
dashboards = found.get("saved_objects", [])
if len(dashboards) < 2:
    print(f"ERROR: Expected at least 2 dashboards in Kibana, found {len(dashboards)}", file=sys.stderr)
    sys.exit(1)

print(f"[OK] Verified {len(dashboards)} live dashboards in Kibana:")
for d in dashboards:
    print(f"     - {d['attributes']['title']} ({kibana_url}/app/dashboards#/view/{d['id']})")
print(f"\n  Open Kibana directly: {kibana_url}")
PYEOF
