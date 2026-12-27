# Stage B2.30 — Phase E: V-12 Cloudflare Worker Broker Implementation Plan

**Date:** 2026-12-26 (UTC)  
**Scope:** `workers/r2-signing-broker/` + future Edge Function `BrokerStorageProvider` adapter (`private-documents` deferred, `id-scans` hard-blocked).  
**Status:** Local prototype only (`src/index.ts` intentionally fails closed **`503 prototype_not_deployable`**). Zero buckets, secrets, `wrangler.toml`, or deployments created.

---

## 1. Dependency Graph (Local vs. External vs. Deployment Gate)

```mermaid
flowchart TD
    subgraph LOCAL["Local-Only Work (No Cloud Creds)"]
        L1["Wire BrokerStorageProvider adapter\n(media-storage / private-documents / id-scans)"]
        L2["Design broker_audit_logs table + Queue consumer"]
        L3["Unit & workerd local Miniflare tests\n(FixedLengthStream RAM < 128 MiB)"]
    end

    subgraph CF["Cloudflare Credentials & Provisioning (Separate Approval)"]
        C1["Provision 3 private R2 buckets\n(MEDIA / DOCS / ID_SCANS; no r2.dev/CDN)"]
        C2["Create active wrangler.toml\n(R2 bindings + NonceGuardDurableObject new_sqlite_classes)"]
        C3["Provision durable fail-closed audit sink\n(CF Queue + confirmed ack + Postgres writer or Hyperdrive)"]
        C4["Provision Wrangler secrets\n(BROKER_HMAC_KEYS_JSON, CAPABILITY_SIGNING_SECRET >= 32B)"]
    end

    subgraph TEST["External Staging Verification"]
        T1["Real R2 precondition tests\n(etagMatches / etagDoesNotMatch: *)"]
        T2["Multi-POP Durable Object replay & alarm GC tests"]
        T3["Simulated audit sink outage -> 503 fail-closed"]
        T4["Real Chrome CORS tests (no --disable-web-security)"]
    end

    subgraph DEPLOY["Separate Deployment & Cutover Authorization"]
        D1["Remove 503 prototype guard & deploy Worker"]
        D2["Deploy private-documents (deferred) & id-scans (after gate)"]
        D3["Remove static R2 S3 keys from Supabase Deno.env"]
    end

    L1 --> L3
    L2 --> C3
    L3 --> C2
    C1 --> C2
    C2 --> C3
    C2 --> C4
    C3 --> T3
    C4 --> T1
    C4 --> T2
    C4 --> T4
    T1 --> D1
    T2 --> D1
    T3 --> D1
    T4 --> D1
    D1 --> D2
    D2 --> D3
```

---

## 2. Work Categorization

| Category | Items | Current State |
|---|---|---|
| **Local-only (no cloud creds)** | `BrokerStorageProvider` adapter, `broker_audit_logs` schema/consumer design, Miniflare/`workerd` streaming RAM benchmark | Prototype `broker.ts` + `durable_objects.ts` + `broker_test.ts` (`13/13`) complete; adapter & real sink pending |
| **Requires Cloudflare credentials** | Worker account setup, Wrangler secrets (`BROKER_HMAC_KEYS_JSON`, `CAPABILITY_SIGNING_SECRET`), custom domain (`storage.<domain>` for `CORP: same-site`) | Blocked on Cloudflare auth/approval |
| **Requires bucket creation** | `BUCKET_MEDIA`, `BUCKET_DOCS`, `BUCKET_ID_SCANS` (private only, zero public domains/CDN/r2.dev) | Blocked on separate bucket approval |
| **Requires durable storage** | SQLite Durable Object (`new_sqlite_classes`) + durable audit sink (`Cloudflare Queue` + confirmed ack + Postgres writer, or Hyperdrive append-only `INSERT`) — **never `console.log` or Workers KV** | Pending |
| **Requires external testing** | 5× concurrent 20 MiB `workerd` uploads (`< 128 MiB` RAM), real-R2 conditional copy/put, multi-POP replay, simulated audit outage, real-browser Chrome CORS | Pending |
| **Requires separate deployment authorization** | Removing `503` guard, deploying Worker, deploying `private-documents` / `id-scans`, removing static `R2_*` keys from Supabase `Deno.env` | Strictly deferred |

---

## 3. Mandatory Security Test Matrix (14 Areas)

| # | Test Area | Acceptance Criterion | Current Prototype Coverage |
|---:|---|---|---|
| 1 | HMAC authentication | Weak keys / duplicate `keyId` rejected; invalid HMAC → `401` | `broker_test.ts` (`PASS`) |
| 2 | Signature canonicalization | Tampered method/path/body/ts/nonce/keyId fails closed | `broker_test.ts` (`PASS`) |
| 3 | Replay protection | Replayed nonce rejected atomically; single-use PUT `jti` enforced | `broker_test.ts` (`PASS` local) |
| 4 | Nonce persistence | SQLite DO survives isolate recycle; `alarm()` cleans expired rows | Local DO mock (`PASS`); real DO pending |
| 5 | Tenant binding | `callerService -> storageClass` allowlist + org key prefix enforced | `broker_test.ts` (`PASS`) |
| 6 | Object key binding | UUID keys only for `id_scan`/`private_document`; traversal rejected | `broker_test.ts` (`PASS`) |
| 7 | Expiry | Exact 10-digit timestamp (`60s` skew); capability TTLs clamped (`id_scan` 180s/60s, `docs` 300s/120s) | `broker_test.ts` (`PASS`) |
| 8 | Rate limiting | Per-`(service, org, storageClass)` control & PUT rate limits | `broker_test.ts` (`PASS`) |
| 9 | Audit sink failure | **Missing or failing audit sink returns `503 audit_unavailable` on control AND data planes** | Prototype (`PASS`); real sink outage test pending |
| 10 | R2 access denial | Conditional `etagDoesNotMatch: "*"` / `etagMatches` rejects conflicts & metadata-only `R2Object` | Fake bucket (`PASS`); real R2 pending |
| 11 | Cross-tenant requests | `media-storage`/`private-documents` denied `id_scan`; org A cannot sign/fetch org B key | `broker_test.ts` (`PASS`) |
| 12 | Browser CORS | Strict `ALLOWED_ORIGINS` (never `*`), `CORP: same-site` default | Local (`PASS`); real Chrome pending |
| 13 | Multi-POP replay behavior | Same nonce sent concurrently to 2 POPs → exactly 1 succeeds | **Pending (external staging test)** |
| 14 | Memory limits | 5 concurrent 20 MiB PUTs in `workerd` stay `< 128 MiB` isolate RAM | Deno `Map` RSS benchmark only (**real `workerd` test pending**) |
