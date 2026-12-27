# Stage B2.9 — Phase 0: Staging Secret Provisioning and Verification

**Verdict:** `PARTIAL — SOME SECRETS PROVISIONED; REMAINING DEPENDENCIES DOCUMENTED`

---

## 1. Authorization and Scope

This report records the authorized Phase 0 staging secret provisioning and read-only verification for `infernal-web-preview` (`lciosyezfsmbyyxhbonn`).

### Authorized operations performed
- Read-only inspection of Stage B2 documentation (`stage-b2-1` through `stage-b2-8` and `stage-b2-final-readiness-report`), `docs/media-storage.md`, `supabase/config.toml`, `.env.example`, and all 19 local Edge Functions' secret consumption code.
- Read-only inspection of staging Edge Function secret **names and `updated_at` timestamps only** (digests and values excluded).
- Read-only inspection of `vault.secrets` metadata only (`vault.decrypted_secrets` was **never** queried).
- In-memory CSPRNG generation and provisioning of **5** approved Phase 0 Edge Function environment secrets (`ALLOWED_ORIGINS`, `APP_URL`, `INTERNAL_WEBHOOK_SECRET`, `SMTP_ENCRYPTION_KEY`, `PLATFORM_SMTP_ENCRYPTION_KEY`) via a mode-`0600` tmpfs file under `/dev/shm` (zero CLI secret arguments, zero persistent disk file, zeroed and unlinked immediately).
- Non-disruptive post-provisioning verification of secret names, timestamps, Vault emptiness, trigger definitions/state, `pg_net` queue/response counts, migration history, Edge Function bundle hashes, and database record counts.
- Creation of this local evidence report.

### Explicitly NOT performed (out of scope / deferred)
- Production Supabase (`nmrnbwnyivxktbjukspu`) was not accessed, queried, or modified.
- Zero Vault entries (`functions_base_url`, `integration_webhook_secret`) were created or modified — intentionally deferred to Phase 4 due to the live trigger activation boundary (see Sections 11 and 12).
- Zero Google OAuth secrets (`GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`, `GOOGLE_OAUTH_STATE_SECRET`, `GOOGLE_REDIRECT_URI`) were created or invented.
- Zero `R2_*`, `R2_DOCS_*`, `R2_ID_SCANS_*`, `PRIVATE_DOCS_ALLOW_PDF`, or `CRASH_ALERT_*` / `RESEND_API_KEY` secrets were created or modified.
- Zero Edge Functions or Cloudflare Workers were deployed, redeployed, or deleted.
- Zero `pg_net` grants, triggers, migrations, RLS policies, or R2 settings were modified.
- Zero emails, OAuth exchanges, webhooks, or synthetic DML workflows were executed.
- Zero Flutter or application source files were modified.
- Zero Git commits, pushes, merges, PRs, branch switches, resets, cleans, or stashes were executed.
- Primary (`/home/m3tal/apps/infernal-web`) and checkpoint (`/home/m3tal/apps/infernal-web-checkpoint`) worktrees were not inspected or touched.

---

## 2. Workspace Baseline

Verified inside `/home/m3tal/apps/infernal-web-private-docs` before provisioning:

| Field | Value |
|---|---|
| Repository root | `/home/m3tal/apps/infernal-web-private-docs` |
| Branch | `feature/private-documents-id-scans` |
| HEAD | `f592badf497b135b7b7fd68d2b94b767c3809472` |
| Staged files | `0` |
| Modified tracked files | `51` |
| Untracked files (pre-report) | `68` (`83` total `git status --short` lines) |
| Stashes | `0` |
| Env / secret-related filenames (names only, no contents read) | `.env.example`, `docs/stage-b2-2-secret-architecture.md`, `supabase/config.toml`, `supabase/migrations/12_integration_secrets.sql`, `supabase/.temp/start-secrets`, `workers/r2-signing-broker/wrangler.example.toml` |

All pre-existing worktree changes were preserved untouched.

---

## 3. Verified Staging Project Identity

Confirmed via Supabase MCP `get_project(id="lciosyezfsmbyyxhbonn")`, `list_migrations`, and explicit `--remote=lciosyezfsmbyyxhbonn` CLI targeting:

| Field | Value |
|---|---|
| Project name | `infernal-web-preview` |
| Project ref | `lciosyezfsmbyyxhbonn` |
| Organization slug | `ynzkdoyaipbirehyotbj` |
| Region | `us-east-2` |
| Status | `ACTIVE_HEALTHY` |
| PostgreSQL version | `17.12.0.010` (`ga`, `17.12`) |
| `pg_net` version | `0.20.4` |
| Applied migrations | `35` (`00`, `12`–`20`, `20261223182753`, `21`–`44`; `44` recorded once) |
| Supabase CLI version | `3.8.0` |

> **CLI label note:** Supabase CLI `3.8.0` prints `· production` to label a project's primary database branch (`"environment":"production"`). Verified explicitly by ref `lciosyezfsmbyyxhbonn` and name `infernal-web-preview` that only staging was targeted.

---

## 4. Source Files and Documentation Inspected

### Documentation
- `docs/stage-b2-1-runtime-dependency-audit.md`
- `docs/stage-b2-2-secret-architecture.md`
- `docs/stage-b2-3-edge-function-remediation.md`
- `docs/stage-b2-4-staging-deployment-manifest.md`
- `docs/stage-b2-5-staging-validation-plan.md`
- `docs/stage-b2-6-security-remediation.md`
- `docs/stage-b2-7-security-regression-results.md`
- `docs/stage-b2-8-migration-44-staging-application.md`
- `docs/stage-b2-final-readiness-report.md`
- `docs/media-storage.md` (lines 1–60, 2460–2560 — confirmed Nightly Preview staging origin `https://infernal-web-git-nightly-m3tal-creates.vercel.app` and `http://localhost:3000`)

### Source & Configuration
- All `Deno.env.get(...)` calls across all 19 Edge Functions under `supabase/functions/` (plus `shared/`)
- `supabase/functions/shared/integration_security.ts` (`deriveGcmKey`, `encryptSecretGcm`, `decryptSecretGcm`, `verifyWebhookRequest`, `MIN_WEBHOOK_SECRET_BYTES = 32`)
- `supabase/functions/shared/storage/security_utils.ts` (`parseAllowedOrigins`)
- `supabase/functions/platform-email/index.ts`
- `supabase/functions/save-smtp-config/index.ts`
- `supabase/functions/send-email/index.ts`
- `supabase/functions/shop-user-auth-help/index.ts`
- `supabase/functions/auth-google/index.ts`
- `supabase/functions/media-storage/provider.ts`
- `supabase/config.toml`
- Live staging SQL definitions for `public.function_base_url()`, `public.integration_webhook_secret()`, `public.on_client_changes()`, `public.on_appointment_changes()`, and `public.on_communication_created()`.

---

## 5. Secret Consumer Matrix

*(Verified directly from code; zero discrepancies found between local source, Migration 44, and `stage-b2-2`.)*

| Secret | Storage location | Consumers | Required format | Existing status | Action |
|---|---|---|---|---|---|
| `ALLOWED_ORIGINS` | Edge Function env | `auth-google`, `disconnect-integration`, `get-google-contacts`, `id-scans`, `media-storage`, `platform-email`, `private-documents`, `save-smtp-config`, `sync-all-appointments`, `test-smtp-connection` | Comma-separated exact HTTPS origins (loopback HTTP allowed explicitly), no `*`, no paths | `ABSENT` | **Provisioned** (`https://infernal-web-git-nightly-m3tal-creates.vercel.app,http://localhost:3000`) |
| `APP_URL` | Edge Function env | `shop-user-auth-help` | Single HTTPS origin, no trailing slash (`${configured}/reset-password`) | `ABSENT` | **Provisioned** (`https://infernal-web-git-nightly-m3tal-creates.vercel.app`) |
| `INTERNAL_WEBHOOK_SECRET` | Edge Function env | `send-email`, `sync-appointment`, `sync-contact` | Trimmed UTF-8 string `>= 32` bytes (`MIN_WEBHOOK_SECRET_BYTES = 32`; 32 CSPRNG bytes → 64 lowercase hex chars) | `ABSENT` | **Provisioned** (32-byte CSPRNG, 64 hex chars; paired Vault write deferred to Phase 4 — see §11–12) |
| `SMTP_ENCRYPTION_KEY` | Edge Function env | `save-smtp-config`, `send-email` | HKDF-SHA256 input string `>= 16` chars (`deriveGcmKey` → AES-256-GCM; 32 CSPRNG bytes → 64 hex chars) | `ABSENT` | **Provisioned** (dedicated 32-byte CSPRNG, 64 hex chars; `integration_secrets` rows = `0`) |
| `PLATFORM_SMTP_ENCRYPTION_KEY` | Edge Function env | `platform-email` | HKDF-SHA256 input string `>= 16` chars (`deriveGcmKey` → AES-256-GCM; 32 CSPRNG bytes → 64 hex chars) | `ABSENT` | **Provisioned** (dedicated 32-byte CSPRNG, 64 hex chars; `platform_email_secrets` rows = `0`) |
| `functions_base_url` | Supabase Vault | `public.function_base_url()` → 3 triggers | Exact HTTPS origin (`https://lciosyezfsmbyyxhbonn.supabase.co`, trailing slash stripped by helper) | `ABSENT` | **Deferred to Phase 4** (per B2.4: keep Vault empty until Phase 3 postflight passes) |
| `integration_webhook_secret` | Supabase Vault | `public.integration_webhook_secret()` → 3 triggers | Exact match to `INTERNAL_WEBHOOK_SECRET`, `octet_length >= 32` | `ABSENT` | **BLOCKED / Deferred to Phase 4** (activation boundary — see §11) |
| `GOOGLE_CLIENT_ID` | Edge Function env | `auth-google`, `shared/google-client.ts` | Non-production Google OAuth 2.0 Web Client ID | `ABSENT` | **NOT REQUIRED FOR PHASE 0** (operator dependency; do not invent) |
| `GOOGLE_CLIENT_SECRET` | Edge Function env | `auth-google`, `shared/google-client.ts` | Non-production Google OAuth 2.0 Web Client Secret | `ABSENT` | **NOT REQUIRED FOR PHASE 0** (operator dependency; do not invent) |
| `GOOGLE_OAUTH_STATE_SECRET` | Edge Function env | `auth-google` | Trimmed string `>= 32` chars (`stateSecret.trim().length < 32` → `503`) | `ABSENT` | **NOT REQUIRED FOR PHASE 0** (deferred until Google OAuth client creds supplied) |
| `GOOGLE_REDIRECT_URI` | Edge Function env | `auth-google` | `https://lciosyezfsmbyyxhbonn.supabase.co/functions/v1/auth-google` | `ABSENT` | **NOT REQUIRED FOR PHASE 0** (deferred with Google OAuth setup) |
| `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_BUCKET_NAME`, `R2_ENDPOINT` | Edge Function env | `media-storage` | Bucket-scoped staging R2 config | `PRESENT — FORMAT UNKNOWN` | **Preserved** (values not inspected or modified) |
| `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_DB_URL`, `SUPABASE_JWKS`, `SUPABASE_PUBLISHABLE_KEYS`, `SUPABASE_SECRET_KEYS` | Edge Function env (platform-managed) | All Edge Functions | Platform-injected | `PRESENT — FORMAT UNKNOWN` (platform-managed) | **Preserved** (untouched) |
| `R2_DOCS_*`, `PRIVATE_DOCS_ALLOW_PDF` | Edge Function env | `private-documents` | Dedicated `private_document` R2 namespace | `ABSENT` | **NOT REQUIRED FOR PHASE 0** (deferred; V-12 review) |
| `R2_ID_SCANS_*` | Edge Function env | `id-scans` | Dedicated `id_scan` R2 namespace | `ABSENT` | **BLOCKED** (V-12 Worker broker hard gate) |
| `CRASH_ALERT_*`, `RESEND_API_KEY` | Edge Function env | `report-crash` (`alerts.ts`) | Optional alerting webhook/Resend | `ABSENT` | **NOT REQUIRED FOR PHASE 0** (absent disables alerts cleanly) |

**No documentation-vs-code discrepancies found.** All secret names, lookup keys (`functions_base_url`, `integration_webhook_secret`), byte/char minimums (`32` bytes for webhook secret, `16` chars minimum for `deriveGcmKey`, `32` chars for `GOOGLE_OAUTH_STATE_SECRET`), and HKDF parameters match across code, Migration 44, and `stage-b2-2`.

---

## 6. Secret Inventory Before Provisioning

- **Staging Edge Function secrets:** `12` total (`12` distinct):
  - `7` platform-managed `SUPABASE_*` (`updated_at: 2026-12-25T02:01:39.866Z`)
  - `5` existing `R2_*` (`updated_at: 2026-12-25T01:55:26.413Z`)
- **Supabase Vault (`vault.secrets`):** `0` entries (`[]`).
- **Database secret rows:** `integration_secrets = 0`, `platform_email_secrets = 0`.

---

## 7. Secret Names Provisioned

All `5` secrets were set in a single batch at `2026-12-26T08:41:04.507Z`–`2026-12-26T08:41:07.267Z` (`EXIT_CODE=0`, `updated_at: 2026-12-26T08:41:05.691Z`):

1. `ALLOWED_ORIGINS` (non-secret staging configuration)
2. `APP_URL` (non-secret staging configuration)
3. `INTERNAL_WEBHOOK_SECRET` (new 32-byte CSPRNG secret)
4. `SMTP_ENCRYPTION_KEY` (new dedicated 32-byte CSPRNG secret)
5. `PLATFORM_SMTP_ENCRYPTION_KEY` (new dedicated 32-byte CSPRNG secret)

---

## 8. Secret Names Preserved

All `12` pre-existing secrets retained their exact original `updated_at` timestamps (untouched):

- **Existing media R2 (`2026-12-25T01:55:26.413Z`):** `R2_ACCESS_KEY_ID`, `R2_ACCOUNT_ID`, `R2_BUCKET_NAME`, `R2_ENDPOINT`, `R2_SECRET_ACCESS_KEY`
- **Platform-managed (`2026-12-25T02:01:39.866Z`):** `SUPABASE_ANON_KEY`, `SUPABASE_DB_URL`, `SUPABASE_JWKS`, `SUPABASE_PUBLISHABLE_KEYS`, `SUPABASE_SECRET_KEYS`, `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_URL`

Post-provisioning inventory: **`17` total / `17` distinct** secret names.

---

## 9. Secret Storage Locations

- **Supabase Edge Function secrets (`lciosyezfsmbyyxhbonn`):** `ALLOWED_ORIGINS`, `APP_URL`, `INTERNAL_WEBHOOK_SECRET`, `SMTP_ENCRYPTION_KEY`, `PLATFORM_SMTP_ENCRYPTION_KEY`, plus the `12` preserved `R2_*` and `SUPABASE_*` names.
- **Supabase Vault (`vault.secrets`):** Empty (`0` rows).
- **Postgres secret tables:** `integration_secrets = 0`, `platform_email_secrets = 0`.
- **Local filesystem / Git / reports:** Zero secret values persisted. Temporary tmpfs env file under `/dev/shm` was created with mode `0600`, zeroed, and unlinked in `finally:` (`TMPFS_CLEANED=True`, confirmed `NO_TMPFS_LEFTOVERS`).

---

## 10. Secret Format Verification Results

All checks ran in-memory prior to upload or via metadata-only remote listing (zero secret values or hashes emitted):

| Name | Format verified | Check result |
|---|---|---|
| `ALLOWED_ORIGINS` | `origins_count=2`, `wildcard=false`, exact staging origin `https://infernal-web-git-nightly-m3tal-creates.vercel.app` + `http://localhost:3000`, compatible with `parseAllowedOrigins()` | Verified (`PRESENT — FORMAT VERIFIED WITHOUT EXPOSING VALUE`) |
| `APP_URL` | `scheme=https`, `trailing_slash=false`, exact staging origin `https://infernal-web-git-nightly-m3tal-creates.vercel.app` | Verified (`PRESENT — FORMAT VERIFIED WITHOUT EXPOSING VALUE`) |
| `INTERNAL_WEBHOOK_SECRET` | `csprng_bytes=32`, `hex_chars=64`, `utf8_bytes=64` (`>= 32`), `lowercase_hex64=true`, distinct from both encryption keys | Verified at generation (`PRESENT — FORMAT VERIFIED WITHOUT EXPOSING VALUE`) |
| `SMTP_ENCRYPTION_KEY` | `csprng_bytes=32`, `hex_chars=64`, `utf8_bytes=64` (`>= 16` min), `lowercase_hex64=true`, HKDF-SHA256 → AES-256-GCM compatible, distinct | Verified at generation (`PRESENT — FORMAT VERIFIED WITHOUT EXPOSING VALUE`) |
| `PLATFORM_SMTP_ENCRYPTION_KEY` | `csprng_bytes=32`, `hex_chars=64`, `utf8_bytes=64` (`>= 16` min), `lowercase_hex64=true`, HKDF-SHA256 → AES-256-GCM compatible, distinct | Verified at generation (`PRESENT — FORMAT VERIFIED WITHOUT EXPOSING VALUE`) |
| Existing `R2_*` (5) & `SUPABASE_*` (7) | Presence & unchanged `updated_at` confirmed | `PRESENT — FORMAT UNKNOWN` (values not read or decrypted) |

*(Note: Once uploaded, Supabase Edge Function secrets API does not expose plaintext values back for re-read; format verification reflects exact in-process assertions performed immediately before passing the tmpfs file to `supabase secrets set`.)*

---

## 11. Vault Provisioning Results

**Result: Intentionally NOT provisioned in Phase 0 (0 entries in `vault.secrets`).**

Live staging inspection confirmed:
1. All 3 database triggers (`on_client_changes_trigger`, `on_appointment_changes_trigger`, `on_communication_created_trigger`) are **enabled (`tgenabled = 'O'`)** and contain **no** separate disable flag — they check only `function_base_url() IS NULL` and `integration_webhook_secret() IS NULL`.
2. All 3 hosted webhook receiver functions (`send-email`, `sync-appointment`, `sync-contact`) are still the **stale pre-remediation builds** (exact same `ezbr_sha256` digests as B2.1: `75e68537...`, `410694c7...`, `c94bccab...`; `verify_jwt: true`; unauthenticated webhook handlers; hardcoded CBC key in `send-email`).
3. `stage-b2-4-staging-deployment-manifest.md` (§1 Phase 4 & §4 Preflight item 4) explicitly requires keeping **Vault empty until Phase 3 postflight passes** so `x-webhook-secret` can never be sent to pre-remediation endpoints.
4. Per Section 11.3 of the Phase 0 authorization, neither `functions_base_url` nor `integration_webhook_secret` was created in Vault.

Verified lookup specifications recorded for Phase 4 (after Phase 3 deploys):
- `functions_base_url`: exact HTTPS origin `https://lciosyezfsmbyyxhbonn.supabase.co` (trailing slash optional; stripped by `rtrim(..., '/')` inside `public.function_base_url()`).
- `integration_webhook_secret`: must equal `INTERNAL_WEBHOOK_SECRET` exactly, `octet_length >= 32`.

---

## 12. Rotation Decisions and Blockers

1. **Pairing `INTERNAL_WEBHOOK_SECRET` ↔ Vault `integration_webhook_secret` in Phase 4:** Because Phase 0 strictly avoided printing, hashing, or storing the generated `INTERNAL_WEBHOOK_SECRET` plaintext anywhere, Phase 4 cannot copy that exact value back out. That is **safe with zero live rotation risk** because Vault is currently empty and `pg_net_queue_count = 0` (`clients = 0`, `appointments = 0`, `communications = 0`). During separately authorized Phase 4 (after Phase 3 deploys hardened receivers and before any DML triggers run), generate **one** fresh 32-byte CSPRNG hex secret in memory/operator session and write it to both `INTERNAL_WEBHOOK_SECRET` and Vault `integration_webhook_secret`, then verify non-disclosingly before enabling DML smoke tests.
2. **Encryption keys (`SMTP_ENCRYPTION_KEY`, `PLATFORM_SMTP_ENCRYPTION_KEY`):** Zero rotation required (`integration_secrets = 0`, `platform_email_secrets = 0`). Future rotation requires re-saving SMTP credentials (no dual-key fallback).
3. **Google OAuth (`GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`, `GOOGLE_OAUTH_STATE_SECRET`, `GOOGLE_REDIRECT_URI`):** Deferred until operator supplies a non-production Google OAuth Web Client.
4. **No direct `DELETE FROM vault.secrets` kill switch used or approved:** No Vault entries exist.

---

## 13. Evidence That Webhook Dispatch Was Not Activated

Verified read-only post-provisioning:
- `vault.secrets` count: `0` (`vault_secrets_names: []`)
- `net.http_request_queue` count: `0`
- `net._http_response` count: `0`
- All 3 triggers remain untouched (`enabled = 'O'`), failing closed to `RAISE WARNING` whenever `function_base_url()` or `integration_webhook_secret()` returns `NULL`.
- `pg_net` unchanged (`0.20.4`); `postgres`-granted `anon`/`authenticated` privileges on schema `net` = `0`.
- Application table counts unchanged: `clients = 0`, `appointments = 0`, `communications = 0`, `integration_secrets = 0`, `integration_settings = 0`, `platform_email_secrets = 0`, `oauth_state_nonces = 0`, `integration_delete_events = 0`, `email_delivery_claims = 0`, `media_objects = 2`, `storage_audit_logs = 12`.

---

## 14. Evidence That No Edge Functions or Workers Were Deployed

`list_edge_functions(project_id="lciosyezfsmbyyxhbonn")` before and after `supabase secrets set` confirmed:
- Exact same `14` deployed functions (`5` absent functions remain absent: `private-documents`, `id-scans`, `platform-email`, `shop-user-auth-help`, `update-recovery-password`).
- Every single function's `ezbr_sha256` bundle digest, `updated_at` timestamp, `import_map`, and `verify_jwt` flag remained **100% identical** (zero code deployments).
- **Platform behavior note:** Supabase automatically incremented each function's metadata `version` by `+1` (`v2 → v3`, `media-storage v1 → v2`, `claim-shop-request v3 → v4`) solely to reload the updated project environment variables — not from any code deploy.
- No Cloudflare Worker deployment was attempted or run.

---

## 15. Migration History Verification

- Remote `supabase_migrations.schema_migrations`: `total = 35`, `distinct = 35`, `migration_44_count = 1`.
- Matches local migrations `00`, `12`–`20`, `20261223182753`, `21`–`44` exactly. Zero migrations modified or applied.

---

## 16. Commands and APIs Used (Redacted)

1. Local workspace & doc audit: `pwd`, `git rev-parse`, `git status --short`, `git stash list`, filename-only `find`, `grep -rnE "Deno\.env\.get|env\.get\("`, `npx --no-install supabase secrets --help` / `list --help` / `set --help`.
2. Remote identity & DB audit (read-only MCP): `get_project(id="lciosyezfsmbyyxhbonn")`, `list_migrations`, `list_edge_functions` (before & after), `execute_sql` inspecting trigger definitions, `vault.secrets` metadata, `net.http_request_queue` / `net._http_response` counts, `pg_net` grants, and table counts.
3. Secret name listing (names + timestamps only, digests stripped in Python): `npx --no-install supabase secrets list --remote=lciosyezfsmbyyxhbonn --output-format json` (before & after).
4. First `supabase secrets set` attempt (without `--yes`) exited `1` with `HostedMutationConsentRequiredError` (`Nothing was changed.`, `TMPFS_CLEANED=True`).
5. **Single authorized secret write:** Python in-memory generator (`secrets.token_hex(32)` × 3 + validated `ALLOWED_ORIGINS` & `APP_URL`) → `/dev/shm/.phase0-secrets-<pid>-<rand>.env` (`0600`) → `npx --no-install supabase secrets set --yes --remote=lciosyezfsmbyyxhbonn --env-file <TMPFS_PATH>` (`EXIT_CODE=0`, `count=5`, zero secret echoes, overwritten with zeroes & unlinked; `TMPFS_CLEANED=True`). All secret values strictly omitted.
6. Cleanup check: `ls -la /dev/shm/.phase0-secrets-*` → `NO_TMPFS_LEFTOVERS`.

---

## 17. Remaining Dependencies

1. **Separate approval for Phases 1–3 & 5 Edge Function deployments** (with `--no-verify-jwt` only on `send-email`, `sync-appointment`, `sync-contact`, and optional `auth-google`).
2. **Separate approval for Phase 4 Vault provisioning** (`functions_base_url` + paired `INTERNAL_WEBHOOK_SECRET` / Vault `integration_webhook_secret`) **only after** Phase 3 deploys hardened webhook receivers and passes postflight `401` checks.
3. **Optional Google OAuth staging setup:** Operator provides non-production `GOOGLE_CLIENT_ID` & `GOOGLE_CLIENT_SECRET`, plus authorization to set `GOOGLE_OAUTH_STATE_SECRET` (32-byte CSPRNG) & `GOOGLE_REDIRECT_URI` (`https://lciosyezfsmbyyxhbonn.supabase.co/functions/v1/auth-google`).
4. **Deferred / blocked storage tracks:** `private-documents` (`R2_DOCS_*`, V-12 review) and `id-scans` (`R2_ID_SCANS_*`, V-12 Cloudflare Worker broker hard gate).
5. **Staging validation (B2.5):** Requires separate authorization for synthetic writes, SMTP sandbox credentials, and hosted CORS header checks.

---

## 18. Final Verdict

`PARTIAL — SOME SECRETS PROVISIONED; REMAINING DEPENDENCIES DOCUMENTED`

Stopping immediately per the mandatory final stop condition. No Edge Functions or Workers deployed, no Vault entries created, no webhook dispatch activated, no B2.5 validation run, no R2 changes made, no commits/pushes performed, and production (`nmrnbwnyivxktbjukspu`) was not accessed.
