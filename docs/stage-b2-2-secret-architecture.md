# Stage B2.2 — Secret Architecture & Provisioning Preparation

**Status:** Design & preparation only. **Zero secrets or Vault entries created or modified on staging or production.**  
**Target Staging Project:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`)  
**Production (`nmrnbwnyivxktbjukspu`):** Strictly out of scope.

---

## 1. Architectural Distinctions

| Storage Layer | Mechanism | Who Can Read | Use Case |
| --- | --- | --- | --- |
| **Supabase Vault** (`vault.secrets` / `vault.decrypted_secrets`) | Encrypted at rest inside Postgres | `postgres` / `SECURITY DEFINER` helpers only (`integration_webhook_secret()`, `function_base_url()`). Revoked from `PUBLIC`, `anon`, `authenticated`. | Database-trigger secrets & trusted origin URL (`integration_webhook_secret`, `functions_base_url`) |
| **Supabase Edge Function Secrets** (`Deno.env`) | Project-wide encrypted runtime env vars | **ALL** Edge Functions in the same Supabase project (see V-12 note below) | Runtime verification keys, encryption root keys, OAuth client secrets, SMTP/R2 config |
| **Per-Shop Secrets Table** (`public.integration_secrets`) | Postgres table, RLS enabled, `service_role` only | Edge Functions via `service_role` only (`anon`/`authenticated` have zero grants) | Shop-scoped Google tokens & AES-256-GCM encrypted `smtp_password` |
| **Platform Secrets Table** (`public.platform_email_secrets`) | Postgres table (`id = 1`), RLS enabled, `service_role` only | `platform-email` via `service_role` only | Platform-admin AES-256-GCM encrypted `smtp_password` |
| **Database GUCs** (`app.settings.*`) | Postgres role/db settings | Database session | **Local test fallback only** (do not store staging/prod webhook secrets in GUCs) |
| **Client Build-Time Config** (`.env` / Flutter) | Public bundle | Anyone inspecting the app | `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` only — **never** server secrets |

> [!WARNING]
> **Runtime Secret Isolation Limitation (V-12):** Supabase Edge Function secrets share a single project-wide `Deno.env` across all deployed functions in the project. Code-level separation (separate helper files / registries) prevents accidental misuse, **not** compromise of a peer function. For `id_scan` R2 credentials specifically, runtime isolation requires the Cloudflare Worker broker (`workers/r2-signing-broker/`) before real ID scans are enabled.

---

## 2. Minimal Staging Secret Inventory

| Name | Exact Location | Min Entropy / Format | Dedicated? | Staging Phase |
| --- | --- | --- | :---: | --- |
| `ALLOWED_ORIGINS` | Edge Function secret | Exact comma-separated origins (no `*`, no trailing paths), e.g. `https://<staging-preview-origin>,http://localhost:3000` | N/A (config) | B2 (required) |
| `INTERNAL_WEBHOOK_SECRET` | Edge Function secret | `>= 32` random bytes (64 hex chars via CSPRNG) | **YES — unique** | B2 (required) |
| `integration_webhook_secret` | Supabase Vault | Exact match to `INTERNAL_WEBHOOK_SECRET` | **YES — unique pair** | B2 (required) |
| `functions_base_url` | Supabase Vault | `https://lciosyezfsmbyyxhbonn.supabase.co` | N/A (config) | B2 (required) |
| `SMTP_ENCRYPTION_KEY` | Edge Function secret | `>= 32` random bytes (64 hex chars via CSPRNG) | **YES — separate from platform key** | B2 (required for SMTP) |
| `PLATFORM_SMTP_ENCRYPTION_KEY` | Edge Function secret | `>= 32` random bytes (64 hex chars via CSPRNG) | **YES — separate from shop key** | B2 (required for `platform-email`) |
| `GOOGLE_CLIENT_ID` | Edge Function secret | Staging OAuth Web Client ID | Separate from prod OAuth client | Optional (only when testing Google OAuth) |
| `GOOGLE_CLIENT_SECRET` | Edge Function secret | Staging OAuth Web Client Secret | Separate from prod OAuth client | Optional (only when testing Google OAuth) |
| `GOOGLE_OAUTH_STATE_SECRET` | Edge Function secret | `>= 32` random bytes (64 hex chars via CSPRNG) | **YES — unique** | Optional (required if `auth-google` invoked) |
| `GOOGLE_REDIRECT_URI` | Edge Function secret | `https://lciosyezfsmbyyxhbonn.supabase.co/functions/v1/auth-google` | N/A (config) | Optional (strongly rec. with Google OAuth) |
| `APP_URL` | Edge Function secret | Exact staging app HTTPS origin | N/A (config) | Recommended for `shop-user-auth-help` |
| `R2_*` (`ACCOUNT_ID`, `ACCESS_KEY_ID`, `SECRET_ACCESS_KEY`, `BUCKET_NAME`, `ENDPOINT`) | Edge Function secret | Bucket-scoped staging token | Already provisioned (`2026-12-25`) | Existing (`media-storage` only) |
| `R2_DOCS_*` / `PRIVATE_DOCS_ALLOW_PDF` | Edge Function secret | Dedicated staging bucket token (`ALLOW_PDF=false`) | Yes | **Deferred** (independent track) |
| `R2_ID_SCANS_*` | Edge Function secret | Dedicated isolated bucket token | Yes | **BLOCKED** (V-12 Worker broker gate) |

**Non-reuse rules:** Never reuse `SUPABASE_SERVICE_ROLE_KEY`, `R2_*`, `SMTP_ENCRYPTION_KEY`, `PLATFORM_SMTP_ENCRYPTION_KEY`, or `GOOGLE_CLIENT_SECRET` as `INTERNAL_WEBHOOK_SECRET` or `GOOGLE_OAUTH_STATE_SECRET`. Never commit secrets to Git, `.env.example`, migrations, Flutter, or Vercel public env vars.

---

## 3. Consumer Matrix

| Function | `ALLOWED_ORIGINS` | `INTERNAL_WEBHOOK_SECRET` | `SMTP_ENCRYPTION_KEY` | `PLATFORM_SMTP_ENCRYPTION_KEY` | `GOOGLE_*` | `R2_*` | `APP_URL` |
| --- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| `send-email` | — | **Read** | **Read** | — | Refresh only | — | — |
| `sync-appointment` | — | **Read** | — | — | Refresh only | — | — |
| `sync-contact` | — | **Read** | — | — | Refresh only | — | — |
| `auth-google` | **Read** | — | — | — | **All 4** | — | — |
| `save-smtp-config` | **Read** | — | **Read** | — | — | — | — |
| `test-smtp-connection` | **Read** | — | — | — | — | — | — |
| `disconnect-integration` | **Read** | — | — | — | — | — | — |
| `get-google-contacts` | **Read** | — | — | — | ID/Secret (refresh) | — | — |
| `sync-all-appointments` | **Read** | — | — | — | ID/Secret (refresh) | — | — |
| `platform-email` | **Read** | — | — | **Read** | — | — | — |
| `media-storage` | **Read** | — | — | — | — | `R2_*` only | — |
| `private-documents` | **Read** | — | — | — | — | `R2_DOCS_*` only | — |
| `id-scans` | **Read** | — | — | — | — | `R2_ID_SCANS_*` only | — |
| `shop-user-auth-help` | — | — | — | — | — | — | **Read** (rec.) |

*(Every code module reads only the env keys marked above; because Supabase Edge Functions share project-wide `Deno.env`, functions should still be treated as a single secret trust boundary inside a project.)*

---

## 4. Access-Control Review of Vault Helpers & Secret Tables

Verified against Migrations `40`, `41`, `42`, and `43`:
- `public.function_base_url()` and `public.integration_webhook_secret()`:
  - `SECURITY DEFINER`, `search_path = public, pg_temp`, owned by `postgres`.
  - Fixed secret names (`'functions_base_url'`, `'integration_webhook_secret'`) — **no** caller-supplied arbitrary Vault name lookup exists.
  - `EXECUTE` revoked from `PUBLIC`, `anon`, and `authenticated`; granted only to `service_role`.
  - Fail closed to `NULL` (with `RAISE WARNING`, no HTTP call) if missing, invalid URL, or secret `< 32` UTF-8 bytes (`octet_length(secret_val) < 32`, post-Migration 44; recommended `openssl rand -hex 32` = 64 ASCII bytes/chars).
- `public.integration_secrets` & `public.platform_email_secrets`:
  - RLS enabled; explicit `REVOKE ALL` from `PUBLIC`, `anon`, `authenticated`; `service_role` only.
  - Neither table is in `supabase_realtime`.
- **Plaintext in `net.http_request_queue`:** Accepted for staging only under `pg_net 0.20.4` API-gateway isolation (see Stage B1.5 / B1.7). Webhook functions never echo `x-webhook-secret` in responses (preventing persistence in `net._http_response`).

---

## 5. Provisioning Commands (PLACEHOLDERS ONLY — DO NOT RUN UNTIL AUTHORIZED)

### A. Generate unique secrets locally without printing to shared logs
```bash
# Run in an operator terminal; pipe directly or keep in a root-only password manager:
WH_SECRET="$(openssl rand -hex 32)"          # 64 hex chars (32 random bytes)
SMTP_KEY="$(openssl rand -hex 32)"
PLATFORM_SMTP_KEY="$(openssl rand -hex 32)"
OAUTH_STATE_KEY="$(openssl rand -hex 32)"
```

### B. Set Edge Function secrets on staging (`lciosyezfsmbyyxhbonn`)
```bash
npx --no-install supabase secrets set \
  --project-ref lciosyezfsmbyyxhbonn \
  "ALLOWED_ORIGINS=https://<staging-web-origin>,http://localhost:3000" \
  "INTERNAL_WEBHOOK_SECRET=<WH_SECRET>" \
  "SMTP_ENCRYPTION_KEY=<SMTP_KEY>" \
  "PLATFORM_SMTP_ENCRYPTION_KEY=<PLATFORM_SMTP_KEY>" \
  "APP_URL=https://<staging-web-origin>"

# Optional — only when testing Google OAuth on staging with a non-production Google OAuth client:
npx --no-install supabase secrets set \
  --project-ref lciosyezfsmbyyxhbonn \
  "GOOGLE_CLIENT_ID=<STAGING_GOOGLE_CLIENT_ID>" \
  "GOOGLE_CLIENT_SECRET=<STAGING_GOOGLE_CLIENT_SECRET>" \
  "GOOGLE_OAUTH_STATE_SECRET=<OAUTH_STATE_KEY>" \
  "GOOGLE_REDIRECT_URI=https://lciosyezfsmbyyxhbonn.supabase.co/functions/v1/auth-google"
```

### C. Create Vault secrets on staging (via Dashboard → Integrations/Project Settings → Vault, OR authorized SQL)
```sql
-- Execute via Dashboard SQL Editor or authorized operator session (never commit real values):
SELECT vault.create_secret(
  'https://lciosyezfsmbyyxhbonn.supabase.co',
  'functions_base_url',
  'Trusted Edge Functions base URL for pg_net triggers (staging)'
);

SELECT vault.create_secret(
  '<WH_SECRET>',
  'integration_webhook_secret',
  'Shared x-webhook-secret matching INTERNAL_WEBHOOK_SECRET (staging)'
);
```

### D. Redacted Verification (Never Print Secret Values)
```bash
# Edge Function secret names + digests only:
npx --no-install supabase secrets list --remote=lciosyezfsmbyyxhbonn \
  | sed -E 's/"value":"[^"]*"/"value":"<REDACTED>"/g'
```
```sql
-- Vault metadata only (NEVER query vault.decrypted_secrets in shared logs):
SELECT name, created_at, updated_at FROM vault.secrets ORDER BY name;
-- Safe non-secret URL check:
SELECT public.function_base_url();
-- Safe boolean presence + length check (never prints secret):
SELECT (public.integration_webhook_secret() IS NOT NULL) AS has_secret,
       octet_length(public.integration_webhook_secret()) >= 32 AS meets_min_bytes,
       octet_length(public.integration_webhook_secret()) >= 64 AS meets_hex32_bytes;
```

---

## 6. Secret Lifecycle: Rotation, Recovery & Teardown

### Rotation (`INTERNAL_WEBHOOK_SECRET` ↔ Vault `integration_webhook_secret`)
- **Single-secret fail-closed model:** `verifyWebhookRequest` accepts **one** configured secret (never indefinite dual-secret acceptance).
- **Safe staged rotation (brief seconds-long pause window):**
  1. Generate a new 32-byte random hex value in the operator terminal.
  2. During a quiet window (no pending synthetic webhook tests), update **both**:
     - `supabase secrets set --project-ref lciosyezfsmbyyxhbonn INTERNAL_WEBHOOK_SECRET=<NEW>`
     - `SELECT vault.update_secret((SELECT id FROM vault.secrets WHERE name = 'integration_webhook_secret'), '<NEW>');`
  3. Confirm via redacted metadata (`updated_at` advanced) and fire one synthetic smoke test expecting `200`/`404` (not `401`/`503`).
  4. Discard the old value; never log or retain it. *(If a zero-drop rotation is ever required for production, add a time-bounded `INTERNAL_WEBHOOK_SECRET_PREVIOUS` with an expiry timestamp enforced in code — removed immediately after the window, never left permanently.)*

### Rotation (`SMTP_ENCRYPTION_KEY` / `PLATFORM_SMTP_ENCRYPTION_KEY`)
- Updating the root key immediately causes `decryptSecretGcm` to fail closed on ciphertexts encrypted under the previous key (by design — AES-256-GCM rejects wrong keys).
- Re-save shop / platform SMTP credentials immediately after rotating the key (zero automatic legacy CBC fallback).

### Rotation (`GOOGLE_OAUTH_STATE_SECRET`)
- Rotate directly; invalidates only in-flight OAuth attempts (≤ 10 minutes TTL). Re-run Step 1 if a browser callback fails with `400`.

### Failure Recovery & Staging Teardown
- **Kill switch for webhooks:** Delete `integration_webhook_secret` from Vault (`DELETE FROM vault.secrets WHERE name = 'integration_webhook_secret';`) — all 3 triggers immediately fail closed with `RAISE WARNING` and stop queueing HTTP requests.
- **Staging teardown:** Delete Vault entries (`integration_webhook_secret`, `functions_base_url`), unset optional Edge Function secrets (`supabase secrets unset --project-ref lciosyezfsmbyyxhbonn ...`), revoke the staging Google OAuth client in Google Cloud Console, and clear synthetic `integration_secrets` rows.
