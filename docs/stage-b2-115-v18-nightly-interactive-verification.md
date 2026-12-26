# Stage B2.115 (V-18) — Nightly Interactive Verification & Stabilization (B2.20O)

**Date:** 2026-12-26 (UTC)  
**Verdict:** **PARTIAL** — Core broker-backed storage, legacy fallback, tenant/role isolation, CORS, offline/lost-finalize recovery, worker-dark fail-closed behavior, UI route rendering, and full local regression suites passed on the live `nightly` preview and staging environment; interactive file-picker click-through inside `ClientDetailsPage` (`PrivateDocumentsSection` / `IdScansSection` dialogs), shared-staging R2/audit-writer fault injection, and `vercel.json` security headers remain open before `rc`/`main`/production promotion.

---

## 1. Environment & Deployment Identity

- **Nightly preview URL:** `https://infernal-web-git-nightly-m3tal-creates.vercel.app`
- **Active Vercel alias target:** `dpl_HgMQXgMmq3LF3XybRGV9jp9RidbH` (`READY`, `target=null`, `infernal-4zumth8ii-m3tal-creates.vercel.app`, `githubCommitRef=nightly`, `githubCommitSha=17d0e230612a2544399e49b519d0b0e44cf1980a` — merge of PR #175 docs on top of PR #174 Flutter `afe14fe` & PR #173 backend `df74543`).
- **Compiled web bundle check:** `BUNDLE_LEN=4799263`, staging ref `lciosyezfsmbyyxhbonn` present (`True`), prod ref `nmrnbwnyivxktbjukspu` absent (`False`), private-docs / ID-scans / media feature modules present (`True`).
- **Staging Supabase:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`, PostgreSQL `17.12.0.010`, `pg_net 0.20.4`).
- **Staging Cloudflare Worker:** `infernal-r2-signing-broker-staging` (code version `951f5e94-52d0-4524-b39f-8d3fa7a771a1`, temporarily exposed with `workers.dev` `enabled=true, previews_enabled=false`, restored dark at end).
- **Staging R2 buckets:** `infernal-media-staging`, `infernal-docs-staging`, `infernal-id-scans-staging`.
- **Browser runtime:** Headless Google Chrome (`159.0.8154.112`) via Playwright (`1.66.0`), **zero** `--disable-web-security` flags, **zero** CORS bypass.
- **Asset serving method:** Same-origin `GET https://infernal-web-git-nightly-m3tal-creates.vercel.app/**` proxied via `vc curl` to satisfy Vercel SSO protection while preserving exact `window.location.origin`; **all** `*.supabase.co` and `*.workers.dev` requests went directly from real Chromium (except the single deliberate `finalize-upload` response-abort test).
- **Worktrees:**
  - Feature worktree: `/home/m3tal/apps/infernal-web-private-docs` (`docs/b2-readiness-and-audit-trail` @ `59064d2e72080145ea5c70757e6d2b10ff24c642`, only `?? deno.lock` pre-existing untracked; zero code commits needed).
  - Primary worktree: `/home/m3tal/apps/infernal-web` (untouched).
  - Checkpoint worktree: `/home/m3tal/apps/infernal-web-checkpoint` (untouched).
- **Production (`nmrnbwnyivxktbjukspu`, `infernal-media`, `inkandsteel.xyz` DNS, prod Vercel):** NOT accessed or modified. `rc` and `main` unchanged.

> [!NOTE]
> `vc curl` automatically created one Vercel **Protection Bypass for Automation** entry on project `prj_CPzxnhtff8rSvBYPoj8ZZBk1NtaR` (secret never printed or read; SSO Protection remained `all_except_custom_domains`). Operators should review and revoke it in Vercel Settings → Deployment Protection if no longer needed.

---

## 2. Session Minting & Credential Hygiene

- Dedicated staging sessions were minted via `generate_link(type="magiclink")` + `/auth/v1/verify` (zero password resets, zero emails sent) into `/dev/shm/b220o-sessions.json` (`0600`):
  - `SHOP_A_ADMIN` (`7a7a09d7-6996-4201-bb26-1aba7c24269f`, `staging-shop-a`, `admin`)
  - `SHOP_A_ARTIST` (`6d257573-c649-466b-9596-64eaf5be09bb`, `staging-shop-a`, `artist`)
  - `SHOP_B_ADMIN` (`d33ad9bf-4555-4530-a0f9-f32b42afaf4e`, `staging-shop-b`, `admin`)
- All `/dev/shm/b220o-*` files were shredded (`shred -u`) and removed after verification (`SHM_CLEAN`).
- Untouched accounts verified unchanged (`updated_at` identical pre- and post-campaign):
  - `admin.ink.steel@gmail.com`: `2026-12-26T19:50:25.038796+00:00`
  - `staging-platform-admin@infernal-staging.invalid`: `2026-12-25T04:53:09.966843+00:00`
  - `staging-shop-artist-b@infernal-staging.invalid`: `2026-12-25T08:04:08.709748+00:00`

---

## 3. Verification Matrix (Honest UI vs Browser-Origin vs Wire vs Local)

### 3.1 Real Compiled Flutter Web UI Checks (Chromium Screenshots)

| Check | Method | Result | Evidence |
|---|---|---|---|
| Dashboard bootstrap (`/home`) | Real Chromium UI | **PASS** | Rendered Ink & Steel admin dashboard (`Home`, `Calendar`, `Contacts`, `Quotes`, `Documents`, `Settings`, `Stats`, `Tools`, `Media`); zero fatal console/page errors. |
| Documents route (`/documents`) | Real Chromium UI | **PASS** | Rendered `DOCUMENTS` screen with filter chips (`All`, `Consent Form`, `Waiver`, `Aftercare Form`, `Intake Form`, `Custom`) and `"Upload documents or ID scans from a client profile"`. |
| Media route (`/media`) | Real Chromium UI | **PASS** | Rendered quota card (`119.7 KB of 5 GB`, `0%`, `0 B`, `1`, `Cloudflare R2`) and live thumbnail for existing C1 (`cabin front.png`) loaded through the active broker. |
| Artist UI route guard (`/documents` → `/home`) | Real Chromium UI | **PASS** | `SHOP_A_ARTIST` redirected from `/documents` to `/home`; `DOCUMENTS` quick-action tile hidden; dashboard showed `1 Active Clients` synced. |
| Direct UUID `/contacts/<uuid>` | Real Chromium UI | **By Design** | Rendered `Invalid ID` because `ClientDetailsPage` parses local Drift integer IDs (`int.tryParse(clientId)` in `client_details_page.dart:24`). |
| Synced `ClientDetailsPage` click-through (`PrivateDocumentsSection` / `IdScansSection` dialogs) | Real Chromium UI | **NOT COMPLETED** | `SHOP_A_ADMIN` injected-session context showed `0 Active Clients` after 16s wait on `/home` and `"No clients found."` on `/contacts`, so semantics/row click-through into `ClientDetailsPage` sections could not be completed automatically (coordinate click in spot-check hit `/calendar`). See Finding #2 below. |

### 3.2 Real-Chromium Browser-Origin `fetch()` & Wire-Level E2E Matrix

*(Run from exact origin `https://infernal-web-git-nightly-m3tal-creates.vercel.app` during bounded temporary allowlist window strictly scoped to `staging-shop-a` / `7a7a09d7-6996-4201-bb26-1aba7c24269f`.)*

| Area | Check | Result | Key Evidence |
|---|---|---|---|
| **CORS** | Edge bad Origin (`https://evil.example.invalid`) | **PASS** | `403 origin_forbidden` |
| **CORS** | Worker `OPTIONS /v1/cap/put` & `/v1/cap/get` (`NIGHTLY` vs `EVIL`) | **PASS** | `NIGHTLY` → `200` (`ACAO=https://infernal-web-git-nightly-m3tal-creates.vercel.app`); `EVIL` → `403` (`ACAO=None`) |
| **Private docs** | JPEG / PNG / WebP `request-upload` → browser `PUT` → `finalize-upload` | **PASS** | All 3 routed to `infernal-r2-signing-broker-staging.jakej985.workers.dev`; `200` / `200` / `200` |
| **Private docs** | Duplicate `idempotencyKey` | **PASS** | All 3 returned `200`, `alreadyUploaded: true`, same `documentId` |
| **Private docs** | `get-download-url` + browser `GET` + SHA-256 | **PASS** | `ttlSec=119`, `shaMatch: true`, `Cache-Control: no-store, private, max-age=0` |
| **Private docs** | Wire `GET` security headers | **PASS** | `Content-Disposition: attachment`, `X-Content-Type-Options: nosniff`, `Cache-Control: no-store, private, max-age=0`, `Referrer-Policy: no-referrer`, `Cross-Origin-Resource-Policy: same-site`, `ACAO=https://infernal-web-git-nightly-m3tal-creates.vercel.app` |
| **Private docs** | PDF rejection | **PASS** | `415 pdf_disabled` |
| **Private docs** | Metadata listing redaction | **PASS** | `200`, `count=6`, zero `objectKey`/`providerId`/`bucketKey`/Worker URLs/`X-Amz-Signature` |
| **Offline / Retry** | Simulated lost `finalize-upload` response after server `200` commit | **PASS** | Server committed `200`, browser saw `TypeError` (`ERR_CONNECTION_RESET`), retry with same `idempotencyKey` returned `200`, `sameDocId: true`, `alreadyUploaded: true` |
| **Offline / Retry** | `context.setOffline(true)` → reconnect | **PASS** | Offline failed cleanly (`TypeError` / `ERR_INTERNET_DISCONNECTED`), online recovered `200` |
| **Browser storage** | `localStorage` / `sessionStorage` / `IndexedDB` leak scan | **PASS** | `lsLeaks=[]`, `ssLeaks=[]`, `idbLeaks=[]` (zero persisted capability tokens/URLs or ID-scan payloads; `idbDbs=["infernal_media_upload_queue"]`) |
| **ID scans** | Dummy JPEG `request-upload` → browser `PUT` → `finalize-upload` | **PASS** | Broker host, `200` / `200` / `200` |
| **ID scans** | Listing redaction (omits filenames too) | **PASS** | `200`, `count=1`, `leakDetected: false` (including `originalFilename`) |
| **ID scans** | `get-download-url` + browser `GET` + SHA-256 + wire headers | **PASS** | `ttlSec=59`, `shaMatch: true`; wire `Content-Disposition: attachment; filename="id-scan-front.jpg"`, `nosniff`, `no-store, private, max-age=0`, `no-referrer`, `CORP: same-site`, `ACAO=nightly` |
| **ID scans** | Single-use `PUT` replay | **PASS** | First `PUT` `200` (`ACAO=nightly`); second `PUT` **`409 capability_replayed`** (logged in `broker_audit_logs`) |
| **ID scans** | `GET` replay within 60s TTL | **By Design** | Returns `200`; `broker.ts:11,1498-1519` enforces single-use `jti` on `PUT` only so viewers can retry/refresh within the 60s TTL |
| **ID scans** | Real 60s expiry | **PASS** | After `64s` wait, `GET` returned **`401 capability_token_expired`** |
| **ID scans** | Tampered capability signature | **PASS** | **`401 invalid_capability_signature`** |
| **ID scans** | PDF / HEIC / forbidden `originalFilename` | **PASS** | PDF `415 unsupported_media_type`, HEIC `415 unsupported_media_type`, `originalFilename` `400 forbidden_field` |
| **ID scans** | Legal hold blocks delete until cleared | **PASS** | `holdOn=200`, `delHeld=409 legal_hold_active`, `holdOff=200` |
| **Media (broker)** | Existing C1 read (`19c2f0ee-...`) | **PASS** | `200`, broker host, `11538B` thumbnail read |
| **Media (broker)** | Upload → PUT orig/thumb → finalize → download orig/thumb (SHA-256) → delete | **PASS** | `putOrig=200`, `putThumb=200`, `fin=200`, `origShaOk=true`, `thumbShaOk=true`, `del=200` |
| **Isolation** | No JWT / bad JWT / forged `organizationId` | **PASS** | `401` / `401` / `400` |
| **Isolation** | `SHOP_A_ARTIST` (`list-docs`, `list-id-scans`, `request-upload` id-scan) | **PASS** | `[403, 403, 403]` |
| **Isolation** | `SHOP_B_ADMIN` cross-org (`list-docs`, `dl-doc`, `list-id-scans`, `dl-id-scan`, `del-id-scan`) | **PASS** | `[404, 404, 404, 404, 404]` |
| **Isolation** | `SHOP_B_ADMIN` stays on legacy SigV4 while only Shop A admin allowlisted | **PASS** | `ed2576400ca84224f92d2ef3fbea5a19.r2.cloudflarestorage.com` |
| **Fail-closed** | Worker dark (`404 code 1042`) while broker flags remain ON | **PASS** | `id-scans` `503 provider_unavailable`, `private-documents` `503 provider_unavailable` (zero fallback to legacy `R2_*`) |
| **Fail-closed** | Flags OFF (`request-upload` vs metadata-only `list-*`) | **PASS** | `request-upload` → `503 provider_unavailable` on both; `list-documents` & `list-id-scans` → `200` (metadata-only DB query) |
| **Media (legacy)** | Rollback C1 read + upload/PUT/finalize/download(`variant: original` & `thumbnail`)/delete | **PASS** | `host_is_r2=true`, `fin=200`, `origStatus=200`, `origShaOk=true`, `thumbStatus=200`, `thumbShaOk=true`, `del=200` |
| **Console errors** | Unprompted runtime/page errors in Chromium | **PASS** | `[]` (`pageErrors=[]`; only the two deliberate fault-test errors `ERR_CONNECTION_RESET` and `ERR_INTERNET_DISCONNECTED`) |

### 3.3 Local Regression Suites (Fresh Run)

| Suite | Result |
|---|---|
| `app`: `flutter analyze` | **PASS** (clean) |
| `app`: `flutter test` | **PASS** (`255/255`) |
| `deno check` (8 Edge + 4 Worker entrypoints, `--no-lock --node-modules-dir=none`) | **PASS** |
| `deno test` `report-crash/alerts_test.ts` | **PASS** (`17/17`) |
| `deno test` `media-storage/` | **PASS** (`65/65`) |
| `deno test` `shared/storage/`, `private-documents/`, `id-scans/`, `broker-audit-writer/` | **PASS** (`26/26`) |
| `deno test` `workers/r2-signing-broker/src/` | **PASS** (`24/24`) |
| `node --test scripts/v12-broker-preflight_test.mjs` | **PASS** (`5/5`) |

---

## 4. Findings & Observations (No Code Defects Blocking Nightly; Hardening Items Noted)

1. **Test-harness clarifications (Run 1 → Run 2 → spot-check):**
   - `get-download-url` returns `url` (not `downloadUrl`) and `expiresAt` (not `expiresIn`).
   - `media-storage` `get-download-url` defaults `variant` to `"thumbnail"` when omitted (`media-storage/handler.ts:1047`).
   - `broker.ts:1498-1519` enforces single-use `409 capability_replayed` on `PUT` only; `GET` remains reusable for its 60s TTL.
   - `doc_*` / `id_scan` `Content-Disposition` and `X-Content-Type-Options` returned `null` to JS `fetch()` only because `Access-Control-Expose-Headers` is not set in `broker.ts:1423-1428`; wire-level responses confirmed all security headers are sent. (Optional enhancement: expose `Content-Disposition` if browser JS ever reads filenames from response headers.)
2. **Observation — Injected-session `Active Clients` count timing (Low / Investigate):**
   - On a fresh headless context with `localStorage['sb-lciosyezfsmbyyxhbonn-auth-token']` injected before boot, `SHOP_A_ADMIN` showed `0 Active Clients` after 16s on `/home` (`"No clients found."` on `/contacts`), whereas `SHOP_A_ARTIST` redirected from `/documents` → `/home` showed `1 Active Clients` (same RLS policy `is_shop_member(org_id)`). Worth verifying manually in a real signed-in browser session on `nightly`.
3. **Security Hardening — `vercel.json` lacks HTTP security headers (Medium for Prod Gate):**
   - `vercel.json` only defines SPA rewrites; `/` returned no `Content-Security-Policy`, `X-Frame-Options`, `X-Content-Type-Options`, or `Referrer-Policy` headers (HSTS was present from Vercel edge). Add baseline security headers before `rc`/`main`/production promotion.
4. **Known Pre-Existing Blockers (Unchanged):**
   - Shared-staging R2 / audit-writer outage fault injection was not executed against live staging (covered by local unit/mock tests).
   - `pg_net 0.20.4` `supabase_admin`-owned `PUBLIC` grants remain an accepted staging-only residual risk and a **production gate**.
   - Permanent staging Worker HTTPS endpoint / route (currently dark `workers.dev` toggled only for bounded tests).
   - Google OAuth & SMTP sandbox Track D remain separate gated workstreams.

---

## 5. Final Staging State & Cleanup Verification

| Resource | Pre-B2.20O Baseline | Post-B2.20O State | Match |
|---|---|---|---|
| `staging-shop-a` quota | `used=122616`, `reserved=0` | `used=122616`, `reserved=0` | **EXACT** |
| `staging-shop-b` quota | `used=6030`, `reserved=0` | `used=6030`, `reserved=0` | **EXACT** |
| `public.media_objects` | `2` | `2` | **EXACT** |
| `public.media_upload_sessions` | `14` | `18` (+4 synthetic completed/deleted sessions) | Append-only history |
| Active `client_documents` | `0` (`total=4`) | `0` (`total=12`, +8 soft-deleted synthetic docs) | **EXACT active** |
| Active `client_id_scans` | `0` (`total=2`) | `0` (`total=4`, +2 soft-deleted synthetic scans) | **EXACT active** |
| Active `clients` | `0` (`total=2`) | `0` (`total=3`, +1 soft-deleted synthetic client `8555faba-...`) | **EXACT active** |
| `infernal-media-staging` R2 | `4` objects | `4` objects | **EXACT** |
| `infernal-docs-staging` R2 | `0` objects | `0` objects | **EXACT** |
| `infernal-id-scans-staging` R2 | `0` objects | `0` objects | **EXACT** |
| Supabase secrets | `30` (`BROKER_ALLOWED=[]`, 5 legacy `R2_*`) | `30` (`BROKER_ALLOWED=[]`, 5 legacy `R2_*`) | **EXACT** |
| Worker `workers.dev` | Disabled (`404 error code: 1042`) | Disabled (`404 error code: 1042`) | **EXACT** |
| `storage_audit_logs` | `59` | `92` (+33) | Append-only |
| `document_audit_logs` | `27` | `97` (+70) | Append-only |
| `id_scan_audit_logs` | `18` | `41` (+23) | Append-only |
| `broker_audit_logs` | `290` | `454` (+164; includes `cap_put` `409 capability_replayed` ×3) | Append-only |
| Untouched auth accounts | Exact timestamps | Identical timestamps | **EXACT** |

---

## 6. Required Next Actions (Before `rc` / `main` / Production)

1. Perform a short manual interactive sign-in test on `nightly` (with bounded temporary staging broker window) to exercise file-picker upload, in-dialog view, and delete inside `PrivateDocumentsSection` & `IdScansSection` on a synced client profile, and confirm `Active Clients` count sync timing for `admin`.
2. Add HTTP security headers (CSP, `X-Frame-Options`, `X-Content-Type-Options`, `Referrer-Policy`) to `vercel.json` in a feature PR targeting `nightly`.
3. Optionally review/revoke the Vercel Protection Bypass for Automation entry created by `vc curl`.
4. Resolve pre-existing production gates (`pg_net 0.20.4` `PUBLIC` grants, permanent Worker HTTPS route, Google OAuth / SMTP Track D) before authorizing any `rc`, `main`, or production change.
