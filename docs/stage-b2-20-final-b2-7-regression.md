# Stage B2.20 — Final Stage B2.7 Regression & Staging Baseline Report

**Date:** 2026-12-26 (UTC)  
**Target Staging Project:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`, PostgreSQL `17.12.0.010`, `pg_net 0.20.4`, `ACTIVE_HEALTHY`)  
**Production (`nmrnbwnyivxktbjukspu`):** NOT accessed or modified.  
**Worktree / Branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472`

---

## 1. Stage B2.7 Verdicts

| Gate | Verdict |
|---|---|
| **Identity enablement (Phase A)** | **`BLOCKED — SAFE IDENTITY PROVISIONING UNAVAILABLE`** |
| **Live Track C/E (Phases B–C)** | **`BLOCKED — NO SAFE STAGING SESSIONS`** |
| **Behavioral parity (Phase D)** | **`PASS — SIX FUNCTIONS PRESERVE VERIFIED BUSINESS BEHAVIOR`** |
| **Track D SMTP sandbox (Phase F)** | **`BLOCKED — approved SMTP sandbox unavailable`** |
| **Overall Stage B2.7** | **`PARTIAL — SECURITY IMPROVED; DOCUMENTED BLOCKERS REMAIN`** |

---

## 2. Local Regression Results (Executed in B2.7)

| Command | Exit Code | Result | Delta vs. B2.6 |
|---|---:|---|---|
| `deno check --no-lock --node-modules-dir=none supabase/functions/*/index.ts` | `0` | **`DENO_CHECK_OK count=19`** | Unchanged (`19/19`) |
| `deno test --allow-read --allow-net=127.0.0.1 --no-lock --node-modules-dir=none supabase/functions/` | `0` | **`127 passed \| 0 failed`** | **`+6` new parity suites** (was `121/121`) |
| `deno test --config workers/r2-signing-broker/deno.json --allow-read --no-lock --node-modules-dir=none workers/r2-signing-broker/src/broker_test.ts` | `0` | **`13 passed \| 0 failed`** | Unchanged (`13/13`) |

### Broader Suites NOT Re-Run in B2.7 (Historical Evidence Only)
- **`npm run test:supabase:local` (`455/455`):** Historical pre-B2.6 evidence only — NOT re-run in B2.7 because zero SQL, migration, RLS, trigger, or shared auth files changed.
- **Flutter test suite (`244/244`):** Historical earlier evidence only — NOT re-run in B2.7 because zero Flutter files changed.

---

## 3. Cleanup & Final Read-Only Staging Baseline (`lciosyezfsmbyyxhbonn`)

Zero synthetic rows, zero Auth users, zero R2 objects, zero emails, and zero webhook events were created in B2.7; therefore no cleanup deletions were needed. Verified read-only:

| Check | Expected | Observed | Match |
|---|---:|---:|---|
| Applied migrations | `35` total / `35` distinct / `44` once | `35` / `35` / `1` | Yes |
| Active Edge Functions | `17` (exact B2.6 versions & `verify_jwt`) | `17` (exact match) | Yes |
| `vault.secrets` | `2` (`functions_base_url`, `integration_webhook_secret`) | `2` | Yes |
| `net.http_request_queue` / `net._http_response` | `0` / `5` | `0` / `5` | Yes |
| `organizations` / `users` / `auth.users` / `settings` | `2` / `6` / `6` / `2` | `2` / `6` / `6` / `2` | Yes |
| `storage_providers` / `media_objects` / `media_upload_sessions` / `storage_audit_logs` | `8` / `2` / `2` / `12` | `8` / `2` / `2` / `12` | Yes |
| `platform_email_settings` / `platform_email_secrets` | `1` / `0` | `1` / `0` | Yes |
| `requests` / `crash_reports` | `1` / `1` | `1` / `1` | Yes |
| `clients` / `appointments` / `communications` | `0` / `0` / `0` | `0` / `0` / `0` | Yes |
| `client_documents` / `document_upload_sessions` / `document_audit_logs` | `0` / `0` / `0` | `0` / `0` / `0` | Yes |
| `client_id_scans` / `id_scan_upload_sessions` / `id_scan_audit_logs` | `0` / `0` / `0` | `0` / `0` / `0` | Yes |
| `integration_secrets` / `integration_settings` | `0` / `0` | `0` / `0` | Yes |
| `oauth_state_nonces` / `integration_delete_events` / `email_delivery_claims` | `0` / `0` / `0` | `0` / `0` / `0` | Yes |
| `staging-shop-a` (`used` / `reserved` / `quota`) | `122616` / `0` / `5368709120` | `122616` / `0` / `5368709120` (`uploads_disabled=false`) | Yes |
| `staging-shop-b` (`used` / `reserved` / `quota`) | `6030` / `0` / `5368709120` | `6030` / `0` / `5368709120` (`uploads_disabled=false`) | Yes |
| C1 (`19c2f0ee-7288-4142-829b-c2072439fd11`) `object_key_sha256` | `1653b6ebdd3cb2625bb1442e8ca25e7265de51b832c0c5cce2ec318575abb1df` | Exact match | Yes |
| C1 `thumb_key_sha256` (`111078` + `11538` = `122616`, `portfolio`) | `c6578445123ff5119af5ea9010ee5333791f3c5218dd160fbd04b9d952ed8947` | Exact match | Yes |
| C2 (`ef5d4d3a-2416-429a-abb5-a65f4c13b74b`) `object_key_sha256` | `2314581712dcd9c6bd347a37b0c607db4d421d3880fbf1bb2ef7d72d8dcf62ec` | Exact match | Yes |
| C2 `thumb_key_sha256` (`3326` + `2704` = `6030`, `portfolio`) | `e8094246c92ffa92c2f10458388ff84b3b6a89641acd9c1be20eecc203c26e98` | Exact match | Yes |

*(Six peer function deployment versions confirmed unchanged: `shop-user-auth-help` v3 `true`, `update-recovery-password` v3 `true`, `create-platform-admin` v5 `true`, `claim-shop-request` v6 `false`, `submit-shop-request` v5 `false`, `report-crash` v5 `false`.)*

---

## 4. Worktree State & Boundaries Confirmed

- Feature worktree `/home/m3tal/apps/infernal-web-private-docs`: `feature/private-documents-id-scans` @ `f592badf497b135b7b7fd68d2b94b767c3809472` (`staged=0`, `stash=0`). Changes made in B2.7 are strictly limited to the 6 `handler_test.ts` files, the 4 new `docs/stage-b2-17..20-*.md` reports, and the updated `docs/stage-b2-final-readiness-report.md`.
- Primary worktree (`main` @ `449b5c37555bf7eb41d38926b73fd059d26fb90e`, `short=2`) and checkpoint worktree (`checkpoint/phase1-5-media-storage` @ `f592badf497b135b7b7fd68d2b94b767c3809472`, `short=0`) untouched.
- Zero production access, zero password changes/resets, zero unapproved emails, zero `SUPABASE_SERVICE_ROLE_KEY` export, zero secret/Vault/`pg_net`/R2/migration changes, zero Edge Function or Worker deployments, and zero Git commits, pushes, merges, or PR changes.

---

## 5. Remaining Blockers

1. **Dedicated staging sessions / JWTs** for live HTTP **Track C & Track E**.
2. **Approved staging SMTP sandbox & test inbox** for **Track D**.
3. **Track F Google OAuth** (`auth-google` v4 deferred pending non-prod OAuth creds + Flutter Step 1 caller).
4. **V-12 Worker broker** (`id-scans` hard-blocked; `private-documents` deferred).
5. **`pg_net 0.20.4` `PUBLIC` grants** (accepted for staging only; production gate).
6. **Optional future hardening (non-regression, noted in B2.18):** constant-time `invite_token` check in `claim-shop-request`, AMR/recovery-claim enforcement in `update-recovery-password`, audit-log entries in `shop-user-auth-help`/`create-platform-admin`, rate limits on `submit-shop-request`/`shop-user-auth-help`.
