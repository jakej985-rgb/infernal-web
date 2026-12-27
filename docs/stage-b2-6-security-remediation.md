# Stage B2.6 — Integration Security Remediation

**Scope:** Local implementation and testing only. Zero hosted Supabase access, migrations, deployments, secret changes, Vault changes, or production access occurred.  
**Worktree / Branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472`

---

## 1. Exact Files Changed / Added

### New Migration (Local Only — NOT Applied Remotely)
- [44_integration_security_hardening.sql](file:///home/m3tal/apps/infernal-web-private-docs/supabase/migrations/44_integration_security_hardening.sql)  
  SHA-256: `fd1f2f763bf5b83461789d10a1b04897c74505288fda92ebc85e5d2491e1e57c`  
  *(Migrations `00`–`43` remain completely untouched; Migration 43 SHA-256 unchanged: `525a32d67628ac0f5059d4598a737c3c58fb0d69c3dea3580e647443df5a7adb`.)*

### Modified Edge Functions & Shared Helpers
- [integration_security.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/shared/integration_security.ts)
- [auth-google/index.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/auth-google/index.ts)
- [send-email/index.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/send-email/index.ts)
- [sync-appointment/index.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/sync-appointment/index.ts)
- [sync-contact/index.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/sync-contact/index.ts)
- [save-smtp-config/index.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/save-smtp-config/index.ts)
- [test-smtp-connection/index.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/test-smtp-connection/index.ts)
- [platform-email/index.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/platform-email/index.ts)

### Modified Test Suites & Docs
- [integration_security_test.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/shared/integration_security_test.ts)
- [sql_suite.ts](file:///home/m3tal/apps/infernal-web-private-docs/scripts/media-integration/sql_suite.ts) (migration inventory `34` → `35` + M44 tests)
- [stage-b2-1-runtime-dependency-audit.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-1-runtime-dependency-audit.md), [stage-b2-2-secret-architecture.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-2-secret-architecture.md), [stage-b2-3-edge-function-remediation.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-3-edge-function-remediation.md) (aligned webhook secret policy wording to `>= 32` UTF-8 bytes)
- [stage-b2-6-security-remediation.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-6-security-remediation.md) (this file)
- [stage-b2-7-security-regression-results.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-7-security-regression-results.md)
- [stage-b2-final-readiness-report.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-final-readiness-report.md)

*(Zero Flutter files modified; client-facing contracts preserved.)*

---

## 2. Before / After Behavior for Each Finding

### Finding 1 — OAuth State Replay Protection
- **Before:** `auth-google` signed a stateless HMAC-SHA256 `state` containing a random `nonce` (600s TTL), but did not persist or consume nonces server-side. Unsupported HTTP methods were not explicitly rejected.
- **After:**
  - Migration 44 creates `public.oauth_state_nonces` (RLS enabled, `PUBLIC`/`anon`/`authenticated` revoked, `service_role`-only, not in Realtime) storing only `nonce_hash` (64-char SHA-256 hex digest), `org_id`, `user_id`, `expires_at`, `created_at`, `consumed_at` — zero raw nonces, tokens, or secrets.
  - Step 1 calls `public.issue_oauth_state_nonce()` (validates active shop `admin`, `expires_at` ≤ 15m, opportunistically deletes expired rows > 1h old) before returning `authUrl`.
  - Step 2 accepts `GET` only (`405` otherwise; non-`GET`/`POST` methods rejected `405` globally), verifies HMAC + expiry + redirect allowlist, then atomically executes `public.consume_oauth_state_nonce()` **before** initiator re-check and Google token exchange. Single `UPDATE ... WHERE consumed_at IS NULL AND expires_at > now()` guarantees exactly one concurrent callback succeeds; failed callbacks never restore a consumed nonce.

### Finding 2 — Authorization & Trust for `DELETE` Webhook Events
- **Before:** On `DELETE`, `sync-appointment` and `sync-contact` read `google_event_id` / `google_contact_resource_name` from webhook JSON (`record`/`old_record`) because the DB row was already gone.
- **After:**
  - Migration 44 creates `public.integration_delete_events` (RLS enabled, `service_role`-only, not in Realtime, 24h TTL, no blocking FK on `org_id` so org deletion cascades cleanly) and updates `public.on_appointment_changes()` and `public.on_client_changes()` (preserving `SECURITY DEFINER`, `search_path = public, pg_temp`, and revoked `PUBLIC`/`anon`/`authenticated` `EXECUTE`).
  - On `TG_OP = 'DELETE'` (after confirming `base_url` and `webhook_secret` are configured), triggers record the authoritative `OLD` row's `(org_id, entity_table, entity_id, google_resource_id)` and include `delete_event_id` in the webhook body.
  - `sync-appointment` and `sync-contact` **completely ignore** payload-supplied Google identifiers on `DELETE`. Missing `delete_event_id` returns `200` (no linked Google resource); present `delete_event_id` is atomically consumed via `consume_integration_delete_event(id, table, entity_id, org_id)`. Forged cross-tenant, wrong-table, expired, or replayed events return `404` with zero Google API calls.

### Finding 3 — Outbound Email Delivery Idempotency
- **Before:** `send-email` read `communications`, called SMTP/Gmail, and updated `status` afterward. Concurrent or duplicate deliveries could send duplicate emails; crashes left rows `PENDING`.
- **After:**
  - Migration 44 creates `public.email_delivery_claims` (`comm_id` PK referencing `communications(id) ON DELETE CASCADE`, `org_id`, `claim_token`, `status IN ('CLAIMED','SENT','FAILED','UNCERTAIN')`, `claimed_at`, `lease_expires_at`, `completed_at`, `error_code`; RLS enabled, `service_role`-only, not in Realtime).
  - `send-email` calls `claim_email_delivery(comm_id, org_id, 120)` before touching any client or provider. Only the claim holder receives `claim_token` and proceeds. Duplicate/concurrent calls return `200` skipped (`already_claimed` / `already_handled`).
  - Expired/abandoned claims (`lease_expires_at <= now()`) transition atomically to `UNCERTAIN` (`error_code = 'claim_expired'`, `communications.status = 'FAILED'`) and return `409` — **never auto-resends**.
  - Pre-send failures mark `FAILED`. Ambiguous post-attempt errors (SMTP throw, Gmail `5xx`/network drop, or post-send DB failure) mark/expire to `UNCERTAIN`.
  - Flutter compatibility preserved: `public.communications.status` keeps only `'PENDING'`, `'SENT'`, or `'FAILED'`; `'UNCERTAIN'` lives exclusively in `email_delivery_claims`.
  - **Honest external-delivery caveat:** Neither standard SMTP nor Gmail API provides an exactly-once idempotency key contract. If the external provider accepts a message and the process crashes or DB commit fails afterward, the claim transitions to `UNCERTAIN` to prevent duplicate delivery and requires manual reconciliation rather than guaranteeing mathematical exactly-once delivery.

### Finding 4 — Transactional Integration Updates
- **Before:** `save-smtp-config` and `auth-google` wrote `integration_secrets` and `integration_settings` in two separate HTTP/PostgREST requests, leaving a partial-failure window for mixed state.
- **After:**
  - Migration 44 adds `set_shop_smtp_integration()` (enforces `gcm:v1:%` prefix, allowed SMTP ports, existing org; clears all 4 Google secret columns and Google settings metadata) and `set_shop_google_integration()` (preserves existing `google_refresh_token` if omitted on re-consent; clears `smtp_password` and SMTP settings metadata).
  - Both RPCs run in a single Postgres transaction, are `SECURITY DEFINER` with `search_path = public, pg_temp`, revoke `PUBLIC`/`anon`/`authenticated`, grant `service_role` only, and return `{ status: 'ok' }` (zero secret values).

### Finding 5 — Webhook Secret-Strength Alignment
- **Before:** SQL (`integration_webhook_secret()`) and Edge Functions (`verifyWebhookRequest()`) enforced `>= 16` characters while B2 documentation recommended `>= 32` random bytes.
- **After:** Both enforce **`>= 32` UTF-8 bytes** (`octet_length(secret_val) < 32` in SQL; `TextEncoder().encode(configured).byteLength < 32` via `MIN_WEBHOOK_SECRET_BYTES = 32` in TypeScript). Provisioning docs recommend `openssl rand -hex 32` (32 random bytes = 64 ASCII bytes/chars). Byte vs. character semantics are documented explicitly; `31`-byte secrets fail closed (`NULL` in SQL, `503` in Edge), `32`-byte secrets pass.

### Finding 6 — SMTP DNS-Rebinding Mitigation
- **Before:** `validateSmtpHostAndResolve()` validated DNS before passing the hostname string to Nodemailer, allowing Nodemailer to perform a second DNS lookup at connect time.
- **After:** Added `buildPinnedSmtpTransportOptions()` in `integration_security.ts`, wired into **all 3** SMTP-connecting functions (`send-email`, `test-smtp-connection`, `platform-email`).
  - Validates every resolved A/AAAA address (fails closed if empty or if *any* address is blocked).
  - Passes the **validated IP literal** directly as Nodemailer's `host` — eliminating any secondary DNS lookup.
  - Preserves TLS SNI (`tls.servername = originalHostname`) and certificate verification (`tls.rejectUnauthorized = true`) for hostnames (omits `servername` for raw IP literals per RFC 6066).
  - Empirically proven against both a local TCP listener (hostname `rebind.invalid` pinned to `127.0.0.1` with zero DNS lookup) and a self-signed TLS cert (`self-signed certificate` rejected by `rejectUnauthorized: true`).

---

## 3. Remaining Security Limitations & Deployment Dependencies
1. **Deployment ordering dependency:** **Migration 44 MUST be applied to `infernal-web-preview` before deploying the updated `auth-google`, `save-smtp-config`, `send-email`, `sync-appointment`, or `sync-contact` Edge Functions** (they call the new Migration 44 RPCs). Do NOT modify hosted staging until separately authorized.
2. **External email acceptance uncertainty:** SMTP and Gmail API do not offer exactly-once delivery guarantees; `UNCERTAIN` claims require operator reconciliation rather than automatic retry.
3. **V-12 runtime secret isolation (High — independent track):** `workers/r2-signing-broker/src/index.ts` remains fail-closed `503`; `id-scans` and real ID scans remain hard-blocked.
4. **Temporary `pg_net 0.20.4` `PUBLIC`-grant risk (Medium):** Accepted for staging only; production requires `pg_net 1.0.0+` or Supabase Support remediation.
5. **Pre-existing wildcard CORS / raw `error.message` (Medium):** Still present in 6 unrelated functions (`shop-user-auth-help`, `update-recovery-password`, `create-platform-admin`, `claim-shop-request`, `submit-shop-request`, `report-crash`).
6. **CI coverage note:** `.github/workflows/ci.yml` does not yet invoke `supabase/functions/shared/integration_security_test.ts` (ran locally in this pass; CI file not modified).
7. **Hard-deleted org `integration_delete_events` cleanup:** Rows expire after 24h and are purged opportunistically by `consume_integration_delete_event`; no separate cron job is provisioned.

## 4. Work Explicitly Not Performed
- Zero hosted migrations applied (Migration 44 is local only).
- Zero Edge Functions or Workers deployed.
- Zero secrets or Vault entries created, modified, or rotated.
- Zero `pg_net` grant changes or hosted DB settings changes.
- Zero R2 or storage configuration changes.
- Zero hosted staging tests or synthetic writes.
- Zero access to production (`nmrnbwnyivxktbjukspu`).
- Zero Git commits, pushes, merges, PR changes, resets, cleans, or stashes.
