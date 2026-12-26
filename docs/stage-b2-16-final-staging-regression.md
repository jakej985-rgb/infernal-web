# Stage B2.16 — Stage B2.6 Final Staging Regression & Baseline Report

**Date:** 2026-12-26 (UTC)  
**Target Staging Project:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`, PostgreSQL `17.12.0.010`, `pg_net 0.20.4`)  
**Production (`nmrnbwnyivxktbjukspu`):** NOT accessed or modified.  
**Worktree / Branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472`  
**Overall Stage B2.6 Verdict:** `PARTIAL — VALIDATION IMPROVED; DOCUMENTED BLOCKERS REMAIN`

---

## 1. Stage B2.6 Execution Summary

| Phase / Track | Result | Evidence |
|---|---|---|
| **Phase A** — Dedicated test identity feasibility | **`BLOCKED`** | Shell has no `SUPABASE_SERVICE_ROLE_KEY`/`SUPABASE_ACCESS_TOKEN`; GoTrue `mailer_autoconfirm=false` prevents email-free signup; existing passwords untouched ([B2.14](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-14-authenticated-staging-validation.md)) |
| **Phase B** — Live JWT Track C (C1–C6, C9, C11) | **`BLOCKED`** | No staging user JWTs available; B2.13 DB/RLS/RPC rolled-back proof stands |
| **Phase C** — Live JWT Track E (`media-storage` v4) | **`BLOCKED`** | No staging user JWTs available; B2.13 DB/RLS/fixture proof stands |
| **Phase D** — Track D SMTP sandbox | **`BLOCKED`** | No approved staging SMTP sandbox host/credentials/inbox provided |
| **Phase E** — 6 peer functions local remediation | **`PASS`** | Zero wildcard CORS repo-wide (`ZERO_WILDCARD_CORS_ALL_OK`), `DENO_CHECK_OK count=19`, `121/121` Deno tests, `13/13` Worker tests ([B2.15](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-15-peer-function-cors-error-remediation.md)) |
| **Phase F** — 6 peer functions staging deploy | **`PASS`** | All 6 deployed sequentially (`exit 0`, `17:25:47Z`–`17:26:08Z`); 11 other functions untouched |
| **Phase G** — Hosted non-mutating HTTP checks (6 peers) | **`PASS`** | `42/42` passed (`18/18` CORS preflight, `9/9` gateway `401` on `verify_jwt=true`, `15/15` handler checks on `verify_jwt=false`) |
| **Phase H** — Non-mutating webhook regression (Track A1–A3) | **`PASS`** | `9/9` passed on `send-email`, `sync-appointment`, `sync-contact` (`GET` `405`, missing/wrong secret `401`, `ACAO=''`, `nosniff`, `no-store`) |
| **Phase I** — Read-only baseline & worktree verification | **`PASS`** | Every single table count, usage quota, C1/C2 SHA-256 hash, Vault entry, `pg_net` queue/response, and active function inventory verified unchanged |

*(Combined hosted HTTP verification run in B2.6: **`51/51 passed, 0 failed`**.)*

---

## 2. Unrerun Suites (Explicitly Disclosed)

- **Track A4–A7** (valid `x-webhook-secret` `415`/`400`/`404`/forged `DELETE`): **NOT re-run in B2.6** because the Phase 6 tmpfs secret file was wiped at the end of B2.13 and rotating/re-exporting `INTERNAL_WEBHOOK_SECRET` is prohibited in B2.6. Prior verified evidence: **B2.13 `TRACK_A_SUMMARY passed=30 failed=0 total=30`**.
- **Track B** (`pg_net` trigger dispatch): **NOT re-run in B2.6** (no synthetic DML needed; Vault/triggers/webhook receivers unchanged since B2.13 `B1–B5 PASS`, `net._http_response = 5` `[200, 200, 500, 200, 200]`).
- **`npm run test:supabase:local` (`455/455` in B2.7) & SQL suites:** **NOT re-run in B2.6** because zero SQL, migration, RLS, trigger, or shared auth files changed.
- **Flutter test suite (`244/244` earlier):** **NOT re-run in B2.6** because zero Flutter files changed.

---

## 3. Post-B2.6 Hosted Staging Baseline (`lciosyezfsmbyyxhbonn`)

Verified read-only via `npx --no-install supabase db query --read-only --remote=lciosyezfsmbyyxhbonn` and `list_edge_functions`:

| Check | Expected | Observed | Match |
|---|---:|---:|---|
| Applied migrations | `35` (`44` once) | `35` (`35` distinct, `max_v=44`, `44` count = `1`) | Yes |
| Active Edge Functions | `17` | `17` (only 6 peer functions updated; 11 untouched) | Yes |
| `vault.secrets` | `2` (`functions_base_url`, `integration_webhook_secret`) | `2` | Yes |
| `net.http_request_queue` / `net._http_response` | `0` / `5` (`[200, 200, 500, 200, 200]`) | `0` / `5` (`[200, 200, 500, 200, 200]`) | Yes |
| `organizations` / `users` / `auth.users` / `settings` | `2` / `6` / `6` / `2` | `2` / `6` / `6` / `2` | Yes |
| `storage_providers` / `media_objects` / `media_upload_sessions` / `storage_audit_logs` | `8` / `2` / `2` / `12` | `8` / `2` / `2` / `12` | Yes |
| `clients` / `appointments` / `communications` | `0` / `0` / `0` | `0` / `0` / `0` | Yes |
| `client_documents` / `document_upload_sessions` / `document_audit_logs` | `0` / `0` / `0` | `0` / `0` / `0` | Yes |
| `client_id_scans` / `id_scan_upload_sessions` / `id_scan_audit_logs` | `0` / `0` / `0` | `0` / `0` / `0` | Yes |
| `integration_secrets` / `integration_settings` | `0` / `0` | `0` / `0` | Yes |
| `platform_email_settings` / `platform_email_secrets` | `1` / `0` | `1` / `0` | Yes |
| `oauth_state_nonces` / `integration_delete_events` / `email_delivery_claims` | `0` / `0` / `0` | `0` / `0` / `0` | Yes |
| `requests` / `crash_reports` | `1` / `1` *(pre-existing)* | `1` / `1` | Yes |
| `staging-shop-a` (`used` / `reserved` / `quota`) | `122616` / `0` / `5368709120` | `122616` / `0` / `5368709120` (`uploads_disabled=false`) | Yes |
| `staging-shop-b` (`used` / `reserved` / `quota`) | `6030` / `0` / `5368709120` | `6030` / `0` / `5368709120` (`uploads_disabled=false`) | Yes |
| C1 (`19c2f0ee-7288-4142-829b-c2072439fd11`) `object_key_sha256` | `1653b6ebdd3cb2625bb1442e8ca25e7265de51b832c0c5cce2ec318575abb1df` | Exact match | Yes |
| C1 `thumb_key_sha256` (`file=111078`, `thumb=11538`, `total=122616`, `portfolio`) | `c6578445123ff5119af5ea9010ee5333791f3c5218dd160fbd04b9d952ed8947` | Exact match | Yes |
| C2 (`ef5d4d3a-2416-429a-abb5-a65f4c13b74b`) `object_key_sha256` | `2314581712dcd9c6bd347a37b0c607db4d421d3880fbf1bb2ef7d72d8dcf62ec` | Exact match | Yes |
| C2 `thumb_key_sha256` (`file=3326`, `thumb=2704`, `total=6030`, `portfolio`) | `e8094246c92ffa92c2f10458388ff84b3b6a89641acd9c1be20eecc203c26e98` | Exact match | Yes |

### Complete Hosted Active Edge Function Inventory (`17` functions)
- **Updated in B2.6 (6):** `shop-user-auth-help` v3 (`verify_jwt=true`), `update-recovery-password` v3 (`true`), `create-platform-admin` v5 (`true`), `claim-shop-request` v6 (`false`), `submit-shop-request` v5 (`false`), `report-crash` v5 (`false`).
- **Untouched from B2.10/B2.11/B2.12 (10):** `platform-email` v2 (`true`), `disconnect-integration` v5 (`true`), `save-smtp-config` v5 (`true`), `test-smtp-connection` v5 (`true`), `get-google-contacts` v5 (`true`), `sync-all-appointments` v5 (`true`), `media-storage` v4 (`true`), `send-email` v5 (`false`), `sync-appointment` v5 (`false`), `sync-contact` v5 (`false`).
- **Undeployed/stale (1):** `auth-google` v4 (`true`, `updated_at=1797933560450` — deferred pending Google OAuth setup).
- **Absent by design (2):** `private-documents` (deferred), `id-scans` (hard-blocked on V-12 Worker broker).

---

## 4. Worktree Integrity & Residual Security State

- **Feature worktree** (`/home/m3tal/apps/infernal-web-private-docs`): `feature/private-documents-id-scans` @ `f592badf497b135b7b7fd68d2b94b767c3809472` (`staged=0`, `stash=0`; pre-report `modified=56`, `untracked=85`, `short=105`; +3 new `docs/stage-b2-14/15/16-*.md` + updated `docs/stage-b2-final-readiness-report.md`).
- **Primary worktree** (`/home/m3tal/apps/infernal-web`): `main` @ `449b5c37555bf7eb41d38926b73fd059d26fb90e` (`short=2`, untouched).
- **Checkpoint worktree** (`/home/m3tal/apps/infernal-web-checkpoint`): `checkpoint/phase1-5-media-storage` @ `f592badf497b135b7b7fd68d2b94b767c3809472` (`short=0`, untouched).
- **No secret leftovers in `/dev/shm`** (only unrelated desktop screenshot `xapp-tmp-*.png` from Dec 25).
- **Zero Git commits, pushes, merges, PR changes, or production access.**

### Remaining Gates Before Production / Full Feature Rollout
1. **Live JWT Track C & Track E** (requires dedicated staging test sessions or browser test pass).
2. **Track D SMTP sandbox** (requires approved staging relay + test inbox).
3. **Track F Google OAuth** (`auth-google` redeploy + non-prod OAuth creds + Flutter Step 1 caller).
4. **V-12 Worker broker** (`id-scans` hard-blocked; `private-documents` deferred).
5. **`pg_net 0.20.4` `PUBLIC` grants** (accepted for staging only; must be resolved via `pg_net 1.0.0+` or Supabase Support before production).
6. **Gateway `401` CORS header note** (platform gateway emits `ACAO: *` on unauthenticated `401`s for `verify_jwt=true`; handler responses emit zero wildcards).

---

## 5. Verdict

`PARTIAL — VALIDATION IMPROVED; DOCUMENTED BLOCKERS REMAIN`
