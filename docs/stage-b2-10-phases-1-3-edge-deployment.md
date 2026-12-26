# Stage B2.10 — Phases 1–3: Staging Edge Function Deployment Campaign

**Verdict:** `PASS — PHASES 1–3 DEPLOYED AND VERIFIED ON STAGING`

---

## Section 1 — Authorization

This report documents the authorized sequential staging deployment of **11** Edge Functions across Phases 1–3 on `infernal-web-preview` (`lciosyezfsmbyyxhbonn`) only.

### Authorized scope executed
- **Phase 1 (new deployments, `verify_jwt = true`):** `shop-user-auth-help`, `update-recovery-password`, `platform-email`.
- **Phase 2 (redeployments, `verify_jwt = true`):** `disconnect-integration`, `save-smtp-config`, `test-smtp-connection`, `get-google-contacts`, `sync-all-appointments`.
- **Phase 3 (redeployments, `--no-verify-jwt` / `verify_jwt = false`):** `send-email`, `sync-appointment`, `sync-contact`.
- Pre-deployment source/dependency checks, Deno type checks, Deno unit/regression tests, Worker broker tests, read-only database/inventory verification, and non-mutating hosted HTTP security checks.

### Explicitly excluded / NOT performed
- Production Supabase (`nmrnbwnyivxktbjukspu`) was not accessed or modified.
- `auth-google`, `media-storage`, `private-documents`, `id-scans`, `create-platform-admin`, `claim-shop-request`, `submit-shop-request`, and `report-crash` were **not** deployed or modified.
- Zero Cloudflare Workers deployed; zero R2, migration, grant, RLS, trigger, secret, Vault, Flutter, or Vercel changes made.
- Zero Vault entries created (`functions_base_url`, `integration_webhook_secret` remain absent).
- Zero valid authenticated webhook requests, emails, OAuth exchanges, Google API calls, or synthetic database writes executed.
- Zero Git commits, pushes, merges, PRs, branch switches, resets, cleans, or stashes executed.
- Zero source files modified during this campaign.
- Primary (`/home/m3tal/apps/infernal-web`) and checkpoint (`/home/m3tal/apps/infernal-web-checkpoint`) worktrees were not inspected or touched.

---

## Section 2 — Workspace Baseline

Verified prior to deployment in `/home/m3tal/apps/infernal-web-private-docs`:

| Field | Value |
|---|---|
| Repository root | `/home/m3tal/apps/infernal-web-private-docs` |
| Branch | `feature/private-documents-id-scans` |
| HEAD | `f592badf497b135b7b7fd68d2b94b767c3809472` |
| Staged files | `0` |
| Modified tracked files | `51` |
| Untracked files (pre-report) | `69` (`84` total `git status --short` lines) |
| Stashes | `0` |

All pre-existing uncommitted work was preserved intact. Only this report file (`docs/stage-b2-10-phases-1-3-edge-deployment.md`) was created.

---

## Section 3 — Staging Identity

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
| Supabase CLI version | `3.8.0` |
| Migration history | `35` migrations (`35` distinct, `version="44"` recorded once, `0` pending) |
| Secret names present | `17` (`ALLOWED_ORIGINS`, `APP_URL`, `INTERNAL_WEBHOOK_SECRET`, `PLATFORM_SMTP_ENCRYPTION_KEY`, `SMTP_ENCRYPTION_KEY`, 5 `R2_*`, 7 `SUPABASE_*`) — no values or digests displayed |

> **CLI label note:** Supabase CLI `3.8.0` prints `· production` as the environment label for a project's primary database branch (`"environment":"production"`). Every command explicitly targeted `infernal-web-preview` (`lciosyezfsmbyyxhbonn`).

---

## Section 4 — Pre-Deployment Inventory (14 Active Functions)

Captured directly from `list_edge_functions(project_id="lciosyezfsmbyyxhbonn")` before Phase 1 *(versions reflect the Phase 0 secret-reload increment from B2.9)*:

| Function | Pre-Version | `updated_at` (epoch ms) | `verify_jwt` | `ezbr_sha256` (prefix) | Status | Campaign Role |
|---|---:|---:|:---:|---|---|---|
| `disconnect-integration` | 3 | `1797933560450` | `true` | `731c23d5...` | `ACTIVE` | Phase 2 redeploy |
| `save-smtp-config` | 3 | `1797933560450` | `true` | `f2f49176...` | `ACTIVE` | Phase 2 redeploy |
| `test-smtp-connection` | 3 | `1797933560450` | `true` | `9259c3ef...` | `ACTIVE` | Phase 2 redeploy |
| `get-google-contacts` | 3 | `1797933560450` | `true` | `e9851c45...` | `ACTIVE` | Phase 2 redeploy |
| `sync-all-appointments` | 3 | `1797933560450` | `true` | `51100f0d...` | `ACTIVE` | Phase 2 redeploy |
| `send-email` | 3 | `1797933560450` | `true` | `75e68537...` | `ACTIVE` | Phase 3 redeploy (`--no-verify-jwt`) |
| `sync-appointment` | 3 | `1797933560450` | `true` | `410694c7...` | `ACTIVE` | Phase 3 redeploy (`--no-verify-jwt`) |
| `sync-contact` | 3 | `1797933560450` | `true` | `c94bccab...` | `ACTIVE` | Phase 3 redeploy (`--no-verify-jwt`) |
| `auth-google` | 3 | `1797933560450` | `true` | `6cde59b4...` | `ACTIVE` | **Deferred — untouched** |
| `media-storage` | 2 | `1798164088137` | `true` | `e867a9e7...` | `ACTIVE` | **Deferred (Phase 5) — untouched** |
| `create-platform-admin` | 3 | `1797933560450` | `true` | `0163314f...` | `ACTIVE` | Unchanged |
| `claim-shop-request` | 4 | `1798164099865` | `false` | `98a00282...` | `ACTIVE` | Unchanged |
| `submit-shop-request` | 3 | `1797933560450` | `false` | `2cb77fb9...` | `ACTIVE` | Unchanged |
| `report-crash` | 3 | `1797933560450` | `false` | `72f83f69...` | `ACTIVE` | Unchanged |

Absent before campaign (5): `shop-user-auth-help`, `update-recovery-password`, `platform-email` (deployed in Phase 1), plus `private-documents` and `id-scans` (remain absent/deferred).

---

## Section 5 — Source Integrity & Pre-Deployment Checks

Read and verified complete source for all 11 deployed functions plus shared modules (`shared/integration_security.ts`, `shared/storage/security_utils.ts`, `shared/google-client.ts`, `supabase/config.toml`) against `stage-b2-4-staging-deployment-manifest.md`. Zero documentation-vs-code conflicts found.

| Check Command | Exit Code | Result |
|---|---:|---|
| `deno check --no-lock --node-modules-dir=none supabase/functions/*/index.ts` | `0` | `DENO_CHECK_OK count=19` |
| `deno test --allow-read --allow-net=127.0.0.1 --no-lock --node-modules-dir=none supabase/functions/` | `0` | `109 passed \| 0 failed` |
| `deno test --config workers/r2-signing-broker/deno.json --allow-read --no-lock --node-modules-dir=none workers/r2-signing-broker/src/broker_test.ts` | `0` | `13 passed \| 0 failed` |

Deployed strictly from current local source via server-side bundling (`--use-api`, explicit `--remote=lciosyezfsmbyyxhbonn`, no `--prune`, no cached bundles).

---

## Section 6 — Phase 1 Results (Foundational Functions)

All deployed sequentially with `verify_jwt = true` (matching `supabase/config.toml` and manifest). Zero unrelated functions changed (`17` total active after Phase 1).

| Function | Pre-Ver | Post-Ver | Deploy Window (UTC) | `updated_at` (ms) | `verify_jwt` | `ezbr_sha256` / `source_sha256` (prefix) | Safe HTTP Check Results | Dependencies & Notes |
|---|---:|---:|---|---:|:---:|---|---|---|
| `shop-user-auth-help` | Absent | `1` | `08:45:26.301Z`–`08:45:29.234Z` | `1798274728042` | `true` | `44aab8e2...` / `776291e3...` | `POST` no-auth `401`; `GET` no-auth `401`; `OPTIONS` evil/allowed `200` (`ACAO='*'`) | Active `su` only; uses `APP_URL` (provisioned). Pre-existing wildcard CORS & raw `error.message` noted (unchanged). |
| `update-recovery-password` | Absent | `1` | `08:45:36.541Z`–`08:45:39.452Z` | `1798274738282` | `true` | `8bc55f5d...` / `5d234de3...` | `POST` no-auth `401`; `GET` no-auth `401`; `OPTIONS` evil/allowed `200` (`ACAO='*'`) | Bundles `shared/password_policy.ts`. Recovery session JWT required. Pre-existing wildcard CORS & raw `error.message` noted (unchanged). |
| `platform-email` | Absent | `1` | `08:45:39.456Z`–`08:45:42.960Z` | `1798274741760` | `true` | `b6305661...` / `43ec3307...` | `POST` no-auth `401`; `GET` no-auth `401`; `OPTIONS` evil `403` (`ACAO=''`); `OPTIONS` allowed `200` (`ACAO='https://infernal-web-git-nightly-m3tal-creates.vercel.app'`) | Active `su` only; uses `PLATFORM_SMTP_ENCRYPTION_KEY` + `ALLOWED_ORIGINS` (both provisioned); AES-256-GCM + pinned SMTP transport; sanitized errors. |

**Phase 1 gate:** PASSED. No emails sent, no passwords modified, no accounts changed.

---

## Section 7 — Phase 2 Results (Integration Management Functions)

All deployed sequentially with `verify_jwt = true` (matching `supabase/config.toml` and manifest). Zero unrelated functions changed (`17` total active after Phase 2).

| Function | Pre-Ver | Post-Ver | Deploy Window (UTC) | `updated_at` (ms) | `verify_jwt` | `ezbr_sha256` / `source_sha256` (prefix) | Safe HTTP Check Results | Dependencies & Notes |
|---|---:|---:|---|---:|:---:|---|---|---|
| `disconnect-integration` | `3` | `4` | `08:46:08.209Z`–`08:46:11.374Z` | `1798274770133` | `true` | `2cc76b34...` / `906af470...` | `POST`/`GET` no-auth `401`; `OPTIONS` evil `403` (`ACAO=''`); `OPTIONS` allowed `200` (exact staging origin) | Removed obsolete `smtp_password: null`; active shop `admin` + `orgId`; `ALLOWED_ORIGINS`; sanitized errors. |
| `save-smtp-config` | `3` | `4` | `08:46:11.378Z`–`08:46:14.595Z` | `1798274773416` | `true` | `04468bd5...` / `82cd54bc...` | `POST`/`GET` no-auth `401`; `OPTIONS` evil `403` (`ACAO=''`); `OPTIONS` allowed `200` (exact staging origin) | Uses `SMTP_ENCRYPTION_KEY`, AES-256-GCM/HKDF, `set_shop_smtp_integration` RPC (M44), SSRF/port checks, `ALLOWED_ORIGINS`. |
| `test-smtp-connection` | `3` | `4` | `08:46:14.599Z`–`08:46:17.688Z` | `1798274776476` | `true` | `c1ca42cd...` / `449a1f5e...` | `POST`/`GET` no-auth `401`; `OPTIONS` evil `403` (`ACAO=''`); `OPTIONS` allowed `200` (exact staging origin) | Active shop `admin`; SSRF validation + `buildPinnedSmtpTransportOptions` (pinned IP, TLS SNI, `rejectUnauthorized: true`); sanitized `502`. |
| `get-google-contacts` | `3` | `4` | `08:46:17.692Z`–`08:46:20.980Z` | `1798274779802` | `true` | `4e7d1984...` / `23b92c49...` | `POST`/`GET` no-auth `401`; `OPTIONS` evil `403` (`ACAO=''`); `OPTIONS` allowed `200` (exact staging origin) | Active shop `admin`; `shared/google-client.ts` scoped by `org_id`; sanitized errors. Google OAuth creds not provisioned (deferred). |
| `sync-all-appointments` | `3` | `4` | `08:46:20.984Z`–`08:46:24.235Z` | `1798274783066` | `true` | `6db3de2f...` / `7ad7eb22...` | `POST`/`GET` no-auth `401`; `OPTIONS` evil `403` (`ACAO=''`); `OPTIONS` allowed `200` (exact staging origin) | Active shop `admin`; `integration_settings.type === "google"` check; `isValidGoogleCalendarId`/`isValidGoogleEventId`; `.eq("org_id", orgId)`; sanitized errors. |

**Phase 2 gate:** PASSED. Zero obsolete `smtp_password` writes remain; zero live SMTP/Google calls made; zero integration records created/modified.

---

## Section 8 — Phase 3 Results (Hardened Webhook Receivers)

All deployed sequentially with `--no-verify-jwt` (`verify_jwt = false`, matching `supabase/config.toml` and manifest). Zero unrelated functions changed (`17` total active after Phase 3).

| Function | Pre-Ver | Post-Ver | Deploy Window (UTC) | `updated_at` (ms) | `verify_jwt` | `ezbr_sha256` / `source_sha256` (prefix) | Safe HTTP Check Results | Dependencies & Notes |
|---|---:|---:|---|---:|:---:|---|---|---|
| `send-email` | `3` | `4` | `08:46:53.228Z`–`08:46:56.521Z` | `1798274815338` | `false` | `0e125e2a...` / `3e884b9b...` | `GET`/`OPTIONS` `405`; `POST` missing secret `401`; `POST` wrong secret `401` (`echoed=False`); `POST` wrong secret + `text/plain` `401` (`echoed=False`); all `ACAO=''`, `Cache-Control: no-store, no-cache, must-revalidate` | M44 `claim_email_delivery`/`complete_email_delivery` (`409` on expired/uncertain, no auto-resend), AES-256-GCM/HKDF (`SMTP_ENCRYPTION_KEY`), pinned SMTP transport, `INTERNAL_WEBHOOK_SECRET` (`>= 32` bytes). |
| `sync-appointment` | `3` | `4` | `08:46:56.525Z`–`08:46:59.918Z` | `1798274818670` | `false` | `6472c0be...` / `9efe62d6...` | Same exact `405`/`405`/`401`/`401`/`401` results, `ACAO=''`, `no-store`, `echoed=False` | M44 `consume_integration_delete_event` (ignores caller-supplied `google_event_id` on `DELETE`), scoped DB refetch, `INTERNAL_WEBHOOK_SECRET`. |
| `sync-contact` | `3` | `4` | `08:46:59.923Z`–`08:47:03.249Z` | `1798274822063` | `false` | `c0318e4b...` / `3e1ab16f...` | Same exact `405`/`405`/`401`/`401`/`401` results, `ACAO=''`, `no-store`, `echoed=False` | M44 `consume_integration_delete_event` (ignores caller-supplied `google_contact_resource_name` on `DELETE`), `encodeGoogleContactPath`, scoped DB refetch, `INTERNAL_WEBHOOK_SECRET`. |

*(Note on `415`/`400` probes: Because valid `INTERNAL_WEBHOOK_SECRET` requests are explicitly prohibited during Phase 3, post-authentication `415` content-type and `400` JSON/schema checks were verified locally in Stage B2.3/B2.7 and deferred for hosted verification to B2.5 Track A4–A6. Returning `401` rather than `503` on hosted missing/wrong-secret probes confirms `INTERNAL_WEBHOOK_SECRET` is loaded and meets the `>= 32`-byte policy.)*

**Phase 3 gate:** PASSED.

---

## Section 9 — Security Verification

- **JWT flags (all 17 hosted functions):** `verify_jwt = false` **only** on `send-email`, `sync-appointment`, `sync-contact`, `claim-shop-request`, `submit-shop-request`, `report-crash`. All other 11 active functions (`platform-email`, `shop-user-auth-help`, `update-recovery-password`, `disconnect-integration`, `save-smtp-config`, `test-smtp-connection`, `get-google-contacts`, `sync-all-appointments`, `auth-google`, `media-storage`, `create-platform-admin`) remain `verify_jwt = true`.
- **Hosted CORS (resolved local Kong `2.8.1` observation):** All 6 newly deployed/redeployed `ALLOWED_ORIGINS`-protected endpoints (`platform-email` + all 5 Phase 2 functions) strictly rejected `Origin: https://evil.example` with **`403`** and **no `Access-Control-Allow-Origin` header**, and allowed `https://infernal-web-git-nightly-m3tal-creates.vercel.app` with exact origin echoing. All 3 Phase 3 webhook receivers emit `ACAO=''` and `Cache-Control: no-store, no-cache, must-revalidate`. Pre-existing wildcard CORS remains only on `shop-user-auth-help` and `update-recovery-password` (documented pre-existing debt outside B2 core scope).
- **Webhook authentication & non-echo:** Missing and incorrect `x-webhook-secret` headers returned `401 Unauthorized webhook invocation.` without echoing the probe header or exposing stack traces.
- **Unchanged functions confirmed identical (`ezbr_sha256`, `version`, `updated_at`, `verify_jwt`):** `auth-google` (v3), `media-storage` (v2), `create-platform-admin` (v3), `claim-shop-request` (v4), `submit-shop-request` (v3), `report-crash` (v3).
- **Migration 44 dependencies confirmed intact:** `oauth_state_nonces`, `integration_delete_events`, `email_delivery_claims`, and all 7 M44 RPCs present on staging.
- **Secret handling:** `SECRETS_TOTAL=17`, `HAS_INTERNAL_WEBHOOK_SECRET=True`; zero secret values or hashes printed or logged.

---

## Section 10 — Non-Activation Evidence

Verified read-only after Phase 3 completion:
- `vault.secrets`: **`0`** (both `functions_base_url` and `integration_webhook_secret` remain absent).
- `net.http_request_queue`: **`0`**.
- `net._http_response`: **`0`**.
- `pg_net`: `0.20.4`; `postgres`-granted client privileges on schema `net`: **`0`**.
- Triggers remain untouched (`on_appointment_changes_trigger`, `on_client_changes_trigger`, `on_communication_created_trigger` all `enabled = 'O'`, failing closed while Vault is empty).
- Zero valid authenticated webhook calls sent; zero emails sent; zero Google API requests made; zero OAuth exchanges performed.

---

## Section 11 — Baseline Preservation

| Check | Expected | Observed Post-Phase 3 | Match |
|---|---:|---:|---|
| Applied migrations | 35 (`44` once) | 35 (`35` distinct, `44` count = `1`) | Yes |
| `organizations` / `users` / `settings` | 2 / 6 / 2 | 2 / 6 / 2 | Yes |
| `storage_providers` / `media_objects` / `media_upload_sessions` / `storage_audit_logs` | 8 / 2 / 2 / 12 | 8 / 2 / 2 / 12 | Yes |
| `clients` / `appointments` / `communications` | 0 / 0 / 0 | 0 / 0 / 0 | Yes |
| `client_documents` / `document_upload_sessions` / `document_audit_logs` | 0 / 0 / 0 | 0 / 0 / 0 | Yes |
| `client_id_scans` / `id_scan_upload_sessions` / `id_scan_audit_logs` | 0 / 0 / 0 | 0 / 0 / 0 | Yes |
| `integration_secrets` / `integration_settings` | 0 / 0 | 0 / 0 | Yes |
| `platform_email_settings` / `platform_email_secrets` | 1 / 0 | 1 / 0 | Yes |
| `oauth_state_nonces` / `integration_delete_events` / `email_delivery_claims` | 0 / 0 / 0 | 0 / 0 / 0 | Yes |
| `staging-shop-a` usage (`used` / `reserved` / `quota`) | `122616` / `0` / `5368709120` | `122616` / `0` / `5368709120` | Yes |
| `staging-shop-b` usage (`used` / `reserved` / `quota`) | `6030` / `0` / `5368709120` | `6030` / `0` / `5368709120` | Yes |
| C1 (`19c2f0ee-...`) `object_key_sha256` / `thumb_key_sha256` | `1653b6eb...` / `c6578445...` | `1653b6eb...` / `c6578445...` | Yes |
| C2 (`ef5d4d3a-...`) `object_key_sha256` / `thumb_key_sha256` | `23145817...` / `e8094246...` | `23145817...` / `e8094246...` | Yes |

---

## Section 12 — Deferred Work & Remaining Blockers

1. **Phase 4 — Vault provisioning & webhook activation:** Requires separate authorization to provision `functions_base_url` (`https://lciosyezfsmbyyxhbonn.supabase.co`) and a fresh paired 32-byte CSPRNG value written simultaneously to `INTERNAL_WEBHOOK_SECRET` and Vault `integration_webhook_secret`.
2. **Phase 5 — `media-storage` redeploy:** Still on pre-Migration-36 build (`v2`, `e867a9e7...`).
3. **`auth-google` & Google OAuth setup:** Still on pre-remediation `v3` (`verify_jwt = true`, `6cde59b4...`). Blocked on non-production `GOOGLE_CLIENT_ID`/`GOOGLE_CLIENT_SECRET`, `GOOGLE_OAUTH_STATE_SECRET`, `GOOGLE_REDIRECT_URI`, and Flutter Step 1 caller wiring.
4. **Stage B2.5 synthetic staging validation:** Requires separate authorization (including hosted `415`/`400` post-auth webhook checks, `pg_net` trigger tests, SMTP sandbox tests, and cleanup).
5. **Pre-existing wildcard CORS & raw `error.message` debt:** Remains on `shop-user-auth-help`, `update-recovery-password`, `create-platform-admin`, `claim-shop-request`, `submit-shop-request`, and `report-crash`.
6. **V-12 runtime secret isolation / Phase 6 storage tracks:** `private-documents` deferred; `id-scans` hard-blocked on Cloudflare Worker broker completion (`workers/r2-signing-broker/src/index.ts` remains fail-closed `503`).
7. **Accepted temporary staging `pg_net 0.20.4` `PUBLIC` grant risk:** Must be resolved before production (`pg_net 1.0.0+` or Supabase Support remediation).

---

## Section 13 — Final Verdict

`PASS — PHASES 1–3 DEPLOYED AND VERIFIED ON STAGING`

Stopping immediately per Section 17. No Vault provisioning, no webhook activation, no B2.5 validation, no `media-storage`/`auth-google`/`private-documents`/`id-scans` deployment, no R2 changes, no emails, no OAuth, no commits/pushes, and zero production access.
