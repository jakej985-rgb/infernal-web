# Stage B2.3 — Edge Function Remediation & Local Validation

**Scope:** Local development & disposable local Supabase testing only. Zero hosted deployments, Vault writes, secret changes, or production access occurred.  
**Worktree:** `/home/m3tal/apps/infernal-web-private-docs` (`feature/private-documents-id-scans` @ `f592badf497b135b7b7fd68d2b94b767c3809472`)

---

## 1. Files Changed in Stage B2.3 (Surgical Hardening Only)

| File | Change |
| --- | --- |
| [integration_security.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/shared/integration_security.ts) | Added `isJsonContentType(req)` helper (validates `application/json` media type case-insensitively; permits `; charset=utf-8`; rejects non-JSON media types such as `text/plain` or `application/json-patch+json`). |
| [send-email/index.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/send-email/index.ts) | Enforces `isJsonContentType(req)` → `415 Unsupported Media Type` immediately after method + `verifyWebhookRequest` auth check (before body parsing). |
| [sync-appointment/index.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/sync-appointment/index.ts) | Same `isJsonContentType(req)` → `415` enforcement immediately after method + webhook auth check. |
| [sync-contact/index.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/sync-contact/index.ts) | Same `isJsonContentType(req)` → `415` enforcement immediately after method + webhook auth check. |
| [save-smtp-config/index.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/save-smtp-config/index.ts) | Clears stale Google OAuth token columns (`google_access_token`, `google_refresh_token`, `google_expiry_date`, `google_calendar_id`) in `integration_secrets` and `google_email` / `google_scopes` in `integration_settings` when switching an org to SMTP. |
| [auth-google/index.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/auth-google/index.ts) | Clears stale `smtp_password` in `integration_secrets` and `smtp_host` / `smtp_port` (587) / `smtp_user` in `integration_settings` when switching an org to Google OAuth. |
| [integration_security_test.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/shared/integration_security_test.ts) | Added negative tests for `isJsonContentType`, `verifyWebhookRequest` (short configured secret → `503`, blank header → `401`), and `verifyOAuthState` (wrong signing secret, short signing secret → `oauth_state_unconfigured`, short nonce, disallowed redirect origin → `invalid_redirect`). |

*(No Flutter files, migrations, `supabase/config.toml`, Worker files, or R2 architecture files were modified in Stage B2.3.)*

---

## 2. Per-Function Verification & Authentication Decisions

- **`media-storage` (`verify_jwt = true`):** Reviewed against Migrations 36–43. Uses `media_*` RPCs, 4-class provider registry (`R2_*` only), immutable provenance, strict `ALLOWED_ORIGINS`, active `admin`/`artist` membership (`isShopMemberOf`), V-03 finalizing token lock, and cross-org `404` non-disclosure. Ready to redeploy over stale hosted v1 once `ALLOWED_ORIGINS` is set.
- **`disconnect-integration` (`verify_jwt = true`):** Local source already removed obsolete `smtp_password: null`, deletes only `.eq("org_id", orgId)` from `integration_secrets`, resets `integration_settings`, requires active shop `admin` (denies `artist`, `su`, cross-org `admin`), enforces `ALLOWED_ORIGINS`, redacts errors, and is idempotent when no integration exists. Ready to redeploy over broken hosted v2.
- **`send-email`, `sync-appointment`, `sync-contact` (`verify_jwt = false`):** All enforce `POST` (`405`), `verifyWebhookRequest` with SHA-256 constant-time comparison (`503` if unset/short, `401` if missing/invalid), `isJsonContentType` (`415`), bounded body size, strict event schema (`400`), authoritative DB re-fetch scoped to `(id, org_id)` (`404` cross-tenant), Google ID regexes, AES-256-GCM only, SSRF/port/header validation, and zero secret echo.
- **`auth-google` (`verify_jwt = false`):** Step 1 requires Bearer JWT + active shop `admin` + strict redirect allowlist; Step 2 requires HMAC-SHA256 signed state (600s TTL, ≥32-char `GOOGLE_OAUTH_STATE_SECRET`), re-verifies initiator is still active shop `admin`, clears stale `smtp_password` on connect, and enforces redirect allowlist. **Caller gap:** Flutter UI does not yet invoke `auth-google` Step 1.
- **`save-smtp-config`, `test-smtp-connection`, `get-google-contacts`, `sync-all-appointments` (`verify_jwt = true`):** All enforce `ALLOWED_ORIGINS`, active shop `admin`, SSRF/port validation (SMTP), AES-256-GCM (save), and sanitized errors.
- **`platform-email` (`verify_jwt = true`):** Active `su` only, `ALLOWED_ORIGINS`, `PLATFORM_SMTP_ENCRYPTION_KEY` (separate from shop key), AES-256-GCM, SSRF/port validation, sanitized errors. Ready to deploy.
- **`shop-user-auth-help` (`verify_jwt = true`):** Active `su` only; target must belong to a shop (`org_id` set) and not be `su`. Pre-existing wildcard CORS (`*`), raw `error.message` in `500`, and `Origin` fallback when `APP_URL` is unset (recommend setting `APP_URL`).
- **`update-recovery-password` (`verify_jwt = true`):** Recovery session JWT validated via `auth.getUser(token)`; enforces `failedPasswordRule`; updates only caller's own password. Pre-existing wildcard CORS (`*`) & raw `error.message`.
- **`private-documents` (`verify_jwt = true`):** Admin-only, fail-closed audit, PDF disabled by default (`PRIVATE_DOCS_ALLOW_PDF=false`). **Deferred** pending `R2_DOCS_*` and V-12 review.
- **`id-scans` (`verify_jwt = true`):** Admin-only (no `artist`, no `su`), opaque keys, JPEG/PNG/WebP ≤10 MiB, fail-closed audit. **HARD-BLOCKED** pending V-12 Cloudflare Worker broker completion.

### `supabase/config.toml` Check
Verified every single function's `verify_jwt` setting matches its exact authentication model above. **No changes required.**

---

## 3. Exact Test Commands & Results

| Command | Exit Code | Result |
| --- | ---: | --- |
| `deno check --no-lock --node-modules-dir=none supabase/functions/*/index.ts` (19 functions) | `0` | `DENO_CHECK_OK count=19` |
| `deno test --allow-read --no-lock --node-modules-dir=none supabase/functions/` | `0` | **`ok \| 106 passed \| 0 failed`** (`id-scans` 5, `media-storage` 65, `private-documents` 6, `report-crash` 17, `integration_security` 8, `shared_storage` 5) |
| `deno test --config workers/r2-signing-broker/deno.json --allow-read --no-lock --node-modules-dir=none workers/r2-signing-broker/src/broker_test.ts` | `0` | **`ok \| 13 passed \| 0 failed`** |
| Disposable local Supabase live negative & auth HTTP test suite (`supabase start` + Migration 00–43 + 57 assertions + `stop --no-backup`) | `0` | **`B23_LIVE_TESTS_PASSED=57`** |

*(Note on `workers/r2-signing-broker`: running without `--config workers/r2-signing-broker/deno.json` fails type-checking on Fetch API globals because of the parent repo's Deno defaults; passing `--config workers/r2-signing-broker/deno.json` passes 13/13 cleanly.)*

### Live Negative Test Coverage (`B23_LIVE_TESTS_PASSED=57`)
- `send-email`, `sync-appointment`, `sync-contact`: `GET` → `405`; missing secret → `401`; wrong secret → `401` (no secret echo); `Content-Type: text/plain` → `415`; malformed JSON → `400`; invalid event schema → `400`; nonexistent/cross-tenant `(id, org_id)` → `404`.
- `disconnect-integration`, `save-smtp-config`, `test-smtp-connection`, `get-google-contacts`, `sync-all-appointments`, `platform-email`: missing JWT → `401`; invalid JWT → `401`; valid JWT + `Origin: https://evil.example` → `403`.
- `auth-google`: Step 1 missing JWT → `401`; `artist` → `403`; disallowed `redirectUrl` → `400`; active `admin` → `200` (`accounts.google.com`); Step 2 missing state → `400`; unsigned state → `400`; **signed expired state → `400`**.
- `disconnect-integration`: `artist` → `403`; `su` → `403`; cross-org `admin` → `403`; own-org active `admin` with no integration → `200` (idempotent); `org-b` secret untouched.
- `save-smtp-config`: missing `SMTP_ENCRYPTION_KEY` → `503`; metadata IP `169.254.169.254` → `400`.
- `send-email`: cross-tenant `(b23-org-a, commB.id)` → `404`; invalid/legacy ciphertext → `500` (no secret/ciphertext echo) and marks `communications.status = 'FAILED'`.
- `platform-email`: shop `admin` → `403`.
- **Unit-tested separately (`integration_security_test.ts`):** `verifyWebhookRequest` returns `503` when `INTERNAL_WEBHOOK_SECRET` is unset or `< 32` UTF-8 bytes (aligned post-Migration 44; 31 bytes rejected with `503`, 32 bytes accepted).

### Local Gateway Observation
During local testing, Supabase CLI's local `kong/2.8.1` gateway responded to `OPTIONS` preflight with `200` and injected `Access-Control-Allow-Origin: *` on responses even when the Edge Function returned `403`. Hosted staging CORS header behavior MUST be verified directly on `infernal-web-preview` during B2.5 Track C3.

---

## 4. Remaining Blockers & Security Notes
- **V-12 (High — independent track):** `workers/r2-signing-broker/src/index.ts` remains fail-closed `503 prototype_not_deployable`; blocks `id-scans` and real ID scans.
- **DNS rebinding (Medium residual):** `nodemailer` resolves DNS at TCP connect time (documented limitation in `integration_security.ts`).
- **Stateless OAuth nonce (Low residual):** `auth-google` HMAC state nonce is not persisted server-side within its 10m TTL (Google auth codes are single-use).
- **Pre-existing peer functions (Medium deferred):** `shop-user-auth-help`, `update-recovery-password`, `create-platform-admin`, `claim-shop-request`, `submit-shop-request`, `report-crash` retain wildcard CORS and raw `error.message` responses (unchanged to avoid breaking existing recovery/public callers; tracked outside B2 core webhook scope).
- **Flutter `auth-google` caller gap:** No Flutter code currently calls `auth-google` Step 1.
