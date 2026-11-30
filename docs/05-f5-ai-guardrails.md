# 05 — Inline Prompt & Response Security with F5 AI Guardrails

Starting in NGINX Gateway Fabric 2.7+, the **`PayloadProcessor`** CRD (`gateway.nginx.org/v1alpha1`) allows NGINX Plus to offload bidirectional OpenAI-compatible payload inspection (`/v1/chat/completions`) to **F5 AI Guardrails SaaS** with zero application changes and zero pod sidecars.

> **Automated shortcut:** `./scripts/04-deploy-security-and-routes.sh` configures the Secret, `ExternalName` Service, `HTTPRoute`s, and `PayloadProcessor` policies from `.env`.

---

## 1. How Bidirectional Guardrails Inspection Works

1. **Inbound (Client → Model):** After `AuthenticationFilter` verifies the client's API key and `RateLimitPolicy` confirms the key is within quota, NGINX Plus sends the user prompt payload over HTTPS (`:443`) to your F5 AI Guardrails SaaS endpoint.
   - If Guardrails detects **Prompt Injection, Jailbreak (DAN/roleplay override), Toxic Content, or Disallowed Topics**, NGINX immediately terminates the transaction with **`HTTP 403 Forbidden`** — the LLM pod never sees the malicious prompt.
2. **Outbound (Model → Client):** After GAIE Endpoint Picker (`EPP`) selects a pod and the CPU LLM generates a completion, NGINX Plus scans the model's response through F5 AI Guardrails before returning it to the client.
   - If the response leaks **PII (SSN, credit card numbers, emails), secrets/keys, or restricted data**, NGINX blocks or enforces policy on the response (`HTTP 403`).

---

## 2. Recommended Scanners in Your F5 AI Guardrails Tenant

In your **F5 AI Guardrails** console, create or select a Project/Policy and enable at minimum:
- **Prompt Injection & Jailbreak Scanner** -> Action: **Block** (Inbound Prompts)
- **PII / Sensitive Data Scanner (SSN, Credit Card, Secrets)** -> Action: **Block** (Inbound Prompts & Outbound Responses)
- Generate an **API Token** for this policy and note your tenant hostname (e.g., `us1.calypsoai.app`).

---

## 3. Configure the Guardrails Secret & `ExternalName` Service

1. **Create the `guardrails-token` Secret** in `ai-inference` (must match the namespace of your `PayloadProcessor` and `HTTPRoute`):
   ```bash
   kubectl create secret generic guardrails-token \
     --from-literal=token="<YOUR_F5_AI_GUARDRAILS_TOKEN>" \
     -n ai-inference
   ```
2. **Create the `ExternalName` Service** ([`guardrails-external-service.yaml`](../manifests/03-security-and-routing/guardrails-external-service.yaml)) pointing to your F5 AI Guardrails SaaS FQDN:
   ```yaml
   apiVersion: v1
   kind: Service
   metadata:
     name: guardrails-api
     namespace: ai-inference
   spec:
     type: ExternalName
     externalName: us1.calypsoai.app
     ports:
       - name: https
         port: 443
         protocol: TCP
   ```

> [!IMPORTANT]
> Because `guardrails-api` is a Kubernetes `ExternalName` service, NGINX Plus **must** have a `dnsResolver` configured on its `NginxProxy` resource (already automated in [`manifests/01-ngf/nginx-proxy.yaml`](../manifests/01-ngf/nginx-proxy.yaml)), otherwise NGINX will log `"no resolver defined to resolve <host>"`. External HTTPS validation uses the container's system CA bundle automatically.

---

## 4. Attach `PayloadProcessor` & `ObservabilityPolicy` to All AI Routes

Apply [`manifests/03-security-and-routing/httproutes.yaml`](../manifests/03-security-and-routing/httproutes.yaml), [`manifests/03-security-and-routing/payload-processor.yaml`](../manifests/03-security-and-routing/payload-processor.yaml), and [`manifests/03-security-and-routing/observability-policy.yaml`](../manifests/03-security-and-routing/observability-policy.yaml):

```bash
export AI_GATEWAY_HOSTNAME="ai.ngf.local"
envsubst '${AI_GATEWAY_HOSTNAME}' < manifests/03-security-and-routing/httproutes.yaml | kubectl apply -f -
kubectl apply -f manifests/03-security-and-routing/payload-processor.yaml
kubectl apply -f manifests/03-security-and-routing/observability-policy.yaml
```

Verify that NGINX Gateway Fabric accepted the `PayloadProcessor` policies (`Accepted: True`):

```bash
kubectl describe payloadprocessor enterprise-f5-guardrails -n ai-inference
kubectl describe payloadprocessor sandbox-f5-guardrails -n ai-inference
```

Next step: **[06 — ELK Stack Logging & OpenTelemetry](./06-elk-logging-and-telemetry.md)**.
