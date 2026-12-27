# Stage B2.114 — V-17 Nightly Integration Readiness & Release Gate (B2.20N)

**Date:** 2026-12-26 (UTC)  
**Source Worktree / Branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472` (`upstream=none`)  
**Target Branch / Live Remote HEAD:** `origin/nightly` @ `23e97a5e224551598ccbd64cb6e39bde17199700` (*PR #172 merge of `checkpoint/phase1-5-media-storage`*)  
**Production (`nmrnbwnyivxktbjukspu` / `infernal-media` / `inkandsteel.xyz` DNS / prod Vercel):** NOT accessed or modified.  
**Verdict:** **`PARTIAL — READY FOR CONTROLLED NIGHTLY INTEGRATION PR (SUBJECT TO USER SCOPE DECISION & CI/LOCKFILE CLEANUP); NOT AUTHORIZED TO MERGE OR DEPLOY PRODUCTION`**

> [!IMPORTANT]
> Zero commits, pushes, merges, rebases, cherry-picks, PRs, branch promotions, or production changes were performed. All post-checkpoint work (`56` modified tracked files + `192` untracked files) lives uncommitted in `/home/m3tal/apps/infernal-web-private-docs`. One isolated CI bug was fixed locally in [.github/workflows/ci.yml](file:///home/m3tal/apps/infernal-web-private-docs/.github/workflows/ci.yml) (adding `--node-modules-dir=none` and full broker/audit/reconciler test coverage so PR CI runs cleanly on GitHub Actions).

---

## 1. Workspace Preflight & Branch Topology

| Worktree / Ref | Branch / Ref | HEAD | Upstream / Ahead-Behind | Cleanliness |
|---|---|---|---|---|
| `/home/m3tal/apps/infernal-web-private-docs` | `feature/private-documents-id-scans` | `f592badf497b135b7b7fd68d2b94b767c3809472` | `none` | `short=200 staged=0 mod=56 untracked=192 stash=0` |
| `/home/m3tal/apps/infernal-web` *(untouched)* | `main` | `449b5c37555bf7eb41d38926b73fd059d26fb90e` | `origin/main` (`behind=215, ahead=0`) | `short=4 staged=0 mod=2 untracked=3 stash=0` |
| `/home/m3tal/apps/infernal-web-checkpoint` *(untouched)* | `checkpoint/phase1-5-media-storage` | `f592badf497b135b7b7fd68d2b94b767c3809472` | `origin/checkpoint/phase1-5-media-storage` (`0/0`) | `short=0 staged=0 mod=0 untracked=0 stash=0` |
| `git ls-remote origin refs/heads/nightly` | `origin/nightly` (live) | `23e97a5e224551598ccbd64cb6e39bde17199700` | Matches Vercel `dpl_HVSUw6KjvahskeFAVFgqoa5vFbmY` | — |
| `refs/remotes/origin/nightly` (local cache) | `origin/nightly` (stale local ref) | `fac79dc5c24d63c145674536d7549bf579c84d2b` | `v1.0.18-nightly.1` (`merge_base` of `HEAD`, `0 behind / 8 ahead`) | *Run `git fetch origin nightly` before creating PR* |
| `git ls-remote origin refs/heads/rc` | `origin/rc` | `784998470ae17a581b5cd13801d3c454260586e0` | `1` commit past `fac79dc5` | — |
| `git ls-remote origin refs/heads/main` | `origin/main` | `3abd3c6254a995fc341bd593d69e990d347ce19c` | `2` commits past `fac79dc5` | — |

---

## 2. Feature Completeness & Uncommitted Inventory

Total uncommitted changes on `f592badf497b135b7b7fd68d2b94b767c3809472`: **`56` modified tracked files** (`+5,023 / -4,336` lines) + **`192` untracked files** (`+1` after writing this report = `193`).

| Group | Count | Classification | Notes |
|---|---:|---|---|
| `app/lib/**` (new) | `15` | **Required (Storage/UI)** | `id_scans/*` (5), `private_documents/*` (5), `shared/core/storage/*` (4), `shared/domain/role_permissions.dart` (1). |
| `app/test/**` (new) | `4` | **Required (Tests)** | `broker_capability_transport_test.dart`, `id_scan_viewer_lifecycle_test.dart`, `private_document_viewer_lifecycle_test.dart`, `private_storage_security_test.dart`. |
| `supabase/functions/**` (new) | `41` | **Required (Edge/Security)** | `broker-audit-writer/*` (3), `id-scans/*` (7), `private-documents/*` (7), `shared/storage/*` (10), `shared/integration_security{,_test}.ts` (2), 6 peer function `handler{,_test}.ts` pairs (12). |
| `supabase/migrations/36..45_*.sql` (new) | `10` | **Required (DB)** | Ordered strictly `36`–`45`, zero duplicate prefixes; all `10` already applied & verified on staging (`36` migrations total). |
| `workers/r2-signing-broker/**` (new) | `12` | **Required (Worker)** | `README.md`, `deno.json`, `src/*` (7), `wrangler.example.toml`, `wrangler.staging.example.toml`, `wrangler.staging.toml` *(decision: commit `wrangler.staging.toml` or keep local — zero secrets inside)*. |
| `scripts/**` (new) | `5` | **Required (Tests/Tooling)** | `broker_audit_sql_suite.ts`, `chrome_content_length_test.ts`, `private_docs_sql_suite.ts`, `v12-broker-preflight{,_test}.mjs`. |
| `docs/stage-b2-*.md` (untracked) | `104` | **Optional / Decision** | Complete Stage B2 audit trail (`stage-b2-1`..`stage-b2-113` + `stage-b2-final-readiness-report.md`). Safe to commit or archive separately. |
| `deno.lock` (untracked root, `4,486` B) | `1` | **Exclude / Decision** | Auto-generated lockfile; CI uses `--no-lock`. Recommend excluding unless CI adopts `--frozen`. |
| Modified tracked files | `56` | **Mixed scope — see §3** | Storage/broker/Flutter + Stage B2 peer security hardening + `auth-google` v4 + `ci.yml` + `.env.example` + `app/analysis_options.yaml` + `auth_service{.g,}.dart`. |

No `app/pubspec.yaml` or `app/pubspec.lock` changes exist. No generated `database.types.ts` files exist in the repo; the only modified `.g.dart` file is `app/lib/features/auth/domain/auth_service.g.dart` (single hash line update matching `auth_service.dart`).

---

## 3. Nightly Comparison & File-by-File Integration Map

Because `origin/nightly` (`23e97a5e2245`) is the PR #172 merge of `f592badf497b` (the exact `HEAD` of `feature/private-documents-id-scans`), **every uncommitted file in the feature worktree is layered directly on top of `f592badf497b`**, and **`23e97a5e2245` lacks all of them** (verified in B2.20M via `main.dart.js`: `private-documents=False`, `id-scans=False`, `upload_replayed=False`, `capability_token_expired=False`).

- **Caveat:** Local `refs/remotes/origin/nightly` is stale at `fac79dc5c24d` (read-only campaign did not run `git fetch`). Comparing `HEAD` against `fac79dc5c24d` showed `71` files (`27` overlapping with our `56` modified files — expected because PR #172 introduced those files). **Run `git fetch origin nightly` as Step 0 before integrating** to confirm no commits landed on `nightly` after `23e97a5e2245`.

### File-by-File Classification

| Category | Exact Files | Nightly Status | Integration Disposition |
|---|---|---|---|
| **Core Storage, Routing & Broker** | `supabase/functions/media-storage/{handler,handler_test,index,provider,sigv4,store,supabase_store,validation,validation_test}.ts`; new `private-documents/*`, `id-scans/*`, `broker-audit-writer/*`, `shared/storage/*`, `workers/r2-signing-broker/*`, `scripts/v12-broker-preflight*`, `scripts/media-integration/*` | Absent / pre-B2.20M | **Safe to integrate** |
| **Supabase Config & Migrations** | `supabase/config.toml` (includes `[functions.broker-audit-writer]` `verify_jwt = false`); `supabase/migrations/36..45_*.sql` (`36` total, `0` duplicate prefixes) | Missing `36..45` & `broker-audit-writer` stanza | **Safe to integrate** |
| **Flutter Storage, UI & Transports** | Modified: `app/lib/app/router.dart`, `admin/data/{shop_storage_models,storage_admin_providers}.dart`, `clients/presentation/client_details_page.dart`, `documents/presentation/{document_details_page,document_form_page,documents_list_page}.dart`, `media/data/{media_cache,media_providers,media_storage_service,upload_queue_controller,upload_transport}.dart`, `shared/cache/id_mapper.dart`, `shared/core/services/document_service.dart`, `shared/widgets/app_shell.dart`, `app/test/features/admin/{shop_storage_models_test,shop_storage_usage_section_test}.dart`; new: `app/lib/features/{id_scans,private_documents}/*`, `app/lib/shared/core/storage/*`, `app/lib/shared/domain/role_permissions.dart`, `app/test/features/documents/*` | Missing private-docs, ID-scans, B2.20L transport | **Safe to integrate** |
| **CI & Env Docs** | `.github/workflows/ci.yml` *(fixed in B2.20N!)*, `.env.example`, `app/analysis_options.yaml` (`exclude: build/**, android/**, ios/**, web/**`) | Outdated | **Safe to integrate** |
| **Peer Integration / Auth Security (Bundled Stage B2)** | `supabase/functions/{claim-shop-request,create-platform-admin,disconnect-integration,get-google-contacts,platform-email,report-crash,save-smtp-config,send-email,shop-user-auth-help,submit-shop-request,sync-all-appointments,sync-appointment,sync-contact,test-smtp-connection,update-recovery-password}/index.ts`, `report-crash/alerts.ts`, `shared/google-client.ts`, `shared/integration_security{,_test}.ts`, `scripts/test_supabase_security.mjs`, `app/lib/features/auth/domain/auth_service{.g,}.dart`, `app/lib/features/dashboard/presentation/dashboard_page.dart`, `app/lib/shared/core/services/{crash_reporter,integration_service}.dart` | Pre-B2 | **Safe to integrate (already deployed on staging except `auth-google` v4)** — recommend user decision on single combined PR vs split PRs |
| **`auth-google` v4** | `supabase/functions/auth-google/index.ts` | Stale v2 on staging | **Requires user decision / defer deploy** (code safe to review, do NOT deploy until non-prod OAuth creds & Flutter Step 1 caller ready) |
| **Root lockfile** | `deno.lock` (`4,486` B) | Absent | **Must remain excluded** (unless CI switches from `--no-lock`) |
| **Stage B2 Docs** | `docs/stage-b2-*.md` (`104` files + B2.114) | Absent | **User decision** (include in PR or land in separate docs PR) |
| **Worker staging config** | `workers/r2-signing-broker/wrangler.staging.toml` | Absent | **User decision** (zero secrets; safe to commit for reproducibility) |

---

## 4. Conflict, CI & Compatibility Analysis

- **Real CI Defect Caught & Fixed in B2.20N ([.github/workflows/ci.yml](file:///home/m3tal/apps/infernal-web-private-docs/.github/workflows/ci.yml)):**
  - Previously omitted `--node-modules-dir=none`, causing `deno check` to fail with `Could not find a matching package for 'npm:@types/node'` whenever root `package.json` is present.
  - Previously omitted `broker_provider_test.ts`, `broker_routing_test.ts`, `broker-audit-writer/handler_test.ts`, `audit_contract_test.ts`, `broker_compat_test.ts`, `scripts/v12-broker-preflight_test.mjs`, and `deno check` on `broker-audit-writer/index.ts`, `broker_provider.ts`, `broker_routing.ts`, and Worker `src/{broker,audit,durable_objects}.ts`.
  - All updated CI commands verified locally with exit `0` + `CI_YAML_OK`.
- **API & Routing Compatibility:** All 3 Edge Functions share `broker_routing.ts` with default-OFF flags (`BROKER_*_ENABLED=false`) and zero silent fallback; broker-pinned records remain readable after flag-off (live-proven in B2.20M).
- **Migrations:** `36` SQL files (`00`–`45`), zero duplicate prefixes, exact parity with staging (`supabase_migrations.schema_migrations = 36`). No new migration required for integration.
- **Flutter Dependencies:** Zero `pubspec.yaml` / `pubspec.lock` changes; zero Vercel config changes required.
- **Production References:** Zero `nmrnbwnyivxktbjukspu` references in `app/`, `supabase/`, or `workers/`; only negative-assertion guards in `scripts/test_supabase_security.mjs`, `scripts/v12-broker-preflight.mjs`, and `scripts/v12-broker-preflight_test.mjs`.

---

## 5. Fresh Local Test Results (Exact Current Feature Worktree)

| Suite / Exact CI Command | Result |
|---|---|
| `deno test --no-lock --node-modules-dir=none supabase/functions/report-crash/alerts_test.ts` | **`17 passed \| 0 failed (50ms)`** |
| `deno test --no-lock --node-modules-dir=none supabase/functions/media-storage/` | **`65 passed \| 0 failed (582ms)`** |
| `deno test --allow-read --allow-net --no-lock --node-modules-dir=none supabase/functions/shared/storage/ supabase/functions/private-documents/ supabase/functions/id-scans/ supabase/functions/broker-audit-writer/` | **`26 passed \| 0 failed (2s)`** *(total Edge storage+audit: **`91/91`**)* |
| `deno test --allow-read --no-lock --node-modules-dir=none --config workers/r2-signing-broker/deno.json workers/r2-signing-broker/src/` | **`24 passed \| 0 failed (1s)`** |
| `node --test scripts/v12-broker-preflight_test.mjs` | **`5 passed \| 0 failed (127ms)`** |
| `deno check --no-lock --node-modules-dir=none` (8 Edge entrypoints + 4 Worker entrypoints) | **Exit `0`** |
| `yaml.safe_load('.github/workflows/ci.yml')` | **`CI_YAML_OK`** |
| `cd app && flutter analyze` | **`No issues found! (ran in 25.6s)`** |
| `cd app && flutter test` | **`255 passed \| 0 failed`** |

---

## 6. Security Review & Targeted Secret Scan

- **Targeted secret scan across `248` modified/untracked files:**
  - `aws_key`, `private_key`, `sb_secret`, `gh_token`, `cf_token`, `broker_secret_in_flutter`, `prod_ref_in_code`: **`0` hits**.
  - `jwt` pattern (`2` test files only, verified synthetic redaction fixtures): [private_storage_security_test.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/test/features/documents/private_storage_security_test.dart#L80-L88) and [shared_storage_test.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/shared/storage/shared_storage_test.ts#L200-L204).
- **Flutter isolation:** `direct_worker_url: []`, `persisted_cap_token: []` across all `app/lib/**/*.dart`. Zero broker/R2 secrets in Flutter.
- **Server-side env isolation verified per entrypoint:**
  - `media-storage`: `ALLOWED_ORIGINS`, `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_URL` (+ `R2_*` / `BROKER_MEDIA*` / `BROKER_MEDIA_RECONCILE*` inside isolated modules only).
  - `private-documents`: `ALLOWED_ORIGINS`, `PRIVATE_DOCS_ALLOW_PDF`, `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_URL` (+ `R2_DOCS_*` / `BROKER_PRIVATE_DOCS*`).
  - `id-scans`: `ALLOWED_ORIGINS`, `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_URL` (+ `R2_ID_SCANS_*` / `BROKER_ID_SCANS*`).
  - `broker-audit-writer`: `BROKER_AUDIT_ALLOWED_ORGS`, `BROKER_AUDIT_WRITER_TOKEN`, `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_URL`.
- **Invariants verified:** Short-lived single-use PUT capabilities; 60s `id_scan` GET expiry; zero silent legacy fallback on broker-pinned records; fail-closed DB & broker audits; `media-reconciler` hardcoded `list_prefix`-only on `shops/${orgId}/` (`portfolio`/`private_media` only); cross-tenant `404` & artist `403` enforced.

---

## 7. Current Staging State (Read-Only Verified)

Exact match to B2.20M post-cleanup state:
- **Supabase secrets:** `30` (`5` legacy `R2_*` intact; `BROKER_MEDIA_RECONCILE_HMAC_{KEY_ID,SECRET}` present; all 3 `BROKER_*_ENABLED` timestamps `2026-12-26T21:51:04.603Z` from reset to `false`; zero `BROKER_*_ALLOWED_*` allowlists).
- **Database & quota:** `staging-shop-a` **`used=122616, reserved=0`**; `staging-shop-b` **`used=6030, reserved=0`**; `media_objects=2`, `media_upload_sessions=14`, active docs=`0` (`total=4`), active id_scans=`0` (`total=2`), active clients=`0` (`total=2`), `broker_audit_logs=290`, `migrations=36`.
- **`storage_providers` (`staging-shop-a`):** default rows active (`private_media`, `portfolio`, `private_document`, `id_scan`); `r2_docs_broker_v1` & `r2_id_scans_broker_v1` inactive (`is_active=false, allow_new_uploads=false`).
- **Cloudflare R2:** `infernal-media-staging=4`, `infernal-docs-staging=0`, `infernal-id-scans-staging=0`.
- **Cloudflare Worker:** `{'enabled': False, 'previews_enabled': False}`, `5` secrets intact, live HTTPS dark probe **`HTTP 404` (`error code: 1042`)**.

---

## 8. Post-Integration Flutter Web Browser Verification Plan

Execute against `https://infernal-web-git-nightly-m3tal-creates.vercel.app` **only after** authorized integration merges to `nightly` and staging Worker HTTPS is enabled for an allowlisted test org/admin:
1. **Private documents:** upload synthetic JPEG, PNG, and WebP; confirm PDF rejected (`415 pdf_disabled`); download and verify SHA-256 + `attachment` + `no-store`; verify `artist` denied (`403`) and `staging-shop-b` denied (`404`).
2. **ID scans:** upload synthetic dummy fixture (zero real PII); download and verify SHA-256; verify 60s capability expiry (`401 capability_token_expired`) and PUT replay (`409 capability_replayed`); verify `artist` denied (`403`) and `staging-shop-b` denied (`404`).
3. **Offline & retry:** queue media upload while offline; reconnect; verify completion; interrupt finalize response and confirm idempotent retry (`alreadyUploaded: true`, zero duplicate objects or quota); inspect browser `IndexedDB` / `localStorage` to confirm zero persisted capability tokens.

---

## 9. External Release Blockers

1. **Permanent staging Worker HTTPS endpoint** (currently dark `workers.dev`; custom domain on `inkandsteel.xyz` requires production-zone authorization, or provision dedicated non-prod zone).
2. **`pg_net 0.20.4` `PUBLIC` grants** (production gate; requires Supabase Support `supabase_admin` ACL change or `pg_net 1.0.0+`).
3. **Google OAuth (`auth-google` v4)** (deferred pending non-prod OAuth creds & Flutter Step 1 caller).
4. **Track D SMTP sandbox** (awaits approved sandbox credentials & recipient).
5. **Full nightly Flutter Web click-through** (blocked until this branch integrates into `nightly`).
6. **Legacy `R2_*` secret removal** (deferred until after soak period & separate approval).

---

## 10. Integration Authorization Package (NOT Executed)

- **Proposed source:** `/home/m3tal/apps/infernal-web-private-docs` (`feature/private-documents-id-scans` @ `f592badf497b135b7b7fd68d2b94b767c3809472` + reviewed uncommitted changes).
- **Target:** `origin/nightly` (`23e97a5e224551598ccbd64cb6e39bde17199700`).
- **Scope decision required from operator:**
  1. **Option A (Recommended):** Split into 2–3 PRs against `nightly` — (1) Stage B2 peer security/config/migrations `40`–`44` (keeping `auth-google` v4 undeployed); (2) Storage, broker, reconciler, migrations `36`–`39`/`45`, Worker, Flutter UI/transport, CI fixes; (3) Stage B2 docs (`105` files). Exclude `deno.lock`.
  2. **Option B:** Single combined PR to `nightly` excluding `deno.lock` (keep `auth-google` v4 undeployed on staging/prod).
- **Exact proposed execution sequence (once authorized):**
  1. `git fetch origin nightly && git log --oneline f592badf..origin/nightly` (verify zero unexpected commits past `23e97a5e`).
  2. Stage explicitly reviewed paths (never `git add -A`, exclude `deno.lock`), commit on feature branch (or split branches), push, and open PR targeting `nightly`.
  3. Confirm GitHub Actions CI (`ci.yml` + `password-reset` e2e) passes green.
  4. Merge PR into `nightly` → wait for Vercel nightly preview deploy → verify staging `lciosyezfsmbyyxhbonn` only → execute §8 browser test plan with temporary Worker HTTPS + allowlisted `staging-shop-a`.
- **Expected impact on `nightly`:** Adds `private-documents` / `id-scans` UI & B2.20L transport; zero production impact; all staging broker flags remain OFF by default until explicitly enabled.
- **Rollback procedure:** Revert the merge commit on `nightly` (Vercel redeploys previous `23e97a5e` preview); flip `BROKER_*_ENABLED=false` on staging; existing broker-pinned records stay readable through the Worker broker without deleting R2 objects or migrations.
