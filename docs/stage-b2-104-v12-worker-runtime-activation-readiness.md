# Stage B2.104 — V-12 Worker Runtime Activation Readiness Remediation Report

**Date:** 2026-12-26 (UTC)  
**Scope:** **LOCAL IMPLEMENTATION & TESTING ONLY** — zero `wrangler deploy` (or `--dry-run`), zero Durable Object namespace provisioning, zero Worker secrets created/retrieved, zero Cloudflare, R2, Supabase, caller, Flutter, or production mutations.  
**Worktree / Branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472` (`upstream=none`)  
**Status:** **`PASS — DEFAULT WORKER ENTRYPOINT WIRED & LOCALLY VERIFIED (SECRETS + DEPLOY STILL GATED)`**

---

## 1. Git State (Initial & Final)
- **Initial state:** `staged=0`, `modified=56`, `untracked=179`, `short=190`, `stash=0`
- **Final state (post-report):** `staged=0`, `modified=56`, `untracked=180`, `short=191`, `stash=0` *(+1 new file: `docs/stage-b2-104-v12-worker-runtime-activation-readiness.md`; `src/index.ts`, `src/broker_test.ts`, `wrangler.staging.toml`, `scripts/v12-broker-preflight_test.mjs`, and `docs/stage-b2-final-readiness-report.md` were already untracked)*
- **Primary worktree (`/home/m3tal/apps/infernal-web`):** `short=3` — untouched.
- **Checkpoint worktree (`/home/m3tal/apps/infernal-web-checkpoint`):** `short=0` — untouched.

## 2. Exact Files Changed
- **Modified (local untracked files):**
  - [index.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/index.ts) — wired `export default.fetch()` to `createWorkerFetch()`, hardened `parseAllowedOrigins()` to fail closed on any wildcard/invalid/non-root entry, added sanitized catch-all (`503 replay_guard_unavailable` for DO unavailability, `500 internal_error` otherwise), removed literal `prototype_not_deployable` string (incl. comments).
  - [broker_test.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/broker_test.ts) — updated default-fetch assertion from `prototype_not_deployable` to `broker_unconfigured` and added comprehensive B2.20G regression suite.
  - [v12-broker-preflight_test.mjs](file:///home/m3tal/apps/infernal-web-private-docs/scripts/v12-broker-preflight_test.mjs) — updated Test 1 to verify `entrypoint_wired === true` on wired `src/index.ts` and `false` on a prototype stub fixture.
  - [wrangler.staging.toml](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/wrangler.staging.toml) — updated stale header comment only (all active TOML keys unchanged).
- **Created:** [stage-b2-104-v12-worker-runtime-activation-readiness.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-104-v12-worker-runtime-activation-readiness.md).
- **Updated:** [stage-b2-final-readiness-report.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-final-readiness-report.md).
- **Left untouched:** `broker.ts`, `audit.ts`, `durable_objects.ts`, `wrangler.staging.example.toml`, `scripts/v12-broker-preflight.mjs`, `README.md`.

## 3. Runtime Entrypoint Implementation & Preserved Security Controls
- **Entrypoint wiring:** `const defaultWorkerFetch = createWorkerFetch(); export default { fetch: (req, env) => defaultWorkerFetch(req, env) }` — passes **zero** options, so `allowQueueAuditOnly` is always `false`/`undefined` and `auditSink` / `NONCE_GUARD` / `BUCKET_*` come strictly from Cloudflare Worker bindings & secrets.
- **`parseAllowedOrigins()` hardening:** Previously skipped individual invalid or `*` entries inside a comma-separated list; now rejects the **entire** list (`[]` → `503 broker_unconfigured`) if any non-empty entry contains `*`, fails URL parsing, uses a disallowed protocol, or contains credentials/path/query/fragment.
- **Exception sanitization:** Wraps `new URL(req.url)` + `broker.handle(req)` in `try/catch`; maps `nonce_guard_unavailable` / `rate_limiter_unavailable` to `503 replay_guard_unavailable` and any other unexpected throw to `500 internal_error` (zero stack traces, secrets, or internal messages returned).
- **Metadata-free health endpoint:** `GET /healthz` runs only after config/binding/audit validation and returns exactly `{"status":"ok"}`.
- **Preserved unchanged:** HMAC raw-byte SHA-256 verification & timing-safe comparison, timestamp skew validation, DO single-use nonce/jti consumption prior to `prepared` audit and storage (audit failure burns JTI), tenant isolation & immutable per-request context, capability signing & TTL clamping, conditional R2 operations (`409` precondition vs `502` infra error), copy metadata propagation, `listPrefix` pagination/incomplete-listing checks, strict CORS/CORP headers, and zero in-memory nonce fallback.

## 4. Regression Tests Added & Full Validation Summary
- **B2.20G test added to [broker_test.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/broker_test.ts):** Exercises `workerEntry.fetch()` end-to-end with deterministic DO/R2 mocks and mocked `globalThis.fetch` (restored in `finally:`):
  - 17 fail-closed bad-config scenarios (`missing HMAC`, `missing cap secret`, wildcard/mixed/insecure/path `ALLOWED_ORIGINS`, missing `BUCKET_MEDIA`/`BUCKET_DOCS`/`BUCKET_ID_SCANS`, missing `NONCE_GUARD`, missing `AUDIT_WRITER_URL`/`AUDIT_WRITER_AUTH_TOKEN`, queue-only `AUDIT_QUEUE`, `http://`/credentialed/malformed `AUDIT_WRITER_URL`, reused writer token) — all `503`, zero secret leakage, zero `prototype_not_deployable`.
  - Metadata-free `/healthz` (`200 {"status":"ok"}`).
  - Unsigned control (`POST /v1/storage`) and unsigned capability (`GET /v1/cap/get?t=unsigned`) rejected `401`.
  - Call-order trace confirming `do:/consume` → `audit:persisted` → `r2:head` (`200`).
  - Replayed nonce rejected `409 replayed_nonce` with zero R2 access.
  - `200 duplicate` audit ack succeeds.
  - Audit hash mismatch, missing `commitId`, `{ status: "queued" }`, `503` outage, and network throw all fail closed `503 audit_unavailable` with zero R2 access and burned nonce (`409` on retry).
  - Cross-tenant access denied `403` with zero R2 access.
  - DO `500` error fails closed `503 replay_guard_unavailable` with zero error-detail leakage.
  - Unexpected thrown exception returns sanitized `500 internal_error` with zero secret/stack leakage.
- **Validation results:**
  - `deno check` (`index.ts`, `broker.ts`, `audit.ts`, `durable_objects.ts`): exit `0` (**`DENO_CHECK_OK`**).
  - `deno test` (`workers/r2-signing-broker/src/`): exit `0`, **`22 passed | 0 failed`** (`audit_contract_test.ts`: 2, `broker_compat_test.ts`: 3, `broker_test.ts`: 17).
  - `node --test scripts/v12-broker-preflight_test.mjs`: exit `0`, **`5 passed | 0 failed`**.
  - Python `tomllib` validation of `wrangler.staging.toml`: exit `0` (**`TOMLLIB_OK`** — exact name `infernal-r2-signing-broker-staging`, account ID `ed2576400ca84224f92d2ef3fbea5a19`, `compatibility_date = "2026-12-01"`, `workers_dev = false`, `BUCKET_MEDIA`/`BUCKET_DOCS`/`BUCKET_ID_SCANS`, `NONCE_GUARD` → `NonceGuardDurableObject`, `[[migrations]]` `tag = "v1"` SQLite, zero `[env.*]`/`exports`/`kv_namespaces`).
  - `V12_ENV=staging CF_ACCOUNT_ID=ed2576400ca84224f92d2ef3fbea5a19 node scripts/v12-broker-preflight.mjs workers/r2-signing-broker/wrangler.staging.toml` (`deploy-ready` mode, no secrets): **`16/18` passed** including **`entrypoint_wired: true`**. Only `2` expected failures:
    1. `durable_audit_sink`: `AUDIT_WRITER_URL` + `AUDIT_WRITER_AUTH_TOKEN` intentionally unprovisioned.
    2. `required_secrets_present`: `BROKER_HMAC_KEYS_JSON`, `CAPABILITY_SIGNING_SECRET`, `ALLOWED_ORIGINS` intentionally unprovisioned.
  - Static security scan across `index.ts`, `broker.ts`, `audit.ts`, `durable_objects.ts`, and `wrangler.staging.toml`: **`STATIC_SCAN_OK`** (zero `prototype_not_deployable`, zero `nmrnbwnyivxktbjukspu`, zero `inkandsteel.xyz`, zero static `R2_ACCESS_KEY_ID`/`R2_SECRET_ACCESS_KEY`).

## 5. Required Secret Provisioning Checklist (NOT Provisioned Yet)
1. `BROKER_HMAC_KEYS_JSON` — JSON array of distinct per-service CSPRNG HMAC configs (`>= 32` chars each, scoped `allowedStorageClasses` & `allowedOperations`).
2. `CAPABILITY_SIGNING_SECRET` — dedicated CSPRNG secret (`>= 32` chars), independent of HMAC and audit writer tokens.
3. `ALLOWED_ORIGINS` — explicit staging HTTPS origin allowlist (no wildcards, no paths, no `http://` except local dev).
4. `AUDIT_WRITER_URL` — `https://lciosyezfsmbyyxhbonn.supabase.co/functions/v1/broker-audit-writer`.
5. `AUDIT_WRITER_AUTH_TOKEN` — must reuse the **exact** verified staging writer token retained in the local OS keyring from B2.20B/D (not retrieved, printed, hashed, or rotated in B2.20G).

*(Note: Zero placeholder secrets placed in `wrangler.staging.toml`.)*

## 6. Hosted Verification Requirements & Remaining Blockers
Local Deno tests use deterministic mocks and do **NOT** prove:
- Cloudflare `workerd` isolate memory under concurrent 10–20 MiB streaming uploads (< 128 MiB RSS).
- Real R2 streaming through `FixedLengthStream` and conditional `put`/`get` (`onlyIf`) semantics.
- Multi-POP `NonceGuardDurableObject` replay serialization and `alarm()` cleanup.
- Real-browser CORS upload/download without `--disable-web-security`.
- Live fail-closed `503` behavior during an audit-writer outage.

**Remaining deployment blockers:** Provision the 5 secrets above, authorize first staging deploy of `infernal-r2-signing-broker-staging` (which creates the `NONCE_GUARD` DO namespace via `v1`), configure staging route/domain (`workers_dev = false`), run the hosted verifications above, cut over active callers, and remove legacy `R2_*` secrets per B2.84.

## 7. Zero-Mutation Confirmation
- `wrangler deploy` / `--dry-run`, remote DO namespace creation, Worker secrets, Cloudflare remote config, R2 buckets/objects, Supabase, production (`nmrnbwnyivxktbjukspu`), Flutter/active callers, legacy `R2_*` secrets, Git commits/pushes/merges, and PR #172: **`ZERO`**.
