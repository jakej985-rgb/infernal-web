# Stage B2.13 — Phase 6: B2.5 Synthetic Staging Validation Results

**Phase 6 Verdict:** `PARTIAL — TESTS EXECUTED; BLOCKED ITEMS DOCUMENTED`

---

## 1. Scope & Synthetic Record Inventory

Executed against `infernal-web-preview` (`lciosyezfsmbyyxhbonn`) using strictly synthetic records in `staging-shop-a` with RFC 2606 non-routable email (`b25-synthetic@example.invalid`). Zero customer data, zero production resources, and zero real external email/Google accounts used.

| Synthetic Record | Exact ID | Organization | Purpose | Cleaned Up? |
|---|---|---|---|---|
| `public.clients` | `b2500001-0000-4000-8000-000000000001` | `staging-shop-a` | B1 `sync-contact` trigger & FK parent | Yes |
| `public.appointments` | `b2500002-0000-4000-8000-000000000002` | `staging-shop-a` | B2 `sync-appointment` trigger | Yes |
| `public.communications` | `b2500003-0000-4000-8000-000000000003` | `staging-shop-a` | B3 `send-email` trigger & claim idempotency | Yes (cascaded `email_delivery_claims`) |

C1 (`19c2f0ee-7288-4142-829b-c2072439fd11`) and C2 (`ef5d4d3a-2416-429a-abb5-a65f4c13b74b`) were never modified, overwritten, or deleted.

---

## 2. Track Results Summary

### Track A — Direct Webhook HTTP Security (`30/30 PASS`)
Executed live against hosted `send-email`, `sync-appointment`, and `sync-contact` using the paired Phase 4 secret from `/dev/shm/.p6-tracka-wh` (zero secret printing/logging; immediately zeroed and unlinked: `TMPFS_WIPED=True`, `NO_TMPFS_LEFTOVERS`).

| Test Group | Assertions | Expected | Actual | Result |
|---|---:|---|---|---|
| A1 (`GET`, `OPTIONS` on all 3) | 6 | `405`, `ACAO=''` | `405`, `ACAO=''` | **PASS** |
| A2 (missing `x-webhook-secret`, all 3) | 3 | `401`, `ACAO=''` | `401`, `ACAO=''` | **PASS** |
| A3 (wrong `x-webhook-secret`, all 3) | 3 | `401`, not echoed | `401`, not echoed | **PASS** |
| A4 (valid secret + `Content-Type: text/plain`, all 3) | 3 | `415`, `ACAO=''` | `415`, `ACAO=''` | **PASS** |
| A5 (valid secret + malformed JSON, all 3) | 3 | `400`, `ACAO=''` | `400`, `ACAO=''` | **PASS** |
| A6 (valid secret + wrong `table` / bad `org_id`, all 3) | 6 | `400`, `ACAO=''` | `400`, `ACAO=''` | **PASS** |
| A7 (nonexistent/cross-tenant ID, all 3) | 3 | `404`, `ACAO=''` | `404`, `ACAO=''` | **PASS** |
| A7 forged `DELETE` with bogus `delete_event_id` (`sync-appointment`, `sync-contact`) | 2 | `404`, `ACAO=''` | `404 Delete event not found.` | **PASS** |
| A7 `DELETE` without `delete_event_id` carrying bogus Google ID (`sync-contact`) | 1 | `200`, ignored | `200 ok (no authoritative delete event)` | **PASS** |
| A8 secret echo check across all 30 responses | — | zero echoes | zero echoes | **PASS** |

**`TRACK_A_SUMMARY passed=30 failed=0 total=30`**

---

### Track B — Database-to-Edge `pg_net` Webhook Dispatch (`PASS`; B6 optional skipped)

| ID | Trigger / Event | `pg_net` ID | HTTP Status | Response Content | Secret Leak Check | Result |
|---|---|---:|---:|---|---|---|
| B1 | `clients` INSERT → `sync-contact` | `1` | `200` | `Google integration not active, skipping sync.` | content=`false`, headers=`false` | **PASS** |
| B2 | `appointments` INSERT → `sync-appointment` | `2` | `200` | `Google integration not active, skipping sync.` | content=`false`, headers=`false` | **PASS** |
| B3 | `communications` INSERT (`Email`/`OUTBOUND`/`PENDING`) → `send-email` | `3` | `500` | `Failed to process outbound email.` | content=`false`, headers=`false` | **PASS** |
| B3b | `communications.status` & `email_delivery_claims` | — | — | `status='FAILED'`, `sent_at_set=true`; claim `status='FAILED'`, `error_code='pre_send_failed'`; duplicate `claim_email_delivery` returned `{"status":"already_handled","claim_status":"FAILED"}` | — | **PASS** |
| Cleanup | `appointments` DELETE → `sync-appointment` | `4` | `200` | `ok (no authoritative delete event)` | — | **PASS** |
| Cleanup | `clients` DELETE → `sync-contact` | `5` | `200` | `ok (no authoritative delete event)` | — | **PASS** |
| B5 | Queue drain | — | — | `net.http_request_queue = 0`, `net._http_response = 5` (5/5 accounted for, `timed_out=false`) | — | **PASS** |
| B6 | Kill-switch Vault removal test | — | — | Not run (optional; preserves active Phase 4 Vault state) | — | **SKIPPED** |

*(B1–B3 succeeding with `200`/`200`/`500` rather than `401` proves end-to-end without exposing any value that Vault `integration_webhook_secret` equals Edge `INTERNAL_WEBHOOK_SECRET`.)*

---

### Track C — Integration Lifecycle & Tenant Isolation (`PARTIAL`)
- **DB/RLS & Transactional RPC Suite (executed in rolled-back `BEGIN ... ROLLBACK` transaction on staging):** **`TRACK_C_E_DB_RLS_RPC_ALL_PASSED_ROLLED_BACK`**
  - C7: `anon` and `authenticated` denied (`42501`) on `integration_secrets`, `oauth_state_nonces`, `integration_delete_events`, `email_delivery_claims`, and `set_shop_smtp_integration`.
  - C8: `integration_settings` RLS returns `1` row to `staging-shop-a` `admin`, `0` to `staging-shop-a` `artist`, `0` to `staging-shop-b` `admin`, and `0` to `su`.
  - M44 RPCs: `set_shop_smtp_integration` rejects non-`gcm:v1:` ciphertext; `set_shop_google_integration` preserves `google_refresh_token` when `NULL` supplied; Google → SMTP clears all Google tokens/metadata atomically; SMTP → Google clears `smtp_password`/SMTP metadata atomically; `issue_oauth_state_nonce` rejects `artist` and accepts `admin`; `consume_oauth_state_nonce` permits single consumption and rejects replay.
- **Live HTTP JWT-authenticated Track C checks (C1–C6, C9, C11):** **`BLOCKED`** — staging user passwords and `SUPABASE_SERVICE_ROLE_KEY` are intentionally not exposed to this session, and existing test user passwords were not mutated. *(Live `OPTIONS` evil-origin `403` and unauthenticated `401` checks passed on all 5 Phase 2 functions during Stage B2.10; live auth-path tests were previously verified locally in B2.3/B2.7.)*

---

### Track D — Controlled Email Validation (`BLOCKED`)
- **`BLOCKED`:** No approved staging SMTP sandbox / test inbox credentials were provided. Zero emails sent, zero real credentials used.

---

### Track E — Media Storage Regression & Tenant Isolation (`PARTIAL`)
- **DB/RLS & Fixture Integrity (verified on staging):**
  - `anon` denied (`42501`) on `media_reconcile_usage`.
  - `media_objects` RLS returns `1` row to `staging-shop-a` `admin`, `0` to `staging-shop-b` `admin`, and `0` to `su`.
  - `media_finalize_upload` with `NULL` finalizing token rejected (no lock bypass).
  - C1 and C2 IDs, byte totals (`122616` / `6030`), reservations (`0`), quotas (`5368709120`), and SHA-256 object/thumbnail key hashes remained **100% identical**.
- **Live HTTP JWT-authenticated signed download / upload-finalize-delete R2 tests:** **`BLOCKED`** — no staging user JWTs available in this session (same auth boundary as Track C).

---

### Track F — External Google Integrations (`DEFERRED / BLOCKED`)
- Live Google OAuth, Calendar sync, and Contacts sync remain deferred (`auth-google` undeployed, no non-production Google OAuth credentials, Flutter Step 1 caller not wired).

---

## 3. Track G — Cleanup Evidence & Final Baseline

Deleted in exact FK order via `npx --no-install supabase db query --yes --remote=lciosyezfsmbyyxhbonn`:
1. `DELETE FROM public.communications WHERE id = 'b2500003-0000-4000-8000-000000000003' AND org_id = 'staging-shop-a'`
2. `DELETE FROM public.appointments WHERE id = 'b2500002-0000-4000-8000-000000000002' AND org_id = 'staging-shop-a'`
3. `DELETE FROM public.clients WHERE id = 'b2500001-0000-4000-8000-000000000001' AND org_id = 'staging-shop-a'`

*(Note: an initial `supabase_mcp` `execute_sql` cleanup attempt timed out at 3m0s; read-only inspection confirmed zero rows had been deleted and `active_queries = 0`, after which the CLI `db query` cleanup completed cleanly in <1s.)*

### Final Post-Cleanup Verification

| Check | Expected | Observed | Match |
|---|---:|---:|---|
| Applied migrations | 35 (`44` once) | 35 (`35` distinct, `44` once) | Yes |
| `organizations` / `users` / `settings` | 2 / 6 / 2 | 2 / 6 / 2 | Yes |
| `storage_providers` / `media_objects` / `media_upload_sessions` / `storage_audit_logs` | 8 / 2 / 2 / 12 | 8 / 2 / 2 / 12 | Yes |
| `clients` / `appointments` / `communications` | 0 / 0 / 0 | 0 / 0 / 0 | Yes |
| `client_documents` / `document_upload_sessions` / `document_audit_logs` | 0 / 0 / 0 | 0 / 0 / 0 | Yes |
| `client_id_scans` / `id_scan_upload_sessions` / `id_scan_audit_logs` | 0 / 0 / 0 | 0 / 0 / 0 | Yes |
| `integration_secrets` / `integration_settings` | 0 / 0 | 0 / 0 | Yes |
| `platform_email_settings` / `platform_email_secrets` | 1 / 0 | 1 / 0 | Yes |
| `oauth_state_nonces` / `integration_delete_events` / `email_delivery_claims` | 0 / 0 / 0 | 0 / 0 / 0 | Yes |
| `staging-shop-a` (`used` / `reserved` / `quota`) | `122616` / `0` / `5368709120` | `122616` / `0` / `5368709120` | Yes |
| `staging-shop-b` (`used` / `reserved` / `quota`) | `6030` / `0` / `5368709120` | `6030` / `0` / `5368709120` | Yes |
| C1 (`19c2f0ee-...`) `object_key_sha256` / `thumb_key_sha256` | `1653b6eb...` / `c6578445...` | `1653b6eb...` / `c6578445...` | Yes |
| C2 (`ef5d4d3a-...`) `object_key_sha256` / `thumb_key_sha256` | `23145817...` / `e8094246...` | `23145817...` / `e8094246...` | Yes |
| `vault.secrets` | 2 (`functions_base_url`, `integration_webhook_secret`) | 2 | Yes |
| `net.http_request_queue` / `net._http_response` | 0 / 5 (all accounted for) | 0 / 5 | Yes |
| Active Edge Functions | 17 (no unexpected changes) | 17 | Yes |

---

## 4. Remaining Blockers

1. **Live JWT-authenticated Track C & Track E HTTP checks** (C1–C6, C9, C11, signed C1/C2 download URLs & synthetic R2 upload/finalize/delete) require operator-provided staging user sessions or browser testing.
2. **Track D controlled email delivery** requires an approved SMTP sandbox / test inbox.
3. **Track F Google OAuth** (`auth-google`, non-production OAuth client creds, Flutter Step 1 caller).
4. **Independent storage / production gates:** V-12 Worker broker (`private-documents`, `id-scans`), pre-existing wildcard CORS debt on 6 peer functions, and `pg_net 1.0.0+` (or Support remediation) before production.

---

## 5. Final Phase 6 Verdict

`PARTIAL — TESTS EXECUTED; BLOCKED ITEMS DOCUMENTED`
