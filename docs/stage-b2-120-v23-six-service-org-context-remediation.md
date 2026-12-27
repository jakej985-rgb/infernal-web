# Stage B2.120 (V-23) — Six-Service Organization Context Remediation (B2.20U)

**Date:** 2026-12-27 (UTC)  
**Verdict:** **PASS** — All five confirmed non-circular reactive dependency defects (`inventory`, `integration`, `quote`, `settings`, `communication`) plus the cycle-constrained `user` stream subscription (`allUsersProvider` → `userService.watchUsers(orgId: orgId)`) and the cross-organization `SharedPreferences` cache leak in `ShopSettingsNotifier` are remediated, covered by regression tests, passing `flutter analyze` (`0` issues), full `flutter test` (`263/263`), and `m3tal-review` (`c1ab62b8`, **Grade A, 100/100**, `0` findings). All remaining repository-wide `orgIdProvider` reads are inventoried and classified.

---

## 1. Starting Git State & Worktree Preservation

- **Repository:** `jakej985-rgb/infernal-web`
- **Worktree:** `/home/m3tal/apps/infernal-web-private-docs`
- **Base / `origin/nightly` HEAD:** `d69f3a83ee4c0ffcdbc5f853cc9590f018966b88` (confirmed contains PR #176 squash-merge `fix(app): watch orgIdProvider in client and appointment service providers (#176)`)
- **Local branch created:** `fix/b2-six-service-org-context` (tracking `origin/nightly`, **not pushed**, **no commits created**)
- **Preserved pre-existing uncommitted files:** `M docs/stage-b2-final-readiness-report.md`, `?? deno.lock`, `?? docs/stage-b2-117-v20-nightly-integration.md`, `?? docs/stage-b2-118-v21-pr176-review-resolution.md`, `?? docs/stage-b2-119-v22-pr176-final-review-and-nightly-merge.md`.
- **Untouched worktrees:**
  - `/home/m3tal/apps/infernal-web`: `main` @ `449b5c37555bf7eb41d38926b73fd059d26fb90e` (`M app/analysis_options.yaml`, `M app/pubspec.lock`, `?? .wrangler/`, `?? supabase/.temp/`)
  - `/home/m3tal/apps/infernal-web-checkpoint`: `checkpoint/phase1-5-media-storage` @ `f592badf497b135b7b7fd68d2b94b767c3809472` (clean)
- **PR #176 integrity:** Zero diffs in `app/lib/features/clients/`, `app/lib/features/appointments/`, or `app/test/features/clients/`.
- **RLS / infra / production:** Zero diffs in `supabase/`, `workers/`, or `vercel.json`.

---

## 2. Phase 1 — Six-Service Audit & Root Causes

All six services exposed `String get _orgId => _ref.read(orgIdProvider);` without capturing `orgId` in constructor fields. The defect occurred because their long-lived stream factories evaluated `_orgId` once at stream creation (`'tester'` on cold boot before auth resolved, or the prior org across account/shop switches), while the governing providers omitted `ref.watch(orgIdProvider)`.

| Service | Files & Original Lines | Classification | Active UI / Route Evidence | Root Cause |
|---|---|---|---|---|
| **Inventory** | `inventory_service.dart:12-14, 21, 23-28`; `inventory_provider.dart:9-12` | **Confirmed reactive dependency defect** | Active (`InventoryHubPage` → `inventoryItemsProvider`, `InventoryService` notifier) | `inventoryService(Ref ref)` did not watch `orgIdProvider`; `watchInventoryItems()` pinned `.eq('org_id', _orgId)` at stream creation. |
| **Integration** | `integration_service.dart:100-108, 114, 116-121` | **Confirmed reactive dependency defect** | Active (`IntegrationsPage` → `watchIntegrationConfigProvider`, `integrationServiceProvider`); table `integration_settings` in `supabase_realtime` | `integrationService(Ref ref)` and `watchIntegrationConfig(Ref ref)` did not watch `orgIdProvider`; `watchConfig()` pinned `.eq('org_id', _orgId)` at stream creation. |
| **Quote** | `quote_service.dart:12-14, 21, 23-28`; `quotes_provider.dart:16-20, 32-35` | **Confirmed reactive dependency defect** *(active route; only dashboard KPI counter is stubbed)* | Active in `router.dart:220-242` (`/quotes`, `/quotes/new`, `/quotes/:id`, `/quotes/:id/edit`), `app_shell.dart:55-59`, `QuotesListPage`, `QuoteDetailsPage`, `QuoteFormPage`, `QuoteController`. Only `stats_repository.dart:45` stubs `openScrolls: 0` with comment `"Quotes is fully deprecated/stubbed"`. | `quoteService(Ref ref)` and `filteredQuotes(Ref ref)` did not watch `orgIdProvider`; `watchQuotes()` pinned `.eq('org_id', _orgId)` at stream creation. Because `/quotes` remains routed and reachable in navigation, it was fixed rather than treated as dead code. |
| **Settings** | `settings_service.dart:17-19, 25, 27-32`; `settings_provider.dart:61-132` | **Confirmed reactive dependency defect + cross-org local cache leak** | Active (`SettingsPage` → `shopSettingsProvider`, `localSettingsServiceProvider`); table `settings` in `supabase_realtime` | (1) `settingsService(Ref ref)` did not watch `orgIdProvider`; `watchSettings()` pinned `.eq('org_id', _orgId)` at stream creation. (2) `ShopSettingsNotifier.build()` read/wrote un-namespaced global `SharedPreferences` keys (`settings_shop_name`, etc.) and ignored `doc.exists == false`, leaving Org A's cached settings visible after switching to Org B (or indefinitely if Org B had no `settings` row). |
| **Communication** | `communication_service.dart:12-14, 21, 23-28`; `communications_provider.dart:9-12` | **Confirmed reactive dependency defect** | Active (`CommunicationsHubPage` → `communicationsProvider`, `CommunicationsService` notifier); table `communications` in `supabase_realtime` | `communicationService(Ref ref)` and `communications(Ref ref)` did not watch `orgIdProvider`; `watchCommunications()` pinned `.eq('org_id', _orgId)` at stream creation. |
| **User** | `user_service.dart:13-15, 22, 24-29`; `user_management_provider.dart:12-15` | **Confirmed reactive dependency defect with circular-dependency constraint** | Active (`UserListPage` & `UserFormPage` → `allUsersProvider`, `userManagementServiceProvider`; `AuthService` → `userServiceProvider`); table `users` in `supabase_realtime` | `authServiceProvider` (`auth_service.dart:48`) watches `userServiceProvider`, and `orgIdProvider` (`org_provider.dart:9`) watches `authServiceProvider`. Watching `orgIdProvider` inside `userService(Ref ref)` would create a cycle. `allUsers(Ref ref)` omitted `ref.watch(orgIdProvider)` and `watchUsers()` pinned `_orgId` at stream creation. |

---

## 3. Changes Implemented (11 Production Files + 1 New Test File)

### Pattern Used
- **Non-circular services (5):** Added `ref.watch(orgIdProvider);` in each service provider factory (matching PR #176), added an optional named `{String? orgId}` parameter to each `watch*` stream method (`final resolvedOrgId = orgId ?? _orgId;`), and explicitly watched `orgIdProvider` in each stream provider passing `orgId: orgId`.
- **Cycle-constrained User service (1):** Left `auth_service.dart` and `userService(Ref ref)` completely free of `orgIdProvider`. Added `{String? orgId}` to `UserService.watchUsers({String? orgId})`, and watched `orgIdProvider` in `allUsers(Ref ref)` passing `orgId: orgId`.
- **DAG verification for User:**
  - `authServiceProvider` → `userServiceProvider`
  - `orgIdProvider` → `authServiceProvider` → `userServiceProvider`
  - `allUsersProvider` → `{orgIdProvider, userServiceProvider}`
  - `platformAdminsProvider` → `userServiceProvider` (global `role = 'su'`, unchanged)
  - Zero circular edges.
- **Settings cache isolation & lifecycle hardening (`settings_provider.dart`):**
  - Watched `orgIdProvider` in `ShopSettingsNotifier.build()` and passed `orgId: orgId` to `settingsService.watchSettings(orgId: orgId)`.
  - Namespaced `SharedPreferences` cache keys by `orgId` (`settings_${orgId}_<field>`).
  - Returned `const ShopSettings()` without binding a shop cache or stream when `orgId.isEmpty` (platform admin `su` with no shop).
  - Replaced mutable `_subscription` field with per-build local `subscription` + `active` flag and `if (!active || !ref.mounted) return;` guard in `listen`, cancelling on `ref.onDispose`.
  - Reset `state = const ShopSettings();` when `!doc.exists` so deleted/absent rows cannot retain prior org state.
  - Removed now-unused `import 'dart:async';`.

### Exact Modified Production Files
1. `app/lib/shared/core/services/inventory_service.dart` (`+4 / -2`)
2. `app/lib/features/inventory/data/inventory_provider.dart` (`+3 / -1`)
3. `app/lib/shared/core/services/integration_service.dart` (`+6 / -3`)
4. `app/lib/shared/core/services/quote_service.dart` (`+4 / -2`)
5. `app/lib/features/quotes/data/quotes_provider.dart` (`+3 / -1`)
6. `app/lib/shared/core/services/settings_service.dart` (`+4 / -2`)
7. `app/lib/features/settings/data/settings_provider.dart` (`+65 / -27`)
8. `app/lib/shared/core/services/communication_service.dart` (`+4 / -2`)
9. `app/lib/features/communications/data/communications_provider.dart` (`+3 / -1`)
10. `app/lib/shared/core/services/user_service.dart` (`+3 / -2`)
11. `app/lib/features/admin/data/user_management_provider.dart` (`+3 / -1`)

### Test Added
- `app/test/shared/core/services/org_context_providers_test.dart` (7 tests):
  1. Verifies un-overridden `inventoryServiceProvider`, `integrationServiceProvider`, `quoteServiceProvider`, `settingsServiceProvider`, and `communicationServiceProvider` rebuild (`!identical`) across `tester` → `staging-shop-a` → `staging-shop-b`, while `userServiceProvider` remains stable (intentionally cycle-free).
  2. Verifies `authServiceProvider` (mirroring `auth_service.dart:48`'s `ref.watch(userServiceProvider)`) + `orgIdProvider` + `allUsersProvider` initialize and transition across `tester` → `staging-shop-a` → `staging-shop-b` with zero circular dependency, stream cancellation, loading state, no stale data, and error propagation.
  3–6. Full transition, stream cancellation, exact `orgId` argument, loading reset, data isolation, and `AsyncError` coverage for `inventoryItemsProvider`, `watchIntegrationConfigProvider`, `filteredQuotesProvider`, and `communicationsProvider`.
  7. `shopSettingsProvider` org-scoped cache isolation, `staging-shop-a` → `staging-shop-b` (no Shop A leak), `exists: false` default reset, switching back to `staging-shop-a` cache, and `''` (shop-less `su`) stream cancellation + default state.

*(PR #176's `app/test/features/clients/clients_provider_org_watch_test.dart` was preserved untouched and passed.)*

---

## 4. Repository-Wide `orgIdProvider` Audit (Post-Fix)

### All `.read(orgIdProvider)` Occurrences in `app/lib/` (14 total)

| File:Line | Usage | Classification | Notes |
|---|---|---|---|
| `client_service_supabase_impl.dart:17` | `String get _orgId => _ref.read(orgIdProvider);` | **Fixed (PR #176)** | `clientService(Ref ref)` watches `orgIdProvider` (`clients_provider.dart:29`). |
| `appointment_service_supabase_impl.dart:16` | `String get _orgId => _ref.read(orgIdProvider);` | **Fixed (PR #176)** | `appointmentService(Ref ref)` watches `orgIdProvider` (`appointments_provider.dart:11`). |
| `inventory_service.dart:22` | `String get _orgId => _ref.read(orgIdProvider);` | **Fixed (B2.20U)** | Factory watches `orgIdProvider`; `watchInventoryItems({String? orgId})` accepts explicit `orgId` from `inventoryItemsProvider`. |
| `integration_service.dart:116` | `String get _orgId => _ref.read(orgIdProvider);` | **Fixed (B2.20U)** | Factory watches `orgIdProvider`; `watchConfig({String? orgId})` accepts explicit `orgId` from `watchIntegrationConfigProvider`. |
| `quote_service.dart:22` | `String get _orgId => _ref.read(orgIdProvider);` | **Fixed (B2.20U)** | Factory watches `orgIdProvider`; `watchQuotes({String? orgId})` accepts explicit `orgId` from `filteredQuotesProvider`. |
| `settings_service.dart:26` | `String get _orgId => _ref.read(orgIdProvider);` | **Fixed (B2.20U)** | Factory watches `orgIdProvider`; `watchSettings({String? orgId})` accepts explicit `orgId` from `ShopSettingsNotifier`. |
| `communication_service.dart:22` | `String get _orgId => _ref.read(orgIdProvider);` | **Fixed (B2.20U)** | Factory watches `orgIdProvider`; `watchCommunications({String? orgId})` accepts explicit `orgId` from `communicationsProvider`. |
| `user_service.dart:22` | `String get _orgId => _ref.read(orgIdProvider);` | **Fixed for streams / safe one-time action reads (B2.20U)** | `allUsersProvider` watches `orgIdProvider` and passes `orgId: orgId` to `watchUsers(orgId: orgId)` without creating a cycle. `createUser` / `createUserWithUid` read `_orgId` at submit time (server RLS enforces org scope). |
| `upload_queue_controller.dart:122` | `_matchesCurrentOwner` | **Safe and intentional** | Fresh dynamic check invoked during `processQueue` / `_purgeForeignTasks`. |
| `upload_queue_controller.dart:219` | `UploadQueueController.build()` | **Deferred (mitigated)** | One-time read in `AsyncNotifier.build()`; explicitly mitigated by `AuthService._clearAccountScopedState()` calling `clearForAccountChange()` and `ref.invalidate(uploadQueueProvider)` on account/org change (`auth_service.dart:35,42`). Out of six-service scope. |
| `upload_queue_controller.dart:418` | `enqueueImage` | **Safe and intentional** | One-time action snapshot tagging a newly queued upload with the active org. |
| `media_providers.dart:159` | `MediaGalleryController.loadMore` | **Safe and intentional** | One-time action read inside pagination (`build()` watches `orgIdProvider` at line 108; `if (!ref.mounted) return;` guards async write). |
| `settings_page.dart:698` | Label editor `_save()` | **Safe and intentional** | One-time user-triggered write in modal handler (guarded by `if (widget.readOnly) return;`). |
| `settings_page.dart:725` | Label editor `_reset()` | **Safe and intentional** | One-time user-triggered write in modal handler (guarded by `if (widget.readOnly) return;`). |

### All `.watch(orgIdProvider)` Occurrences in `app/lib/` (18 total)
`inventory_service.dart:13`, `inventory_provider.dart:11`, `integration_service.dart:101,107`, `quote_service.dart:13`, `quotes_provider.dart:18`, `settings_service.dart:18`, `settings_provider.dart:66`, `communication_service.dart:13`, `communications_provider.dart:11`, `user_management_provider.dart:14`, `clients_provider.dart:29` (PR #176), `appointments_provider.dart:11` (PR #176), `org_labels_provider.dart:6`, `media_providers.dart:22,35,108`, `media_gallery_page.dart:647`.

### Other Streams Verified
- `auth_service.dart:455` (`watchRequests()`): platform-admin request queue (not org-scoped).
- `document_service.dart:25,28`: retired fail-closed stub (`Stream.error(UnsupportedError(...))`).
- `org_labels_provider.dart:6`: already watches `orgIdProvider`.
- `clientDetail` / `appointmentDetail` / `quoteDetail`: stream by single row UUID (`eq('id', uuidVal)`), while their governing service providers now all watch `orgIdProvider` and `_idMapper` is cleared on account/org change.

---

## 5. Validation Results

- **`flutter analyze`:** `No issues found! (ran in 4.8s)`
- **Targeted regression suite** (`org_context_providers_test.dart`, `clients_provider_org_watch_test.dart`, `user_management_provider_test.dart`, `settings_page_test.dart`): **`14/14` passed** (`3s`).
- **Full `flutter test` suite:** **`263/263` passed** (`1m13s`; up from `256/256`, +7 new tests; zero failures).
- **Chrome IndexedDB web test** (`flutter test --platform chrome test/features/media/upload_queue_store_web_test.dart`): **`4/4` passed** (`39s`).
- **`m3tal-review` (`c1ab62b82b87d7f767d7760543d280819f08d663`, v1.1.0):**
  - `m3tal-review pr-review --base=origin/nightly` (all 12 tracked modified files, `+105 / -44`): **Approved — Security/Bug Gate `A` (100/100), Overall `A` (100/100), `0` Critical / High / Medium / Low / Suggestions**.
  - Note: `pr-review` scans tracked `git diff` files, so untracked `org_context_providers_test.dart` was verified by `flutter analyze` and `flutter test` (will be scanned automatically once committed in a PR).
  - `go test -v ./internal/review/rules/flutter/...` (in `/home/m3tal/apps/m3tal-review`, cached): `PASS` (all 12 positive Riverpod 3 factory cases allowed and all 9 negative invalid contexts still flagged).
- **CI-equivalent notes:**
  - `dart run build_runner build --delete-conflicting-outputs` was intentionally not run to avoid churning tracked `.g.dart` source hashes (zero `@riverpod` signatures changed; matches PR #176 precedent).

---

## 6. Security, Tenant-Isolation Implications & Deferred Items

- **Tenant isolation improved:** Eliminates cold-boot `'tester'` pinning and stale prior-org Realtime streams across all six services, and closes a real client-side cross-organization `SharedPreferences` settings leak in `ShopSettingsNotifier` (including missing-row and shop-less `su` cases). No RLS policies, Edge Functions, or server authorization checks were modified.
- **Residual / deferred items:**
  1. **Quote route deprecation decision:** `/quotes` remains routed and linked in `app_shell.dart` despite `stats_repository.dart:45` noting `"Quotes is fully deprecated/stubbed"`. Confirm separately whether to keep or remove the feature.
  2. **`UploadQueueController.build()` (`upload_queue_controller.dart:219`):** Currently uses `ref.read(orgIdProvider)` and relies on explicit invalidation in `AuthService._clearAccountScopedState()`. Out of six-service scope.
  3. **`UserManagementService.createUser()` (`user_management_provider.dart:84`):** Reads `_orgId` inside `createUserWithUid()` after `await secondaryClient.auth.signUp(...)`; RLS enforces tenant scope server-side. Consider passing `orgId` captured before the async gap in a future hardening pass.
  4. **Settings stream error handling:** `ShopSettingsNotifier.build()` calls `.listen(...)` without an `onError` callback (pre-existing behavior preserved to keep the diff scoped).
  5. **Legacy un-namespaced `SharedPreferences` keys (`settings_shop_name`, etc.):** No longer read or written; intentionally not migrated as fallback to prevent cross-org leaks.
  6. **Pre-existing staging/production items from B2.20T:** Unchanged (optional staging Worker redeploy for `Access-Control-Expose-Headers`, manual Vercel Protection Bypass revocation, `pg_net 0.20.4` `PUBLIC` grants, permanent Worker HTTPS route + prod CSP hostname, isolated fault injection, Google OAuth, SMTP Track D).
  7. **Next step:** Separate review and authorized integration into `nightly` (`nightly → rc → main`; update wiki only after `rc` is promoted into `main`).

---

## 7. Authorization & Safety Confirmation

No commits, pushes, PRs, merges, `rc`/`main` promotions, Supabase production/staging mutations, Cloudflare/R2/Vercel/DNS/secret changes, or RLS modifications occurred.
