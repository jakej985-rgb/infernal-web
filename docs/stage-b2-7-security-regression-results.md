# Stage B2.7 — Security Regression Test Results

**Date:** 2026-12-26 (UTC)  
**Environment:** Local disposable infrastructure only (PostgreSQL 17.12, local Supabase CLI stack, Deno). Zero hosted staging or production tests run.

---

## 1. Command & Exit-Code Summary

| Suite / Command | Exit Code | Counts | Notes |
| --- | ---: | --- | --- |
| `deno check --no-lock --node-modules-dir=none supabase/functions/*/index.ts` (all 19 functions) | `0` | **`DENO_CHECK_OK count=19`** | Zero type errors across all 19 Edge Functions |
| `deno test --allow-read --allow-net=127.0.0.1 --no-lock --node-modules-dir=none supabase/functions/` | `0` | **`109 passed \| 0 failed`** | Includes new 32-byte boundary, `sha256Hex`, DNS-rebinding & pinned TCP listener tests |
| `deno test --config workers/r2-signing-broker/deno.json --allow-read --no-lock --node-modules-dir=none workers/r2-signing-broker/src/broker_test.ts` | `0` | **`13 passed \| 0 failed`** | Worker broker stays fail-closed `503` |
| `deno run --node-modules-dir=auto --allow-net --allow-env --allow-read scripts/media-integration/apply_migrations.ts` (`infernal_test`) | `0` | **`MIGRATIONS_OK 35`** | Clean replay of `00`–`44` + `20261223182753` |
| `deno run --node-modules-dir=auto --allow-net --allow-env --allow-read scripts/media-integration/sql_suite.ts` | `0` | **`SQL_RESULTS passed=166 failed=0`** | Includes real concurrent PG connection races for OAuth nonces & email claims |
| `deno run --node-modules-dir=auto --allow-net --allow-env --allow-read scripts/media-integration/private_docs_sql_suite.ts` | `0` | **`PRIVATE_DOCS_SQL_RESULTS passed=53 failed=0`** | No regressions in private docs / ID scans / Realtime publication |
| Trigger-fired `DELETE` provenance SQL test (local Postgres `17.12`, rolled back) | `0` | **2/2 tombstones + 2/2 queued DELETEs** | `appointments` & `clients` triggers created unconsumed rows in `integration_delete_events` and attached `delete_event_id` in `net.http_request_queue` |
| Live local Edge Function HTTP regression suite (`B2_REMEDIATION_LIVE_PASSED`) | `0` | **`14 passed \| 0 failed`** | Real Supabase Edge runtime with local dummy env vars; torn down via `--no-backup` |
| Nodemailer pinned-IP proof (`deno eval`, `rebind.invalid` → `127.0.0.1`) | `0` | **`NODEMAILER_PIN_PROOF_OK`** | `peerIp=127.0.0.1`, `tls.servername=rebind.invalid`, `rejectUnauthorized=true` |
| Nodemailer TLS cert rejection proof (`deno eval`, self-signed cert `/CN=other.invalid`) | `0` | **`NODEMAILER_TLS_REJECT_OK=self-signed certificate`** | Confirmed cert verification stays strictly enforced on pinned IP connections |
| `npm run test:supabase:local` (clean run after port `54324` release) | `0` | **`All 455 Supabase security checks passed.`** | Full 35-migration local reset + 455 API/RLS/auth checks |

*(First attempt at `npm run test:supabase:local` overlapped teardown of the previous disposable stack and failed immediately on `54324/tcp: address already in use`; re-run from stopped state exited `0` with 455/455 passed. Flutter tests were not re-run because zero Flutter files or client-facing contracts changed.)*

---

## 2. Detailed Regression Coverage by Finding

1. **OAuth One-Time State Consumption (Phase 2):**
   - SQL: `oauth_state_nonces` denies `anon`/`authenticated` (`42501`); `issue_oauth_state_nonce` rejects `artist`; accepts active `admin`; wrong `org_id` rejected; wrong `user_id` rejected; **2 concurrent Postgres sessions** consuming same nonce → **exact 1 `ok`**, 1 `invalid_or_replayed`; replay denied; expired nonce denied.
   - Live HTTP: `auth-google` rejects `DELETE` (`405`) and Step 2 `POST` (`405`); Step 1 stores 64-hex SHA-256 hash unconsumed; **2 concurrent GET callbacks** → exact `1×500` (reached Google dummy token exchange) and `1×400` (replayed); 3rd replay after failed callback → **`400`** (failed callback does NOT restore nonce).
2. **DELETE Webhook Provenance (Phase 3):**
   - SQL: `integration_delete_events` denies `anon`/`authenticated` (`42501`); cross-tenant `consume_integration_delete_event` returns `not_found`; valid org consumes once returning authoritative `google_resource_id`; replay returns `not_found`.
   - Trigger test: real `DELETE` on `appointments` and `clients` inserted authoritative unconsumed rows in `integration_delete_events` and queued `DELETE` requests with `delete_event_id`.
   - Live HTTP: `sync-contact` and `sync-appointment` return `404` on forged cross-tenant/wrong-table `delete_event_id`, and `sync-contact` skips (`200`) when caller sends `google_contact_resource_name` without `delete_event_id`.
3. **Outbound Email Delivery Idempotency (Phase 4):**
   - SQL: `email_delivery_claims` denies `anon`/`authenticated` (`42501`); cross-tenant claim returns `not_found`; **2 concurrent Postgres sessions** claiming same communication → **exact 1 `claimed`**, 1 `already_claimed`; wrong `claim_token` rejected (`claim_mismatch`); matching token marks `SENT`; duplicate claim after `SENT` returns `already_handled`; expired lease transitions atomically to `UNCERTAIN` + `communications.status = 'FAILED'`.
   - Live HTTP: expired claim returns **`409`** (no resend); subsequent retry returns `200` skipped; concurrent `send-email` calls both finish cleanly (`200`/`200`).
4. **Transactional Integration Updates (Phase 5):**
   - SQL: `set_shop_smtp_integration` rejects non-GCM ciphertext (`invalid_secret_format`); Google → SMTP clears all Google tokens/metadata atomically; SMTP → Google clears `smtp_password` and SMTP metadata atomically (preserving `refresh_token` when `NULL` supplied).
   - Live HTTP: `save-smtp-config` succeeds (`200`) via RPC, writes `gcm:v1:`, and clears stale Google tokens and `google_email`.
5. **Webhook Secret-Strength Alignment (Phase 6):**
   - Unit (`integration_security_test.ts`): 31 bytes → `503`; 32 bytes → `200`/`401` on mismatch; 64 hex chars → `200`; whitespace-padded 30 bytes → `503`.
   - SQL (`sql_suite.ts`): `app.settings.integration_webhook_secret` 31 bytes → `NULL`; 32 bytes → accepted.
6. **SMTP DNS-Rebinding Mitigation (Phase 7):**
   - Unit (`integration_security_test.ts`): `buildPinnedSmtpTransportOptions` pins validated public IP literal, sets `tls.servername = originalHostname`, keeps `tls.rejectUnauthorized = true`, rejects mixed/blocked address list, omits SNI for IP literals, and rejects subsequent rebind to `169.254.169.254`; TCP listener test proves direct connection to pinned IP.
   - Live Nodemailer proof: connected `rebind.invalid` straight to `127.0.0.1` (zero secondary DNS) and rejected untrusted `/CN=other.invalid` cert (`self-signed certificate`).

---

## 3. Security Review Checklist
- **New privilege escalation paths:** None — all 3 new tables have RLS enabled, `PUBLIC`/`anon`/`authenticated` revoked, absent from `supabase_realtime`; all 7 new/updated RPCs are `SECURITY DEFINER`, `search_path = public, pg_temp`, `service_role`-only.
- **Service-role exposure:** None — service role remains strictly server-side.
- **Cross-tenant access:** Blocked across all new RPCs (`org_id` predicate mandatory) and live tests.
- **Race conditions:** Eliminated via row-level locks / single atomic `UPDATE` (verified with concurrent connections).
- **Replay attacks:** Blocked for OAuth state nonces, DELETE events, and email delivery claims.
- **Secret leakage / raw error leakage:** Zero raw nonces stored (SHA-256 hash only); zero secrets returned or logged; sanitized error bodies.
- **Migration ordering & rollback:** Forward-only `44_integration_security_hardening.sql` sorts strictly after `43` (`00`–`44` + `20261223182753`); `00`–`43` untouched. Note: rolling back Edge Functions before Migration 44 is unnecessary; rolling forward after applying Migration 44 keeps backward compatibility for existing `media-storage` and `platform-email` paths, while updated `auth-google`/`save-smtp-config`/`send-email`/`sync-appointment`/`sync-contact` strictly require Migration 44.
