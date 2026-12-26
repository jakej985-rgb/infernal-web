# Stage B2.113 — V-16 Storage Release Readiness, Flutter Verification & Production Preparation (B2.20M)

**Date:** 2026-12-26 (UTC)  
**Target Staging Project:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`, PostgreSQL `17.12.0.010`, `pg_net 0.20.4`)  
**Cloudflare Staging Worker:** `infernal-r2-signing-broker-staging` (code version `951f5e94-52d0-4524-b39f-8d3fa7a771a1`, **dark**: `workers_dev=false`, `previews_enabled=false`, `0` custom domains)  
**Production (`nmrnbwnyivxktbjukspu` / `infernal-media` / `inkandsteel.xyz` DNS / prod Vercel):** NOT accessed or modified.  
**Worktree / Branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472`  
**Verdict:** **`PARTIAL — RECONCILER, HOSTED BROKER-PINNED ROLLBACK, CONFIG.TOML, REAL-BROWSER CORS & 5-CYCLE SOAK PASSED; NIGHTLY PREVIEW LACKS UNCOMMITTED PRIVATE-DOCS/ID-SCANS/B2.20L UI, PERMANENT STAGING DOMAIN & pg_net/OAUTH/SMTP GATES REMAIN (NOT PRODUCTION-READY)`**

> [!IMPORTANT]
> Zero production resources, zero production DNS zones, zero legacy `R2_*` secrets, zero pre-existing R2 objects, and zero unrelated staging accounts (`admin.ink.steel@gmail.com`, `staging-platform-admin`, `staging-shop-artist-b`) were modified or deleted. Zero passwords were reset and zero emails were sent in B2.20M (staging sessions minted via `generate_link(type="magiclink")` + `/auth/v1/verify`). Zero secrets, HMAC keys, JWTs, or capability tokens were printed or logged.

---

## 1. Local Changes Made (Uncommitted)

| File | Change |
|---|---|
| [config.toml](file:///home/m3tal/apps/infernal-web-private-docs/supabase/config.toml) | Added `[functions.broker-audit-writer]` with `verify_jwt = false` and trust-model comment (aligns local config with hosted staging). |
| [broker.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/broker.ts) | Hardened `media-reconciler`: `validateCallerServiceConfigs` enforces `allowedStorageClasses ⊆ ["portfolio","private_media"]` and `allowedOperations == ["list_prefix"]`; exact root prefix `shops/${orgId}/` required; fail-closed `auditRequired = true`. |
| [broker_compat_test.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/broker_compat_test.ts) | Added B2.20M test covering `media-reconciler` config rejection, exact org root, sub-prefix/cross-tenant/op/class denials, and fail-closed audit outage. |
| [broker_provider.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/shared/storage/broker_provider.ts) | Added `AuthorizedReconcileContext` and frozen `createBrokerReconcileProvider` (separate from `createAuthorizedBrokerStorageProvider`; `FORBIDDEN_CONTENT_ROLES` intact; rejects all ops except `listObjects("shops/${orgId}/")`). |
| [broker_routing.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/shared/storage/broker_routing.ts) | Added `loadBrokerReconcileRuntimeConfig` (rejects missing/short keys and secret reuse vs `BROKER_MEDIA_HMAC_SECRET`) and `createConfiguredReconcileProvider`. |
| [handler.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/media-storage/handler.ts) | Wired `reconcileProviderForOrg` into `handleAdminReconcile`: fail-closed `reconcile_started` & `reconcile_completed` audits (`503 audit_unavailable`); `cleanupOrphans: true` skips deletion with `cleanupSkippedReason: "read_only_reconcile_identity"`. |
| [index.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/media-storage/index.ts) | Loaded `brokerReconcileRuntime` and injected `reconcileProviderForOrg`. |
| [broker_routing_test.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/shared/storage/broker_routing_test.ts) | Added B2.20M end-to-end test: secret reuse rejection, role/org/class/op/prefix guards, clean/orphan/missing/size-mismatch, dry-run & read-only cleanup skip, and pre/post audit failures (`503`). |

---

## 2. Flutter Web Nightly Preview & Real-Browser CORS Verification

- **Preview Deployment Verified (via Vercel MCP + `vc curl`):**
  - Alias: `https://infernal-web-git-nightly-m3tal-creates.vercel.app`
  - Deployment: `dpl_HVSUw6KjvahskeFAVFgqoa5vFbmY` (`state=READY`, `target=null` — Preview, NOT production)
  - Git source: `nightly` @ `23e97a5e224551598ccbd64cb6e39bde17199700` (*PR #172 merge of `checkpoint/phase1-5-media-storage`*)
  - Vercel env metadata (`decrypt=false`): ONLY `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY` exist on `preview`; all `POSTGRES_*`, `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_JWT_SECRET`, and `SUPABASE_SECRET_KEY` are strictly scoped to `production`.
  - Bundle inspection (`main.dart.js`, `4,770,734` B): **`lciosyezfsmbyyxhbonn` = `True`**, **`nmrnbwnyivxktbjukspu` = `False`**, `media-storage` = `True`, `request-upload` = `True`, **`private-documents` = `False`**, **`id-scans` = `False`**, **`upload_replayed` = `False`**, **`capability_token_expired` = `False`**.
  - **Disclosure:** `vc curl` automatically added one Vercel **Protection Bypass for Automation** entry on `prj_CPzxnhtff8rSvBYPoj8ZZBk1NtaR` (secret value never printed/read; SSO Protection remained `all_except_custom_domains`). Operator may revoke it in Vercel **Settings → Deployment Protection**.
- **Real Chromium Playwright CORS Check (zero `--disable-web-security`):**
  - Loaded nightly preview HTML shell via `vc curl` so `window.location.origin === "https://infernal-web-git-nightly-m3tal-creates.vercel.app"`; **all Worker and Supabase requests ran directly from real headless Chromium**:
    - Approved origin `PUT` → Worker capability URL: **`200` (`ok: true`)**
    - Single-use replay `PUT` → Worker capability URL: **`409 capability_replayed`** (readable via CORS)
    - Direct Edge Function `POST /functions/v1/media-storage` (no JWT): **`401` (`readable: true`)**
    - Negative unapproved origin (`about:blank` / `null` origin) `PUT`: **CORS-blocked (`TypeError: Failed to fetch`)**
- **Interactive UI Coverage Status:**
  - `private-documents` UI, `id-scans` UI, and B2.20L offline/retry broker transport fixes are **NOT yet deployed to `nightly`** (uncommitted on `feature/private-documents-id-scans`; branch push/merge/deploy prohibited). Full local Flutter verification passed (`flutter analyze`: `No issues found!`, `flutter test`: `255/255`).
  - Full interactive login/upload/offline-queue click-through on the nightly preview remains pending merge of this branch to `nightly` (and local `.vercel` link / SSO session).

---

## 3. Permanent Staging Worker Endpoint Evaluation

Cloudflare account `ed2576400ca84224f92d2ef3fbea5a19` owns exactly two zones (`DNS_STATUS: 403` on OAuth token; `0` worker custom domains; `0` worker routes):
1. `inkandsteel.xyz` (`e36b048d7326b9edd5e22d63c1f7835c`) — **production zone** (DO NOT touch without separate explicit approval).
2. `m3tal-media-server.xyz` (`d1c536b2a146186261741e7ddb79cc2b`) — unrelated zone (DO NOT touch).

| Option | TLS & Auth | Touches Prod DNS? | Status |
|---|---|---|---|
| `broker-staging.inkandsteel.xyz` custom domain | Yes, strict `ALLOWED_ORIGINS` | **YES (`inkandsteel.xyz`)** | **Deferred** (requires separate production-zone approval) |
| Dedicated non-prod staging zone | Yes, strict `ALLOWED_ORIGINS` | No | Recommended if strict separation desired (needs new domain/zone) |
| `infernal-r2-signing-broker-staging.jakej985.workers.dev` | Yes, `previews_enabled=false`, strict HMAC + `ALLOWED_ORIGINS` | No | Used strictly in temporary B2.20M windows; restored **dark** (`404 code 1042`) |

---

## 4. Restricted Broker Reconciliation Identity (`media-reconciler`)

- **Worker deployment:** `infernal-r2-signing-broker-staging` version `951f5e94-52d0-4524-b39f-8d3fa7a771a1` (`74.46 KiB / gzip 15.48 KiB`, `Startup 1 ms`).
- **Credentials provisioned (zero reuse, zero values printed):**
  - Independent CSPRNG `media-reconciler-staging-v1` (32 bytes / 64 hex) appended to OS keyring + Worker `BROKER_HMAC_KEYS_JSON` (`4` keys total; `v12-broker-preflight.mjs --mode deploy-ready`: **`18/18` passed, `0` errors**).
  - Matching `BROKER_MEDIA_RECONCILE_HMAC_KEY_ID` + `BROKER_MEDIA_RECONCILE_HMAC_SECRET` set on Supabase staging (`28 → 30` secrets).
  - Updated `media-storage` deployed (`verify_jwt=true` preserved).
- **Tradeoff documented:** Read-only (`list_prefix`-only) eliminates content read, upload, overwrite, and delete risk completely; orphan deletion (`cleanupOrphans: true`) on broker buckets intentionally reports `cleanupSkippedReason: "read_only_reconcile_identity"` rather than granting `delete` to a platform-admin service key.
- **Live Worker verification (B2.20M Run 1 & Run 2):**
  - `list_prefix` `shops/staging-shop-a/` (`private_media`): **`200`** (`count=2`, exact C1 orig+thumb; `staging-shop-b` C2 hidden; `1070 ms`)
  - Sub-prefix `shops/staging-shop-a/clients/`: **`403 invalid_prefix`**
  - Cross-tenant `shops/staging-shop-b/`: **`403 invalid_prefix`**
  - `presign_get`, `head`, `delete`: **`403 operation_forbidden`**
  - `id_scan`, `private_document`: **`403 storage_class_forbidden`**
  - Edge `SHOP_A_ADMIN_JWT` → `admin-reconcile`: **`403 platform_admin_only`**
  - `public.broker_audit_logs` confirmed exact `media-reconciler` rows: `prepared:0` (2), `completed:200` (2), `denied:403:invalid_prefix` (2), `denied:403:operation_forbidden` (3), `denied:403:storage_class_forbidden` (2).
  - *(Note: Hosted `su` `admin-reconcile` HTTP call was not executed because `staging-platform-admin` password/session is excluded from authorization; full handler E2E ran locally in `broker_routing_test.ts`.)*

---

## 5. `broker-audit-writer` Configuration & `pg_net 0.20.4` Security Review

- **`[functions.broker-audit-writer]`:** Added to [config.toml](file:///home/m3tal/apps/infernal-web-private-docs/supabase/config.toml) (`verify_jwt = false`). Hosted staging confirmed `ACTIVE`, `verify_jwt=False` (`v=17`, unauthenticated `GET` → `405`, `POST` → `401`). Local `handler_test.ts` passed (`2/2`: missing/invalid/valid bearer token, `201 persisted`, `200 duplicate`, `409 conflict`, concurrent dedupe, DB error `503` sanitization, queue non-durability). Live contract Tests A–I remain verified from B2.20D.
- **`pg_net 0.20.4` ACL re-verification (read-only on `lciosyezfsmbyyxhbonn`):**
  - Identical to B2.32 (zero drift): extension `0.20.4` owned by `supabase_admin`; `PUBLIC` holds `=U` on schema `net`, `=arwdm` on `net.http_request_queue` and `net._http_response`, `=rwU` on `net.http_request_queue_id_seq`, and `=X` on all 12 `net.*` functions.
  - All 3 triggers (`on_appointment_changes_trigger`, `on_client_changes_trigger`, `on_communication_created_trigger`) depend on `net.http_*` as `postgres`.
  - **Action taken:** None (per B2.20M stop condition — revoking `PUBLIC` requires `supabase_admin` / Supabase Support or `pg_net 1.0.0+`; attempting as `postgres` cannot remove `supabase_admin` grants and risks breaking managed behavior). Remains a **production gate**.

---

## 6. Hosted Broker-Pinned Rollback Verification (B2.20L-R Gap Closed)

Temporarily activated broker-pinned `storage_providers` rows on `staging-shop-a` only (`r2_docs_broker_v1` `121f9579-b6b2-4dd8-bad9-39972eaac782`, `r2_id_scans_broker_v1` `f3e65ec9-b79e-4627-bd74-0cdc0e9a0dad`):
1. With all 3 broker flags ON (allowlisted `staging-shop-a` / `admin-a`): uploaded synthetic `private_document` (`160B`, JPEG) & synthetic `id_scan` (`192B`, dummy JPEG); verified broker read `200`/`200` + exact SHA-256.
2. Turned **ALL 3 broker flags `false`**: `media-storage` immediately reverted to legacy SigV4 on attempt `1`.
3. **Read BOTH broker-pinned records WHILE flags were OFF:**
   - `private_document` (`r2_docs_broker_v1`): **`[200, 200]`**, exact SHA-256 match through Worker broker!
   - `id_scan` (`r2_id_scans_broker_v1`): **`[200, 200]`**, exact SHA-256 match through Worker broker!
   - Cross-tenant `SHOP_B_ADMIN_JWT`: **`404` / `404`**; `SHOP_A_ARTIST_JWT`: **`403` / `403`**.
4. Deleted both synthetic campaign records cleanly via Edge Functions while flags remained OFF (`doc_delete: [200, 160]`, `id_scan_delete: [200, 192]`), deactivated the broker-pinned rows (`is_active=false, allow_new_uploads=false`, preserving immutable FK provenance for tombstones), and restored default `private_document`/`id_scan` rows active (`is_active=true, allow_new_uploads=true`).

---

## 7. Remaining Infrastructure Checks Classification

| Item | Classification | Status / Notes |
|---|---|---|
| `pg_net 0.20.4` `PUBLIC` grants | **Production blocker** | Requires Supabase Support (`supabase_admin`) ACL change or `pg_net 1.0.0+`. |
| Permanent Worker HTTPS domain/route | **Production blocker** | Production/staging custom domain decision + DNS ownership outside prod approval. |
| Nightly/RC Flutter Web full UI pass | **Production blocker** | Requires merging `feature/private-documents-id-scans` → `nightly` and testing `private_documents`/`id_scans`/offline-retry UI. |
| Legacy `R2_*` secret removal | **Post-soak production gate** | Keep intact through soak; separate authorization required. |
| Google OAuth (`auth-google` v4) | **Separate feature gate** | Deferred pending non-prod OAuth creds & Flutter Step 1 caller. |
| Track D SMTP sandbox | **Separate feature gate** | Awaits approved sandbox creds & recipient. |
| `media-reconciler` `su` hosted E2E | **Staging-only limitation** | Verified live on Worker + local full handler; awaits approved `su` session. |
| Real-browser `private_documents`/`id_scans` CORS | **Staging-only (mitigated)** | Proven via shared Worker origin policy + real Chromium `media` `PUT`/`409`/`401`/unapproved-origin block. |
| Worker `< 128 MiB` RSS telemetry | **Optional observability** | Not exposed in Cloudflare HTTP headers; `10 MiB` `id_scan` & `20 MiB` doc streamed cleanly. |
| Single POP (`SEA`) observed | **Optional observability** | All test traffic originated from one region (`CF-Ray` `SEA`); multi-POP DO consistency unverified externally. |
| Transient B2.20K Run 1 `id_head` | **Optional observability** | Not reproduced in B2.20K Run 2, B2.20L-R, or B2.20M 5-cycle soak (`0` errors). |
| Live DO fault / alarm GC test | **Optional observability** | Covered locally in `broker_test.ts`; avoid inducing outages on shared staging. |

---

## 8. Regression, Soak & Final Staging State

### Local Suites
| Suite | Result |
|---|---|
| `deno check` (6 Edge entrypoints + 4 Worker entrypoints) | **Exit `0`** |
| Edge storage + `broker-audit-writer` Deno suite | **`91 passed \| 0 failed (1s)`** |
| Worker Deno suite (`workers/r2-signing-broker/src/`) | **`24 passed \| 0 failed (647ms)`** |
| Node preflight suite (`scripts/v12-broker-preflight_test.mjs`) | **`5 passed \| 0 failed (213ms)`** |
| `cd app && flutter analyze` | **`No issues found! (ran in 23.4s)`** |
| `cd app && flutter test` | **`255 passed \| 0 failed`** |

### Controlled Low-Rate Staging Soak (`media-storage` broker)
- **Exposure windows:** Run 1 `21:46:51Z–21:47:13Z` (caught default `Python-urllib` UA `403` on `PUT`, aborted cleanly, restored dark); Run 2 `21:48:16Z–21:51:08Z` (`~2m 52s`, `pop=SEA`).
- **5 sequential full-lifecycle cycles** (reserve → `PUT` orig+thumb → finalize → idempotent retry → download sign → `GET` SHA-256 → delete): **`5/5` passed, `0` errors**, `min=16,499 ms`, `max=20,349 ms`, `avg=18,662 ms` *(dominated by cross-region Edge cold/DB round-trips; `media-reconciler` `list_prefix` took `1,070 ms`)*.

### Final Verified Staging Baseline
- **Supabase secrets:** `30` (`5` legacy `R2_*` intact; `BROKER_MEDIA_RECONCILE_HMAC_{KEY_ID,SECRET}` added; all 3 `BROKER_*_ENABLED=false`; zero `BROKER_*_ALLOWED_*` allowlists present).
- **Edge Functions (`20` active):** `media-storage` `v=23` (`verify_jwt=true`), `private-documents` `v=16` (`verify_jwt=true`), `id-scans` `v=16` (`verify_jwt=true`), `broker-audit-writer` `v=17` (`verify_jwt=false`).
- **Quota & DB:** `staging-shop-a used=122616 reserved=0` *(exact byte match after `media_reconcile_usage` cleared Run 1's `160B` aborted session)*, `staging-shop-b used=6030 reserved=0`; `media_objects=2`, `media_upload_sessions=14`, active docs=`0` (`4` tombstones), active id_scans=`0` (`2` tombstones), active clients=`0` (`2` soft-deleted: `c203fb9a-...`, `8592d066-...`); `storage_audit_logs=58`, `document_audit_logs=27`, `id_scan_audit_logs=18`, `broker_audit_logs=290`.
- **R2 buckets:** `infernal-media-staging=4`, `infernal-docs-staging=0`, `infernal-id-scans-staging=0`.
- **Worker dark state:** `subdomain: {'enabled': False, 'previews_enabled': False}`, dark probe **`HTTP 404 error code: 1042`**, `5` Worker secrets intact, `NONCE_GUARD` DO `e05005fe7a9e405099e14ebdbdc25904` (`use_sqlite: True`) intact, `infernal-bootstrap` unchanged (`15d0ff28`, `2026-12-26T19:36:58.036276Z`).
- **Untouched accounts:** `admin.ink.steel@gmail.com`, `staging-platform-admin`, and `staging-shop-artist-b` `updated_at` identical.
- **`/dev/shm/b220m-*`:** zero-wiped and unlinked (`SHM_B220M_REMAINING: []`).

---

## 9. Production Rollout Plan (Documentation Only — NOT Executed)

### Prerequisites
1. **Production Worker config (`wrangler.production.toml`):** dedicated Worker name, explicit production custom domain/route (e.g., `broker.inkandsteel.xyz`), `workers_dev = false`, `previews_enabled = false`, `CORP_POLICY = "same-site"`, `ALLOW_PRIVATE_DOC_PDF = "false"`, dedicated `NONCE_GUARD` SQLite DO (`v1`).
2. **Production R2 buckets (3 isolated private buckets):** separate production media, docs, and ID-scan buckets (`r2.dev` disabled, zero custom domains, standard encryption).
3. **Production secrets (all independent CSPRNG ≥ 32 bytes; zero reuse with staging):**
   - Worker: `BROKER_HMAC_KEYS_JSON` (`4` keys: `media-storage`, `private-documents`, `id-scans`, `media-reconciler`), `CAPABILITY_SIGNING_SECRET`, `ALLOWED_ORIGINS` (exact prod HTTPS origins only, no wildcards/localhost), `AUDIT_WRITER_URL`, `AUDIT_WRITER_AUTH_TOKEN`.
   - Supabase: `BROKER_URL`, `BROKER_{MEDIA,PRIVATE_DOCS,ID_SCANS,MEDIA_RECONCILE}_HMAC_{KEY_ID,SECRET}`, `BROKER_{MEDIA,PRIVATE_DOCS,ID_SCANS}_ENABLED=false`, `BROKER_AUDIT_WRITER_TOKEN`.
4. **Production audit writer:** apply migrations through `45_broker_audit_logs.sql`, deploy `broker-audit-writer` (`verify_jwt=false`), verify `201/200/409/401/415/413/405` contract.
5. **Production `pg_net` resolution:** obtain `pg_net 1.0.0+` or Supabase Support `supabase_admin` ACL remediation before launch.
6. **Monitoring & alerts:** alert on Worker `5xx`/`503 audit_unavailable`/`429 rate_limited`, `broker_audit_logs` write gap, `storage_reserved_bytes` drift, and Edge Function error spikes.
7. **Rollback runbook:** flip `BROKER_*_ENABLED=false` (keeps broker-pinned objects readable via broker; routes new media uploads back to legacy SigV4; fails closed on docs/id-scans with zero unsafe fallback). Never delete broker infrastructure or secrets while broker-pinned rows exist.

### Rollout Sequence
1. Deploy production Worker, DO, R2 buckets, and `broker-audit-writer` (flags OFF).
2. Verify `/healthz`, HMAC auth, replay rejection, CORS, and durable audit contract.
3. Deploy `media-storage`, `private-documents`, and `id-scans` with all `BROKER_*_ENABLED=false`.
4. Verify legacy `media-storage` upload/download/delete regression.
5. Enable `BROKER_MEDIA_ENABLED=true` for one pilot org/admin via `ALLOWED_ORGS`/`ALLOWED_USER_IDS`.
6. Enable `BROKER_PRIVATE_DOCS_ENABLED=true` for the pilot org/admin (PDF remains OFF).
7. Enable `BROKER_ID_SCANS_ENABLED=true` for the pilot org/admin.
8. Verify audit rows, byte-exact quota accounting, `media-reconciler`, and cross-tenant `404` isolation.
9. Gradually expand org allowlists during soak window.
10. Maintain legacy `R2_*` storage and secrets throughout soak; decommission only under a separate approved campaign.

---

## 10. Release Promotion Gates (`nightly → rc → main`)

| Stage | Mandatory Entry / Exit Gates |
|---|---|
| **`nightly`** | Merge approved feature PR; `deno check` + Edge/Worker/preflight tests green; `flutter analyze` + `flutter test` green; nightly Vercel preview deploys against staging Supabase ONLY; interactive Flutter Web click-through for media, private docs, ID scans, and offline/retry; security checks (`ALLOWED_ORIGINS`, fail-closed audit, no secret leaks). |
| **`rc`** | Cut RC build from verified `nightly`; full regression suite; full staging E2E (legacy + broker + `media-reconciler` + broker-pinned rollback + soak); migration history parity (`00`–`45`); rollback dry-run verified; zero unresolved Critical/High security defects. |
| **`main`** | Final operator release approval; production env/secret/CORS/bucket checklist signed off; `pg_net 0.20.4` prod gate closed; explicit production deployment authorization; post-deploy smoke tests, monitoring dashboards, and rollback standby confirmed. |
