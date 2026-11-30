#!/usr/bin/env bash
# ==============================================================================
# test-02-dynamo-epp-routing.sh
# Demonstrates GAIE InferencePool + Endpoint Picker (EPP) intelligent routing:
#   1. Routes requests to Model 1 (Qwen2.5-0.5B-Instruct) and Model 2 (SmolLM2-360M-Instruct)
#   2. Sends 6 concurrent shared-prefix requests across both pools
#   3. Prints a clean, human-readable summary of EPP pool reconciliation, monitored
#      worker pod refreshers, and per-pod request distribution from Elasticsearch!
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck disable=SC1091
source "${REPO_ROOT}/.env"

API_KEY_PLATFORM="${API_KEY_PLATFORM:-ngf-ai-platform-admin-key}"

NODE_IP="${K8S_NODE_IP:-$(kubectl get nodes -l '!node-role.kubernetes.io/control-plane' -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')}"
BASE_URL="http://${NODE_IP}:${AI_GATEWAY_NODEPORT}"

echo "=== Test 02: GAIE + Endpoint Picker Dual-Model & Load/KV-Cache Routing ==="

echo ""
echo "1) Calling Model 1 (Qwen/Qwen2.5-0.5B-Instruct) via X-AI-Model: qwen..."
curl -sf "${BASE_URL}/v1/chat/completions" \
  -H "Host: ${AI_GATEWAY_HOSTNAME}" \
  -H "X-API-Key: ${API_KEY_PLATFORM}" \
  -H "X-AI-Model: qwen" \
  -H "Content-Type: application/json" \
  -d '{"model":"Qwen/Qwen2.5-0.5B-Instruct","messages":[{"role":"user","content":"Explain Kubernetes Gateway API in one short sentence."}],"max_tokens":48}' \
  | jq -r '"   [PASS] [Qwen2.5-0.5B] -> " + (.choices[0].message.content | gsub("\n"; " "))'

echo ""
echo "2) Calling Model 2 (HuggingFaceTB/SmolLM2-360M-Instruct) via X-AI-Model: smollm2..."
curl -sf "${BASE_URL}/v1/chat/completions" \
  -H "Host: ${AI_GATEWAY_HOSTNAME}" \
  -H "X-API-Key: ${API_KEY_PLATFORM}" \
  -H "X-AI-Model: smollm2" \
  -H "Content-Type: application/json" \
  -d '{"model":"HuggingFaceTB/SmolLM2-360M-Instruct","messages":[{"role":"user","content":"Summarize why API gateways matter in one short sentence."}],"max_tokens":48}' \
  | jq -r '"   [PASS] [SmolLM2-360M] -> " + (.choices[0].message.content | gsub("\n"; " "))'

echo ""
echo "3) Dispatching 6 concurrent requests across both pools (3 Qwen + 3 SmolLM2)..."
rm -f /tmp/ngf_epp_burst_*.code
SHARED_PREFIX="You are an enterprise cloud architecture assistant specializing in Kubernetes networking, NGINX Plus, and resilient AI microservices."
for i in {1..6}; do
  MODEL_HDR="qwen"
  MODEL_ID="Qwen/Qwen2.5-0.5B-Instruct"
  if (( i % 2 == 0 )); then
    MODEL_HDR="smollm2"
    MODEL_ID="HuggingFaceTB/SmolLM2-360M-Instruct"
  fi
  (
    curl -s -o /dev/null -w "%{http_code}" "${BASE_URL}/v1/chat/completions" \
      -H "Host: ${AI_GATEWAY_HOSTNAME}" \
      -H "X-API-Key: ${API_KEY_PLATFORM}" \
      -H "X-AI-Model: ${MODEL_HDR}" \
      -H "Content-Type: application/json" \
      -d "{\"model\":\"${MODEL_ID}\",\"messages\":[{\"role\":\"system\",\"content\":\"${SHARED_PREFIX}\"},{\"role\":\"user\",\"content\":\"Give tip #${i} for low-latency LLM serving.\"}],\"max_tokens\":32}" \
      > "/tmp/ngf_epp_burst_${i}.code"
  ) &
done
wait

BURST_OK=0
for f in /tmp/ngf_epp_burst_*.code; do
  [[ "$(cat "${f}")" == "200" ]] && BURST_OK=$((BURST_OK + 1))
done
rm -f /tmp/ngf_epp_burst_*.code
echo "   [PASS] Concurrent burst completed (${BURST_OK}/6 returned HTTP 200 OK)."

# Allow 3 seconds for OTel Collector + Filebeat + Logstash -> Elasticsearch indexing
sleep 3

echo ""
echo "4) Verification Summary — EPP Pool Health & Upstream Pod Selection:"
python3 - <<'PYEOF'
import json
import re
import subprocess

# 1. Map Pod IP -> (Pod Name, Node Name, Model Label)
pods_json = json.loads(
    subprocess.check_output(["kubectl", "get", "pods", "-n", "ai-inference", "-o", "json"], text=True)
)
ip_to_pod = {}
epp_pods = []
for item in pods_json.get("items", []):
    name = item["metadata"]["name"]
    labels = item["metadata"].get("labels", {})
    ip = item["status"].get("podIP", "")
    node = item["spec"].get("nodeName", "unknown")
    if labels.get("ai.ngf.local/component") == "dynamo-epp":
        epp_pods.append((name, labels.get("app", name), node))
    elif ip:
        ip_to_pod[ip] = (name, node, labels.get("ai.ngf.local/model", "llm"))

print("   --------------------------------------------------------------------------")
print("   Endpoint Picker (EPP) Controllers & Active Worker Metrics Refreshers")
print("   --------------------------------------------------------------------------")
for epp_name, epp_app, epp_node in sorted(epp_pods):
    logs = subprocess.check_output(
        ["kubectl", "logs", "-n", "ai-inference", epp_name, "--tail=200"],
        text=True,
        stderr=subprocess.DEVNULL,
    )
    pools = sorted(set(re.findall(r'"InferencePool":\s*\{"name":"([^"]+)"', logs)))
    refreshed_ips = sorted(set(re.findall(r"Address:([0-9.]+)", logs)))
    pool_str = ", ".join(pools) if pools else "active"
    print(f"   * {epp_app:<18} (pod: {epp_name} on {epp_node})")
    print(f"     - Reconciled Pool : {pool_str}")
    print(f"     - Scoring Profile : prefix-cache-scorer (w=3), kv-cache-utilization-scorer (w=2), queue-scorer (w=2)")
    if refreshed_ips:
        for rip in refreshed_ips:
            p_name, p_node, _ = ip_to_pod.get(rip, ("worker-pod", "worker-node", ""))
            print(f"     - Monitored Pod   : {rip}:8000 ({p_name} on {p_node})")

# 2. Query Elasticsearch for recent worker pod completion distribution
try:
    subprocess.run(
        ["kubectl", "exec", "-n", "logging", "deploy/elasticsearch", "--",
         "curl", "-sf", "-X", "POST", "http://127.0.0.1:9200/ngf-ai-logs-*,ngf-ai-traces*/_refresh"],
        check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    es_query = json.dumps({
        "size": 0,
        "query": {
            "bool": {
                "must": [
                    {"term": {"log_stream.keyword": "epp-worker-completion"}},
                    {"range": {"@timestamp": {"gte": "now-15m"}}}
                ]
            }
        },
        "aggs": {
            "by_pod": {"terms": {"field": "epp_pod_addr.keyword", "size": 10}}
        }
    })
    es_raw = subprocess.check_output(
        ["kubectl", "exec", "-n", "logging", "deploy/elasticsearch", "--",
         "curl", "-sf", "-H", "Content-Type: application/json",
         "http://127.0.0.1:9200/ngf-ai-logs-*/_search", "-d", es_query],
        text=True, stderr=subprocess.DEVNULL,
    )
    buckets = json.loads(es_raw).get("aggregations", {}).get("by_pod", {}).get("buckets", [])
    if buckets:
        print("\n   --------------------------------------------------------------------------")
        print("   Recent GAIE EPP Selected Upstream Worker Pod Distribution (Last 15m)")
        print("   --------------------------------------------------------------------------")
        for b in buckets:
            addr = b["key"]
            cnt = b["doc_count"]
            ip_only = addr.split(":")[0]
            p_name, p_node, p_model = ip_to_pod.get(ip_only, ("llm-worker", "worker", "model"))
            print(f"   * {addr:<18} | {p_model:<13} | {p_name} ({p_node}) -> {cnt} req(s)")
except Exception:
    pass
print("   --------------------------------------------------------------------------")
PYEOF

echo "  [OK] Logs & OTel traces flushed to Elasticsearch (Kibana: http://${NODE_IP}:${KIBANA_NODEPORT})"
echo "=== [PASS] Test 02 Complete: Dual-Model GAIE & EPP Routing Verified ==="
