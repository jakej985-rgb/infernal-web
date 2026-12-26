# Stage B2.11 — Phase 4: Vault Provisioning and Controlled Webhook Activation

**Phase 4 Verdict:** `PASS — VAULT PROVISIONED AND WEBHOOK AUTHENTICATION VERIFIED`

---

## 1. Staging Identity & Baseline

| Field | Value |
|---|---|
| Project name | `infernal-web-preview` |
| Project ref | `lciosyezfsmbyyxhbonn` |
| Region | `us-east-2` |
| Status | `ACTIVE_HEALTHY` |
| PostgreSQL / `pg_net` | `17.12.0.010` (`ga`) / `0.20.4` |
| Workspace / Branch / HEAD | `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472` |
| Applied migrations | `35` (`35` distinct, `version="44"` once, `0` pending) |
| Production (`nmrnbwnyivxktbjukspu`) | Not accessed or modified |

---

## 2. Pre-Activation Queue State & Trigger Inventory

Verified read-only immediately before provisioning:
- `vault.secrets`: **`0`**
- `net.http_request_queue`: **`0`**
- `net._http_response`: **`0`**
- `active_ddl_or_writes` (`pg_stat_activity`): **`0`**
- Application records: `clients = 0`, `appointments = 0`, `communications = 0`, `integration_secrets = 0`, `integration_settings = 0`.
- Enabled triggers (all `tgenabled = 'O'`, `SECURITY DEFINER`, `search_path = public, pg_temp`, `0` `PUBLIC`/`anon`/`authenticated` `EXECUTE` grants):
  1. `on_client_changes_trigger` on `public.clients` → `public.on_client_changes()` → `/functions/v1/sync-contact`
  2. `on_appointment_changes_trigger` on `public.appointments` → `public.on_appointment_changes()` → `/functions/v1/sync-appointment`
  3. `on_communication_created_trigger` on `public.communications` → `public.on_communication_created()` → `/functions/v1/send-email`
- `all_webhook_calling_functions`: `["on_appointment_changes", "on_client_changes", "on_communication_created"]` — no other functions invoke `net.http_*`.

---

## 3. Dispatch Isolation Analysis

- All three receivers (`send-email` v4→v5, `sync-appointment` v4→v5, `sync-contact` v4→v5) were already deployed from hardened local source in Stage B2.10 with `verify_jwt = false`, mandatory `INTERNAL_WEBHOOK_SECRET` (`>= 32` UTF-8 bytes), `isJsonContentType`, strict schema checks, no CBC fallback key, and Migration 44 RPC enforcement.
- Because `net.http_request_queue = 0`, `active_ddl_or_writes = 0`, and zero application workflows were running, provisioning `functions_base_url` and `integration_webhook_secret` via `vault.create_secret()` could not release any pre-existing queued requests or trigger any HTTP call by itself.
- Creating the Vault entries armed the triggers strictly for future DML (no DML executed in Phase 4).

---

## 4. Secret Generation & Coordinated Provisioning

- Generated **one fresh independent secret** in memory using Python CSPRNG `secrets.token_hex(32)` (`32` random bytes, `64` lowercase hex ASCII characters/bytes).
- The previous Phase 0 `INTERNAL_WEBHOOK_SECRET` value was not retained or reused.
- Zero secret values or hashes were printed, logged, placed in shell arguments, saved to Git, or passed to MCP tool calls.

### Edge Function Secret Update
- Mechanism: mode-`0600` tmpfs file under `/dev/shm` → `npx --no-install supabase secrets set --yes --remote=lciosyezfsmbyyxhbonn --env-file <TMPFS>` (zeroed and unlinked immediately).
- Window (UTC): `2026-12-26T08:52:39.975Z`–`2026-12-26T08:52:42.887Z` (`EXIT_CODE=0`, `count=1`, zero secret echoes).
- Secret listing (names & timestamps only, `TOTAL=17`):
  - Updated: `INTERNAL_WEBHOOK_SECRET` (`2026-12-26T08:52:41.311Z`).
  - Unchanged: `ALLOWED_ORIGINS`, `APP_URL`, `SMTP_ENCRYPTION_KEY`, `PLATFORM_SMTP_ENCRYPTION_KEY` (`2026-12-26T08:41:05.691Z`), all 5 `R2_*` (`2026-12-25T01:55:26.413Z`), and all 7 platform-managed `SUPABASE_*`.
- Platform behavior: Supabase reloaded secrets automatically without code redeployment (metadata `version` incremented `+1` while `ezbr_sha256`, `updated_at`, and `verify_jwt` stayed identical across all 17 functions).

### Vault Entry Creation
- Mechanism: mode-`0600` tmpfs SQL file under `/dev/shm` → `npx --no-install supabase db query --yes --remote=lciosyezfsmbyyxhbonn --file <TMPFS>` invoking **only** the supported `vault.create_secret(...)` API (zero direct table writes; zeroed and unlinked immediately).
- Window (UTC): `2026-12-26T08:52:42.888Z`–`2026-12-26T08:52:45.388Z` (`EXIT_CODE=0`, zero secret echoes).
- Created entries (`vault.secrets = 2`, created `2026-12-26T08:52:44.57865+00:00`):
  1. `functions_base_url` — `https://lciosyezfsmbyyxhbonn.supabase.co` (staging HTTPS origin, no credentials, no query string, no trailing slash, no production ref).
  2. `integration_webhook_secret` — exact same freshly generated 32-byte CSPRNG value.

*(The secret was briefly held in `/dev/shm/.p6-tracka-wh` mode `0600` strictly for Phase 6 Track A4–A7, then zeroed and unlinked; verified `TMPFS_WIPED=True` and `NO_TMPFS_LEFTOVERS`.)*

---

## 5. Non-Disclosing Verification & Activation State

Verified read-only immediately after Vault provisioning (zero secret values or hashes exposed):
- `supabase db query --read-only` against `public.function_base_url()` returned `ERROR 42501: permission denied for function function_base_url` (confirming restricted execution role cannot invoke dispatch helpers!).
- Privileged metadata/boolean check via `supabase_mcp`:
  - `vault_count = 2` (`["functions_base_url", "integration_webhook_secret"]`), no duplicates.
  - `public.function_base_url()` = `"https://lciosyezfsmbyyxhbonn.supabase.co"`.
  - `secret_resolved = true`, `secret_utf8_bytes_ge_32 = true`, `secret_utf8_bytes_eq_64 = true`.
  - `helper_client_exec_grants = 0`.
  - `pg_net_queue_count = 0`, `pg_net_response_count = 0` (confirming **zero** unexpected webhooks were sent during Phase 4!).
  - All 3 triggers remained `enabled = 'O'`.
- **End-to-end non-disclosing equality proof:** Confirmed subsequently in Phase 6 (see [stage-b2-13-phase6-b2-5-staging-validation.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-13-phase6-b2-5-staging-validation.md)) when Track A authenticated directly with the paired secret (`415`/`400`/`404`) and Track B `pg_net` triggers dispatched Vault's secret to all 3 receivers (`200`/`200`/`500`, zero `401`s, zero secret leaks).

---

## 6. Final Phase 4 Verdict

`PASS — VAULT PROVISIONED AND WEBHOOK AUTHENTICATION VERIFIED`
