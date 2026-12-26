# Stage B2.109 — V-12 Staging Worker Hosted E2E Verification Report

**Date:** 2026-12-26 (UTC)  
**Cloudflare Account:** `Jakej985@gmail.com's Account` (`ed2576400ca84224f92d2ef3fbea5a19`)  
**Worker:** `infernal-r2-signing-broker-staging`  
**Active Version (unchanged throughout):** `d062c7c5-f6f4-442f-8937-8042d8eb569a` (`Source: Secret Change`; code upload `feba914c-7781-4bdf-94d1-77eea3193722`, `0` code redeploys)  
**Temporary Endpoint (now disabled):** `https://infernal-r2-signing-broker-staging.jakej985.workers.dev`  
**Status:** **`PARTIAL — MEDIA, DOCS, 20 MiB STREAMING, AUTH, DO REPLAY & CORS PASSED; REAL workerd BUG CAUGHT ON id_scan AUDIT CALL (FAILED CLOSED 503)`**

---

## 1. Git State (Initial & Final)
- **Worktree / branch / HEAD / upstream:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472` / `none`
- **Initial state:** `staged=0`, `modified=56`, `untracked=184`, `short=195`, `stash=0`
- **Final state (post-report):** `staged=0`, `modified=56`, `untracked=185`, `short=196`, `stash=0` *(+1 new file: `docs/stage-b2-109-v12-worker-hosted-e2e-verification.md`; `docs/stage-b2-final-readiness-report.md` was already untracked; zero source/config edits made)*
- **Primary worktree (`/home/m3tal/apps/infernal-web`):** `short=3` — untouched.
- **Checkpoint worktree (`/home/m3tal/apps/infernal-web-checkpoint`):** `short=0` — untouched.

## 2. Temporary Exposure Windows & Final Exposure State
Toggled solely via Cloudflare API `POST /accounts/{id}/workers/scripts/{worker}/subdomain` with `previews_enabled: false` (restored in `finally:` on every run; zero code deployments, zero routes, zero custom domains):
1. Run 1 (auth, nonce replay, CORS, initial media PUT): `2026-12-26T19:47:36.637Z` → `2026-12-26T19:47:47.196Z` *(script key typo `j["exists"]` triggered cleanup of `1/1` object & shutdown)*.
2. Run 2 (media stale-ETag quoting check): `2026-12-26T19:48:36.450Z` → `2026-12-26T19:48:44.547Z` *(script sent quoted `'"stale-etag"'` vs R2's unquoted ETag; cleanup of `1/1` object & shutdown)*.
3. Run 3 (full R2 matrix + 10/20 MiB streaming): `2026-12-26T19:49:24.200Z` → `2026-12-26T19:50:10.371Z` *(`6/6` objects cleaned up & shutdown)*.

**Verified Final Exposure State:**
- `GET .../subdomain`: `{'enabled': False, 'previews_enabled': False}`
- Custom domains for Worker: **`0`**
- Live HTTPS probe (`User-Agent: curl/8.5.0`) to `https://infernal-r2-signing-broker-staging.jakej985.workers.dev/healthz`: **`404 error code: 1042`**

## 3. Health, Authentication, Replay & CORS Results

| Category | Test | Actual Status / Evidence | Result |
| --- | --- | --- | --- |
| **Health** | `GET /healthz` | `200 {"status":"ok"}` (`pop=SEA`; zero account IDs, bucket names, secrets, or config) | **PASS** |
| **Auth** | Missing HMAC headers | `401 missing_auth_headers` | **PASS** |
| **Auth** | Invalid HMAC signature | `401 invalid_signature` | **PASS** |
| **Auth** | Stale timestamp (`-300s`) | `401 timestamp_skew` | **PASS** |
| **Auth** | Unknown key ID | `401 unknown_key` | **PASS** |
| **Auth** | `media-storage` → `id_scan` | `403 storage_class_forbidden` | **PASS** |
| **Auth** | `private-documents` → `id_scan` | `403 storage_class_forbidden` | **PASS** |
| **Auth** | Cross-org key (`staging-shop-a` → `staging-shop-b`) | `403 invalid_object_key` | **PASS** |
| **Auth** | Non-UUID prefix (`b2-20j-e2e/...`) on `id_scan` | `403 invalid_object_key` *(key policy enforced)* | **PASS** |
| **Auth** | Unsigned `GET /v1/cap/get` & `PUT /v1/cap/put` | `401 invalid_capability_token` | **PASS** |
| **DO Replay** | Single-use nonce via live `NONCE_GUARD` | First `200` → replay `409 replayed_nonce` | **PASS** |
| **Multi-POP** | Distinct POPs observed (`CF-Ray`) | `POPS_SEEN=['SEA']` *(single client origin)* | **NOT VERIFIED (single POP)** |
| **DO Fault / Alarm** | DO outage `503` & alarm GC | Not induced on live staging (unit-tested locally) | **NOT TESTED live** |
| **CORS** | `OPTIONS` approved staging origin | `200`, `ACAO: https://infernal-web-git-nightly-m3tal-creates.vercel.app`, `Methods: GET, PUT, OPTIONS`, `Headers: content-type` | **PASS** |
| **CORS** | Unapproved (`https://evil.example`), prod (`https://www.inkandsteel.xyz`), wildcard (`*`) | All `403`, `ACAO: None` | **PASS** |

## 4. R2, Durable Audit & Streaming Results

| Test | Storage Class / Bucket | Actual Outcome | Result |
| --- | --- | --- | --- |
| Conditional `PUT` + replay `PUT` (`b2-20j-e2e/`) | `private_media` / `infernal-media-staging` | `200` (`ACAO` exact) → replay `409` | **PASS** |
| `HEAD` | `private_media` / `infernal-media-staging` | `200`, `contentLength=1016`, unquoted R2 ETag | **PASS** |
| Conditional `COPY` (stale ETag / valid / duplicate `ifNoneMatchStar`) | `private_media` / `infernal-media-staging` | `409 copy_precondition_failed` / `200` / `409 copy_precondition_failed` | **PASS** |
| `GET` SHA-256 + headers | `private_media` / `infernal-media-staging` | `200`, exact SHA-256, `Cache-Control: private, no-store`, `nosniff`, `CORP: same-site`, `Content-Disposition: attachment` | **PASS** |
| `list_prefix` + cross-tenant `list_prefix` | `private_media` / `infernal-media-staging` | `200` (`count=1`) / `403` | **PASS** |
| `PUT` → `HEAD` → conditional `COPY` → `GET` SHA-256 → `list_prefix` | `private_document` / `infernal-docs-staging` | All `200`, exact SHA-256 (`2048` B), `list_prefix` `count=1` | **PASS** |
| **20 MiB streaming** `PUT` → `HEAD` → `COPY` → `GET` SHA-256 | `private_document` / `infernal-docs-staging` | **`200`**, `20971520` bytes, `put=15.56s`, `get=1.70s`, exact SHA-256 match *(no `1102`/memory error)* | **PASS** *(RSS telemetry unavailable)* |
| `id_scan` `presign_put` (fail-closed audit gate) | `id_scan` / `infernal-id-scans-staging` | **`503 audit_unavailable`** (`requestId=80908b63-9da4-495c-ac9c-5fa901f0c8ca`) — zero URL minted, zero R2 write | **FAIL (real bug caught; safely failed closed)** |
| `10 MiB` `id_scan` `presign_put` | `id_scan` / `infernal-id-scans-staging` | **`503 audit_unavailable`** (`requestId=b5a5f7c7-fbbc-458b-a94b-68adf2801b36`) — zero URL minted, zero R2 write | **FAIL (same root cause)** |
| Live `id_scan` `PUT`/`COPY`/`GET`/expiry (`ttlSeconds=2`) & `id_scan` audit DB rows | `id_scan` / `infernal-id-scans-staging` | Blocked by bug below (`public.broker_audit_logs` remained at `1` row from B2.20D) | **BLOCKED** |

## 5. Real `workerd` Defect Caught (Root Cause & Recommended Remediation)
- **Observation:** Every `id_scan` request failed closed with `503 {"error":"Required audit logging failed.","code":"audit_unavailable"}` and wrote **`0`** rows to `public.broker_audit_logs` (total stayed `1`, the B2.20D row).
- **Exact root-cause finding in [audit.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/audit.ts#L237-L245):**
  - Line `237`: `this.fetchImpl = options.fetchImpl ?? fetch;`
  - Line `245`: `const res = await this.fetchImpl(this.endpointUrl, { ... });`
  - In Cloudflare `workerd` (unlike Deno), calling an unbound native `fetch` stored as a class field invokes it with `this === HttpDurableAuditSink`, throwing **`TypeError: Illegal invocation`**, which line `297` catches and converts into `audit_sink_unreachable` → `503 audit_unavailable`.
- *(Source fix was NOT applied in B2.20J because code remediation/redeploy was outside B2.20J's authorization boundary. Recommended 1-line fix for B2.20K: `this.fetchImpl = options.fetchImpl ?? ((input, init) => globalThis.fetch(input, init));` plus a regression test verifying `this` binding, then redeploy and re-run `id_scan` + `10 MiB` + `ttlSeconds=2` expiry E2E! Note: Supabase `query_logs` table names were unavailable in this MCP view, so runtime confirmation awaits the re-test.)*

## 6. Streaming Memory & Platform Limitations
- Cloudflare Workers does **not** expose per-request isolate RSS in HTTP response headers, so `< 128 MiB` RSS is **NOT directly measured** (`20 MiB` `private_document` streamed cleanly end-to-end with zero errors).
- Browser CORS without flags (`--disable-web-security`) remains a real-browser verification item (tested here via HTTP `OPTIONS`/`Origin` headers).
- All `CF-Ray` responses came from `SEA` (`POPS_SEEN=['SEA']`); multi-POP DO consistency remains `NOT VERIFIED`.

## 7. Cleanup, Post-Test Verification & Zero-Mutation Confirmations
- **Created test objects cleaned up via signed broker `DELETE`:** Run 1: `1/1`, Run 2: `1/1`, Run 3: `6/6` (`0` failures; `0` residual test objects).
- **R2 staging baseline (identical pre vs. post):** `infernal-media-staging` (`4` / `129 kB`), `infernal-docs-staging` (`0` / `0 B`), `infernal-id-scans-staging` (`0` / `0 B`). `infernal-media` was **not** inspected.
- **Worker & DO state:** Version unchanged (`d062c7c5-f6f4-442f-8937-8042d8eb569a`), exact 5 secret names unchanged, `NONCE_GUARD` DO unchanged (`e05005fe7a9e405099e14ebdbdc25904`, `use_sqlite: true`), `infernal-bootstrap` unchanged (`f386cb28-6bb6-4ca7-8109-3dcd8665afe3`), account scripts `['infernal-bootstrap', 'infernal-r2-signing-broker-staging']`.
- **Database:** `public.broker_audit_logs` = **`1`** row (unchanged B2.20D synthetic row; `0` new rows).
- **Unauthorized mutations:** **`ZERO`** (no code deploys, no routes/domains, no public R2, no Supabase/schema/caller/Flutter/legacy `R2_*`/production/Git/PR #172 changes).
