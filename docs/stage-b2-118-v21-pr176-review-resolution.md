# Stage B2.118 (V-21) — PR #176 Review Resolution & Nightly Completion (B2.20R)

**Date:** 2026-12-26 (UTC)  
**Verdict:** **PARTIAL** — PR #177 is confirmed merged and **live** on `nightly` with all HTTP security headers, strict CSP, and `/app_init.js` verified at the Vercel edge (`dpl_GjZ4qi1NBWBN9G4Eveyt7XSbmMQ4`). Both inline review threads on PR #176 were technically validated as deterministic regex false positives, answered with exact source/generated-code/test evidence, and resolved (`isResolved: true`). **PR #176 was intentionally NOT merged** because `m3tal-pr-review`'s formal GitHub `CHANGES_REQUESTED` review (`PRR_kwDOSUjwjs8AAAABhH7gGA`) remains outstanding, and B2.20R forbids both dismissing reviews and merging while a formal change request remains outstanding.

---

## 1. PR #177 Preservation & Live Merged `nightly` Verification

- **PR #177:** `MERGED` into `nightly` at `2026-12-26T23:30:09Z` — https://github.com/jakej985-rgb/infernal-web/pull/177
- **Merge commit / `origin/nightly` HEAD:** `00033c43c046910607a47b3829f7a250c1fffca0` (all 8 files preserved: `vercel.json`, `app/web/app_init.js`, `app/web/index.html`, `workers/r2-signing-broker/src/broker.ts`, `broker_test.ts`, B2.20O/B2.20P docs, and `stage-b2-final-readiness-report.md`).
- **Live Vercel deployment:** `dpl_GjZ4qi1NBWBN9G4Eveyt7XSbmMQ4` (`READY`), aliased to `https://infernal-web-git-nightly-m3tal-creates.vercel.app` (`githubCommitSha: 00033c43c046910607a47b3829f7a250c1fffca0`).
- **Live merged `nightly` edge header check (`vc curl`, read-only):**
  - `/` → `HTTP/2 200`
  - `content-security-policy`: `default-src 'self'; script-src 'self' 'wasm-unsafe-eval' https://www.gstatic.com https://vercel.live; ...` (zero `'unsafe-inline'`, zero `'unsafe-eval'` in `script-src`)
  - `permissions-policy: camera=(), microphone=(), geolocation=()`
  - `referrer-policy: strict-origin-when-cross-origin`
  - `strict-transport-security: max-age=63072000; includeSubDomains; preload`
  - `x-content-type-options: nosniff`
  - `x-frame-options: DENY`
  - `/app_init.js` → `HTTP/2 200`, `content-type: application/javascript; charset=utf-8`, `x-content-type-options: nosniff`
  - Served `index.html` references `<script src="app_init.js" defer></script>` (inline scripts removed).
- **Untouched refs:** `origin/rc` `784998470ae17a581b5cd13801d3c454260586e0`, `origin/main` `3abd3c6254a995fc341bd593d69e990d347ce19c`.
- **Verification layer distinction:**
  - *Live merged `nightly` (PR #177):* Deployment SHA, alias, edge CSP/security headers, `/app_init.js`, and served `index.html` verified directly on `https://infernal-web-git-nightly-m3tal-creates.vercel.app`.
  - *Live preview / local staging E2E (B2.20O/B2.20P):* Interactive `PrivateDocumentsSection` / `IdScansSection` UI click-through, `0` CSP violations, admin cold-boot `1 Active Clients`, artist restrictions, and legacy/broker media E2E. *(Note: admin cold-boot fix lives in unmerged PR #176, so it is NOT yet in live merged `nightly`.)*
  - *Undeployed:* `workers/r2-signing-broker/src/broker.ts` `Access-Control-Expose-Headers` is merged in `nightly` git history but **NOT deployed** to `infernal-r2-signing-broker-staging`.

---

## 2. PR #176 Technical Analysis of `watch-outside-build` Findings

- **PR #176:** https://github.com/jakej985-rgb/infernal-web/pull/176 (`fix/b2-org-id-watch-clients-appointments` → `nightly`, head SHA `01402b96d9804795ca0ef025c380abe2066a7604`).
- **Exact locked versions (`app/pubspec.lock`):**
  - `flutter_riverpod`: `3.3.2-dev.2`
  - `riverpod`: `3.3.2-dev.2`
  - `riverpod_annotation`: `4.0.3-dev.2`
  - `riverpod_generator`: `4.0.4-dev.3`
- **Generated provider semantics:**
  - [appointments_provider.g.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/appointments/data/appointments_provider.g.dart#L12-L46): `AppointmentServiceProvider extends $FunctionalProvider<AppointmentService, AppointmentService, AppointmentService> with $Provider<AppointmentService>`, invoking `appointmentService(ref)` synchronously inside `create(Ref ref)` (`isAutoDispose: true`).
  - [clients_provider.g.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/clients/data/clients_provider.g.dart#L64-L92): `ClientServiceProvider extends $FunctionalProvider<ClientService, ClientService, ClientService> with $Provider<ClientService>`, invoking `clientService(ref)` synchronously inside `create(Ref ref)` (`isAutoDispose: true`).
- **Verdict on findings:** **Confirmed deterministic regex false positives (`review-dart` offline rule).** Both `ref.watch(orgIdProvider);` calls execute inside `@riverpod` provider factory `create(Ref ref)` bodies — the exact required Riverpod 3.x API for reactive provider dependencies — NOT inside widget callbacks, event handlers, or async methods.
- **Lifecycle & security validation (§4):**
  - Initial `orgIdProvider` value `'tester'` transitions to `'staging-shop-a'` once auth resolves.
  - Both `clientServiceProvider` and `appointmentServiceProvider` are recreated (`clients_provider_org_watch_test.dart`, passing in CI `Flutter analyze and tests` `256/256`).
  - All downstream stream providers (`filteredClients`, `clientDetail`, `filteredClientsWithLifecycle`, `clientLifecycle`, `dashboardStatsRepositoryProvider`, `todaysAppointments`, `allAppointments`, `upcomingAppointments`, `appointmentDetail`) call `ref.watch(clientServiceProvider)` / `ref.watch(appointmentServiceProvider)`, so Riverpod cancels prior `'tester'` subscriptions and re-subscribes for the resolved `org_id`.
  - Precedent: matches [media_providers.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/features/media/data/media_providers.dart#L21-L24).
  - Circular dependency check: `app/lib/features/auth/` has zero references to `clientServiceProvider` or `appointmentServiceProvider` (`NO_AUTH_CYCLE`).
  - RLS & tenant isolation: unchanged (`is_shop_member(org_id)`).
  - No code modification was required on PR #176; no corrective commit was pushed.

---

## 3. Review-Thread Responses, Resolution & Merge Gate

| Thread | File / Line | Reply URL | Thread Status |
|---|---|---|---|
| `PRRT_kwDOSUjwjs7JM-rn` | `app/lib/features/appointments/data/appointments_provider.dart:11` | https://github.com/jakej985-rgb/infernal-web/pull/176#discussion_r5063461898 | `isResolved: true` |
| `PRRT_kwDOSUjwjs7JM-rv` | `app/lib/features/clients/data/clients_provider.dart:29` | https://github.com/jakej985-rgb/infernal-web/pull/176#discussion_r5063461956 | `isResolved: true` |

- **Branch protection (`nightly`):** Required status checks = `Flutter analyze and tests`, `Deno alert tests`, `Supabase security checks`, `Promotion flow` (all `SUCCESS` on PR #176). `required_approving_review_count=0`, `required_conversation_resolution=false`, `enforce_admins=true`.
- **PR #176 CI checks:** `Flutter analyze and tests` (`PASS`, `4m17s`), `Deno alert tests` (`PASS`, `14s`), `Supabase security checks` (`PASS`, `2m23s`), `Promotion flow` (`PASS`, `5s`), `Password reset end-to-end` (`PASS`, `3m59s`), `Vercel` (`PASS`, `READY`), `Vercel Preview Comments` (`PASS`), `Devin Review` (`PASS`), `m3tal-review` (`FAIL` — deterministic false positive). Codex review failed due to account usage limit.
- **Why PR #176 was NOT merged:** `m3tal-pr-review` submitted a formal GitHub `CHANGES_REQUESTED` review (`PRR_kwDOSUjwjs8AAAABhH7gGA`). Re-running the offline regex bot on unchanged code reproduces `CHANGES_REQUESTED`, and B2.20R strictly prohibits both dismissing reviews (§5) and merging while a formal change request remains outstanding (§6).
- **Operator action to complete merge:** Review the two resolved explanations above, dismiss `PRR_kwDOSUjwjs8AAAABhH7gGA` (false-positive offline regex rule on `@riverpod` provider factories) if satisfied, and merge PR #176 into `nightly` — then verify live `nightly` cold-boot `Active Clients` count.

---

## 4. Six-Service Audit (Separate Follow-Up Scope — Unchanged)

Preserved verbatim from B2.20Q (none modified in B2.20R):
- `inventory_service.dart`: confirmed defect (also not in `supabase_realtime`).
- `user_service.dart`: potential defect — **do NOT blindly add `ref.watch(orgIdProvider)`** due to circular dependency with `auth_service.dart:48`; refactor `user_management_provider.dart` to pass `orgId` into `watchUsers(String orgId)`.
- `integration_service.dart`: confirmed defect (`integration_settings` in `supabase_realtime`).
- `quote_service.dart`: confirmed defect, deprecated/low impact (not in `supabase_realtime`).
- `settings_service.dart`: confirmed defect (`settings` in `supabase_realtime`).
- `communication_service.dart`: confirmed defect (`communications` in `supabase_realtime`).

---

## 5. Staging & Production Safety Confirmation

- **Staging DB (read-only post-check):** `staging-shop-a` `used=122616 / reserved=0`, `staging-shop-b` `used=6030 / reserved=0`, `media_objects=2`, active docs/ID-scans/clients=`0`, audit logs `98 / 113 / 55 / 497`.
- **Worker:** dark (`404 error code: 1042`); not redeployed.
- **Secrets / Vercel bypass / legacy R2:** unchanged.
- **Production (`nmrnbwnyivxktbjukspu`, `infernal-media`, `inkandsteel.xyz`, prod Vercel), `rc`, `main`:** untouched.
- **Local worktree note:** B2.20Q (`stage-b2-117`) and B2.20R (`stage-b2-118`) reports and `stage-b2-final-readiness-report.md` index updates (`107.`, `108.`) sit locally alongside untouched `deno.lock` (PR #176 was not pushed with extra doc commits to avoid changing its verified head SHA `01402b96d9804795ca0ef025c380abe2066a7604`).

---

## 6. Remaining Blockers Before `rc` / `main` / Production

1. Operator dismisses bot `CHANGES_REQUESTED` review (`PRR_kwDOSUjwjs8AAAABhH7gGA`) on PR #176 (if satisfied with the technical validation), merges PR #176 into `nightly`, and verifies merged `nightly` cold-boot `Active Clients` count & artist restrictions.
2. Follow-up fix in `m3tal-review` (`review-dart`) rule `watch-outside-build` to recognize `@riverpod` provider factory `create(Ref ref)` bodies (prevents recurring false positives).
3. Separate follow-up PR for the 6 audited org-scoped services.
4. Optional staging Worker redeploy (`Access-Control-Expose-Headers`) and Vercel Protection Bypass revocation.
5. Pre-existing production gates (`pg_net 0.20.4` `PUBLIC` grants, permanent Worker HTTPS route + prod broker CSP hostname, isolated R2/audit-writer fault injection, Google OAuth, SMTP Track D) before `nightly → rc → main` promotion; update project wiki only after `rc` is promoted into `main`.
