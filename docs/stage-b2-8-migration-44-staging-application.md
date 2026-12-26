# Stage B2.8 — Migration 44 Staging Preflight and Application

**Verdict:** `PASS — MIGRATION 44 APPLIED AND VERIFIED ON STAGING`

---

## 1. Scope and Explicit Authorization

This document records the authorized, single-migration staging execution of `supabase/migrations/44_integration_security_hardening.sql` against the Supabase staging project `infernal-web-preview` (`lciosyezfsmbyyxhbonn`).

### Authorized operations performed
- Read-only local inspection of workspace state, migrations `00`–`44`, and SHA-256 checksums.
- Read-only remote inspection of staging project identity, migration history, schema prerequisites, triggers, grants, RLS status, `pg_net` state, Vault secret count, and fixture/storage baselines.
- Read-only Supabase CLI dry-run against explicit project ref `lciosyezfsmbyyxhbonn`.
- **Single authorized write operation:** `npx --no-install supabase db push --skip-vault --yes --remote=lciosyezfsmbyyxhbonn` applying **only** `44_integration_security_hardening.sql` (`2026-12-26T08:34:25.717Z` – `2026-12-26T08:34:30.376Z`).
- Read-only post-application verification of migration history, tables, columns, constraints, indexes, triggers, functions, ACLs, RLS, Realtime exclusions, and fixture/storage baselines.
- Writing this local evidence report.

### Explicitly not performed (out of scope)
- Production Supabase (`nmrnbwnyivxktbjukspu`) was not accessed, queried, or modified.
- No Edge Functions or Cloudflare Workers were deployed, redeployed, or deleted.
- No secrets, environment variables, Vault entries, or database GUCs were created, rotated, or exposed.
- No `pg_net` grants or extension configuration were modified.
- No Cloudflare R2 buckets, objects, policies, tokens, or CORS settings were changed.
- No synthetic DML, uploads, email deliveries, OAuth exchanges, or cleanup tests were executed.
- No application source code, other migrations (`00`–`43`), or Flutter files were modified.
- No Git commits, pushes, merges, PRs, branch switches, resets, cleans, or stashes were executed.
- Primary (`/home/m3tal/apps/infernal-web`) and checkpoint (`/home/m3tal/apps/infernal-web-checkpoint`) worktrees were not inspected or touched.
- No `--include-all`, `--force`, repair commands, or manual SQL fallback were used.

---

## 2. Local Git Baseline

Verified prior to any remote operation inside `/home/m3tal/apps/infernal-web-private-docs`:

| Field | Value |
|---|---|
| Repository root | `/home/m3tal/apps/infernal-web-private-docs` |
| Branch | `feature/private-documents-id-scans` |
| HEAD | `f592badf497b135b7b7fd68d2b94b767c3809472` |
| Staged files | `0` |
| Modified tracked files | `51` |
| Untracked entries (pre-report) | `67` files (`82` total `git status --short` lines) |
| Stashes | `0` |
| `git diff -- supabase/migrations/` | Empty (tracked migrations `00`–`35` unchanged) |
| Untracked migrations present | `36`–`44` (9 files; `36`–`43` already matched remote history) |

All pre-existing uncommitted work was preserved untouched. Creating this report adds only `docs/stage-b2-8-migration-44-staging-application.md`.

---

## 3. Migration SHA-256

| File | SHA-256 | Match |
|---|---|---|
| `supabase/migrations/44_integration_security_hardening.sql` | `fd1f2f763bf5b83461789d10a1b04897c74505288fda92ebc85e5d2491e1e57c` | Exact match to authorized checksum |
| `supabase/migrations/43_harden_pg_net_api_grants.sql` | `525a32d67628ac0f5059d4598a737c3c58fb0d69c3dea3580e647443df5a7adb` | Exact match to Stage B1.7 applied checksum |

---

## 4. Remote Project Identity

Independently confirmed via Supabase MCP `get_project(id="lciosyezfsmbyyxhbonn")`, read-only SQL, and explicit `--remote=lciosyezfsmbyyxhbonn` CLI targeting:

| Field | Value |
|---|---|
| Project name | `infernal-web-preview` |
| Project ref | `lciosyezfsmbyyxhbonn` |
| Organization slug | `ynzkdoyaipbirehyotbj` |
| Region | `us-east-2` |
| Status | `ACTIVE_HEALTHY` |
| Database engine | PostgreSQL `17.12.0.010` (`ga`, `17.12` on `aarch64-unknown-linux-gnu`) |
| Database name | `postgres` |
| `pg_net` version | `0.20.4` |
| Supabase CLI version | `3.8.0` |

> **CLI label note:** Supabase CLI `3.8.0` prints `· production` as the environment label for a project's primary database branch (`"environment":"production"`). Verified explicitly by ref `lciosyezfsmbyyxhbonn` and name `infernal-web-preview` that this is the staging project, not production (`nmrnbwnyivxktbjukspu`).

---

## 5. Migration History Before and After

### Before application
- **Remote count:** `34` migrations (`00`, `12`–`20`, `20261223182753`, `21`–`43`).
- **Local count:** `35` migrations (`00`, `12`–`20`, `20261223182753`, `21`–`44`).
- **Pending:** Exactly `44` (`44_integration_security_hardening.sql`).
- **Duplicates / unexpected remote versions:** `0`.

### After application
- **Remote count:** `35` migrations (`35` distinct versions; zero duplicates).
- **Local count:** `35` migrations — exact 1:1 match with remote (`00`, `12`–`20`, `20261223182753`, `21`–`44`).
- **Migration `44` record:** `version = "44"`, `name = "integration_security_hardening"`, count = `1`.
- **Pending:** `0`.

---

## 6. Preflight Findings

### Local inspection of `44_integration_security_hardening.sql` (792 lines)
- **Tables created (`CREATE TABLE IF NOT EXISTS`):**
  1. `public.oauth_state_nonces` (SHA-256 hex `nonce_hash` PK, FKs to `public.organizations(id)` and `auth.users(id)` `ON DELETE CASCADE`, `CHECK` constraints on hex format, non-empty `org_id`, and `expires_at > created_at`, index `oauth_state_nonces_expires_at_idx`).
  2. `public.integration_delete_events` (`id uuid` PK, `org_id`, `entity_table` constrained to `appointments`/`clients`, `entity_id`, `google_resource_id`, 24h default `expires_at`, `consumed_at`, indexes `integration_delete_events_expires_at_idx` and partial `integration_delete_events_lookup_idx` where `consumed_at IS NULL`; intentionally no blocking FK on `org_id`).
  3. `public.email_delivery_claims` (`comm_id uuid` PK FK to `public.communications(id)` `ON DELETE CASCADE`, `org_id`, `claim_token`, `status` constrained to `CLAIMED`/`SENT`/`FAILED`/`UNCERTAIN`, `claimed_at`, `lease_expires_at > claimed_at`, `completed_at`, `error_code`, index `email_delivery_claims_org_status_idx`).
- **Functions created/replaced (`SECURITY DEFINER`, `SET search_path = public, pg_temp`, `service_role`-only):**
  - `public.issue_oauth_state_nonce(text, text, uuid, timestamptz)`
  - `public.consume_oauth_state_nonce(text, text, uuid)`
  - `public.consume_integration_delete_event(uuid, text, uuid, text)`
  - `public.claim_email_delivery(uuid, text, integer)`
  - `public.complete_email_delivery(uuid, text, uuid, text, text)`
  - `public.set_shop_smtp_integration(text, text, integer, text, text)`
  - `public.set_shop_google_integration(text, text, text[], text, text, bigint)`
  - `public.integration_webhook_secret()` (tightened from `length < 16` to `octet_length(secret_val) < 32`)
  - `public.on_appointment_changes()` (records `integration_delete_events` row and attaches `delete_event_id` on `DELETE` when `OLD.google_event_id` is non-empty)
  - `public.on_client_changes()` (records `integration_delete_events` row and attaches `delete_event_id` on `DELETE` when `OLD.google_contact_resource_name` is non-empty)
- **RLS & grants:** All 3 new tables enable RLS and execute `REVOKE ALL ... FROM PUBLIC, anon, authenticated; GRANT ALL ... TO service_role;`. None are added to `supabase_realtime`. All 7 new RPCs and `integration_webhook_secret()` revoke from `PUBLIC, anon, authenticated` and grant `EXECUTE` only to `service_role`. Both trigger functions revoke from `PUBLIC, anon, authenticated` (preserving owner `postgres` and existing `service_role` `EXECUTE`).
- **Triggers:** No trigger definitions dropped or recreated; existing `AFTER INSERT OR DELETE OR UPDATE` triggers continue calling `on_appointment_changes()` and `on_client_changes()`.
- **Top-level DML / destructive or locking DDL:** Zero top-level `INSERT`, `UPDATE`, `DELETE`, `DROP`, or `TRUNCATE`. Runtime `DELETE` statements exist strictly inside nonce/delete-event RPCs for opportunistic expired-row cleanup. `ALTER TABLE ... ENABLE ROW LEVEL SECURITY` runs only on newly created empty tables.

### Remote read-only schema preflight
- **Conflicting target tables:** `[]` (none existed).
- **Conflicting target functions:** `[]` (none existed).
- **Prerequisite tables present:** `auth.users`, `public.organizations`, `public.users`, `public.appointments`, `public.clients`, `public.communications`, `public.integration_secrets`, `public.integration_settings`.
- **Prerequisite columns verified:** All referenced columns existed with compatible types, including `appointments.google_event_id`, `clients.google_contact_resource_name`, `communications.(type, direction, status, sent_at, updated_at)`, `integration_secrets.(google_access_token, google_refresh_token, google_expiry_date, google_calendar_id, smtp_password)`, `integration_settings.(type, google_connected, google_email, google_scopes, smtp_connected, smtp_host, smtp_port, smtp_user)`, and `users.(id, org_id, role, is_deleted)`.
- **Existing functions prior to M44:** `integration_webhook_secret()` had `def_has_len16 = true` / `def_has_len32 = false`; `function_base_url`, `integration_webhook_secret`, `on_appointment_changes`, `on_client_changes` were all `SECURITY DEFINER`, owned by `postgres`, `search_path=public, pg_temp`, executable only by `postgres` and `service_role`.
- **Existing triggers:** `on_appointment_changes_trigger`, `on_client_changes_trigger`, `on_communication_created_trigger` all enabled (`O`).
- **Vault secret count (`integration_webhook_secret`):** `0`.

---

## 7. Dry-Run Output Summary

Command (read-only): `npx --no-install supabase db push --dry-run --remote=lciosyezfsmbyyxhbonn`

- Exit code: `0`
- Target: `project infernal-web-preview (lciosyezfsmbyyxhbonn) · production`
- `dryRun`: `true`
- `upToDate`: `false`
- `migrations`: `["44_integration_security_hardening.sql"]` (sole migration queued)
- `seeds`: `[]`
- `roles`: `[]`
- Destructive SQL / unexpected DDL / unexpected DML / unexpected dependency failures: None.

---

## 8. Application Result and Timestamp

*(Sole authorized write operation)*

| Field | Value |
|---|---|
| Command | `npx --no-install supabase db push --skip-vault --yes --remote=lciosyezfsmbyyxhbonn` |
| Start (UTC) | `2026-12-26T08:34:25.717Z` |
| End (UTC) | `2026-12-26T08:34:30.376Z` |
| Duration | `4.659 s` |
| Exit code | `0` |
| Applied migrations | `["44_integration_security_hardening.sql"]` |
| Seeds / Roles | `[]` / `[]` |
| Output message | `Finished supabase db push.` |
| Retries required | `0` |

---

## 9. Post-Application Schema Verification

Verified remotely via read-only `execute_sql` and `list_migrations` / `supabase migration list`.

### OAuth nonce protection (`public.oauth_state_nonces`)
- Table exists (`row_count = 0`), `rls_enabled = true`, `in_realtime = false`, `policies = []`.
- Columns: `nonce_hash:text!`, `org_id:text!`, `user_id:uuid!`, `expires_at:timestamptz!`, `created_at:timestamptz!`, `consumed_at:timestamptz?`.
- Constraints: `oauth_state_nonces_pkey`, `oauth_state_nonces_org_id_fkey` (`ON DELETE CASCADE`), `oauth_state_nonces_user_id_fkey` (`ON DELETE CASCADE`), `oauth_state_nonces_hash_hex_check`, `oauth_state_nonces_org_id_nonempty_check`, `oauth_state_nonces_expiry_order_check`.
- Indexes: `oauth_state_nonces_pkey`, `oauth_state_nonces_expires_at_idx`.
- Functions confirmed: `issue_oauth_state_nonce` (hex check + admin role check) and `consume_oauth_state_nonce` (hex check + atomic `consumed_at IS NULL` update).

### DELETE provenance (`public.integration_delete_events`)
- Table exists (`row_count = 0`), `rls_enabled = true`, `in_realtime = false`, `policies = []`.
- Columns: `id:uuid!`, `org_id:text!`, `entity_table:text!`, `entity_id:uuid!`, `google_resource_id:text!`, `deleted_at:timestamptz!`, `expires_at:timestamptz!`, `consumed_at:timestamptz?`.
- Constraints: `integration_delete_events_pkey`, `integration_delete_events_org_nonempty_check`, `integration_delete_events_table_check` (`appointments`/`clients`), `integration_delete_events_resource_nonempty_check`.
- Indexes: `integration_delete_events_pkey`, `integration_delete_events_expires_at_idx`, partial `integration_delete_events_lookup_idx` (`WHERE consumed_at IS NULL`).
- Triggers verified attached and enabled (`O`): `on_appointment_changes_trigger`, `on_client_changes_trigger`, `on_communication_created_trigger` (intact).
- Functions confirmed: `on_appointment_changes` and `on_client_changes` both insert into `public.integration_delete_events` and append `delete_event_id`; `consume_integration_delete_event` performs atomic `consumed_at IS NULL` consumption.

### Email delivery claims (`public.email_delivery_claims`)
- Table exists (`row_count = 0`), `rls_enabled = true`, `in_realtime = false`, `policies = []`.
- Columns: `comm_id:uuid!`, `org_id:text!`, `claim_token:uuid!`, `status:text!`, `claimed_at:timestamptz!`, `lease_expires_at:timestamptz!`, `completed_at:timestamptz?`, `error_code:text?`.
- Constraints: `email_delivery_claims_pkey` (`comm_id`), `email_delivery_claims_comm_id_fkey` (`ON DELETE CASCADE`), `email_delivery_claims_org_nonempty_check`, `email_delivery_claims_status_check` (`CLAIMED`/`SENT`/`FAILED`/`UNCERTAIN`), `email_delivery_claims_lease_order_check`.
- Indexes: `email_delivery_claims_pkey`, `email_delivery_claims_org_status_idx`.
- Functions confirmed: `claim_email_delivery` uses `FOR UPDATE` row locking and transitions expired leases to `UNCERTAIN` (`claim_expired`, never auto-resends); `complete_email_delivery` exists with `SECURITY DEFINER`, `search_path=public, pg_temp`, `service_role`-only execution.

### Integration settings RPCs & webhook secret strength
- `set_shop_smtp_integration`: enforces `gcm:v1:%` check and clears Google tokens (`google_access_token = NULL`, `google_refresh_token = NULL`).
- `set_shop_google_integration`: clears SMTP credentials/flags (`smtp_password = NULL`, `smtp_connected = false`) and preserves existing `public.integration_secrets.google_refresh_token` when omitted.
- `integration_webhook_secret`: updated to `octet_length(secret_val) < 32` (`has_len_16 = false`, `has_octet_len_32 = true`).

---

## 10. Security Grants and RLS Verification

Direct `aclexplode()` inspection on all 3 new tables and all 10 created/replaced functions confirmed:

| Object | Owner | RLS / `SECURITY DEFINER` | `search_path` | Grantees | `PUBLIC`/`anon`/`authenticated` grants |
|---|---|---|---|---|---|
| `public.oauth_state_nonces` | `postgres` | RLS enabled, `policies = []` | n/a | `postgres`, `service_role` | `0` |
| `public.integration_delete_events` | `postgres` | RLS enabled, `policies = []` | n/a | `postgres`, `service_role` | `0` |
| `public.email_delivery_claims` | `postgres` | RLS enabled, `policies = []` | n/a | `postgres`, `service_role` | `0` |
| `issue_oauth_state_nonce` | `postgres` | `SECURITY DEFINER` | `public, pg_temp` | `postgres`, `service_role` | `0` |
| `consume_oauth_state_nonce` | `postgres` | `SECURITY DEFINER` | `public, pg_temp` | `postgres`, `service_role` | `0` |
| `consume_integration_delete_event` | `postgres` | `SECURITY DEFINER` | `public, pg_temp` | `postgres`, `service_role` | `0` |
| `claim_email_delivery` | `postgres` | `SECURITY DEFINER` | `public, pg_temp` | `postgres`, `service_role` | `0` |
| `complete_email_delivery` | `postgres` | `SECURITY DEFINER` | `public, pg_temp` | `postgres`, `service_role` | `0` |
| `set_shop_smtp_integration` | `postgres` | `SECURITY DEFINER` | `public, pg_temp` | `postgres`, `service_role` | `0` |
| `set_shop_google_integration` | `postgres` | `SECURITY DEFINER` | `public, pg_temp` | `postgres`, `service_role` | `0` |
| `integration_webhook_secret` | `postgres` | `SECURITY DEFINER` | `public, pg_temp` | `postgres`, `service_role` | `0` |
| `on_appointment_changes` | `postgres` | `SECURITY DEFINER` | `public, pg_temp` | `postgres`, `service_role` | `0` |
| `on_client_changes` | `postgres` | `SECURITY DEFINER` | `public, pg_temp` | `postgres`, `service_role` | `0` |

Additional security checks verified post-migration:
- `public_non_service_grants_on_m44_objects`: `[]`
- RLS remains enabled (`true`) on all 18 checked core/storage/integration/new tables (`appointments`, `client_documents`, `client_id_scans`, `clients`, `communications`, `document_audit_logs`, `document_upload_sessions`, `email_delivery_claims`, `id_scan_audit_logs`, `id_scan_upload_sessions`, `integration_delete_events`, `integration_secrets`, `integration_settings`, `media_objects`, `media_upload_sessions`, `oauth_state_nonces`, `organization_storage_usage`, `storage_audit_logs`).
- `on_communication_created` remained intact (`SECURITY DEFINER`, `owner = postgres`, `search_path=public, pg_temp`).
- `pg_net` unchanged (`0.20.4`); `postgres`-granted `anon`/`authenticated` privileges on `net` schema = `0`, on `net` relations = `0`.
- `vault.decrypted_secrets` total rows = `0` (no secrets created or exposed).
- `supabase_realtime` publication unchanged: `["appointments", "clients", "communications", "integration_settings", "organizations", "requests", "settings", "users"]`.

---

## 11. Fixture and Storage Baseline Comparison

All 20 table counts matched identically before and after Migration 44:

| Table | Expected | Pre-44 | Post-44 | Match |
|---|---:|---:|---:|---|
| `organizations` | 2 | 2 | 2 | Yes |
| `users` | 6 | 6 | 6 | Yes |
| `settings` | 2 | 2 | 2 | Yes |
| `storage_providers` | 8 | 8 | 8 | Yes |
| `media_objects` | 2 | 2 | 2 | Yes |
| `media_upload_sessions` | 2 | 2 | 2 | Yes |
| `storage_audit_logs` | 12 | 12 | 12 | Yes |
| `clients` | 0 | 0 | 0 | Yes |
| `appointments` | 0 | 0 | 0 | Yes |
| `communications` | 0 | 0 | 0 | Yes |
| `client_documents` | 0 | 0 | 0 | Yes |
| `document_upload_sessions` | 0 | 0 | 0 | Yes |
| `document_audit_logs` | 0 | 0 | 0 | Yes |
| `client_id_scans` | 0 | 0 | 0 | Yes |
| `id_scan_upload_sessions` | 0 | 0 | 0 | Yes |
| `id_scan_audit_logs` | 0 | 0 | 0 | Yes |
| `integration_secrets` | 0 | 0 | 0 | Yes |
| `integration_settings` | 0 | 0 | 0 | Yes |
| `platform_email_settings` | 1 | 1 | 1 | Yes |
| `platform_email_secrets` | 0 | 0 | 0 | Yes |

### Storage usage and C1/C2 media fixtures

| Organization | Used bytes | Reserved bytes | Quota bytes | Media ID | File / Thumb / Total bytes | `object_key_sha256` | `thumb_key_sha256` |
|---|---:|---:|---:|---|---|---|---|
| `staging-shop-a` | `122616` | `0` | `5368709120` | `19c2f0ee-7288-4142-829b-c2072439fd11` | `111078` / `11538` / `122616` | `1653b6ebdd3cb2625bb1442e8ca25e7265de51b832c0c5cce2ec318575abb1df` | `c6578445123ff5119af5ea9010ee5333791f3c5218dd160fbd04b9d952ed8947` |
| `staging-shop-b` | `6030` | `0` | `5368709120` | `ef5d4d3a-2416-429a-abb5-a65f4c13b74b` | `3326` / `2704` / `6030` | `2314581712dcd9c6bd347a37b0c607db4d421d3880fbf1bb2ef7d72d8dcf62ec` | `e8094246c92ffa92c2f10458388ff84b3b6a89641acd9c1be20eecc203c26e98` |

Both rows retained exact `provider_id`, `provider_type` (`cloudflare_r2`), `storage_class` (`portfolio`), `bucket_key` (`private_media`), `media_category` (`portfolio`), sizes, and key hashes.

---

## 12. Commands Executed

### Read-only checks
1. Local Git/worktree & checksum preflight in `/home/m3tal/apps/infernal-web-private-docs` (`pwd`, `git rev-parse --show-toplevel`, `git branch --show-current`, `git rev-parse HEAD`, `git status --short`, `git stash list`, `git diff -- supabase/migrations/`, `sha256sum supabase/migrations/43_... 44_...`).
2. `read_file` on `supabase/migrations/44_integration_security_hardening.sql` (lines 1–792).
3. Supabase MCP `get_project(id="lciosyezfsmbyyxhbonn")`.
4. Supabase MCP `list_migrations(project_id="lciosyezfsmbyyxhbonn")` (before & after).
5. `npx --no-install supabase --version` (`3.8.0`).
6. `npx --no-install supabase migration list --remote=lciosyezfsmbyyxhbonn` (before & after).
7. `npx --no-install supabase db push --dry-run --remote=lciosyezfsmbyyxhbonn`.
8. Supabase MCP `execute_sql(project_id="lciosyezfsmbyyxhbonn", ...)` read-only preflight and postflight queries (note: two initial read-only SQL queries hit minor column-name / `ORDER BY` syntax errors and returned immediately without modifying any state; corrected read-only queries succeeded cleanly).

### Single authorized write operation
9. `npx --no-install supabase db push --skip-vault --yes --remote=lciosyezfsmbyyxhbonn` (`EXIT_CODE=0`, `4.659 s`).

---

## 13. Warnings and Limitations

- **Supabase CLI `· production` display label:** Expected CLI wording for a project's primary branch; project identity was independently verified as `infernal-web-preview` (`lciosyezfsmbyyxhbonn`).
- **Pre-existing `pg_net 0.20.4` `PUBLIC` grants:** As documented in Stage B1.5–B1.7, `supabase_admin`-owned `PUBLIC` grants remain unchanged under the operator's accepted temporary staging risk with API-gateway isolation. Migration 44 did not alter `pg_net` privileges.
- **No runtime synthetic tests executed:** Per authorization boundaries, this task verified database schema, constraints, triggers, ACLs, and function definitions read-only without inserting synthetic rows, configuring Vault secrets, or deploying Edge Functions.
- **Runtime readiness still pending separate approvals:** Staging Edge Functions remain on pre-remediation versions, Vault remains empty (`0` secrets), and `integration_webhook_secret` is not provisioned; webhooks continue to safely fail closed until separately authorized secret provisioning and Edge Function deployment occur.

---

## 14. Final Verdict

`PASS — MIGRATION 44 APPLIED AND VERIFIED ON STAGING`

Stopping immediately per the mandatory stop condition. No secrets provisioned, no Edge Functions deployed, no Vault entries configured, no `pg_net` webhook delivery activated, no B2.5 synthetic validation run, no R2 changes made, and production was not accessed.
