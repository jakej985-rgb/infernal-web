# Stage B2.110 — V-13 Cloudflare `workerd` Audit Fetch Remediation & Hosted ID-Scan E2E Verification

**Date:** 2026-12-26 (UTC)  
**Cloudflare Account:** `Jakej985@gmail.com's Account` (`ed2576400ca84224f92d2ef3fbea5a19`)  
**Worker:** `infernal-r2-signing-broker-staging`  
**Deployed Version:** `072922a6-762a-409d-a24a-96d61566a576` (`74.06 KiB / gzip: 15.38 KiB`, `2026-12-26T19:56:12.479Z`)  
**Status:** **`PASS — workerd AUDIT FETCH DEFECT FIXED, REDEPLOYED & ID-SCAN HOSTED E2E VERIFIED (STAGING ONLY; WORKER DARK)`**

---

## 1. Preflight Workspace State
- **Primary (`/home/m3tal/apps/infernal-web`):** `main` @ `449b5c37555bf7eb41d38926b73fd059d26fb90e` (`origin/main`), `staged=0`, `modified=2`, `untracked=1`, `short=3`, `stash=0` — untouched.
- **Checkpoint (`/home/m3tal/apps/infernal-web-checkpoint`):** `checkpoint/phase1-5-media-storage` @ `f592badf497b135b7b7fd68d2b94b767c3809472` (`origin/checkpoint/phase1-5-media-storage`), `staged=0`, `modified=0`, `untracked=0`, `short=0`, `stash=0` — untouched.
- **Feature (`/home/m3tal/apps/infernal-web-private-docs`):** `feature/private-documents-id-scans` @ `f592badf497b135b7b7fd68d2b94b767c3809472` (`upstream=none`):
  - Initial: `staged=0`, `modified=56`, `untracked=185`, `short=196`, `stash=0`.
  - Final (post-report): `staged=0`, `modified=56`, `untracked=186`, `short=197`, `stash=0` *(+1 new file: `docs/stage-b2-110-v13-workerd-audit-fetch-remediation.md`; modified already-untracked `audit.ts`, `audit_contract_test.ts`, and `stage-b2-final-readiness-report.md`)*.

## 2. Root Cause & Minimal Fix
- **Defect confirmed in [audit.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/audit.ts#L237-L245):**
  - Line `237` stored `this.fetchImpl = options.fetchImpl ?? fetch;` and line `245` invoked `await this.fetchImpl(this.endpointUrl, { ... })`.
  - In Cloudflare `workerd`, invoking the native global `fetch` with `this === HttpDurableAuditSink` throws `TypeError: Illegal invocation`, which line `297` catches as `audit_sink_unreachable` → `503 audit_unavailable` (blocking all live `id_scan` requests in B2.20J).
- **Exact 1-line fix in [audit.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/audit.ts#L237):**
  ```ts
  this.fetchImpl = options.fetchImpl ?? ((input, init) => globalThis.fetch(input, init));
  ```
- **No unrelated code, schema, authorization, signing, or audit failure-handling changes were made.**

## 3. Regression Tests & Local Validation
Added test `"B2.20K: HttpDurableAuditSink default fetch preserves globalThis receiver (workerd Illegal invocation guard)"` in [audit_contract_test.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/audit_contract_test.ts) using a `globalThis.fetch` stub that throws `TypeError("Illegal invocation...")` whenever `this !== globalThis`:
1. Default `fetch` invokes `globalThis.fetch` with `this === globalThis` (no illegal invocation).
2. `HttpDurableAuditSink` submits an event cleanly via default `fetch` (`accepted=true`, `durable=true`, `commitId="tx-1"`).
3. Explicitly injected `fetchImpl` continues to work without calling `globalThis.fetch`.
4. Network throw and HTTP `500` return `audit_sink_unreachable` and `http_500` (`accepted=false`, `durable=false`).
5. Audit failure via `createR2CapabilityBroker` remains fail-closed (`503 audit_unavailable`, no `url` minted, zero R2 `head`/`put`/`get` calls).

| Command | Result |
| --- | --- |
| `deno test --config workers/r2-signing-broker/deno.json --allow-read --no-lock --node-modules-dir=none workers/r2-signing-broker/src/audit_contract_test.ts` | exit `0` — **`3 passed \| 0 failed`** |
| `deno test --config workers/r2-signing-broker/deno.json --allow-read --no-lock --node-modules-dir=none workers/r2-signing-broker/src/` | exit `0` — **`23 passed \| 0 failed`** |
| `deno check --config workers/r2-signing-broker/deno.json --no-lock --node-modules-dir=none workers/r2-signing-broker/src/{index,broker,audit,durable_objects}.ts` | exit `0` — **`DENO_CHECK_OK`** |
| `node --test scripts/v12-broker-preflight_test.mjs` | exit `0` — **`5 passed \| 0 failed`** |
| `scripts/v12-broker-preflight.mjs workers/r2-signing-broker/wrangler.staging.toml` (`deploy-ready`, in-memory keyring env) | exit `0` — **`18/18` passed, `0` errors, `0` leaks** |

## 4. Staging Deployment Verification
- **Deploy window (UTC):** `2026-12-26T19:56:09Z` → `2026-12-26T19:56:14Z` (cached `wrangler 4.177.0`, config [wrangler.staging.toml](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/wrangler.staging.toml) unchanged).
- **New version:** `072922a6-762a-409d-a24a-96d61566a576` (`100%` active, `74.06 KiB / gzip: 15.38 KiB`, `Worker Startup Time: 1 ms`, `No targets deployed`).
- **Bindings & secrets verified unchanged:** exact 5 secret names (`ALLOWED_ORIGINS`, `AUDIT_WRITER_AUTH_TOKEN`, `AUDIT_WRITER_URL`, `BROKER_HMAC_KEYS_JSON`, `CAPABILITY_SIGNING_SECRET`), `BUCKET_MEDIA → infernal-media-staging`, `BUCKET_DOCS → infernal-docs-staging`, `BUCKET_ID_SCANS → infernal-id-scans-staging`, `NONCE_GUARD → e05005fe7a9e405099e14ebdbdc25904` (`use_sqlite: true`).
- **`infernal-bootstrap` unchanged:** `f386cb28-6bb6-4ca7-8109-3dcd8665afe3` (`2026-12-26T19:36:57.418Z`).

## 5. Hosted E2E Verification Results
Temporary `workers.dev` exposure windows (`previews_enabled: false`, zero routes/custom domains, auto-disabled in `finally:`):
- **Run 1:** `2026-12-26T19:56:57.554Z` → `19:57:08.124Z` *(verified `id_presign_put` `200` immediately — confirming `workerd` fix! — `id_put` `200`, `id_put_replay` `409`, CORS `4/4`; script hit a transient non-JSON `head` response without defensive guard, cleaned up `1/1` object and disabled `workers.dev`)*.
- **Run 2 (full defensive logging):** `2026-12-26T19:57:53.975Z` → `19:58:49.856Z` — **`27/27` passed (`FAILURES_COUNT=0`)**.

| Area | Check | Actual Result | Status |
| --- | --- | --- | --- |
| **Health** | `GET /healthz` | `200 {"status":"ok"}` (`pop=SEA`) | **PASS** |
| **ID-Scan Storage** | `presign_put` → `PUT` → replay `PUT` → `HEAD` → conditional `COPY` → dup `COPY` | `200` → `200` (`ACAO` exact) → `409` → `200` (`1024` B) → `200` → `409 copy_precondition_failed` | **PASS** |
| **ID-Scan Download & Headers** | `GET` before expiry | `200`, `1024` B, exact SHA-256, `Cache-Control: no-store, private, max-age=0`, `X-Content-Type-Options: nosniff`, `CORP: same-site`, `Content-Disposition: attachment` | **PASS** |
| **ID-Scan Auth / Isolation** | Unsigned `GET` / cross-tenant `HEAD` / wrong service `media-storage` → `id_scan` | `401` / `403 invalid_object_key` / `403 storage_class_forbidden` | **PASS** |
| **10 MiB ID-Scan Streaming** | `presign_put` → `PUT` → `HEAD` → `COPY` → `presign_get` → `GET` | `200` throughout; `put=7.40s`, `get=1.69s`, `10485760` B, SHA-256 match (`7bb7fd935394d0be9d8c2eb3de83ddfc37a849413c09288c0cf2b1e92f6cf801`) *(no memory/streaming error; RSS telemetry unavailable)* | **PASS** |
| **Capability Expiry** | `presign_get` (`ttlSeconds=2`) → immediate `GET` → wait `3.5s` → retry `GET` | `200` (SHA-256 match) → **`401 capability_token_expired`** (zero R2 read or `cap_get` audit row on expired retry) | **PASS** |
| **Smoke Regressions** | Bad HMAC sig / nonce replay / `private_media` (`b2-20k-e2e/`) / `private_document` / CORS (allow + unapproved/prod/wildcard reject) | `401` / `200→409` / `200`+`200`+`200` / `200`+`200`+`200` / `200`+`403`×3 | **PASS** |

## 6. Read-Only Audit Database Verification (`public.broker_audit_logs`)
- **Total rows:** `64` (`1` B2.20D + `7` B2.20K Run 1 + `56` B2.20K Run 2). **Zero** pre-existing rows modified or deleted.
- **`id_scan_compliance` rows:** `44` total across Run 1 (`7`) and Run 2 (`37`).
- **Run 2 exact breakdown (verified via grouped SQL):**
  - `id_scan` (`retention_class='id_scan_compliance'`): `presign_put` (`2` prepared / `2` completed), `cap_put` (`2` prepared / `2` completed / `1` denied `409 capability_replayed`), `head` (`2` prepared / `2` completed / `1` denied `403 invalid_object_key` / `1` denied `403 storage_class_forbidden`), `copy` (`3` prepared / `2` completed / `1` denied `409 copy_precondition_failed`), `presign_get` (`2` prepared / `2` completed), `cap_get` (`2` prepared / `2` completed), `delete` (`4` prepared / `4` completed).
  - `private_document` & `private_media` (`retention_class='standard'`): all `completed` `200` ops matched (`1` put/copy/get/head/presign_put/presign_get + `2` delete each, plus `1` extra replay-test `head` on `private_media`).
  - Pre-auth rejections (`storage_class='unknown'`): `1` `401 invalid_signature`, `1` `409 replayed_nonce`.
- **Expired capability audit note:** `expired_rows=0` because `401 capability_token_expired` rejects before trusting token metadata (confirming the expired capability could not trigger R2 reads or emit a false `cap_get` row).
- **Idempotency & fail-closed:** Live duplicate/conflict idempotency was proven in B2.20D (`200 duplicate` / `409 conflict`); fail-closed `503 audit_unavailable` was proven live in B2.20J (before the fix) and locally in `audit_contract_test.ts` (post-fix).

## 7. Cleanup & Final Dark State Verification
- **Synthetic objects deleted via signed broker `DELETE`:** Run 1: `1/1`, Run 2: `8/8` (`0` failures; verified exact campaign-generated UUID keys).
- **R2 staging baseline restored identically:** `infernal-media-staging` (`4` / `129 kB`), `infernal-docs-staging` (`0` / `0 B`), `infernal-id-scans-staging` (`0` / `0 B`). `infernal-media` was **not** inspected or modified.
- **Final Worker exposure:** `subdomain: {'enabled': False, 'previews_enabled': False}`, `0` custom domains, HTTPS probe to `https://infernal-r2-signing-broker-staging.jakej985.workers.dev/healthz` returned **`404 error code: 1042`**.
- **Secrets, DO & other Workers:** Exact `5` secret names intact, `NONCE_GUARD` DO intact (`e05005fe7a9e405099e14ebdbdc25904`, `use_sqlite: true`), account scripts `['infernal-bootstrap', 'infernal-r2-signing-broker-staging']`, `infernal-bootstrap` unchanged (`f386cb28-6bb6-4ca7-8109-3dcd8665afe3`).

## 8. Remaining Limitations & Blockers (NOT Production-Ready Yet)
- Direct `< 128 MiB` Worker isolate RSS telemetry is not exposed by Cloudflare HTTP responses (`10 MiB` `id_scan` and `20 MiB` `private_document` streamed cleanly without errors).
- Transient Run 1 non-JSON `id_head` response was not reproduced in Run 2 (monitor during staging soak/integration testing).
- Single POP observed (`SEA`); multi-POP DO consistency, live DO failure `503`, DO alarm GC, and real-browser CORS without flags remain unverified.
- Active Supabase Edge Function callers (`media-storage`, `private-documents`, `id-scans`) and Flutter callers are **not** cut over yet; legacy `R2_*` secrets remain present; `supabase/config.toml` still lacks `[functions.broker-audit-writer]`; permanent staging domain/route decision and non-V12 blockers (`pg_net 0.20.4`, Track C/E JWTs, Track D SMTP sandbox, Google OAuth) remain open.

## 9. Zero Unauthorized Mutations
Production (`nmrnbwnyivxktbjukspu`, `infernal-media`), active callers, Flutter, legacy `R2_*` secrets, Supabase schema/migrations/existing audit rows, Git commits/pushes/merges, and PR #172: **`ZERO`**.
