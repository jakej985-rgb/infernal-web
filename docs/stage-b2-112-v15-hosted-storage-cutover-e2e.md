# Stage B2.112 — V-15 Hosted Staging Storage Cutover, E2E, Rollback & Cleanup (B2.20L-R)

**Date:** 2026-12-26 (UTC)  
**Target Staging Project:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`, PostgreSQL `17.12.0.010`)  
**Cloudflare Staging Worker:** `infernal-r2-signing-broker-staging` (source version `072922a6-762a-409d-a24a-96d61566a576`)  
**Production (`nmrnbwnyivxktbjukspu` / `infernal-media`):** NOT accessed or modified.  
**Worktree / Branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472`  
**Verdict:** **`PARTIAL — HOSTED HTTP E2E, ROLLBACK, CLEANUP & DARK RESTORE PASSED ON STAGING; INTERACTIVE FLUTTER WEB NOT TESTED (NOT PRODUCTION-READY)`**

> [!IMPORTANT]
> Zero production resources, zero legacy `R2_*` secrets, zero pre-existing R2 objects, and zero unrelated staging accounts were modified or deleted. All secrets, HMAC keys, JWTs, and capability tokens remained unprinted and unlogged throughout.

---

## 1. Workspace Preflight & Final Git State
- **Primary `/home/m3tal/apps/infernal-web`** (`main` @ `449b5c37555bf7eb41d38926b73fd059d26fb90e`): `short=4`, `staged=0`, `mod=2`, `untracked=3`, `stash=0` *(pre-existing untracked files noted; untouched).*
- **Checkpoint `/home/m3tal/apps/infernal-web-checkpoint`** (`checkpoint/phase1-5-media-storage` @ `f592badf497b135b7b7fd68d2b94b767c3809472`): `short=0`, `staged=0`, `mod=0`, `untracked=0`, `stash=0` *(untouched).*
- **Feature `/home/m3tal/apps/infernal-web-private-docs`** (`feature/private-documents-id-scans` @ `f592badf497b135b7b7fd68d2b94b767c3809472`): pre-report `short=198`, `staged=0`, `mod=56`, `untracked=190`, `stash=0` (`+1` new report file after B2.112). Zero commits, pushes, merges, PRs, or branch promotions.

---

## 2. Staging Credentials, Secrets & Edge Function Versions
- **Authorized credential recovery (3 exact `@infernal-staging.invalid` accounts only):**
  - `SHOP_A_ADMIN_JWT` (`7a7a09d7-6996-4201-bb26-1aba7c24269f`, `staging-shop-a`, `admin`)
  - `SHOP_A_ARTIST_JWT` (`6d257573-c649-466b-9596-64eaf5be09bb`, `staging-shop-a`, `artist`)
  - `SHOP_B_ADMIN_JWT` (`d33ad9bf-4555-4530-a0f9-f32b42afaf4e`, `staging-shop-b`, `admin`)
  - `staging-platform-admin`, `admin.ink.steel@gmail.com`, and `staging-shop-artist-b` were NOT modified (`auth.users.updated_at` unchanged).
  - Pre-E2E TTL verified: `3122s`, `3125s`, `3127s` (`mode=0600`, `iss_ok=True`).
  - Post-campaign cleanup: `/dev/shm/b220lr-jwts.env` and `/dev/shm/b220lr-state.json` zero-filled and unlinked (`WIPED_ABSENT: True`).
- **Supabase staging secrets (names only — zero values printed):**
  - Pre-existing: `18` (`5` legacy `R2_*`, `BROKER_AUDIT_WRITER_TOKEN`, etc.).
  - Added (`18 → 28`): `BROKER_URL`, `BROKER_MEDIA_HMAC_{KEY_ID,SECRET}`, `BROKER_PRIVATE_DOCS_HMAC_{KEY_ID,SECRET}`, `BROKER_ID_SCANS_HMAC_{KEY_ID,SECRET}` (reused from OS keyring: `media-storage-staging-v1`, `private-documents-staging-v1`, `id-scans-staging-v1`), plus `BROKER_{MEDIA,PRIVATE_DOCS,ID_SCANS}_ENABLED` (initially `false`, restored `false`).
  - Campaign-only allowlists (`BROKER_{MEDIA,PRIVATE_DOCS,ID_SCANS}_ALLOWED_{ORGS,USER_IDS}`) were set strictly to `staging-shop-a` / `7a7a09d7-6996-4201-bb26-1aba7c24269f` during testing and unset afterward (`UNSET_ALLOWLISTS_RC: 0`). Final count: `28`.
  - All `5` legacy `R2_*` secrets remain intact.
- **Edge Function deployments & versions (`20` active total):**
  - Initial flags-off deploy: `media-storage` `v=7` (`verify_jwt=true`), `private-documents` `v=1` (`verify_jwt=true`), `id-scans` `v=1` (`verify_jwt=true`); `broker-audit-writer` NOT redeployed (`verify_jwt=false`).
  - Unauthenticated `POST` to all 3 returned `401 UNAUTHORIZED_NO_AUTH_HEADER`.
  - Final active versions (auto-bumped by Supabase on secret/flag updates during Phases A–D, rollback, cleanup, and allowlist unset): `media-storage` `v=14`, `private-documents` `v=8`, `id-scans` `v=8`, `broker-audit-writer` `v=9`.

---

## 3. Worker Temporary Exposure Window & Final Dark State
- **Worker:** `infernal-r2-signing-broker-staging` (`072922a6-762a-409d-a24a-96d61566a576`).
- **Window opened:** `2026-12-26T21:00:15Z` (`enabled=True`, `previews_enabled=False`, `0` custom domains, URL `https://infernal-r2-signing-broker-staging.jakej985.workers.dev`; `/healthz` returned `200 {"status":"ok"}` on attempt 5).
- **Window closed:** `2026-12-26T21:06:08Z` (`~5m 53s` total; `enabled=False`, `previews_enabled=False`, `0` custom domains).
- **Final dark probe:** attempt 2 returned **`HTTP 404 error code: 1042`**.
- **Cloudflare resources preserved:** `5` Worker secrets intact, `NONCE_GUARD` DO namespace `e05005fe7a9e405099e14ebdbdc25904` (`NonceGuardDurableObject`, `use_sqlite: True`), `infernal-bootstrap` unchanged (`15d0ff28`, `2026-12-26T19:36:58.036276Z`).

---

## 4. Synthetic Client & Baseline
- **Synthetic client created via RLS (`SHOP_A_ADMIN_JWT`, zero bypass):**
  - UUID: `c203fb9a-1b6f-4a30-af58-ebe8abafe7b2` (`org_id='staging-shop-a'`, `first_name='B220LR'`, `last_name='Synthetic'`, `email='synthetic-b220lr@infernal-staging.invalid'`).
  - Cross-tenant read (`SHOP_B_ADMIN_JWT`): `status=200`, `rows=0`.
- **Cleanup note:** All 6 FKs referencing `public.clients` (`appointments`, `client_documents`, `client_id_scans`, `communications`, `document_upload_sessions`, `id_scan_upload_sessions`) enforce `ON DELETE RESTRICT` (`confdeltype='r'`) per D5/D6 compliance retention. Synthetic client `c203fb9a-1b6f-4a30-af58-ebe8abafe7b2` was **soft-deleted** (`is_deleted=true`), preserving tombstones and audit history without bypassing FKs.

---

## 5. Hosted E2E Results (All Phases)

### Legacy Storage Pre-Test (All Flags OFF)
- `storage-status`: `HTTP 200`, `used=122616, reserved=0, configured=True`.
- `list-media`: `count=1` (C1 `19c2f0ee-7288-4142-829b-c2072439fd11`); signed legacy R2 SigV4 read `200`, `111078B`, SHA-256 prefix `51d7eab371c9e7c2`.
- Legacy synthetic WebP upload → PUT (`r2.cloudflarestorage.com`) → finalize → download (`sha_ok=True`) → delete (`released=60`): **all `200`**.
- `private-documents` & `id-scans` with flags OFF: both failed closed `503 provider_unavailable` (zero fallback to `R2_*` media bucket).

### Phase A — Media Only (`BROKER_MEDIA_ENABLED=true`, allowlisted `staging-shop-a` / `admin-a`)
- Reservation: `used=122616, reserved=60` (`30B + 30B`).
- Capability PUT original: `200` (`ACAO=https://infernal-web-git-nightly-m3tal-creates.vercel.app`); single-use replay: **`409 capability_replayed`**; bad Origin on thumbnail PUT: **`403 origin_forbidden`**; valid thumbnail PUT: `200`.
- Finalize: `200` (`mediaId=5f65c82c-8c1b-436f-b920-4e0a7b8361cd`, `total=60`).
- Idempotent retry (`b220lr-broker-media-001`): `200`, `alreadyUploaded=True`, same `mediaId`.
- Quota post-finalize: `used=122676, reserved=0` (`delta=60`).
- Capability GET: `200`, `sha_ok=True`, `nosniff`, `Referrer-Policy: no-referrer`, exact `ACAO`.
- Pre-existing C1 read through broker: `200`, `111078B`, SHA-256 prefix `51d7eab371c9e7c2`.
- Security: no-JWT `401`, invalid-JWT `401`, client `organizationId` override `400 forbidden_field`, cross-tenant download `404 media_not_found`, bad Origin on Edge Function `403 origin_forbidden`, **`staging-shop-b` remained on legacy SigV4** (`shop_b_stays_legacy=True`), `private-documents` & `id-scans` still `503 provider_unavailable`.

### Phase B — Private Documents (`BROKER_PRIVATE_DOCS_ENABLED=true`, PDF OFF per D9)
- **PDF rejection:** `415 pdf_disabled` (`ALLOW_PRIVATE_DOC_PDF=false` and `PRIVATE_DOCS_ALLOW_PDF` unset preserved).
- **Synthetic JPEG (`160B`, `f38a3ff1-974d-4323-a3c3-9a12743a464f`), PNG (`69B`, `b077ac05-272c-4398-88a0-d411cb04f4b8`), WebP (`30B`, `d6f5f7ff-57d0-4f97-aa9d-264a7338a079`):** all `put=200`, `fin=200`, `idem=200/alreadyUploaded=True`, `dl=200`, `get=200`, exact byte counts, `sha_ok=True`, `Content-Disposition: attachment`, `Cache-Control: no-store, private, max-age=0`, `nosniff`.
- Security: `list-documents` `count=3` (`redacted=True`: zero `objectKey`/`providerId`/`bucketKey`/`WORKER_URL`), `artist` `403`, `staging-shop-b` download `404 document_not_found` & list `404 client_not_found`, `id-scans` still `503 provider_unavailable`.
- Quota: `122676 → 122935` (`delta=259`, exact match to `160+69+30`), `reserved=0`.

### Phase C — ID Scans (`BROKER_ID_SCANS_ENABLED=true`, synthetic dummy bytes only)
- Validation: forbidden `filename` → `400 forbidden_field`; `application/pdf` → `415 unsupported_media_type`.
- Lifecycle (`18b6eb68-8b39-4434-9ede-78d11b35ec3d`, `192B`): `put=200`, single-use replay **`409 capability_replayed`**, `fin=200`, `idem=200/alreadyUploaded=True`, `dl=200`, `get=200`, `sha_ok=True`, `Content-Disposition: attachment; filename="id-scan-front.jpg"`, `Cache-Control: no-store, private, max-age=0`, `nosniff`, `Referrer-Policy: no-referrer`.
- **Real 60s expiry verified:** waited `41s` to past `exp`, re-requested same capability URL → **`HTTP 401 capability_token_expired`**.
- Security: `list-id-scans` `count=1` (`redacted=True`), `artist` `403/403/403` (list/download/upload), `staging-shop-b` download `404 id_scan_not_found`, delete `404 id_scan_not_found`, list `404 client_not_found`.

### Phase D — Combined Operation
- Simultaneous reads across all 3 broker-backed data classes (`media=200`, `doc=200`, `id=200`, `all_broker=True`).
- `staging-shop-b` remained excluded from broker routing (`shop_b_legacy=True`).
- Quota: `122935 → 123127` (`delta=192`, exact total delta `60 + 259 + 192 = 511B`), `reserved=0`.

### Flutter Web Interactive Browser Check (Section 11)
- **`NOT TESTED`** interactively: staging `ALLOWED_ORIGINS` strictly permits only `https://infernal-web-git-nightly-m3tal-creates.vercel.app` (no `localhost` origin), so a local Flutter Web dev server would be CORS-blocked (`403 origin_forbidden`) by design without weakening staging CORS policy. Full Flutter analyze (`No issues found!`) and test suite (`255/255`) passed in B2.20L ([stage-b2-111](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-111-v14-flutter-broker-storage-integration.md)).

---

## 6. Rollback Evidence (All 3 Flags Set `false`)
- `media-storage` immediately returned legacy R2 SigV4 URLs on attempt 1; full legacy upload → finalize → download (`sha_ok=True`) → delete passed (`200`).
- Campaign media object `5f65c82c-8c1b-436f-b920-4e0a7b8361cd` (`30B`) and pre-existing C1 (`111078B`) both remained readable via legacy R2 SigV4 (same `infernal-media-staging` bucket).
- Cross-tenant `staging-shop-b` download remained `404`.
- `private-documents` and `id-scans` failed closed (`503 provider_unavailable`, zero unsafe fallback to `R2_*` media bucket).
- *(Note: broker-pinned `r2_*_broker*` read-after-flag-off was proven locally in B2.20L `broker_routing_test.ts`; staging uses default `bucket_key`s without inserting extra `storage_providers` rows.)*

---

## 7. Cleanup, Audit Totals & Baseline Comparison

| Resource | Pre-Test Baseline | Post-Cleanup Final | Notes |
|---|---:|---:|---|
| `media_objects` | `2` | **`2`** | Exact match (`5f65c82c-...` deleted, `released=60`) |
| `media_upload_sessions` | `2` | `7` | `+5` historical test sessions (none active) |
| `client_documents` (total / active) | `0` / `0` | `3` / **`0`** | 3 deleted tombstones (`released=160+69+30=259`) |
| `client_id_scans` (total / active) | `0` / `0` | `1` / **`0`** | 1 deleted tombstone (`released=192`) |
| `clients` (total / active) | `0` / `0` | `1` / **`0`** | `c203fb9a-...` soft-deleted (`is_deleted=true`; `ON DELETE RESTRICT`) |
| `staging-shop-a` used / reserved | `122616` / `0` | **`122616` / `0`** | Exact match to byte |
| `staging-shop-b` used / reserved | `6030` / `0` | **`6030` / `0`** | Untouched |
| `infernal-media-staging` R2 | `4` objects | **`4` objects** | `matches_baseline=True` |
| `infernal-docs-staging` R2 | `0` objects | **`0` objects** | `matches_baseline=True` |
| `infernal-id-scans-staging` R2 | `0` objects | **`0` objects** | `matches_baseline=True` |
| `storage_audit_logs` | `12` | `34` | Append-only |
| `document_audit_logs` | `0` | `19` | Append-only |
| `id_scan_audit_logs` | `0` | `11` | Append-only |
| `broker_audit_logs` | `64` | `143` | Append-only; verified `prepared`/`completed` pairs for `id_scan`, `409 capability_replayed`, isolated `media-storage`/`private-documents`/`id-scans` services |

*(Pre-cleanup R2 snapshot confirmed exact campaign objects only: `infernal-media-staging=6`, `infernal-docs-staging=3`, `infernal-id-scans-staging=1`.)*

---

## 8. Remaining Blockers Before Production
1. Permanent staging Worker custom domain/route (currently dark; `workers_dev=false`, `0` custom domains).
2. Interactive Flutter Web E2E against a deployed staging preview origin matching `ALLOWED_ORIGINS` (or dedicated local-dev staging CORS configuration).
3. Dedicated non-content reconciliation service identity for broker-backed `media-storage` `admin-reconcile` (currently skipped safely for `su`).
4. Removal of legacy `R2_*` staging secrets only after agreed soak window & separate approval (Stage F / B2.84).
5. Pre-existing non-B2.20L-R gates: `[functions.broker-audit-writer]` in `supabase/config.toml`, B2.20K open items (RSS telemetry, single POP `SEA`, transient Run 1 `id_head`, live DO fault/alarm), `pg_net 0.20.4` `PUBLIC` grants (production gate), Track D SMTP sandbox, and Google OAuth (`auth-google` v4).
