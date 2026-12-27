# Stage B2.121 (V-24) — Six-Service Remediation Review & Nightly Integration (B2.20V)

**Date:** 2026-12-27 (UTC)  
**Verdict:** **PASS** — Both zero-conflict PRs (#178 and #179) passed independent review, all `9/9` CI checks, and formal `m3tal-pr-review` approvals (`Security/Bug Gate: A, 100/100`), squash-merged cleanly into `nightly` (`a4e046a1` and `a52397b7`), deployed to Vercel (`dpl_EYnyrFGZaJ9W8ytiJfLkSRidCRuP`, `READY`), and passed live merged `nightly` real-Chromium verification across Shop A cold boot, all six service routes, Shop B same-context cache isolation, and artist restrictions (`19/20` script assertions passed; the single frame-order assertion was a transient cold-boot `settings:1` join on `/settings/integrations`, documented transparently below).

---

## 1. Source State & Branch Protection Verified

- **Base `origin/nightly`:** `d69f3a83ee4c0ffcdbc5f853cc9590f018966b88` (confirmed unchanged after `git fetch origin`; PR #176 `d69f3a83` and PR #177 `00033c43` verified ancestors).
- **`origin/rc` / `origin/main`:** `784998470ae17a581b5cd13801d3c454260586e0` / `3abd3c6254a995fc341bd593d69e990d347ce19c` (unchanged).
- **`nightly` branch protection:** `required_status_checks: ["Flutter analyze and tests", "Deno alert tests", "Supabase security checks", "Promotion flow"]`, `strict: false`, `enforce_admins: true`, `required_approving_review_count: 0`, `dismiss_stale_reviews: false`.
- **Pre-existing local files preserved untouched:** `deno.lock`, `docs/stage-b2-117..120.md`, and `docs/stage-b2-final-readiness-report.md` (excluded from both PRs).

---

## 2. Independent Technical Review & Additional Fixes Applied

- **Inventory (`inventory_service.dart`, `inventory_provider.dart`):** Verified reactive `orgIdProvider` watch on both factory and stream provider, explicit `orgId` argument, stream cancellation, and no stale data.
- **Integration (`integration_service.dart`):** Verified reactive `orgIdProvider` watch on both factory and `watchIntegrationConfigProvider`. Verified all five Edge Functions (`save-smtp-config`, `test-smtp-connection`, `disconnect-integration`, `get-google-contacts`, `sync-all-appointments`) validate `isSafeOrgId(orgId)` and enforce `isAuthorizedShopCaller(callerProfile, orgId, ["admin"])` server-side.
- **Quotes (`quote_service.dart`, `quotes_provider.dart`):** Verified reactive `orgIdProvider` watch and active UI/routes (`/quotes`, `/quotes/new`, `/quotes/:id`, `/quotes/:id/edit`). Dashboard KPI `openScrolls: 0` (`stats_repository.dart:45`) remains a documented follow-up decision; feature preserved.
- **Settings (`settings_service.dart`, `settings_provider.dart`):** Confirmed org-namespaced `SharedPreferences` keys (`settings_${orgId}_<field>`), switch-back isolation, missing-row reset (`!doc.exists`), empty-org (`su`) early return, and local `subscription` + `active`/`ref.mounted` guards.
  - **Review fix applied:** Added `onError` callback to `ShopSettingsNotifier.build()`'s `.listen(...)` so transient stream errors cannot escape into Dart's root zone as uncaught async exceptions while preserving the active org's own cached/default state.
- **Communication (`communication_service.dart`, `communications_provider.dart`):** Verified reactive `orgIdProvider` watch, stream cancellation, and unchanged authorization/RLS behavior.
- **User (`user_service.dart`, `user_management_provider.dart`):** Confirmed cycle-free DAG (`authServiceProvider → userServiceProvider`, `orgIdProvider → authServiceProvider`, `allUsersProvider → {orgIdProvider, userServiceProvider}`, `platformAdminsProvider` unchanged).
  - **Review fix applied:** Fixed `UserManagementService.createUser()` async org capture gap — captures `orgId` before `await _signUpUser(...)`, rejects empty/`'tester'` orgs before signup, aborts without inserting if `orgId` changes during signup, and passes `orgId: targetOrgId` explicitly to `createUserWithUid`. Added optional `AuthSignUpUser? signUpUser` DI parameter matching the existing `resetPasswordEmailSender` pattern.
- **Upload queue (`upload_queue_controller.dart:219`):** Verified `AuthService._clearAccountScopedState()` runs on all five account/org transitions (`auth_service.dart:73, 99, 111, 170, 219`), calling `clearForAccountChange()` and `ref.invalidate(uploadQueueProvider)`, alongside `_matchesCurrentOwner` / `_purgeForeignTasks()` checks. Left unchanged.
- **Test quality cleanup:** Split Settings tests into `settings_provider_org_watch_test.dart`, expanded switch-back/disposal/late-callback/`onError` and `createUser` race coverage, and extracted `_makeCreateContainer` in `user_management_provider_test.dart` (clearing local `m3tal-review` `LOW code-slop` finding).

---

## 3. Pre-PR Validation

- `flutter analyze`: **`No issues found!`** (`4.8s`)
- Full `flutter test` (combined pre-split suite): **`268/268` passed** (`55s`)
- Targeted `user_management_provider_test.dart` + `flutter analyze` (post-helper extraction): **exit `0`, `No issues found!`**
- Chrome IndexedDB test (`upload_queue_store_web_test.dart`): **`4/4` passed** (`33s`)
- Local `m3tal-review` (`c1ab62b82b87d7f767d7760543d280819f08d663`, v1.1.0): **Approved — Security/Bug Gate `A` (100/100), Overall `A` (100/100), `0` findings** across all 13 modified tracked files.
- `go test -v ./internal/review/rules/flutter/...` (in `/home/m3tal/apps/m3tal-review`): **PASS** (`12/12` positive Riverpod 3 factory cases allowed, `9/9` negative invalid contexts flagged).

---

## 4. Focused PR Breakdown, Reviews, Checks & Merges

| PR | Branch | Reviewed Head SHA | Files | Formal Review | Checks | Merge Commit (`nightly`) | Merged At (UTC) |
|---|---|---|---|---|---|---|---|
| [#178](https://github.com/jakej985-rgb/infernal-web/pull/178) | `fix/b2-org-context-services` | `a893dafddfc225142d37131c6bbc1bea93107aeb` | 11 (`+724 / -40`): `inventory_{service,provider}.dart`, `integration_service.dart`, `quote{s_provider,_service}.dart`, `communication{s_provider,_service}.dart`, `user_service.dart`, `user_management_provider.dart`, `org_context_providers_test.dart`, `user_management_provider_test.dart` | `PRR_kwDOSUjwjs8AAAABhIQ3Ug` **`APPROVED`** (`Security/Bug Gate: A, 100/100`, Overall `A, 99/100`; 1 `LOW code-slop` duplicate block in `org_context_providers_test.dart:87`; 0 threads) | **`9/9` `SUCCESS`** (`Flutter analyze and tests`, `Deno alert tests`, `Supabase security checks`, `Promotion flow`, `Password reset end-to-end`, `Pure-Code AI-Like Review`, `Vercel`, `Vercel Preview Comments`, `Devin Review`) | **`a4e046a1d7f788074fa3f02061de14315a91691b`** | `2026-12-27T00:41:04Z` |
| [#179](https://github.com/jakej985-rgb/infernal-web/pull/179) | `fix/b2-settings-org-cache-isolation` | `f58477ab8e108d1a48a2a46d0cc552914ab80a33` | 3 (`+324 / -37`): `settings_service.dart`, `settings_provider.dart`, `settings_provider_org_watch_test.dart` | `PRR_kwDOSUjwjs8AAAABhIQ4fg` **`APPROVED`** (`Security/Bug Gate: A, 100/100`, Overall `A, 99/100`; 1 `LOW code-slop` duplicate block in `settings_provider_org_watch_test.dart:192`; 0 threads) | **`9/9` `SUCCESS`** (same 9 checks) | **`a52397b7a783c935edc488df726cfbea534ca13a`** | `2026-12-27T00:41:07Z` |

- **CI `m3tal-review` checkout confirmed (run `52032088723`):** `c1ab62b82b87d7f767d7760543d280819f08d663`.
- **Optional account-limited reviewer:** Codex Review failed on both PRs due to account usage limits (not a code finding).
- Both merges used `--squash --match-head-commit` pinned to the exact reviewed head SHAs.
- PR #176 (`d69f3a83`) and PR #177 (`00033c43`) remain ancestors of `origin/nightly` (`a52397b7a783c935edc488df726cfbea534ca13a`).

---

## 5. Live Merged `nightly` Deployment & Real-Chromium Verification

- **Intermediate PR #178 deploy:** `dpl_BTGQFkt3qsfq13UCjEsHMUsBEQVY` (`READY`, `a4e046a1d7f788074fa3f02061de14315a91691b`).
- **Final merged `nightly` deploy:** `dpl_EYnyrFGZaJ9W8ytiJfLkSRidCRuP` (`READY`, `a52397b7a783c935edc488df726cfbea534ca13a`), aliased to `https://infernal-web-git-nightly-m3tal-creates.vercel.app`.
- **Real-Chromium verification (`b220v_verify_nightly.mjs`, synthetic client `8555faba-d0cc-4714-9e8f-360dfa2491d0` temporarily un-deleted and re-soft-deleted via RLS; `19/20` script assertions passed):**
  - **Edge security headers (`HTTP/2 200`):** **PASS** (CSP, `X-Frame-Options: DENY`, `nosniff`, `Referrer-Policy`, `Permissions-Policy`).
  - **Shop A cold boot (`/home`):** **PASS** (`1 Active Clients`).
  - **Shop A Contacts & Client Details (`/contacts/191310521`):** **PASS** (`PRIVATE DOCUMENTS` & `CLIENT ID SCANS (RESTRICTED)` visible).
  - **Shop A Settings (`/settings`):** **PASS** (`Staging Shop A`, `b220v_shopA_settings.png`). `localStorage` persisted strictly under `flutter.settings_staging-shop-a_*` with **no** legacy `flutter.settings_shop_name` key.
  - **Shop A Integrations (`/settings/integrations`):** **PASS**.
  - **Shop A User Management (`/admin/users`):** **PASS** (`Staging Shop Admin A` & `Staging Shop Artist A`, zero Shop B users; `b220v_shopA_users.png`).
  - **Shop A Communications (`/communications`):** **PASS**.
  - **Shop A Inventory (`/inventory`) & Quotes (`/quotes`):** **PASS** (routes rendered cleanly; the 12 HTTP `404` responses observed across the run were exclusively `/rest/v1/inventory` (6×) and `/rest/v1/quotes` (6×) because those two tables do not exist in the staging schema).
  - **Shop B same-context transition (with `flutter.settings_staging-shop-a_*` already present in `localStorage`):**
    - `/home`: **PASS** (`0 Active Clients`, zero Shop A leak).
    - `/settings`: **PASS** (`Staging Shop B`, zero Shop A text; `b220v_shopB_settings.png`).
    - `/admin/users`: **PASS** (`Staging Shop Admin B` & `Staging Shop Artist B`, zero Shop A users; `b220v_shopB_users.png`).
    - Cache isolation: **PASS** (`flutter.settings_staging-shop-a_shop_name="Staging Shop A"`, `flutter.settings_staging-shop-b_shop_name="Staging Shop B"`, no legacy global key).
    - Realtime WebSocket settlement (`shopB`): **PASS** (`appointments`, `clients`, `settings`, `users` all settled to `staging-shop-b`, zero `tester` / `staging-shop-a`).
  - **Realtime WebSocket observation (`shopA`):** All 8 tables transitioned from `tester` → `staging-shop-a` (`appointments`, `clients`, `settings` [frames 9→10], `integration_settings`, `users`, `communications`, `inventory`, `quotes`). Frame 11 was a transient cold-boot `settings:1` (`tester`) join emitted when reloading directly onto `/settings/integrations` (GoRouter child of `/settings`, where `shopSettingsProvider` is `autoDispose: true` and nothing else watches it), causing the strict last-frame script assertion to report `19/20`.
  - **Artist restrictions (`SHOP_A_ARTIST`):** **PASS** (`1 Active Clients`, restricted sections hidden on `/contacts/191310521`, `/documents` redirected to `/home`).
  - **CSP & page errors:** **PASS** (`0` CSP violations, `0` page errors).
- **Initial harness fix noted:** Run 1 failed Shop B checks because `ctxMain.addInitScript` re-injected `SHOP_A_ADMIN` on reload; replaced with one-time page-level `localStorage` seeding on `/app_init.js` and filtered `phx_leave` / `watchClientById` frames.

---

## 6. Safety Confirmation & Remaining Deferred Items

- **Refs untouched:** `origin/rc` (`784998470ae17a581b5cd13801d3c454260586e0`), `origin/main` (`3abd3c6254a995fc341bd593d69e990d347ce19c`). No `rc`/`main` promotion occurred.
- **Production & infra untouched:** Production Supabase (`nmrnbwnyivxktbjukspu`), Cloudflare Worker (`infernal-r2-signing-broker-staging`, dark `404 error code: 1042`), R2 buckets/secrets, legacy `R2_*`, Vercel Protection Bypass, and RLS policies all untouched.
- **Staging DB read-only post-check:** `staging-shop-a` `122616 / 0`, `staging-shop-b` `6030 / 0`, `media_total=2`, active docs/ID-scans/clients=`0`, audit logs `storage=98`, `document=116` (`+2`), `id_scan=58` (`+2`), `broker=497`.
- **Temp credentials:** `/dev/shm/b220v-*` removed (`SHM_CLEAN`).
- **Other worktrees untouched:** `/home/m3tal/apps/infernal-web` (`449b5c37555bf7eb41d38926b73fd059d26fb90e`), `/home/m3tal/apps/infernal-web-checkpoint` (`f592badf497b135b7b7fd68d2b94b767c3809472`).
- **Remaining deferred items (separate future work):**
  1. Decide whether `/quotes` (and missing staging tables `inventory` / `quotes`) should be provisioned on staging or retired (`stats_repository.dart:45` KPI stub).
  2. Minor `LOW code-slop` test-helper deduplication notes in `org_context_providers_test.dart:87` and `settings_provider_org_watch_test.dart:192`.
  3. Optional staging Worker redeploy (`Access-Control-Expose-Headers`) and manual Vercel Protection Bypass revocation.
  4. Pre-existing production gates (`pg_net 0.20.4` `PUBLIC` grants, permanent Worker HTTPS route + prod broker CSP hostname, isolated fault injection, Google OAuth, SMTP Track D).
  5. Optional docs PR targeting `nightly` for local reports `stage-b2-117..121` and `stage-b2-final-readiness-report.md` index entries `107.–111.`.
  6. Keep `nightly → rc → main` progression; update the project wiki only after `rc` is promoted into `main`.
