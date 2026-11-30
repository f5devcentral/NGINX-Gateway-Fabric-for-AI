# 03 — Deploying Fast CPU LLMs & NVIDIA Dynamo Endpoint Picker (GAIE)

This guide explains how the lab serves **two fast, sub-1B parameter OpenAI-compatible LLMs purely on CPU** and wires them into **NGINX Gateway Fabric** using the **Gateway API Inference Extension (GAIE)** and **NVIDIA Dynamo** as the intelligent Endpoint Picker (`EPP`).

> **Automated shortcut:** Run `./scripts/03-deploy-llm-dynamo.sh` from the client VM.

---

## 1. Why Two `<1B` Models on CPU + NVIDIA Dynamo EPP?

Traditional L7 load balancers (`round-robin` or `least_conn`) have zero visibility into LLM engine internals:
1. **Prefix KV-Cache Misses:** If two requests share a long system prompt or RAG document prefix and hit *different* pods, the second pod must recompute the entire prompt's KV cache on CPU from scratch, doubling Time-To-First-Token (TTFT).
2. **Heterogeneous Prompt Lengths:** One 2,000-token prompt ties up a CPU worker far longer than ten 30-token prompts, making naive connection counting inaccurate.

By combining **GAIE (`InferencePool`)** + **NVIDIA Dynamo EPP**:
- **NGINX Gateway Fabric** intercepts the incoming `/v1/chat/completions` request and queries **Dynamo EPP** over gRPC `ext_proc` (`:9002`).
- **Dynamo EPP** tokenizes the prompt, calculates **KV-cache prefix overlap (`70%` weight)** and **active slot queue depth (`30%` weight)** across all worker pods in the pool, and returns the exact IP:Port of the optimal pod.
- **NGINX Plus** forwards the request directly to that pod's Dynamo worker sidecar (`--router-mode direct`), and logs the chosen pod IP in `$upstream_addr`!

### The Two Lightweight CPU Models

| Pool Name | HuggingFace Model | Parameters | Quantization & Size | Replicas | Primary Demo Persona |
| :--- | :--- | :---: | :---: | :---: | :--- |
| **`qwen-05b-pool`** | `Qwen/Qwen2.5-0.5B-Instruct` | `494M` | `Q4_K_M` GGUF (~398 MB) | `2` | General chat, Q&A, code/instruction assistant |
| **`smollm2-360m-pool`** | `HuggingFaceTB/SmolLM2-360M-Instruct` | `360M` | `Q8_0` GGUF (~386 MB) | `2` | Ultra-fast triage, summarization & classification |

Both models run via `llama.cpp` (`ghcr.io/ggml-org/llama.cpp:server`) with `--cache-reuse 64` and `--metrics` enabled, delivering **35–60+ tokens/sec on standard worker CPUs** with zero GPU hardware.

---

## 2. Install the NVIDIA Dynamo Platform Operator

Install the `dynamo-platform` Helm chart into `dynamo-system` to register the `DynamoGraphDeployment` (`nvidia.com/v1beta1`) CRD and operator:

```bash
# Ensure the full GAIE CRDs (including InferenceObjective v1alpha2 watched by EPP) are present
kubectl apply -f https://github.com/kubernetes-sigs/gateway-api-inference-extension/releases/download/v1.0.0/manifests.yaml

export DYNAMO_RELEASE_VERSION=1.5.0
helm upgrade --install dynamo-platform \
  "https://helm.ngc.nvidia.com/nvidia/ai-dynamo/charts/dynamo-platform-${DYNAMO_RELEASE_VERSION}.tgz" \
  --namespace dynamo-system --create-namespace --wait
```

Verify the operator and CRDs:

```bash
kubectl get pods -n dynamo-system
kubectl get crd dynamographdeployments.nvidia.com
```

---

## 3. Deploy CPU Worker Pools & Endpoint Pickers (`Qwen2.5-0.5B` & `SmolLM2-360M`)

[`scripts/03-deploy-llm-dynamo.sh`](../scripts/03-deploy-llm-dynamo.sh) automatically inspects cluster GPU capacity (`nvidia.com/gpu`):
- **CPU-Only Clusters (`0` GPUs — Standard Lab Topology) or `DYNAMO_DEPLOY_MODE="standalone"`:** Applies [`manifests/02-llm-dynamo/standalone-cpu-fallback/cpu-models-and-epp.yaml`](../manifests/02-llm-dynamo/standalone-cpu-fallback/cpu-models-and-epp.yaml), deploying two 2-replica `llama.cpp` CPU pools paired with the upstream Kubernetes SIG-Network GAIE Endpoint Picker (`registry.k8s.io/gateway-api-inference-extension/epp:v1.0.0`) configured for `llamacpp:kv_cache_usage_ratio` and `llamacpp:requests_deferred` metrics, plus a lightweight Python `telemetry-proxy` sidecar (`:8000` -> `:8081`) that ships exact pod-selection and latency telemetry to Elasticsearch.
- **GPU-Enabled Clusters with NVIDIA Dynamo (`DYNAMO_DEPLOY_MODE="operator"` & `GPU > 0`):** Applies [`manifests/02-llm-dynamo/qwen-05b-dgd.yaml`](../manifests/02-llm-dynamo/qwen-05b-dgd.yaml) and [`manifests/02-llm-dynamo/smollm2-360m-dgd.yaml`](../manifests/02-llm-dynamo/smollm2-360m-dgd.yaml).

Each worker pod runs (`2` replicas per model with `podAntiAffinity` across your 3 worker nodes):
1. `initContainer` (`fetch-gguf-model`): Downloads the `<400 MB` quantized GGUF weights from HuggingFace into pod storage.
2. `llama-cpp-cpu`: Serves OpenAI-compatible `/v1/chat/completions`, `/health`, and `/metrics` on `0.0.0.0:8081` (allowing `kubelet` readiness probes on `<PodIP>:8081/health` while all gateway traffic enters through port `8000`).
3. `telemetry-proxy` (CPU mode) / `sidecar-frontend` (Dynamo DGD mode): Listens on port `8000` (the target port of each GAIE `InferencePool`), honoring the exact worker pod selected by `EPP`.

Deploy on a CPU-only cluster manually with:

```bash
kubectl apply -f manifests/02-llm-dynamo/inference-pools.yaml
kubectl apply -f manifests/02-llm-dynamo/standalone-cpu-fallback/cpu-models-and-epp.yaml
kubectl rollout status deployment/qwen-05b-worker -n ai-inference --timeout=360s
kubectl rollout status deployment/smollm2-360m-worker -n ai-inference --timeout=360s
```

---

## 4. Create the GAIE `InferencePool` Resources

Apply [`manifests/02-llm-dynamo/inference-pools.yaml`](../manifests/02-llm-dynamo/inference-pools.yaml) to bind each worker pool to its Dynamo EPP service:

```bash
kubectl apply -f manifests/02-llm-dynamo/inference-pools.yaml
kubectl get inferencepools -n ai-inference
```

Notice `failureMode: FailOpen` in `endpointPickerRef`: if an EPP pod restarts during maintenance, NGINX Plus gracefully falls back to healthy worker pods in the pool without dropping live AI traffic.

Next step: **[04 — API Key Authentication (NGF 2.9+)](./04-api-key-authentication.md)**.
