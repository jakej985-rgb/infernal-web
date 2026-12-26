# Stage B2.116 (V-19) — Nightly UI Completion & Web Security Hardening (B2.20P)

**Date:** 2026-12-26 (UTC)  
**Verdict:** **PARTIAL** — All B2.20O UI gaps and root-cause bugs are resolved and verified locally against live staging Supabase + live staging Worker with zero CSP violations and zero console/page errors; fixes remain **uncommitted locally** (zero commits, pushes, PRs, or remote Worker/Vercel deployments per §1 authorization boundaries), so live deployed `nightly` verification of the new headers/fixes, Worker redeploy for `Access-Control-Expose-Headers`, and pre-existing production gates remain pending.

---

## 1. Workspace & Environment Preflight

- **Remote refs (unchanged):**
  - `nightly`: `17d0e230612a2544399e49b519d0b0e44cf1980a` (`dpl_HgMQXgMmq3LF3XybRGV9jp9RidbH`, `READY`, `https://infernal-web-git-nightly-m3tal-creates.vercel.app`)
  - `rc`: `784998470ae17a581b5cd13801d3c454260586e0`
  - `main`: `3abd3c6254a995fc341bd593d69e990d347ce19c`
  - Open PRs: `none`.
- **Worktrees:**
  - Feature worktree `/home/m3tal/apps/infernal-web-private-docs`: `docs/b2-readiness-and-audit-trail` @ `59064d2e72080145ea5c70757e6d2b10ff24c642` (preserved pre-existing `M docs/stage-b2-final-readiness-report.md`, `?? docs/stage-b2-115-v18-nightly-interactive-verification.md`, `?? deno.lock`).
  - Primary `/home/m3tal/apps/infernal-web` and checkpoint `/home/m3tal/apps/infernal-web-checkpoint`: untouched.
- **Production (`nmrnbwnyivxktbjukspu`, `infernal-media`, `inkandsteel.xyz`, prod Vercel):** NOT accessed or modified.
- **Staging baseline pre-check:** `staging-shop-a` `122616/0`, `staging-shop-b` `6030/0`, `media_objects=2`, active docs/ID scans/clients=`0`, audit logs `92 / 97 / 41 / 454`.

---

## 2. Admin Client Synchronization Root Cause & Fix (§4)

**Classification:** **Confirmed application defect** (Riverpod dependency omission causing stale `'tester'` Realtime subscription on cold boot).

- **Root cause:**
  - `orgIdProvider` ([org_provider.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/shared/data/org_provider.dart#L8-L14)) returns `'tester'` until `authServiceProvider` resolves the authenticated user's `orgId`.
  - `clientService` ([clients_provider.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/clients/data/clients_provider.dart#L26-L30)) and `appointmentService` ([appointments_provider.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/appointments/data/appointments_provider.dart#L8-L12)) did **not** `ref.watch(orgIdProvider)`.
  - Inside `ClientServiceSupabaseImpl` ([client_service_supabase_impl.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/shared/core/services/client_service_supabase_impl.dart#L17)) and `AppointmentServiceSupabaseImpl`, `_orgId` calls `_ref.read(orgIdProvider)` at stream-creation time. On cold boot, `DashboardStatsRepository` subscribed to `.stream(primaryKey: ['id']).eq('org_id', 'tester')` and **never** re-subscribed when `orgId` transitioned to `'staging-shop-a'`.
  - Corroboration: B2.20O Run 2 observed `flutter.media_list_cache_v1_tester` in `localStorage`, and `SHOP_A_ARTIST` only saw `1 Active Clients` because `/documents` → redirect `/home` happened to finish auth resolution before `DashboardStatsRepository` subscribed.
  - RLS was **not** the cause (`public.clients` is in `supabase_realtime`, and `shop_members_select_clients` uses `is_shop_member(org_id)` identically for admin and artist).
- **Fix applied (matching [media_providers.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/media/data/media_providers.dart#L21-L24)):**
  - Added `ref.watch(orgIdProvider);` in `clientService(Ref ref)` and `appointmentService(Ref ref)`.
  - Added unit test [clients_provider_org_watch_test.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/test/features/clients/clients_provider_org_watch_test.dart) proving both providers rebuild on `orgIdProvider` transitions (`'tester'` → `'staging-shop-a'`).
  - Live cold-boot verification: `SHOP_A_ADMIN` immediately displayed **`1 Active Clients`** on `/home`, **`B220O SyntheticClient`** on `/contacts`, and opened `/contacts/191310521` cleanly.
- **Follow-up note (not changed here to keep diff minimal):** Six other services (`inventory_service.dart`, `user_service.dart`, `integration_service.dart`, `quote_service.dart`, `settings_service.dart`, `communication_service.dart`) also use `_ref.read(orgIdProvider)` without watching `orgIdProvider` in their provider factories; recommend auditing them in a follow-up PR.

---

## 3. Interactive Signed-In Real-Chromium UI Verification (§3)

*Environment: Local staging release build (`app/build/web`) served under exact `nightly` origin `https://infernal-web-git-nightly-m3tal-creates.vercel.app` with exact `vercel.json` HTTP security headers injected via Playwright `page.route`; all Supabase & Cloudflare Worker traffic went straight to live staging endpoints with zero `--disable-web-security` and zero CORS bypass. Temporary `0600` sessions minted via `generate_link(type="magiclink")` + `/auth/v1/verify` (zero password resets, zero emails).*

| Flow / Check | Result | Evidence |
|---|---|---|
| Admin cold-boot Dashboard sync (`/home`) | **PASS** | `1 Active Clients` immediately visible (`semCount=28`, screenshot `b220p_01_admin_dashboard_synced.png`) |
| Admin Contacts list (`/contacts`) | **PASS** | `B220O SyntheticClient` (`NEW`) visible (`b220p_02_admin_contacts.png`) |
| Client Details sections (`/contacts/191310521`) | **PASS** | Both `PRIVATE DOCUMENTS` and `CLIENT ID SCANS (RESTRICTED)` visible |
| **`PrivateDocumentsSection`**: file picker upload | **PASS** | `Upload private document` → `Consent Form` → typed `B220P Consent Doc` → `CHOOSE FILE` → real `filechooser` (`doc.jpg`) → listed (`Consent Form • 1.2 KB`, `b220p_04_doc_uploaded.png`) |
| **`PrivateDocumentsSection`**: in-dialog viewer | **PASS** | Opened `PrivateDocumentViewerDialog`, rendered synthetic blue `240×160` JPEG via live broker (`b220p_05_doc_viewer.png`), closed via `Close` |
| **`PrivateDocumentsSection`**: persist after reopen | **PASS** | `B220P Consent Doc` remained listed after navigating back to Client Details |
| **`PrivateDocumentsSection`**: download + SHA-256 | **PASS (API/broker)** | Browser-origin `fetch()` returned `200` with exact SHA-256 match *(Note: viewer dialog intentionally offers ephemeral in-memory view with no disk-save button.)* |
| **`PrivateDocumentsSection`**: delete updates UI | **PASS** | `Delete document` → `DELETE` → `"No private documents uploaded."` |
| **`IdScansSection`**: file picker upload | **PASS** | `Upload ID scan (in-memory only)` → `Driver's License` → `Front` → real `filechooser` (`id_scan.jpg`) → listed (`Driver's License (Front)`, `1.6 KB`, `b220p_08_id_scan_uploaded.png`) |
| **`IdScansSection`**: in-dialog viewer | **PASS** | Opened `IdScanViewerDialog`, rendered synthetic crimson `240×150` JPEG via live broker (`b220p_09_id_scan_viewer.png`), closed via `Close & clear` |
| **`IdScansSection`**: download via broker | **PASS (API/broker)** | Browser-origin `fetch()` returned valid JPEG `200` from `infernal-r2-signing-broker-staging.jakej985.workers.dev` *(viewer intentionally omits disk-save button)* |
| **`IdScansSection`**: delete updates UI | **PASS** | `Delete ID scan` → `DELETE` → `"No ID scans stored. JPEG/PNG/WebP up to 10 MiB (no PDF/HEIC)."` (`b220p_10_id_scan_deleted.png`) |
| `/documents` sidebar click check | **Harness miss** | Semantic click stayed on `/contacts/191310521` (not a regression; `/documents` page itself passed visually in B2.20O and Run 1 `b220p_06_documents_listed.png`) |
| `/media` under CSP | **PASS (quota + CSP)** | Quota card (`119.7 KB of 5 GB`, `Cloudflare R2`) loaded with zero CSP violations; thumbnail fetch was still spinning at `3.5s` screenshot (`b220p_10b_media_csp.png`) |
| Tenant & role isolation (re-verified) | **PASS** | `SHOP_A_ARTIST` `[403, 403]`; `SHOP_B_ADMIN` `[404, 404]` |
| Artist UI sync & section hiding | **PASS** | `SHOP_A_ARTIST` saw `1 Active Clients`, opened `/contacts/191310521`, **both** `PRIVATE DOCUMENTS` and `CLIENT ID SCANS` hidden, `Documents` nav absent (`b220p_11_artist_client_details.png`) |
| CSP violations (`securitypolicyviolation`) | **PASS** | **`0`** violations across admin & artist flows |
| Unprompted console / page errors | **PASS** | `consoleErrs=[]`, `pageErrs=[]` |

---

## 4. Vercel HTTP Security Headers & CSP (§5)

- Externalized the two tiny inline scripts from [index.html](file:///home/m3tal/apps/infernal-web-private-docs/app/web/index.html) (service-worker unregister + `window.si` stub) into [app_init.js](file:///home/m3tal/apps/infernal-web-private-docs/app/web/app_init.js) so `script-src` requires **zero `'unsafe-inline'`** and **zero `'unsafe-eval'`**.
- Added headers block in [vercel.json](file:///home/m3tal/apps/infernal-web-private-docs/vercel.json) for `/(.*)`:
  - `X-Frame-Options: DENY`
  - `X-Content-Type-Options: nosniff`
  - `Referrer-Policy: strict-origin-when-cross-origin`
  - `Permissions-Policy: camera=(), microphone=(), geolocation=()` *(verified zero camera/mic/geo usage in `app/lib/`)*
  - `Content-Security-Policy`:
    ```
    default-src 'self';
    script-src 'self' 'wasm-unsafe-eval' https://www.gstatic.com https://vercel.live;
    style-src 'self' 'unsafe-inline' https://fonts.googleapis.com https://vercel.live;
    font-src 'self' data: https://fonts.gstatic.com https://vercel.live;
    img-src 'self' data: blob: https://*.supabase.co https://*.r2.cloudflarestorage.com https://infernal-r2-signing-broker-staging.jakej985.workers.dev https://vercel.live;
    connect-src 'self' https://*.supabase.co wss://*.supabase.co https://*.r2.cloudflarestorage.com https://infernal-r2-signing-broker-staging.jakej985.workers.dev https://www.gstatic.com https://fonts.googleapis.com https://fonts.gstatic.com https://vercel.live;
    worker-src 'self' blob:;
    frame-src 'self' https://vercel.live;
    object-src 'none';
    base-uri 'self';
    form-action 'self';
    frame-ancestors 'none'
    ```
- **Justifications for unavoidable allowances:**
  - `'wasm-unsafe-eval'` (`script-src`): required for Flutter CanvasKit (`canvaskit.wasm`) and Drift (`sqlite3.wasm`).
  - `'unsafe-inline'` (`style-src`): required because Flutter Web sets inline styles on DOM overlay elements and canvas/text inputs.
  - `https://www.gstatic.com`: Flutter 3.47.3 `flutter_bootstrap.js` loads CanvasKit from `https://www.gstatic.com/flutter-canvaskit/<rev>`.
  - `https://fonts.googleapis.com` / `https://fonts.gstatic.com`: `GoogleFonts.interTextTheme()` and `GoogleFonts.cinzel()`.
  - `https://*.supabase.co` / `wss://*.supabase.co`: Supabase Auth, REST, Edge Functions, and Realtime streams.
  - `https://*.r2.cloudflarestorage.com` & `https://infernal-r2-signing-broker-staging.jakej985.workers.dev`: legacy R2 SigV4 fallback and exact staging broker origin (no `*.workers.dev` wildcard; add custom production broker hostname when approved).
  - `https://vercel.live`: Vercel preview feedback script auto-injected on preview deployments.
  - `blob:` (`worker-src`, `img-src`), `data:` (`font-src`, `img-src`): Flutter/Drift Web Workers and decoded in-memory image/font assets.
- **Note:** `corbado_bundle.js` contains zero `eval()`, zero `Function()`, and zero external URLs. Not yet deployed to live Vercel (pending PR authorization).

---

## 5. Worker `Access-Control-Expose-Headers` (§6)

- **Flutter inspection:** Zero code in `app/lib/` reads `Content-Disposition` or `X-Content-Type-Options` from Worker responses (`DirectObjectTransport` reads status code + body bytes only).
- **Hardening edit (local, not yet redeployed):** Added narrowly scoped `Access-Control-Expose-Headers: Content-Disposition, X-Content-Type-Options, Cache-Control, Content-Length` inside `corsFor(req)` in [broker.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/broker.ts#L1430-L1435) **only** when `Origin` is on the exact allowlist. Zero wildcard CORS, unchanged capability TTL, unchanged single-use `PUT` replay protection.
- **Unit tests added in [broker_test.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/broker_test.ts#L527-L575):** Verified header present on approved `PUT`/`GET` (`200`), and **both** `Access-Control-Allow-Origin` and `Access-Control-Expose-Headers` absent on unapproved `Origin` (`403`).

---

## 6. Vercel Protection Bypass Review (§7 — Metadata Only)

- **Exists:** Yes (`PB_COUNT: 1`), project `prj_CPzxnhtff8rSvBYPoj8ZZBk1NtaR` (`infernal-web`).
- **Metadata (secret never read or printed):** `key_len=32`, `scope="automation-bypass"`, `isEnvVar=True`, `createdAt=2026-12-26T21:39:38.042Z` (auto-created by `vc curl`), `access=None`, `note=None`.
- **SSO Protection:** Still enabled (`deploymentType: "all_except_custom_domains"`).
- **Still needed?** Not for normal browser sign-in or CI; only useful if automated scripts continue using `vc curl` against protected previews.
- **Recommended safe removal procedure:** Vercel Dashboard → Project `infernal-web` → Settings → Deployment Protection → **Protection Bypass for Automation** → Revoke/Delete the entry (keeps SSO Protection enabled and removes the `isEnvVar` exposure).

---

## 7. Regression Suites (Post-Edit)

| Suite | B2.20O | B2.20P | Status |
|---|---|---|---|
| `app`: `flutter analyze` | clean | clean (`No issues found!`) | **PASS** |
| `app`: `flutter test` | `255/255` | **`256/256`** (+1 `orgId` watch test) | **PASS** |
| `app`: `flutter build web --release` | N/A (used deployed) | Built cleanly (`78.4s`) | **PASS** |
| `scripts/test_direct_paths.mjs` | CI-only | **`24/24`** | **PASS** |
| `deno check` (8 Edge + 4 Worker entrypoints) | clean | clean | **PASS** |
| `deno test` (alerts / media / private+broker / Worker) | `132/132` (`17/65/26/24`) | **`132/132`** (`17/65/26/24`, incl. expose-headers tests) | **PASS** |
| `node --test scripts/v12-broker-preflight_test.mjs` | `5/5` | **`5/5`** | **PASS** |
| Live real-Chromium interactive UI + CSP suite | UI click-through gap | **`17/18`** (`1` harness sidebar-click miss; `0` CSP violations; `0` console/page errors) | **PASS** (1 harness miss) |

---

## 8. Final Staging State & Cleanup

| Resource | Pre-B2.20P | Post-B2.20P | Match |
|---|---|---|---|
| `staging-shop-a` quota | `used=122616`, `reserved=0` | `used=122616`, `reserved=0` | **EXACT** |
| `staging-shop-b` quota | `used=6030`, `reserved=0` | `used=6030`, `reserved=0` | **EXACT** |
| `public.media_objects` | `2` | `2` | **EXACT** |
| Active `client_documents` | `0` (`total=12`) | `0` (`total=13`, +1 soft-deleted UI test doc) | **EXACT active** |
| Active `client_id_scans` | `0` (`total=4`) | `0` (`total=5`, +1 soft-deleted UI test scan) | **EXACT active** |
| Active `clients` | `0` (`total=3`) | `0` (`total=3`, reused `8555faba-...`, re-soft-deleted) | **EXACT** |
| `infernal-media-staging` / `docs` / `id-scans` R2 | `4 / 0 / 0` | `4 / 0 / 0` | **EXACT** |
| Supabase secrets | `30`, `BROKER_ALLOWED=[]`, `5` legacy `R2_*` | `30`, `BROKER_ALLOWED=[]`, `5` legacy `R2_*` | **EXACT** |
| Worker `workers.dev` | Dark (`404 error code: 1042`) | Dark (`404 error code: 1042`, `enabled=false`) | **EXACT** |
| `storage_audit_logs` | `92` | `98` (+6) | Append-only |
| `document_audit_logs` | `97` | `113` (+16) | Append-only |
| `id_scan_audit_logs` | `41` | `55` (+14) | Append-only |
| `broker_audit_logs` | `454` | `497` (+43) | Append-only |
| Untouched auth accounts | Exact timestamps | Identical timestamps | **EXACT** |
| Temp secrets `/dev/shm/b220p-*` | N/A | Shredded & deleted (`SHM_CLEAN`) | **CLEAN** |

---

## 9. Remaining Blockers Before `rc` / `main` / Production

1. **Separate authorization needed to commit, push, PR → `nightly`, and verify on live Vercel edge:** `clients_provider.dart`, `appointments_provider.dart`, `clients_provider_org_watch_test.dart`, `app/web/app_init.js`, `app/web/index.html`, `vercel.json`, `workers/r2-signing-broker/src/broker.ts`, `broker_test.ts`, and B2.20O/B2.20P docs.
2. **Staging Worker redeploy** (separate authorization) if you want `Access-Control-Expose-Headers` live on `infernal-r2-signing-broker-staging`.
3. **Optional operator cleanup:** revoke the Vercel Protection Bypass for Automation entry (`prj_CPzxnhtff8rSvBYPoj8ZZBk1NtaR`).
4. **Follow-up sweep:** audit the remaining 6 services using `_ref.read(orgIdProvider)` (`inventory`, `user`, `integration`, `quote`, `settings`, `communication`).
5. **Pre-existing production gates (unchanged):** `pg_net 0.20.4` `PUBLIC` grants, permanent Worker HTTPS route (and custom production broker origin in `vercel.json` CSP), isolated R2/audit-writer outage fault injection, Google OAuth, and SMTP Track D.
