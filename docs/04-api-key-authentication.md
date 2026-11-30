# 04 — Client API Key Authentication & Tiered Per-Key Rate Limiting

Introduced in **[NGINX Gateway Fabric 2.9](https://blog.nginx.org/blog/nginx-gateway-fabric-2-9-api-key-authentication-availability-on-nutanix-kubernetes-platform-and-snippets-for-tcp-and-udp-traffic)**, the `AuthenticationFilter` CRD (`gateway.nginx.org/v1alpha1`) enables declarative **API Key authentication** (`type: APIKey`) directly on `HTTPRoute` rules.

Pairing `AuthenticationFilter` with NGINX Gateway Fabric's **`RateLimitPolicy`** (`gateway.nginx.org/v1alpha1`) provides complete multi-tenant AI access governance at the NGINX Plus gateway:
1. **Unauthenticated callers** are rejected immediately with `HTTP 401 Unauthorized` (missing key) or `HTTP 403 Forbidden` (invalid/unauthorized key).
2. **Specific API keys** are steered into dedicated SLA tiers and throttled independently with `HTTP 429 Too Many Requests` **before** triggering external F5 AI Guardrails scans or consuming CPU inference slots.

---

## 1. Create the Multi-Tenant API Keys `Secret`

NGF expects an `Opaque` Kubernetes `Secret` in the same namespace as the `AuthenticationFilter` (`ai-inference`) containing an `auth` entry formatted as one `<client-name>:<api-key>` pair per line:

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: api-keys
  namespace: ai-inference
type: Opaque
stringData:
  auth: |
    sandbox-trial:ngf-ai-sandbox-limited-key
    team-retail:ngf-ai-retail-key-2026
    team-finops:ngf-ai-finops-key-2026
    platform-admin:ngf-ai-platform-admin-key
```

Apply it manually or let `./scripts/04-deploy-security-and-routes.sh` generate it from `.env`:

```bash
kubectl apply -f manifests/03-security-and-routing/api-key-secret.example.yaml
```

---

## 2. Create the `AuthenticationFilter` Resource

Inspect [`manifests/03-security-and-routing/authentication-filter.yaml`](../manifests/03-security-and-routing/authentication-filter.yaml):

```yaml
apiVersion: gateway.nginx.org/v1alpha1
kind: AuthenticationFilter
metadata:
  name: ai-consumer-apikey-auth
  namespace: ai-inference
spec:
  type: APIKey
  apiKey:
    secretRef:
      name: api-keys
    sources:
      - type: Header
        name: X-API-Key
      - type: Query
        name: api_key
```

Clients can supply their API key via **either**:
- **HTTP Header (Recommended):** `X-API-Key: ngf-ai-retail-key-2026`
- **Query Parameter:** `POST /v1/chat/completions?api_key=ngf-ai-finops-key-2026`

---

## 3. Tiered Rate Limiting for Specific API Keys (`RateLimitPolicy`)

In real enterprise AI gateways, not every API key should get the same quota: a free trial or sandbox consumer needs a tight token/request cap, while production business units need higher sustained throughput — and one noisy key must never starve another key.

We achieve this natively in NGINX Gateway Fabric without `TargetConflict` or custom snippets by giving each API-key SLA tier its own **non-overlapping virtual hostname & consolidated `HTTPRoute`** ([`httproutes.yaml`](../manifests/03-security-and-routing/httproutes.yaml)), paired with a dedicated **`AuthenticationFilter`** ([`authentication-filter.yaml`](../manifests/03-security-and-routing/authentication-filter.yaml)) and **`RateLimitPolicy`** ([`rate-limit-policy.yaml`](../manifests/03-security-and-routing/rate-limit-policy.yaml)):

| Tier | Client Identity | Virtual Host (`HTTPRoute`) | `AuthenticationFilter` | `RateLimitPolicy` | Quota (`rate` / `burst`) |
| :--- | :--- | :--- | :--- | :--- | :---: |
| **Tier 1: Sandbox** | `sandbox-trial` | `sandbox.ai.ngf.local` (`sandbox-ai-route`) | `sandbox-apikey-auth` | `sandbox-apikey-ratelimit` | **`6r/m`**, `burst: 2` |
| **Tier 2: Standard** | `team-retail` | `retail.ai.ngf.local` (`retail-ai-route`) | `retail-apikey-auth` | `retail-apikey-ratelimit` | **`20r/m`**, `burst: 5` |
| **Tier 3: Enterprise** | `team-finops`, `platform-admin` | `ai.ngf.local` (`enterprise-ai-route`) | `ai-consumer-apikey-auth` | `enterprise-apikey-ratelimit` | **`120r/m`**, `burst: 30` |

> [!NOTE]
> **Why Non-Overlapping `HTTPRoute`s Matter in NGF:** NGINX Gateway Fabric rejects route-scoped policies (`PayloadProcessor`, `RateLimitPolicy`) with `Reason: TargetConflict` if two separate `HTTPRoute`s share the same `hostname:port/path` tuple. Consolidating both models (`Qwen2.5-0.5B` & `SmolLM2-360M`) as rules inside one `HTTPRoute` per virtual host eliminates all path collisions while binding `sandbox-trial` strictly to `sandbox.ai.ngf.local` (`HTTP 403` if attempted against `ai.ngf.local`).

### How Per-Key Isolation Works Inside Each `RateLimitPolicy`

Inspect [`manifests/03-security-and-routing/rate-limit-policy.yaml`](../manifests/03-security-and-routing/rate-limit-policy.yaml):

```yaml
apiVersion: gateway.nginx.org/v1alpha1
kind: RateLimitPolicy
metadata:
  name: sandbox-apikey-ratelimit
  namespace: ai-inference
spec:
  targetRefs:
    - group: gateway.networking.k8s.io
      kind: HTTPRoute
      name: sandbox-ai-route
  rateLimit:
    logLevel: "warn"
    rejectCode: 429
    local:
      rules:
        - zoneSize: "10m"
          key: "$http_x_api_key$arg_api_key"
          rate: "6r/m"
          burst: 2
          noDelay: true
```

Key design details:
- **Specific Key Steering:** Because Kubernetes Gateway API ranks route matches with headers/query parameters (`X-API-Key: <specific-key>`) strictly ahead of path-only matches, requests carrying `API_KEY_SANDBOX` or `API_KEY_RETAIL` automatically hit their dedicated tier routes and `RateLimitPolicy`.
- **Per-Key Shared Memory Bucket (`key: "$http_x_api_key$arg_api_key"`):** Even on the shared Enterprise tier (`team-finops` and `platform-admin`), NGINX Plus keys its `limit_req_zone` by the caller's exact API key (supporting both `X-API-Key` headers via `$http_x_api_key` and `?api_key=` query params via `$arg_api_key`). Each API key gets its own independent `120r/m` bucket!
- **Immediate Client Feedback (`noDelay: true`, `rejectCode: 429`):** Excess requests beyond `burst` are rejected instantaneously with standard `HTTP 429 Too Many Requests` instead of stalling client threads, and NGINX Plus emits a structured JSON `warn` log harvested into Elasticsearch/Kibana.

Apply the policies:

```bash
kubectl apply -f manifests/03-security-and-routing/rate-limit-policy.yaml
kubectl get ratelimitpolicy -n ai-inference
```

### Zero-Downtime Key & Quota Updates

Updating a client key (`Secret/api-keys`) or adjusting a tier's `rate`/`burst` (`RateLimitPolicy`) requires only `kubectl apply -f ...` — NGINX Gateway Fabric reconciles NGINX Plus dynamically without dropping active streaming completions.

Next step: **[05 — F5 AI Guardrails Integration](./05-f5-ai-guardrails.md)**.
