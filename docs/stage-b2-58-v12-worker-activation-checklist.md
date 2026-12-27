# Stage B2.58 — V-12 Worker Activation Readiness Checklist

**Date:** 2026-12-26 (UTC)  
**Default Entrypoint Status:** **FAIL-CLOSED RETAINED** (`workers/r2-signing-broker/src/index.ts:171` still returns `503 prototype_not_deployable`; `wrangler.toml` does not exist; `scripts/v12-broker-preflight.mjs` exits `1`).

---

## 1. Activation Prerequisites Checklist

| # | Requirement | Scope | Current Status | Blocking Activation? |
|---:|---|---|---|---|
| 1 | Three real private staging R2 buckets (`BUCKET_MEDIA`, `BUCKET_DOCS`, `BUCKET_ID_SCANS`; zero `r2.dev`, zero public domain) | **Cloudflare staging** | Placeholders in `wrangler.staging.example.toml` | **YES** |
| 2 | `NONCE_GUARD` Durable Object binding (`NonceGuardDurableObject`) | **Cloudflare staging** | Template + mock-tested class only | **YES** |
| 3 | SQLite Durable Object migration (`tag = "v1"`, `new_sqlite_classes = ["NonceGuardDurableObject"]`) | **Cloudflare staging** | Declared in staging template; unapplied | **YES** |
| 4 | Active `wrangler.toml` (explicit staging `CF_ACCOUNT_ID`, `ENVIRONMENT = "staging"`, `workers_dev = false`, zero prod identifiers) | **Operator + staging** | Absent by design | **YES** |
| 5 | `BROKER_HMAC_KEYS_JSON` (per-service CSPRNG keys `>= 32`, unique `keyId`, least-privilege classes/ops) | **Wrangler secret** | Unprovisioned | **YES** |
| 6 | `CAPABILITY_SIGNING_SECRET` (dedicated CSPRNG `>= 32`) | **Wrangler secret** | Unprovisioned | **YES** |
| 7 | `ALLOWED_ORIGINS` (explicit staging HTTPS origins, never `*`) | **Wrangler secret** | Unprovisioned | **YES** |
| 8 | Durable audit writer endpoint (append-only Postgres `broker_audit_logs` implementing B2.56 contract) | **Hosted infra** | Contract defined locally; not built/deployed | **YES** |
| 9 | Durable audit authentication token (`>= 32`, dedicated secret) | **Wrangler secret** | Unprovisioned | **YES** |
| 10 | HTTPS + origin enforcement (`CORP_POLICY = "same-site"` default, zero `*`, no query-string logging) | **Local + staging** | Local verified; real Chrome CORS pending | **YES (staging test)** |
| 11 | Resource limits & real `workerd` `< 128 MiB` isolate memory test (10 MiB ID scan, 20 MiB doc) | **Cloudflare staging** | Local Deno RSS `340.1` / `430.8 MiB` (includes mock `Map`) | **YES** |
| 12 | Real R2 tests (conditional copy, `FixedLengthStream`, range read, pagination — see B2.59 gap #4) | **Cloudflare staging** | Mock-tested only | **YES** |
| 13 | Multi-POP nonce replay & concurrency tests (10 simultaneous identical POSTs across >= 2 colos) | **Cloudflare staging** | Local single-process mock only | **YES** |
| 14 | Browser CORS upload/download test in real Chrome without flags | **Cloudflare staging** | Not tested | **YES** |
| 15 | Audit persistence, outage (`503`), conflict (`409`), and recovery tests | **Cloudflare staging** | Mock-tested only (10/10 in B2.57) | **YES** |
| 16 | Wire `default.fetch` to `createWorkerFetch()` + update `v12-broker-preflight.mjs` to check durable HTTPS audit config (not only `AUDIT_QUEUE`) | **Local code change** | Blocked until items 1–9 approved | **YES** |
| 17 | Prior missing B2.11/B2.12 docs (`stage-b2-36..44`) acknowledged/superseded | **Governance** | Documented in B2.45; confirm closure | Advisory |

## 2. Preflight Note (`scripts/v12-broker-preflight.mjs`)

`scripts/v12-broker-preflight.mjs` currently checks for `AUDIT_QUEUE` (`line 165`) and `prototype_not_deployable` (`line 196`). Before future deployment using `HttpDurableAuditSink` (recommended over queue-only), update preflight checks (under that future change window) to require the durable audit writer URL + auth secret presence and confirm zero queue-only override (`allowQueueAuditOnly` remains `false`).

## 3. Why `default.fetch` Stays `503 prototype_not_deployable`

Items #1–#16 are not satisfied. Switching `default.fetch` today would expose an unbacked Worker without R2 buckets, live DO, or durable audit storage. Keeping the `503` guard ensures fail-closed safety until separate operator authorization provisions staging infrastructure.
