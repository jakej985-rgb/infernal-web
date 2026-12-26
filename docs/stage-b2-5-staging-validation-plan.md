# Stage B2.5 — Staging Webhook & Integration Validation Plan

**Status:** Validation plan only. **Zero hosted staging tests executed.**  
**Target:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`) using **synthetic test data only**.  
**Prohibited:** Real customer records, real client emails, real third-party personal accounts, real ID scans, production access.

---

## 1. Prerequisites
- All Phase 0–5 steps from [stage-b2-4-staging-deployment-manifest.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-4-staging-deployment-manifest.md) complete.
- Separate explicit operator authorization granted for synthetic staging writes + test cleanup.
- Existing synthetic staging accounts (`staging-shop-a`, `staging-shop-b`) confirmed; C1/C2 fixture baselines recorded beforehand (`122616` / `6030` bytes).
- Controlled test email recipient designated by operator (e.g. disposable staging inbox / Mailpit / Mailtrap — never a real customer address).

---

## 2. Test Tracks

### Track A — Webhook Authentication (Direct HTTP, No DB Writes)
| ID | Test Case | Expected Result | Security Check |
| --- | --- | --- | --- |
| A1 | `GET` to `send-email`, `sync-appointment`, `sync-contact` | `405 Method Not Allowed` | Method enforced |
| A2 | `POST` with no `x-webhook-secret` | `401 Unauthorized` | Fails closed |
| A3 | `POST` with wrong `x-webhook-secret` | `401 Unauthorized` | Constant-time compare; secret not echoed |
| A4 | `POST` with valid secret + `Content-Type: text/plain` | `415 Unsupported Media Type` | Content-Type enforced |
| A5 | `POST` with valid secret + malformed JSON | `400 Bad Request` | No stack/exception leak |
| A6 | `POST` with valid secret + wrong `table` / `schema` | `400 Bad Request` | Strict event schema |
| A7 | `POST` with valid secret + cross-tenant `(org_id = staging-shop-a, id = <shop-b row>)` | `404 Not Found` | Tenant scoping enforced |
| A8 | Inspect Edge Function logs for A1–A7 | Zero occurrences of secret value or raw headers | Zero secret leakage |

### Track B — Database-to-Edge `pg_net` Webhook Flow (Synthetic Rows)
| ID | Test Case | Expected Result |
| --- | --- | --- |
| B1 | Insert & update synthetic `clients` row in `staging-shop-a` (with no Google integration) | `on_client_changes_trigger` enqueues `POST .../functions/v1/sync-contact` with `x-webhook-secret`; Edge responds `200 "Google integration not active, skipping sync."` |
| B2 | Insert & update synthetic `appointments` row linked to synthetic client | `on_appointment_changes_trigger` enqueues `POST .../functions/v1/sync-appointment` with `x-webhook-secret`; Edge responds `200 "Google integration not active, skipping sync."` |
| B3 | Insert synthetic `communications` (`Email`, `OUTBOUND`, `PENDING`) with no active email integration | `on_communication_created_trigger` enqueues `POST .../functions/v1/send-email` with `x-webhook-secret`; Edge responds `500` sanitized error & marks row `FAILED` (never silently `SENT`) |
| B4 | Verify `net._http_response` entries for B1–B3 | Status codes match above; **zero** secret values in `content` or `headers` |
| B5 | Verify `net.http_request_queue` drains to `0` rows | Worker active and dispatching cleanly |
| B6 | Kill-switch test: temporarily remove `integration_webhook_secret`? *(Optional/separate)* | Trigger skips HTTP with `RAISE WARNING`; re-provision restores B1 |

### Track C — Shop Integration Lifecycle & Isolation
| ID | Test Case | Expected Result |
| --- | --- | --- |
| C1 | `artist` and `su` call `disconnect-integration`, `save-smtp-config`, `test-smtp-connection`, `get-google-contacts`, `sync-all-appointments` | All return `403 Forbidden` |
| C2 | `staging-shop-a` admin calls `disconnect-integration` with `orgId = staging-shop-b` | `403 Forbidden`; Shop B untouched |
| C3 | Disallowed `Origin: https://evil.example` preflight + `POST` | `403 Forbidden`; no CORS allow header |
| C4 | `staging-shop-a` admin calls `disconnect-integration` with no active integration | `200 { success: true }` (idempotent; no `smtp_password` column error!) |
| C5 | `save-smtp-config` with SSRF host (`169.254.169.254`, `127.0.0.1`, `localhost`) or port `22` | `400 Bad Request` |
| C6 | `save-smtp-config` with approved staging test SMTP inbox | `200 { success: true }`; verify `integration_secrets.smtp_password` starts with `gcm:v1:` (check boolean prefix only, never print value!) |
| C7 | Query `integration_secrets` as `anon` / `authenticated` | `42501` permission denied |
| C8 | Query `integration_settings` as Shop A `artist`, `su`, and Shop B `admin` | Zero Shop A rows visible |
| C9 | `disconnect-integration` as Shop A `admin` | Removes Shop A `integration_secrets` row only; resets Shop A `integration_settings`; Shop B unaffected |
| C10 | Secret rotation check | Rotate `INTERNAL_WEBHOOK_SECRET` + Vault pair → old secret gets `401`, new trigger succeeds |
| C11 | Google OAuth Step 1/2 *(only if staging Google OAuth client approved)* | Step 1 without JWT → `401`; Step 2 with tampered/expired state → `400`; Step 2 with disallowed redirect → `400` |

### Track D — Controlled Email Delivery Test
- Use a dedicated SMTP sandbox (e.g. Mailtrap/sandbox account) or operator-owned test inbox — **never** real customers.
- Verify:
  1. `test-smtp-connection` delivers only to the sandbox/admin test user and returns `200` (wrong password returns `502` without raw SMTP trace).
  2. `communications` row with controlled test client recipient transitions `PENDING` → `SENT`; invalid creds transition `PENDING` → `FAILED`.
  3. `platform-email` (`su` only) rejects non-`su` (`403`), encrypts password with `gcm:v1:` under `PLATFORM_SMTP_ENCRYPTION_KEY`, and falls back cleanly (`sent: false, fallback: "system"`) when disconnected.
  4. Zero SMTP passwords, encryption keys, or tokens appear in Edge Function logs or response bodies.

### Track E — Media Storage Regression (`media-storage` v2)
- After deploying updated `media-storage` with `ALLOWED_ORIGINS`:
  1. Verify existing C1 (`staging-shop-a`) and C2 (`staging-shop-b`) signed download URLs still succeed (read-only) and cross-org download returns `404`.
  2. Verify `su` gets `403` on direct media list/download and `200` on `platform_storage_aggregates`.
  3. Confirm real-browser CORS behavior **without** `--disable-web-security` (tracked separately from local VersityGW test).

---

## 3. Explicitly BLOCKED / Deferred Tracks (Do NOT Execute in Stage B2)
| Track | Status | Blocker / Gate |
| --- | --- | --- |
| **Real ID Scans (`id-scans`)** | **HARD-BLOCKED** | V-12: `workers/r2-signing-broker/src/index.ts` remains fail-closed `503`; no `BrokerStorageProvider` adapter exists; static `R2_ID_SCANS_*` secrets in project-wide `Deno.env` do not meet runtime isolation requirements. |
| **Private Documents (`private-documents`)** | **DEFERRED** | Independent R2 bucket/token (`R2_DOCS_*`) + V-12 isolation decision + real-browser R2 CORS verification. Do **not** fall back to reusing `R2_*` media credentials. |
| **Live Google OAuth end-to-end consent** | **CONDITIONAL** | Requires non-production Google OAuth client credentials AND Flutter Step 1 caller wiring (no Flutter caller currently exists). |
| **Production promotion (`nmrnbwnyivxktbjukspu`)** | **BLOCKED** | Requires `pg_net 1.0.0+` (or Support remediation), Worker broker completion for ID scans, and separate production change approval. |

---

## 4. Cleanup Plan & Rollback Criteria
- **Cleanup (via `service_role` after validation completes):**
  - Delete synthetic `communications`, then `appointments`, then `clients` created in `staging-shop-a`/`staging-shop-b` (FK order: `ON DELETE RESTRICT` requires children deleted before clients).
  - Call `disconnect-integration` for `staging-shop-a` (and remove any `integration_settings` test rows if restoring exact `0` baseline).
  - Re-verify exact baseline counts (`clients=0`, `appointments=0`, `communications=0`, `integration_settings=0`, `integration_secrets=0`, C1/C2 unchanged at `122616`/`6030`).
- **Rollback criteria (halt immediately & delete Vault `integration_webhook_secret`):**
  - Any secret value appears in HTTP responses, `net._http_response`, or Edge Function logs.
  - Any cross-tenant read/write/delete succeeds (`200` where `403`/`404` expected).
  - Any unauthenticated webhook returns non-`401`/`503`.
  - Any unintended modification to C1/C2 media fixtures or storage usage totals.
