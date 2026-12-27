# Stage B2.1 — Complete Runtime Dependency & Deployment Audit

**Audit Date:** 2026-12-26 (UTC)  
**Target Staging Project:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`, PostgreSQL `17.12.0.010`, `pg_net 0.20.4`)  
**Production (`nmrnbwnyivxktbjukspu`):** NOT accessed.  
**Worktree / Branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472`  
**Mode:** Read-only audit. Zero deployments, secret changes, Vault writes, or hosted mutations performed.

---

## 1. Complete Edge Function Inventory (19 Local Functions)

Local source contains **19** Edge Functions under `supabase/functions/` (excluding `shared/`). Hosted staging currently has **14** deployed and **5** absent.

| Function name | Local source | Hosted deployment | Hosted version & `verify_jwt` | `config.toml` `verify_jwt` | Required secrets (names only) | Database dependencies | External dependencies | Callers | Current status |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `media-storage` | `supabase/functions/media-storage/index.ts` | Present | v1 (`verify_jwt: true`) | `true` | `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `ALLOWED_ORIGINS`, `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_BUCKET_NAME`, `R2_ENDPOINT` (opt: `R2_REGION`) | `users`, `storage_providers`, `organization_storage_usage`, `media_objects`, `media_upload_sessions`, `storage_audit_logs`, `media_*` RPCs | Cloudflare R2 (`private_media` bucket) | `media_edge_api.dart`, `storage_admin_providers.dart` | **Stale** (deployed from pre-Migration-36 worktree; missing `ALLOWED_ORIGINS`) |
| `private-documents` | `supabase/functions/private-documents/index.ts` | **Absent** | — | `true` | `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `ALLOWED_ORIGINS`, `R2_DOCS_ACCOUNT_ID`, `R2_DOCS_ACCESS_KEY_ID`, `R2_DOCS_SECRET_ACCESS_KEY`, `R2_DOCS_BUCKET_NAME`, `R2_DOCS_ENDPOINT` (opt: `R2_DOCS_REGION`, `PRIVATE_DOCS_ALLOW_PDF`) | `users`, `clients`, `appointments`, `storage_providers`, `organization_storage_usage`, `client_documents`, `document_upload_sessions`, `document_audit_logs`, `document_*` RPCs | Dedicated private R2 (`private_document`) | `private_documents_api.dart` | **Missing / Blocked** (missing `R2_DOCS_*`, `ALLOWED_ORIGINS`; V-12 runtime isolation pending broker) |
| `id-scans` | `supabase/functions/id-scans/index.ts` | **Absent** | — | `true` | `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `ALLOWED_ORIGINS`, `R2_ID_SCANS_ACCOUNT_ID`, `R2_ID_SCANS_ACCESS_KEY_ID`, `R2_ID_SCANS_SECRET_ACCESS_KEY`, `R2_ID_SCANS_BUCKET_NAME`, `R2_ID_SCANS_ENDPOINT` (opt: `R2_ID_SCANS_REGION`) | `users`, `clients`, `storage_providers`, `organization_storage_usage`, `client_id_scans`, `id_scan_upload_sessions`, `id_scan_audit_logs`, `id_scan_*` RPCs | Isolated private R2 (`id_scan`) | `id_scans_api.dart` | **Missing / Blocked** (V-12 hard gate: Worker broker prototype fail-closed `503`; no `R2_ID_SCANS_*` secrets) |
| `send-email` | `supabase/functions/send-email/index.ts` | Present | v2 (`verify_jwt: true`) | `false` | `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `INTERNAL_WEBHOOK_SECRET`, `SMTP_ENCRYPTION_KEY`, `GOOGLE_CLIENT_ID`*, `GOOGLE_CLIENT_SECRET`* | `communications`, `clients`, `integration_settings`, `integration_secrets` | SMTP server (nodemailer) or Gmail API + Google OAuth token refresh | `pg_net` trigger `on_communication_created_trigger` | **Stale & Misconfigured** (v2 unauthenticated, hardcoded CBC key, wrong `verify_jwt`, missing secrets) |
| `sync-appointment` | `supabase/functions/sync-appointment/index.ts` | Present | v2 (`verify_jwt: true`) | `false` | `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `INTERNAL_WEBHOOK_SECRET`, `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET` | `appointments`, `integration_settings`, `integration_secrets` | Google Calendar API v3 + OAuth token refresh | `pg_net` trigger `on_appointment_changes_trigger` | **Stale & Misconfigured** (wrong `verify_jwt`, missing `INTERNAL_WEBHOOK_SECRET` & Google OAuth secrets) |
| `sync-contact` | `supabase/functions/sync-contact/index.ts` | Present | v2 (`verify_jwt: true`) | `false` | `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `INTERNAL_WEBHOOK_SECRET`, `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET` | `clients`, `integration_settings`, `integration_secrets` | Google People API v1 + OAuth token refresh | `pg_net` trigger `on_client_changes_trigger` | **Stale & Misconfigured** (v2 unauthenticated, path traversal risk, wrong `verify_jwt`, missing secrets) |
| `auth-google` | `supabase/functions/auth-google/index.ts` | Present | v2 (`verify_jwt: true`) | `false` | `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`, `ALLOWED_ORIGINS`, `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`, `GOOGLE_OAUTH_STATE_SECRET` (rec: `GOOGLE_REDIRECT_URI`) | `users`, `integration_secrets`, `integration_settings` | Google OAuth 2.0 + UserInfo API | Browser OAuth initiation/callback (no Flutter caller currently wired) | **Stale & Misconfigured** (v2 unauthenticated Step 1, unsigned state, open redirect, wrong `verify_jwt`) |
| `disconnect-integration` | `supabase/functions/disconnect-integration/index.ts` | Present | v2 (`verify_jwt: true`) | `true` | `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`, `ALLOWED_ORIGINS` | `users`, `integration_secrets`, `integration_settings` | None | `integration_service.dart` | **Stale & Broken** (v2 writes obsolete `smtp_password: null`, no role/org check, wildcard CORS) |
| `save-smtp-config` | `supabase/functions/save-smtp-config/index.ts` | Present | v2 (`verify_jwt: true`) | `true` | `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`, `ALLOWED_ORIGINS`, `SMTP_ENCRYPTION_KEY` | `users`, `integration_secrets`, `integration_settings` | DNS (`Deno.resolveDns`) | `integration_service.dart` | **Stale** (missing `SMTP_ENCRYPTION_KEY`, `ALLOWED_ORIGINS`; local version adds GCM + SSRF + active-admin check) |
| `test-smtp-connection` | `supabase/functions/test-smtp-connection/index.ts` | Present | v2 (`verify_jwt: true`) | `true` | `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`, `ALLOWED_ORIGINS` | `users` | DNS + external SMTP server | `integration_service.dart` | **Stale** (missing `ALLOWED_ORIGINS`; local version enforces SSRF + active-admin check + `orgId`) |
| `get-google-contacts` | `supabase/functions/get-google-contacts/index.ts` | Present | v2 (`verify_jwt: true`) | `true` | `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`, `ALLOWED_ORIGINS`, `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET` | `users`, `integration_secrets` | Google People API v1 | `integration_service.dart` | **Stale** (missing `ALLOWED_ORIGINS` and Google OAuth secrets) |
| `sync-all-appointments` | `supabase/functions/sync-all-appointments/index.ts` | Present | v2 (`verify_jwt: true`) | `true` | `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`, `ALLOWED_ORIGINS`, `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET` | `users`, `integration_settings`, `integration_secrets`, `appointments` | Google Calendar API v3 | `integration_service.dart` | **Stale** (missing `ALLOWED_ORIGINS` and Google OAuth secrets) |
| `platform-email` | `supabase/functions/platform-email/index.ts` | **Absent** | — | `true` | `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `ALLOWED_ORIGINS`, `PLATFORM_SMTP_ENCRYPTION_KEY` | `users`, `platform_email_settings`, `platform_email_secrets` | DNS + external SMTP server | `platform_admin_providers.dart` | **Missing** (missing `PLATFORM_SMTP_ENCRYPTION_KEY`, `ALLOWED_ORIGINS`) |
| `shop-user-auth-help` | `supabase/functions/shop-user-auth-help/index.ts` | **Absent** | — | `true` | `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY` (rec: `APP_URL`) | `users`, `revoke_user_sessions` RPC, Supabase Auth Admin API | Supabase Auth email delivery | `platform_admin_providers.dart` | **Missing** (pre-existing wildcard CORS & raw `error.message` noted) |
| `update-recovery-password` | `supabase/functions/update-recovery-password/index.ts` | **Absent** | — | `true` | `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY` | Supabase Auth Admin API | None | `auth_service.dart` | **Missing** (pre-existing wildcard CORS & raw `error.message` noted) |
| `create-platform-admin` | `supabase/functions/create-platform-admin/index.ts` | Present | v2 (`verify_jwt: true`) | `true` | `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY` | `users`, Supabase Auth Admin API | None | `user_management_provider.dart` | **Present** (pre-existing wildcard CORS & raw `error.message` noted) |
| `claim-shop-request` | `supabase/functions/claim-shop-request/index.ts` | Present | v3 (`verify_jwt: false`) | `false` | `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY` | `requests`, `organizations`, `platform_settings`, `settings`, `users`, Auth Admin API | None | `auth_service.dart` | **Present** (pre-existing wildcard CORS & raw `error.message` noted) |
| `submit-shop-request` | `supabase/functions/submit-shop-request/index.ts` | Present | v2 (`verify_jwt: false`) | `false` | `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY` | `organizations`, `requests` | None | `auth_service.dart` | **Present** (pre-existing wildcard CORS & raw `error.message` noted) |
| `report-crash` | `supabase/functions/report-crash/index.ts` | Present | v2 (`verify_jwt: false`) | `false` | `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY` (opt: `CRASH_ALERT_WEBHOOK_URL`, `RESEND_API_KEY`, `CRASH_ALERT_EMAIL_FROM`, `CRASH_ALERT_EMAIL_TO`, `CRASH_ALERT_COOLDOWN_MINUTES`, `CRASH_ALERT_DASHBOARD_URL`) | `users`, `crash_reports`, `crash_alert_state`, `store_crash_report` RPC, `claim_crash_alert` RPC | Optional Slack/Discord/Google Chat webhook or Resend API | `crash_reporter.dart` | **Present** (alert channels off by default; pre-existing wildcard CORS & raw `error.message` noted) |

*\*Google OAuth credentials are needed by `send-email` only when an organization uses `type = 'google'` and its token requires refresh.*

---

## 2. Source / Deployment Drift (Confirmed via Hosted `get_edge_function`)

| Function | Hosted `ezbr_sha256` prefix | Confirmed Hosted vs. Local Drift |
| --- | --- | --- |
| `disconnect-integration` | `731c23d5` (v2) | Hosted still writes obsolete `smtp_password: null` (breaks against Migration 42 schema), has **no** role/org authorization check (any signed-in user could disconnect any org), uses wildcard CORS (`*`), and returns raw `error.message`. Local fixes all four. |
| `send-email` | `75e68537` (v2) | Hosted has **no** `x-webhook-secret` verification, uses unauthenticated **AES-256-CBC** with hardcoded fallback key `"infernal-ink-steel-suite-salt-key"`, lacks `org_id` scoping on `clients`/`communications` queries, trusts payload fields, lacks SSRF/port/header validation, leaks raw `error.message`, and has `verify_jwt: true`. Local fixes all + adds `Content-Type: application/json` enforcement (B2.3). |
| `sync-contact` | `c94bccab` (v2) | Hosted has **no** `x-webhook-secret` verification, no Google resource name validation (path traversal vector), lacks `org_id` scoping on `clients` updates, trusts payload fields, leaks raw `error.message`, and has `verify_jwt: true`. Local fixes all + adds `Content-Type: application/json` enforcement (B2.3). |
| `sync-appointment` | `410694c7` (v2) | Deployed same batch (`created_at: 1797933560450`) as `sync-contact`/`send-email` with `verify_jwt: true`; stale pre-remediation build. Local enforces webhook auth, authoritative DB re-fetch, Google ID validation, `Content-Type` check, and safe errors. |
| `auth-google` | `6cde59b4` (v2) | Hosted has **no** Step 1 authentication, **unsigned JSON OAuth state** (`JSON.stringify({ orgId, redirectUrl })` — full account-binding CSRF), **open redirect**, wildcard CORS (`*`), raw error leakage, and `verify_jwt: true` (breaks Google callback). Local enforces active-admin Step 1 JWT, HMAC-SHA256 signed state with 10m TTL, initiator re-verification, redirect allowlist, stale `smtp_password` cleanup (B2.3), and safe errors. |
| `media-storage` | `e867a9e7` (v1) | Deployed from an earlier worktree (`updated_at: 1798164088137`) before Migrations 36–43. Must be redeployed from `feature/private-documents-id-scans` after `ALLOWED_ORIGINS` is provisioned. |
| `save-smtp-config`, `test-smtp-connection`, `get-google-contacts`, `sync-all-appointments` | `f2f49176`, `9259c3ef`, `e9851c45`, `51100f0d` (v2) | All deployed at `1797933560450` (pre-remediation baseline) before `integration_security.ts`, active-admin checks, AES-256-GCM, SSRF protection, and `ALLOWED_ORIGINS` enforcement. |
| `private-documents`, `id-scans`, `platform-email`, `shop-user-auth-help`, `update-recovery-password` | — | Never deployed to `infernal-web-preview`. |

**Caller gap observed:** Flutter (`app/lib/`) does **not** currently contain any caller invoking `auth-google` directly. Before enabling Google OAuth for shops, Flutter integration UI must wire authenticated Step 1 `POST` (`Authorization: Bearer <jwt>`, `{ orgId, redirectUrl }`) → `{ authUrl }` rather than navigating directly to `GET /functions/v1/auth-google?orgId=...`.

---

## 3. Webhook Trigger Architecture Findings

Verified on staging `infernal-web-preview` (post-Migration 43):
- **Triggers (all `enabled = 'O'`, `SECURITY DEFINER`, owned by `postgres`, `search_path = public, pg_temp`, `EXECUTE` revoked from `PUBLIC`/`anon`/`authenticated`):**
  1. `on_client_changes_trigger` on `public.clients` (`AFTER INSERT OR UPDATE OR DELETE`) → `public.on_client_changes()` → `POST {base_url}/functions/v1/sync-contact`
  2. `on_appointment_changes_trigger` on `public.appointments` (`AFTER INSERT OR UPDATE OR DELETE`) → `public.on_appointment_changes()` → `POST {base_url}/functions/v1/sync-appointment`
  3. `on_communication_created_trigger` on `public.communications` (`AFTER INSERT WHEN type='Email' AND direction='OUTBOUND' AND status='PENDING'`) → `public.on_communication_created()` → `POST {base_url}/functions/v1/send-email`
- **Base URL construction (`public.function_base_url()`):** Reads Vault `functions_base_url`, then `app.settings.functions_base_url`; validates strict HTTPS origin (or loopback HTTP for local config); refuses `request.headers->>'host'` except when `app.settings.environment` is `local`/`development`/`test` AND host is loopback. Returns `NULL` (fails closed with `RAISE WARNING`) if unset or invalid.
- **Secret retrieval (`public.integration_webhook_secret()`):** Reads Vault `integration_webhook_secret`, then `app.settings.integration_webhook_secret`; requires length ≥ 16; `EXECUTE` restricted to `service_role` (and `postgres` owner). Fails closed with `RAISE WARNING` when unset — **currently unset on staging (`vault_secret_names: []`)**, so zero webhook HTTP requests are sent.
- **Headers & payload:** Sends `Content-Type: application/json`, `x-webhook-secret: <secret>`, and `{ type, table, schema, record, [old_record] }`.
- **Queue & retry behavior:** `pg_net` inserts requests into `net.http_request_queue` asynchronously and dispatches them via its background worker without automatic retries on `4xx`/`5xx`. Responses persist in `net._http_response` (~6h TTL). Local Edge Functions return concise plain-text status messages and never echo `x-webhook-secret` or exception details.
- **Accepted temporary staging risk (`pg_net 0.20.4`):** Migration 43 removed all explicit `postgres → anon/authenticated` grants on schema `net` and `net.http_{get,post,delete}`. Inherited `supabase_admin → PUBLIC` grants remain (unrevocable by `postgres`); staging relies on API-gateway isolation (`net` excluded from `PGRST_DB_SCHEMAS`, `pg_graphql` disabled, zero `net` tables in Realtime, `anon`/`authenticated` `NOLOGIN`, zero untrusted login roles). **Must be revisited before production (`pg_net 1.0.0+`).**

---

## 4. JWT Verification & Authentication Matrix

| Function | `verify_jwt` | Caller Type | Auth Mechanism | Tenant / Identity Enforcement | Why `verify_jwt` Is Set This Way |
| --- | :---: | --- | --- | --- | --- |
| `send-email` | `false` | Internal `pg_net` trigger | `x-webhook-secret` header (SHA-256 constant-time check vs. `INTERNAL_WEBHOOK_SECRET`, `503` if unset, `401` if invalid) | Re-fetches `communications` by `(id, org_id)` and `clients` by `(id, org_id)` | `pg_net` sends no user JWT; disabling gateway JWT is safe only because `verifyWebhookRequest` fails closed in code. |
| `sync-appointment` | `false` | Internal `pg_net` trigger | Same `x-webhook-secret` mechanism | Re-fetches `appointments` by `(id, org_id)` for non-`DELETE`; validates Google IDs | Same as above. |
| `sync-contact` | `false` | Internal `pg_net` trigger | Same `x-webhook-secret` mechanism | Re-fetches `clients` by `(id, org_id)` for non-`DELETE`; validates `people/...` regex | Same as above. |
| `auth-google` | `false` | Step 1: shop admin; Step 2: Google OAuth browser callback | Step 1: Bearer JWT validated via `auth.getUser()` + active shop `admin`; Step 2: HMAC-SHA256 signed `state` (`orgId`, `userId`, `redirectUrl`, `nonce`, `exp` 600s) + initiator re-verified as active shop `admin` | `orgId` bound in signed state & re-verified in `users` | Browser redirect from Google carries no `Authorization` header; Step 1 enforces JWT in code and Step 2 verifies HMAC state + initiator. |
| `disconnect-integration` | `true` | Flutter app (shop admin) | Gateway JWT + `auth.getUser()` + `isAuthorizedShopCaller(..., ["admin"])` | `org_id === body.orgId`, rejects `artist`, `su`, deleted | Authenticated browser/app call; defense-in-depth JWT at gateway + code. |
| `save-smtp-config` | `true` | Flutter app (shop admin) | Same as above | Same as above | Same as above. |
| `test-smtp-connection` | `true` | Flutter app (shop admin) | Same as above | Same as above | Same as above. |
| `get-google-contacts` | `true` | Flutter app (shop admin) | Same as above | Same as above | Same as above. |
| `sync-all-appointments` | `true` | Flutter app (shop admin) | Same as above | Same as above + `.eq("org_id", orgId)` | Same as above. |
| `media-storage` | `true` | Flutter app (shop member) | Gateway JWT + `auth.getUser()` + `admin`/`artist` check (plus read-only `su` aggregates) | DB RPCs lock org usage & enforce `organization_id` | Authenticated app call. |
| `private-documents` | `true` | Flutter app (shop admin) | Gateway JWT + `auth.getUser()` + admin-only check | DB RPCs enforce `organization_id` & fail-closed audit | Authenticated app call. |
| `id-scans` | `true` | Flutter app (shop admin) | Gateway JWT + `auth.getUser()` + admin-only (no `artist`, no `su`) | DB RPCs enforce `organization_id` & fail-closed audit | Authenticated app call. |
| `platform-email` | `true` | Flutter app (platform `su`) | Gateway JWT + `auth.getUser()` + active `role = 'su'` | Platform singleton (`id = 1`) | Authenticated platform-admin call. |
| `shop-user-auth-help` | `true` | Flutter app (platform `su`) | Gateway JWT + `auth.getUser()` + active `role = 'su'` | Target must have `org_id` set and `role != 'su'` | Authenticated platform-admin call. |
| `create-platform-admin` | `true` | Flutter app (platform `su`) | Gateway JWT + `auth.getUser()` + active `role = 'su'` | Creates `role = 'su'`, `org_id = null` | Authenticated platform-admin call. |
| `update-recovery-password` | `true` | Flutter app (recovery session) | Gateway JWT + `auth.getUser(token)` | Scoped to `callerData.user.id` | Recovery session carries a valid Supabase JWT. |
| `claim-shop-request` | `false` | Public invite page | Request UUID + `invite_token` match + 7-day expiry + atomic `status = 'approved' -> 'claimed'` lock | Scoped to matched `requests` row | Anonymous visitor has no session yet. |
| `submit-shop-request` | `false` | Public signup page | Field validation + partial unique index on open `shop_id` | Creates `pending` request only | Anonymous visitor has no session yet. |
| `report-crash` | `false` | App pre-/post-login | Optional JWT for attribution; DB-side dedupe & IP/user rate limit via `store_crash_report` | Inserts into `crash_reports` only | Crashes occur before sign-in. |

---

## 5. Complete Secret Dependency Matrix (Names Only)

Currently provisioned on staging `infernal-web-preview` (12 Edge Function secrets; 0 Vault secrets):
- Auto-injected: `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_DB_URL`, `SUPABASE_JWKS`, `SUPABASE_PUBLISHABLE_KEYS`, `SUPABASE_SECRET_KEYS`.
- Existing media R2: `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_BUCKET_NAME`, `R2_ENDPOINT` (updated `2026-12-25T01:55:26Z`).

**Missing / Required for Stage B2+:**

| Name | Consumer(s) | Source | Purpose | Sensitivity | Rotation | Scope | Required for | Validation (no value printed) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `ALLOWED_ORIGINS` | All storage, integration, OAuth & `platform-email` functions | Edge Function secret | Explicit comma-separated CORS & OAuth redirect origin allowlist (fails closed `[]` when unset) | Non-secret config | Update secret & redeploy/restart | Platform (per env) | Browser calls & OAuth redirect | `supabase secrets list` + CORS preflight test (`200` allowed, `403` evil origin) |
| `INTERNAL_WEBHOOK_SECRET` | `send-email`, `sync-appointment`, `sync-contact` | Edge Function secret | Verifies `x-webhook-secret` header from `pg_net` triggers (`>= 32` UTF-8 bytes enforced; recommended: `openssl rand -hex 32` = 64 ASCII bytes/chars) | **Secret** | Coordinated update with Vault `integration_webhook_secret` | Platform | Webhook endpoints | `supabase secrets list` + `401` on wrong secret |
| `integration_webhook_secret` | `public.integration_webhook_secret()` (called by 3 triggers) | **Supabase Vault** | Matching secret sent by `pg_net` triggers in `x-webhook-secret` header | **Secret** | Rotate via `vault.update_secret(...)` matched to Edge secret | Platform | DB-to-Edge webhooks | Query `vault.secrets` for `name` + `updated_at` only (never `decrypted_secret`) |
| `functions_base_url` | `public.function_base_url()` (called by 3 triggers) | **Supabase Vault** | Exact trusted HTTPS base URL (`https://lciosyezfsmbyyxhbonn.supabase.co`) | Non-secret config | Update only if project ref changes | Platform | DB-to-Edge webhooks | Query `vault.secrets` for `name` + test `SELECT public.function_base_url()` |
| `SMTP_ENCRYPTION_KEY` | `save-smtp-config`, `send-email` | Edge Function secret | HKDF root material for AES-256-GCM encryption of shop `integration_secrets.smtp_password` (`>= 32` bytes recommended) | **Secret** | Re-save shop SMTP credentials after rotation (no dual-key fallback) | Platform | Shop SMTP email | `supabase secrets list` + `503` absent vs `200` save test |
| `PLATFORM_SMTP_ENCRYPTION_KEY` | `platform-email` | Edge Function secret | Separate HKDF root material for AES-256-GCM encryption of `platform_email_secrets.smtp_password` | **Secret** | Re-save platform SMTP credentials after rotation | Platform | Platform admin email | `supabase secrets list` + `503` absent vs `200` save test |
| `GOOGLE_CLIENT_ID` | `auth-google`, `shared/google-client.ts` | Edge Function secret | Google OAuth 2.0 client ID | Config (paired w/ secret) | Rotate in Google Cloud Console + update secret | Platform | Google OAuth/Sync | `supabase secrets list` + Step 1 authUrl check |
| `GOOGLE_CLIENT_SECRET` | `auth-google`, `shared/google-client.ts` | Edge Function secret | Google OAuth 2.0 client secret | **Secret** | Rotate in Google Cloud Console + update secret | Platform | Google OAuth/Sync | `supabase secrets list` |
| `GOOGLE_OAUTH_STATE_SECRET` | `auth-google` | Edge Function secret | HMAC-SHA256 signing key for OAuth `state` (`>= 32` chars required) | **Secret** | Rotate immediately (invalidates in-flight 10m OAuth attempts) | Platform | Google OAuth | `supabase secrets list` + `503` when unset |
| `GOOGLE_REDIRECT_URI` | `auth-google` | Edge Function secret | Explicit callback URL (`https://lciosyezfsmbyyxhbonn.supabase.co/functions/v1/auth-google`); avoids trusting `url.origin` | Non-secret config | Update when domain/project changes | Platform | Google OAuth (rec.) | `supabase secrets list` + Step 1 `redirect_uri` param |
| `APP_URL` | `shop-user-auth-help` | Edge Function secret | Explicit base URL for recovery email redirect instead of request `Origin` | Non-secret config | Update per environment | Platform | Password reset emails (rec.) | `supabase secrets list` |
| `R2_DOCS_*` (`ACCOUNT_ID`, `ACCESS_KEY_ID`, `SECRET_ACCESS_KEY`, `BUCKET_NAME`, `ENDPOINT`, opt `REGION`) | `private-documents` | Edge Function secret *(interim; V-12 target is Worker broker)* | Dedicated `private_document` R2 bucket access | **Secret** | Rotate bucket-scoped R2 token | Platform / bucket | Private documents | **Deferred / blocked on V-12 decision** |
| `PRIVATE_DOCS_ALLOW_PDF` | `private-documents` | Edge Function secret | Feature flag (`false` default) | Non-secret config | Toggle as needed | Platform | Optional PDF uploads | `supabase secrets list` |
| `R2_ID_SCANS_*` (`ACCOUNT_ID`, `ACCESS_KEY_ID`, `SECRET_ACCESS_KEY`, `BUCKET_NAME`, `ENDPOINT`, opt `REGION`) | `id-scans` | Edge Function secret *(blocked for real ID scans; V-12 requires Worker broker)* | Dedicated `id_scan` R2 bucket access | **Secret (Highest)** | Rotate bucket-scoped R2 token | Platform / bucket | ID scans | **Hard-blocked until Worker broker ready** |
| `CRASH_ALERT_*` / `RESEND_API_KEY` | `report-crash` | Edge Function secret | Optional crash alerts (`CRASH_ALERT_WEBHOOK_URL`, `RESEND_API_KEY`, `CRASH_ALERT_EMAIL_FROM`, `CRASH_ALERT_EMAIL_TO`, `CRASH_ALERT_COOLDOWN_MINUTES`, `CRASH_ALERT_DASHBOARD_URL`) | Secret (`WEBHOOK_URL`, `RESEND_API_KEY`) / config | Rotate in provider | Platform | Optional alerting | Absent = disabled cleanly |
| Per-shop credentials | `integration_secrets` table | Postgres (service_role only) | `google_access_token`, `google_refresh_token`, `google_expiry_date`, `google_calendar_id`, AES-256-GCM `smtp_password` | **Secret** | Disconnect/reconnect or re-save | Per shop (`org_id`) | Shop email/sync | Row count only (never select values) |

---

## 6. Security Issues & Deployment Blockers

### Critical / High Findings in **Currently Deployed Staging Builds** (Resolved Locally — Require Redeploy)
1. **Unauthenticated webhooks + hardcoded AES-256-CBC key** (`send-email` v2, `sync-contact` v2, `sync-appointment` v2).
2. **Unauthenticated OAuth initiation + unsigned state CSRF + open redirect** (`auth-google` v2).
3. **Broken `disconnect-integration` v2** (`smtp_password: null`, no role/org check — cross-tenant disconnect possible).
4. **Stale `media-storage` v1** (pre-Migration-36 build).
5. **Wrong gateway JWT flags** on `send-email`, `sync-appointment`, `sync-contact`, `auth-google` (`verify_jwt: true` instead of `false`).

### Remaining Medium / Low Findings (in Local Source — Tracked)
- **Medium (Accepted for staging only):** `pg_net 0.20.4` `supabase_admin`-owned `PUBLIC` grants on schema `net` / queue / response tables. Mitigated by API-gateway isolation; production gate requires `pg_net 1.0.0+` or Support action.
- **Medium (Pre-existing, outside B2 scope):** `shop-user-auth-help`, `update-recovery-password`, `create-platform-admin`, `claim-shop-request`, `submit-shop-request`, and `report-crash` still use wildcard CORS (`*`) and return raw `error.message` in `500` responses; `shop-user-auth-help` falls back to request `Origin` when `APP_URL` is unset.
- **Medium (Known residual):** `nodemailer` resolves DNS independently at TCP connect (short-TTL DNS rebinding limitation; documented in `integration_security.ts`).
- **Low (Known residual):** `auth-google` HMAC OAuth state nonce is not persisted server-side for single-use consumption within the 10-minute window (Google authorization codes themselves are single-use).
- **High (Independent track — V-12):** `workers/r2-signing-broker/src/index.ts` remains fail-closed `503` and no `BrokerStorageProvider` exists. Static R2 credentials share project-wide `Deno.env`. **Blocks real ID scans (`id-scans`)** and warrants review before provisioning `R2_DOCS_*`.

## 7. Recommended Remediation Order
1. Approve secret architecture (B2.2) and provision non-storage Edge Function secrets (`ALLOWED_ORIGINS`, `INTERNAL_WEBHOOK_SECRET`, `SMTP_ENCRYPTION_KEY`, `PLATFORM_SMTP_ENCRYPTION_KEY`, optional `APP_URL` & Google OAuth secrets).
2. Provision Vault entries (`functions_base_url`, `integration_webhook_secret`).
3. Deploy remediated functions in the staged dependency order in [stage-b2-4-staging-deployment-manifest.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-4-staging-deployment-manifest.md) (explicit `--project-ref lciosyezfsmbyyxhbonn`, explicit `--no-verify-jwt` only for the 4 functions).
4. Execute synthetic staging validation (B2.5) without real customer data or real ID scans.
5. Keep `id-scans` (and `R2_ID_SCANS_*` / `R2_DOCS_*`) blocked behind the separate Worker broker readiness gate.
