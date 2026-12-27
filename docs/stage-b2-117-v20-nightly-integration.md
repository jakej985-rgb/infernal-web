# Stage B2.117 (V-20) — Nightly Integration of B2.20P (B2.20Q)

**Date:** 2026-12-26 (UTC)  
**Verdict:** **PARTIAL** — Both zero-conflict PRs targeting `nightly` are open with all required CI checks passing (and live Vercel edge security headers verified on PR #177's preview); PRs remain **unmerged** awaiting operator review/merge per authorization boundaries, live merged `nightly` verification follows merge, staging Worker redeploy for `Access-Control-Expose-Headers` remains unapplied, and pre-existing production gates remain open.

---

## 1. Starting Git State & Worktree Preservation

- Remote refs verified (unchanged): `nightly` `17d0e230612a2544399e49b519d0b0e44cf1980a`, `rc` `784998470ae17a581b5cd13801d3c454260586e0`, `main` `3abd3c6254a995fc341bd593d69e990d347ce19c`.
- Starting feature worktree `/home/m3tal/apps/infernal-web-private-docs`: `docs/b2-readiness-and-audit-trail` @ `59064d2e72080145ea5c70757e6d2b10ff24c642` (verified ancestor of `origin/nightly`).
- Open PRs before campaign: `none`.
- Primary worktree `/home/m3tal/apps/infernal-web` and checkpoint worktree `/home/m3tal/apps/infernal-web-checkpoint`: untouched.
- Excluded: `deno.lock` (pre-existing untracked file, preserved untouched).

---

## 2. Six-Service Organization-Provider Audit (§2)

All six services call `_ref.read(orgIdProvider)` inside their service class while their provider factories omit `ref.watch(orgIdProvider)`. Staging `supabase_realtime` currently publishes: `appointments`, `clients`, `communications`, `integration_settings`, `organizations`, `requests`, `settings`, `users` *(not `inventory` or `quotes`)*. None of the six have cold-boot or org-switch lifecycle tests.

| Service | Provider / `_orgId` / Stream | `watches orgId`? | Realtime Table Published? | Classification | Evidence & Recommendation |
|---|---|---|---|---|---|
| **inventory** | [inventory_service.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/shared/core/services/inventory_service.dart#L12-L29) (`L12-14`, `L21`, `L23-28`) | No | No | **Confirmed defect** | `watchInventoryItems()` captures `_orgId` at stream creation (`'tester'` on cold boot). Zero org-lifecycle tests. Follow-up PR: add `ref.watch(orgIdProvider);` in `inventoryService(Ref ref)`. |
| **user** | [user_service.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/shared/core/services/user_service.dart#L13-L30) (`L13-15`, `L22`, `L24-29`) | No | Yes (`users`) | **Potential defect (do NOT add blind `ref.watch`)** | `auth_service.dart:48` calls `ref.watch(userServiceProvider)`, and `orgIdProvider` watches `authServiceProvider`. Adding `ref.watch(orgIdProvider)` directly in `userService` would create a **Riverpod circular dependency**. Only `_FakeUserService` exists in `user_management_provider_test.dart`. Follow-up PR: watch `orgIdProvider` in `user_management_provider.dart` and pass `orgId` into `watchUsers(String orgId)`. |
| **integration** | [integration_service.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/shared/core/services/integration_service.dart#L100-L122) (`L100-102`, `L114`, `L116-121`) | No | Yes (`integration_settings`) | **Confirmed defect** | `watchIntegrationConfigProvider` (`L105`) watches `integrationServiceProvider`, so `watchConfig()` pins to `'tester'` / prior org if mounted early or across org switches. Mutations (`saveSmtpConfig`, `getGoogleContacts`, `syncAllAppointments`) read `_orgId` at call time. Zero org-lifecycle tests. Follow-up PR: add `ref.watch(orgIdProvider);` in `integrationService(Ref ref)`. |
| **quote** | [quote_service.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/shared/core/services/quote_service.dart#L12-L29) (`L12-14`, `L21`, `L23-28`) | No | No | **Confirmed defect (low impact / deprecated)** | `watchQuotes()` captures `_orgId` at stream creation. `stats_repository.dart:45` notes `"Quotes is fully deprecated/stubbed"`. Zero org-lifecycle tests. Follow-up: add `ref.watch(orgIdProvider);` if/when revived, or remove dead stream. |
| **settings** | [settings_service.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/shared/core/services/settings_service.dart#L17-L33) (`L17-19`, `L25`, `L27-32`) | No | Yes (`settings`) | **Confirmed defect** | Watched from `settings_provider.dart:67`; `watchSettings()` pins to `'tester'` / prior org if mounted early or across org switches. `upsert` mutations read `_orgId` at call time. Zero org-lifecycle tests. Follow-up PR: add `ref.watch(orgIdProvider);` in `settingsService(Ref ref)`. |
| **communication** | [communication_service.dart](file:///home/m3tal/apps/infernal-web-private-docs/app/lib/shared/core/services/communication_service.dart#L12-L29) (`L12-14`, `L21`, `L23-28`) | No | Yes (`communications`) | **Confirmed defect** | Watched from `communications_provider.dart:10`; `watchCommunications()` pins to `'tester'` / prior org if mounted early or across org switches. Zero org-lifecycle tests. Follow-up PR: add `ref.watch(orgIdProvider);` in `communicationService(Ref ref)`. |

*(None of these six services were modified in B2.20Q, preserving strict B2.20P PR scope.)*

---

## 3. PR Structure, Commits & Included/Excluded Files

Both branches were created cleanly off `origin/nightly` (`17d0e230612a2544399e49b519d0b0e44cf1980a`) with zero file overlap and zero merge conflicts. Associated B2.20O/B2.20P reports were placed in PR #177 to avoid conflict on `docs/stage-b2-final-readiness-report.md`.

### PR #176 — Flutter `orgIdProvider` Watch Fix
- **URL:** https://github.com/jakej985-rgb/infernal-web/pull/176
- **Branch:** `fix/b2-org-id-watch-clients-appointments` → `nightly`
- **Commit:** `01402b96d9804795ca0ef025c380abe2066a7604`
- **Files (3, +39 / -0):**
  - `app/lib/features/clients/data/clients_provider.dart`
  - `app/lib/features/appointments/data/appointments_provider.dart`
  - `app/test/features/clients/clients_provider_org_watch_test.dart`
- **Status:** `OPEN`, `MERGEABLE`, `mergeStateStatus=UNSTABLE` (due solely to non-required `m3tal-review` false positives below).
- **CI Checks:**
  - `CI/Flutter analyze and tests`: **PASS** (`4m17s`)
  - `CI/Deno alert tests`: **PASS** (`14s`)
  - `CI/Supabase security checks`: **PASS** (`2m23s`)
  - `CI/Promotion flow`: **PASS** (`5s`)
  - `CI/Password reset end-to-end`: **PASS** (`3m59s`)
  - `Vercel` (`dpl_9eG2mhEkYQiH6wmhSHprMfN7Vd35`): **PASS** (`READY`)
  - `Vercel Preview Comments`: **PASS**
  - `Devin Review`: **PASS** (full review skipped)
  - `m3tal-review`: **FAIL** (non-required; 2 deterministic regex false positives `watch-outside-build` on `clients_provider.dart:29` and `appointments_provider.dart:11` — both are `@riverpod` provider factory functions where `ref.watch()` is the required Riverpod pattern, matching `media_providers.dart:22`)
  - `Codex Review`: failed due to Codex account usage limits (not a code finding)

### PR #177 — Web CSP/Security Headers, Worker Expose-Headers & B2.20O/P Reports
- **URL:** https://github.com/jakej985-rgb/infernal-web/pull/177
- **Branch:** `feat/b2-web-csp-worker-expose-headers` → `nightly`
- **Commit:** `2bcde37c5685e559e1e143d182495aca283c541e`
- **Files (8, +385 / -14):**
  - `vercel.json`
  - `app/web/index.html`
  - `app/web/app_init.js`
  - `workers/r2-signing-broker/src/broker.ts` *(locally verified only — NOT deployed to staging Worker)*
  - `workers/r2-signing-broker/src/broker_test.ts`
  - `docs/stage-b2-115-v18-nightly-interactive-verification.md`
  - `docs/stage-b2-116-v19-nightly-ui-security-hardening.md`
  - `docs/stage-b2-final-readiness-report.md`
- **Status:** `OPEN`, `MERGEABLE`, `mergeStateStatus=CLEAN`.
- **CI Checks (`9/9` successful):**
  - `CI/Flutter analyze and tests`: **PASS** (`3m46s`)
  - `CI/Deno alert tests`: **PASS** (`20s`)
  - `CI/Supabase security checks`: **PASS** (`2m35s`)
  - `CI/Promotion flow`: **PASS** (`4s`)
  - `CI/Password reset end-to-end`: **PASS** (`5m18s`)
  - `m3tal-review`: **PASS** (`A` 98/100 Security/Bug Gate, `0` Critical/High/inline findings)
  - `Vercel` (`dpl_6HVnnt1FonbKyekjC77u1R8D5Juz`): **PASS** (`READY`)
  - `Vercel Preview Comments`: **PASS**
  - `Devin Review`: **PASS**
  - `Codex Review`: failed due to Codex account usage limits (not a code finding)

### Excluded Files
- `deno.lock` (untracked pre-existing local file, preserved untouched).
- Unrelated primary worktree files (`app/analysis_options.yaml`, `app/pubspec.lock`, `.wrangler/`, `supabase/.temp/`).
- This report (`docs/stage-b2-117-v20-nightly-integration.md`) and its index entry (`107.` in `stage-b2-final-readiness-report.md`), created locally post-CI to record exact PR URLs, SHAs, and check outcomes without causing extra CI churn on PR #177.

---

## 4. Validation & Security Review

- **Pre-push validation (B2.20P + B2.20Q):**
  - `flutter analyze`: no issues found · `flutter test`: **`256/256`** · `flutter build web --release`: clean · `scripts/test_direct_paths.mjs`: **`24/24`**
  - `deno check`: clean (8 Edge + 4 Worker entrypoints) · `deno test`: **`132/132`** (`17/65/26/24`)
  - `node --test scripts/v12-broker-preflight_test.mjs`: **`5/5`**
  - `node --check app/web/app_init.js` & `vercel.json` parse: valid
  - B2.20P real-Chromium UI + CSP suite: **`17/18`** (`1` harness sidebar-click miss on `Documents`; `0` CSP violations; `0` console/page errors)
  - Secret scan across all 11 B2.20P files: `0` real secrets (1 pre-existing synthetic mock URL `X-Amz-Signature=secret-put-sig` / `secret-get-sig` in `workers/r2-signing-broker/src/broker_test.ts:68,74`).
- **CSP check:** `script-src 'self' 'wasm-unsafe-eval' https://www.gstatic.com https://vercel.live` — zero `'unsafe-inline'`, zero `'unsafe-eval'`, zero bare `https:` or `*.workers.dev` wildcards.
- **Worker CORS check:** `Access-Control-Expose-Headers: Content-Disposition, X-Content-Type-Options, Cache-Control, Content-Length` is emitted only when `Origin` is in `deps.allowedOrigins`; disallowed origins return `403` without `ACAO` or `Access-Control-Expose-Headers`. **Not yet deployed to `infernal-r2-signing-broker-staging`.**
- **Live Vercel preview edge header verification (PR #177 `https://infernal-86joxiuoh-m3tal-creates.vercel.app/`):**
  - `HTTP/2 200` on `/` with exact `content-security-policy`, `permissions-policy: camera=(), microphone=(), geolocation=()`, `referrer-policy: strict-origin-when-cross-origin`, `strict-transport-security: max-age=63072000; includeSubDomains; preload`, `x-content-type-options: nosniff`, `x-frame-options: DENY`.
  - `HTTP/2 200` on `/app_init.js` (`content-type: application/javascript; charset=utf-8`, `x-content-type-options: nosniff`); confirmed `<script src="app_init.js" defer></script>` in served HTML.
- **Vercel Protection Bypass metadata (unchanged, not revoked):** `PB_COUNT: 1`, `scope="automation-bypass"`, `ssoProtection: {"deploymentType": "all_except_custom_domains"}` (secret never printed or read).

---

## 5. Staging & Production Safety Confirmation

- **Staging DB baseline (read-only verified post-PR):** `staging-shop-a` `used=122616 / reserved=0`, `staging-shop-b` `used=6030 / reserved=0`, `media_objects=2`, active docs/ID-scans/clients=`0`, audit logs `98 / 113 / 55 / 497` (unchanged since end of B2.20P).
- **Worker:** dark (`404 error code: 1042`). Broker allowlists empty; all 5 legacy `R2_*` secrets intact.
- **Production (`nmrnbwnyivxktbjukspu`, `infernal-media`, `inkandsteel.xyz`, prod Vercel):** untouched. `rc` and `main` unchanged.
- **PR merging:** NOT performed (left for operator).

---

## 6. Remaining Blockers & Next Steps

1. Operator reviews and merges **PR #176** and **PR #177** into `nightly` (PR #176's `m3tal-review` failure is verified regex false positive; both are `MERGEABLE`).
2. After merge, run §8 live `nightly` post-merge verification (`https://infernal-web-git-nightly-m3tal-creates.vercel.app`) confirming merged SHA, live response headers, zero CSP violations, admin cold-boot `Active Clients`, artist restrictions, and legacy/broker media behavior.
3. Optional separate authorizations: redeploy staging Worker for `Access-Control-Expose-Headers`, revoke Vercel Protection Bypass entry, and open follow-up PR fixing the 5 confirmed defects + `user_management_provider.dart` refactor from Section 2.
4. Pre-existing production gates remain before `rc`/`main`/production promotion: `pg_net 0.20.4` `PUBLIC` grants, permanent Worker HTTPS route + production broker CSP hostname, isolated R2/audit-writer fault injection, Google OAuth, and SMTP Track D.
5. Preserve mandatory progression `nightly → rc → main`; update project wiki only after `rc` is promoted into `main`.
