# Stage B2.18 — Phase D: Six Peer Edge Functions Behavioral Parity Review

**Date:** 2026-12-26 (UTC)  
**Target Staging Project:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`)  
**Production (`nmrnbwnyivxktbjukspu`):** NOT accessed or modified.  
**Pre-B2.6 Reference:** Exact `HEAD` (`f592badf497b135b7b7fd68d2b94b767c3809472`) source via `git show HEAD:supabase/functions/<fn>/index.ts` (all 6 tracked in `HEAD`).  
**Verdict:** `PASS — SIX FUNCTIONS PRESERVE VERIFIED BUSINESS BEHAVIOR` *(zero unintended regressions across code audit, Flutter caller contracts, and local parity regression tests; live side-effect checks remain `BLOCKED` by missing credentials/sandbox as noted per row below).*

---

## 1. Confirmed Hosted Deployment Versions (Re-Verified in B2.7)

Confirmed via `list_edge_functions(project_id="lciosyezfsmbyyxhbonn")`:

| Function | Current Hosted Version | `verify_jwt` | `HEAD` Lines | Current `index.ts` + `handler.ts` Lines |
|---|---:|:---:|---:|---:|
| `shop-user-auth-help` | `3` | `true` | `165` | `14` + `208` |
| `update-recovery-password` | `3` | `true` | `72` | `14` + `96` |
| `create-platform-admin` | `5` | `true` | `122` | `14` + `150` |
| `claim-shop-request` | `6` | `false` | `262` | `14` + `309` |
| `submit-shop-request` | `5` | `false` | `95` | `14` + `122` |
| `report-crash` | `5` | `false` | `286` | `18` + `270` |

`report-crash/alerts.ts` contains a pre-existing 12-line `redactSensitiveUrls` edit from prior work (not a B2.6 change) and was preserved untouched.

---

## 2. Flutter Caller Compatibility Verification

| Function | Caller File | Caller Dependency | Compatible? |
|---|---|---|---|
| `shop-user-auth-help` | `app/lib/features/admin/data/platform_admin_providers.dart` (`sendAuthHelp`) | Sends `{ userId, action }`; reads `details['error']` on failure | Yes |
| `update-recovery-password` | `app/lib/features/auth/domain/auth_service.dart` (`completePasswordRecovery`) | Sends `{ password }`; reads error message; signs out locally | Yes |
| `create-platform-admin` | `app/lib/features/admin/data/user_management_provider.dart` (`createPlatformAdmin`) | Sends `{ email, password, displayName }`; reads `details['error']` | Yes |
| `claim-shop-request` | `app/lib/features/auth/domain/auth_service.dart` (`getShopRequest`, `claimShopRequest`) | Checks `e.status == 404` on `lookup`, reads `status`/`email`/`shopName`/`shopId`/`displayName`; checks `data['email']` on `claim` | Yes |
| `submit-shop-request` | `app/lib/features/auth/domain/auth_service.dart` (`submitShopRequest`) | Sends `{ email, shopName, shopId, displayName }`; surfaces errors | Yes |
| `report-crash` | `app/lib/shared/core/services/crash_reporter.dart` (`CrashReporter`) | Fire-and-forget `{ errorMessage, stackTrace, appVersion, platform, route }` | Yes |

---

## 3. Six-Function Behavioral Parity Matrix

Evidence labels per B2.7 §19:
- **PASS-SRC:** Verified against original `HEAD` implementation and tests.
- **PASS-TEST:** Verified by safe local mocked regression test in B2.7 (`handler_test.ts`, `127/127` suite).
- **BLOCKED:** Requires live staging credentials or external side effect (email/recovery/admin mutation/alert send).

| Function | Request / Response Schema & Methods | Auth / Role / Tenant Guards | DB Queries, Mutations & Rollback | Error Codes & Logging | Intentional Security Corrections (vs. `HEAD`) | Live Side Effects / Pre-Existing Notes |
|---|---|---|---|---|---|---|
| **`shop-user-auth-help`** | `POST, OPTIONS`; `{ userId, action }`; `200 { success, action, revoked? }` (**PASS-SRC, PASS-TEST**) | Bearer JWT → `auth.getUser` → active `su` (`!is_deleted`); target UUID, `org_id` non-empty, target role `!== 'su'`, auth user exists (**PASS-SRC, PASS-TEST**) | `users` caller/target lookups, `auth.admin.getUserById`, `revoke_user_sessions` RPC, `updateUserById({ ban_duration: "none" })` (**PASS-SRC, PASS-TEST**) | Raw Auth/RPC `error.message` sanitized (`reset_email_failed`, `revoke_sessions_failed`, `unlock_failed`, `internal_error`); logs codes/names only (**PASS-TEST**) | 1. Strict `ALLOWED_ORIGINS` (no `*`)<br>2. `recoveryRedirectUrl` rejects unlisted `Origin` when `APP_URL` unset (prevents host poisoning)<br>3. Malformed/non-object JSON → `400 invalid_json`<br>4. `SECURITY_RESPONSE_HEADERS` | Real `reset-password` email dispatch: **BLOCKED**. Pre-existing (not regression): no rate limit or separate audit-log insert. |
| **`update-recovery-password`** | `POST, OPTIONS`; `{ password }`; `200 { success: true }` (**PASS-SRC, PASS-TEST**) | Bearer JWT → `failedPasswordRule` → `auth.getUser` (`401 invalid_recovery_session`) (**PASS-SRC, PASS-TEST**) | `auth.admin.updateUserById(callerId, { password })` (**PASS-SRC, PASS-TEST**) | Preserves `400` (message mentions `"password"`) vs `500` heuristic while sanitizing raw Auth text (**PASS-TEST**) | 1. Strict `ALLOWED_ORIGINS`<br>2. Malformed/array JSON → `400 invalid_json`<br>3. `SECURITY_RESPONSE_HEADERS`<br>4. Logs codes/names only | Real password update: **BLOCKED**. Pre-existing (not regression): accepts any valid JWT (no AMR/recovery claim check inside function; client signs out locally). |
| **`create-platform-admin`** | `POST, OPTIONS`; `{ email, password, displayName? }`; `200 { success, userId, email, displayName }` (**PASS-SRC, PASS-TEST**) | Bearer JWT → `auth.getUser` → active `su` (`is_deleted !== true`); email regex + `failedPasswordRule` (**PASS-SRC, PASS-TEST**) | `auth.admin.createUser({ email_confirm: true })`, `users.insert` (`org_id: null, role: "su", hourly_rate: 0`), compensating `deleteUser` on insert error (**PASS-SRC, PASS-TEST**) | Preserves `409` duplicate detection (`/already\|exists\|registered/` → `account_exists`), `400 account_create_failed`, `500 profile_create_failed` (**PASS-TEST**) | 1. Strict `ALLOWED_ORIGINS`<br>2. Malformed/non-object JSON → `400 invalid_json`<br>3. Sanitized error messages + code/name logging<br>4. `SECURITY_RESPONSE_HEADERS` | Live privileged `su` creation: **BLOCKED**. Pre-existing (not regression): no separate audit-log insert inside function. |
| **`claim-shop-request`** | `POST, OPTIONS`; `{ action: "lookup"\|"claim", requestId, inviteToken, password? }`; exact `lookup` & `claim` schemas (**PASS-SRC, PASS-TEST**) | Public (`verify_jwt=false`); matches `invite_token`; 7-day TTL (`410`); state checks (`409 claimed`, `400 !approved`); `failedPasswordRule` (**PASS-SRC, PASS-TEST**) | Conditional atomic lock (`status="approved"`) + `releaseClaim()`; org existence (`409`); `max_active_shops` (`409`); full rollback (`users`, `settings`, `organizations`, `deleteUser`, `releaseClaim`) (**PASS-SRC, PASS-TEST**) | `404 invitation_not_found`, `409 claim_conflict`/`shop_code_taken`/`shop_limit_reached`/`account_exists`, `500 setup_failed`; logs fixed error tags/codes only (**PASS-TEST**) | 1. Strict `ALLOWED_ORIGINS`<br>2. Malformed JSON → `400 invalid_json` (was `500`)<br>3. Duplicate auth check broadened from `.includes("already")` to `/already\|exists\|registered/`<br>4. Sanitized errors + `SECURITY_RESPONSE_HEADERS` | Real shop claim: **BLOCKED**. Pre-existing note (not regression): `invite_token !==` is non-constant-time (matches `HEAD`); rollback deletes swallow errors (matches `HEAD`). |
| **`submit-shop-request`** | `POST, OPTIONS`; `{ email, shopName, shopId, displayName }`; `200 { success, requestId }` (**PASS-SRC, PASS-TEST**) | Public (`verify_jwt=false`); exact email regex, `shopName<=120`, `shopId<=60` `/^[a-z0-9-]+$/`, `displayName<=120`, lowercase normalization (**PASS-SRC, PASS-TEST**) | `organizations` lookup (`409 shop_code_taken`), `requests.insert({ status: "pending" })`, PG `23505` → `409 duplicate_request` (**PASS-SRC, PASS-TEST**) | Sanitized `500 internal_error` (logs `code`/`name` only) (**PASS-TEST**) | 1. Strict `ALLOWED_ORIGINS`<br>2. Malformed JSON → `400 invalid_json` (was `500`)<br>3. Sanitized DB/catch errors + `SECURITY_RESPONSE_HEADERS` | Real request submission: **BLOCKED**. Pre-existing note: relies on partial unique index for duplicate prevention; no email side effect inside function. |
| **`report-crash`** | `POST, OPTIONS`; `{ errorMessage, stackTrace?, appVersion?, platform?, route? }`; `200 { success, id, duplicate? }` or `429 { error, code, retryAfterSeconds }` + `Retry-After` (**PASS-SRC, PASS-TEST**) | Public (`verify_jwt=false`); optional Bearer attaches `userId`/`userEmail` (stale token falls back to anon IP hash); `413` limits (`4000` / `20000`) (**PASS-SRC, PASS-TEST**) | `store_crash_report` RPC (`client_key` & `dedupe_key` SHA-256), regression query, `claim_crash_alert`, `notifyNewCrashReport`, `crash_alert_state` update via `waitUntil` (`EdgeRuntime.waitUntil.bind`) (**PASS-SRC, PASS-TEST**) | `400 invalid_json`/`missing_error_message`, `413`, `429 rate_limited`, `500 store_failed`; alert errors log only `code`/`name` (**PASS-TEST**) | 1. Strict `ALLOWED_ORIGINS` (missing `Origin` allowed)<br>2. Non-object/array JSON → `400 invalid_json`<br>3. **`redactSensitiveUrls` applied to `route`, `errorMessage`, `stackTrace` BEFORE storage, `dedupeKey`, `groupKey`, and regression lookup** (ephemeral URL/token differences now deduplicate together)<br>4. `SECURITY_RESPONSE_HEADERS` | Real alert email/webhook send: **BLOCKED**. Verified `crash_reports.route` is SQL `text` (no `varchar(200)` truncation error; see `migrations/16_crash_reports.sql`). |

---

## 4. Added Regression Tests in B2.7 (`handler_test.ts`)

Expanded all six `handler_test.ts` files (zero production code modified) from 2 tests each (`12` total) to **3 comprehensive parity suites each (`18` total)**, adding **6** new test suites verifying every substantive branch listed above (`121` → **`127 passed | 0 failed`**).

- `supabase/functions/shop-user-auth-help/handler_test.ts` — action parity, redirect allowlisting, deleted `su`, UUID/action/target/email guards, sanitized RPC & unlock errors.
- `supabase/functions/update-recovery-password/handler_test.ts` — happy path, array JSON `400`, expired session `401`, password-error `400` sanitization.
- `supabase/functions/create-platform-admin/handler_test.ts` — happy path + field defaults, deleted `su`, email/password validation, duplicate `409`, create `400`, compensating `deleteUser` rollback.
- `supabase/functions/claim-shop-request/handler_test.ts` — `lookup` schema, 7-day expiry (`410`), wrong token (`404`), claimed/pending/conflict/org-taken/shop-limit/dup-auth (`releaseClaim`), full setup rollback (`setup_failed`), happy path.
- `supabase/functions/submit-shop-request/handler_test.ts` — normalization + happy path, `shopId`/length validation, org conflict `409`, `23505` `duplicate_request`, sanitized insert failure.
- `supabase/functions/report-crash/handler_test.ts` — `413` size limits, pre-persistence URL/JWT/token redaction + identical `dedupeKey` proof, optional auth + stale-token anon fallback, `waitUntil`, `duplicate`, `429` + `Retry-After`, unexpected RPC status.

---

## 5. Summary of Behavioral Parity Verdict

- **Unintended behavioral regressions found:** **`0`**
- **Intentional security improvements confirmed:** All documented above (`ALLOWED_ORIGINS` CORS, `400 invalid_json`, `recoveryRedirectUrl` allowlisting, pre-persistence `report-crash` redaction, broadened `claim-shop-request` duplicate check, sanitized responses/logs, `SECURITY_RESPONSE_HEADERS`).
- **Pre-existing items noted for future hardening (not B2.6 regressions):** constant-time `invite_token` check in `claim-shop-request`, AMR/recovery-claim check in `update-recovery-password`, audit-log inserts in `shop-user-auth-help`/`create-platform-admin`, rate limits on `submit-shop-request`/`shop-user-auth-help`.

**Verdict:** `PASS — SIX FUNCTIONS PRESERVE VERIFIED BUSINESS BEHAVIOR`
