# Stage B2.27 — Phase B: Track C & Track E Live Execution Package

**Date:** 2026-12-26 (UTC)  
**Target Staging Project:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`)  
**Status:** **Execution package ready — NOT executed** (awaiting operator-supplied staging JWTs).  
**Production (`nmrnbwnyivxktbjukspu`):** STRICTLY prohibited.

---

## 1. Existing Harness Assessment (§11)

Inspected `scripts/` and `package.json`:
- Existing suites (`scripts/media-integration/edge_suite.ts`, `sql_suite.ts`, `private_docs_sql_suite.ts`, `scripts/test_supabase_security.mjs`, `scripts/test_direct_paths.mjs`, `scripts/test_password_reset_e2e.sh`) are built for **local disposable stacks** (VersityGW / local Postgres / local Kong) — none accept protected staging-only short-lived JWT files directly for B2.5 Tracks C/E.
- **No `.env` credential files** should be created, and **no JWT** should ever be passed as a CLI argument.
- **Safest execution pattern when sessions are supplied:**
  1. Populate mode-`0600` tmpfs files under `/dev/shm/.b29-jwt-{a-admin,a-artist,b-admin,su}` with access tokens only (validated offline via [B2.26](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-26-session-access-runbook.md)).
  2. Run a single Python/Deno runner reading those files in memory (`HISTFILE=/dev/null`), sending `Authorization: Bearer <mem>` to `https://lciosyezfsmbyyxhbonn.supabase.co/functions/v1/...`, asserting HTTP status/JSON keys/CORS headers, and **redacting** `Authorization`, signed URLs (`?X-Amz-...`), and secrets from all stdout/reports.
  3. Zero out and unlink `/dev/shm/.b29-jwt-*`, delete synthetic DB/R2 records by exact ID, and verify baseline restoration.
- *(No unrequested runtime runner code was added to the repo in B2.9; build/execute only upon operator session delivery.)*

---

## 2. Track C Execution Matrix (Live JWT Required)

Targets (all `v5`, `verify_jwt = true`): `save-smtp-config`, `test-smtp-connection`, `disconnect-integration`, `get-google-contacts`, `sync-all-appointments`.  
**Rules:** Synthetic configuration only; zero real SMTP/Google credentials; zero external email or Google sync.

| ID | Actor | Function / Request | Expected HTTP & Behavior | Cleanup / Secret Check |
|---|---|---|---|---|
| C-AUTH-0 | None / malformed / expired JWT | All 5 functions | `401` (gateway or handler) | None |
| C1 | `staging-shop-a` `artist` | All 5 (`orgId=staging-shop-a`) | `403` | No DB change |
| C1b | `su` (optional) | All 5 (`orgId=staging-shop-a`) | `403` | No DB change |
| C2 | `staging-shop-a` `admin` | `disconnect-integration` (`orgId=staging-shop-b`) | `403`; Shop B untouched | Read-only verify |
| C2b | `staging-shop-a` `admin` | All other 4 with tampered `orgId=staging-shop-b` | `403`; Shop B untouched | Read-only verify |
| C3 | `staging-shop-a` `admin` | `OPTIONS` & `POST` w/ `Origin: https://evil.example` | `403`, `ACAO=''` | Verify no wildcard |
| C4 | `staging-shop-a` `admin` | `disconnect-integration` (no active integration) | `200 { success: true }` (idempotent; no `smtp_password` error) | Baseline `0` |
| C5 | `staging-shop-a` `admin` | `save-smtp-config` w/ SSRF hosts (`169.254.169.254`, `127.0.0.1`, `localhost`) & port `22` | `400` | Zero row inserted |
| C5b | `staging-shop-a` `admin` | `save-smtp-config` invalid/duplicate payload | `400`; sanitized error | Zero secret echo |
| C6 | `staging-shop-a` `admin` | `save-smtp-config` synthetic host (`smtp.example.invalid:587`) | `200 { success: true }`; DB boolean confirms `smtp_password LIKE 'gcm:v1:%'` (never print ciphertext!) | Cleaned by C9 |
| C6b | `staging-shop-a` `admin` | Read `integration_settings` via PostgREST | Returns Shop A row only; **zero** ciphertext/secret fields | Cleaned by C9 |
| C6c | `staging-shop-a` `admin` | Repeat identical `save-smtp-config` (duplicate/idempotent) | `200`, single `integration_settings` & `integration_secrets` row | Cleaned by C9 |
| C9 | `staging-shop-a` `admin` | `disconnect-integration` (`orgId=staging-shop-a`) | `200`; removes Shop A secret & resets settings; Shop B untouched | Delete synthetic `integration_settings` row if restoring `0` |
| C9b | `staging-shop-a` `artist` | `disconnect-integration` (`orgId=staging-shop-a`) | `403` | — |
| C-NOEXT | `staging-shop-a` `admin` | `test-smtp-connection` w/ invalid host `smtp.example.invalid` | Fails closed (`400`/`502`), zero raw stack/creds | No email sent |
| C-DBSWAP | Rolled-back SQL | Provider swap + refresh-token preservation | Already proven in B2.13; re-verify only if schema changes | Rolled back |

*(Track C11 Google OAuth live tests stay deferred until `auth-google` is configured & redeployed with `--no-verify-jwt`.)*

---

## 3. Track E Execution Matrix (`media-storage` `v4`, `verify_jwt = true`)

**Fixtures to preserve untouched:**
- **C1:** `19c2f0ee-7288-4142-829b-c2072439fd11` (`staging-shop-a`, `122616` bytes, SHA-256 recorded in B2.25)
- **C2:** `ef5d4d3a-2416-429a-abb5-a65f4c13b74b` (`staging-shop-b`, `6030` bytes, SHA-256 recorded in B2.25)

**Rules:** Never print signed URLs (log only boolean `has_url`, scheme, host, and expiry seconds!). Only create tiny synthetic PNG/JPEG objects under unique keys and delete exact created IDs afterward.

| ID | Actor | Action | Expected Result |
|---|---|---|---|
| E-AUTH | None / invalid / expired JWT | `list` / `download` | `401` |
| E1 | `staging-shop-a` `admin` | `list` & `download` C1 (`orgId=staging-shop-a`) | `200`; signed URL issued (redacted in logs); `GET` returns `200` + expected byte count |
| E2 | `staging-shop-a` `admin` | `download` C2 (cross-org) | `404` (indistinguishable from nonexistent UUID) |
| E3 | `staging-shop-b` `admin` | `download` C1 / tampered `orgId=staging-shop-a` | `403` / `404` |
| E4 | `su` (optional) | `list` / `download` C1 | `403` (content denied); `200` on `storage-status` / `admin-reconcile` |
| E5 | `staging-shop-a` `artist` | `admin-reconcile` | `403` |
| E6 | `staging-shop-a` `admin` | Reserve synthetic upload (`idempotencyKey`), inspect reservation | `200`, `reserved_bytes` increases exactly by reserved size; duplicate key does not double-reserve |
| E7 | `staging-shop-a` `admin` | Finalize with wrong/empty finalizing token or wrong org | Rejected (`400`/`404`/`409`), no object promoted |
| E8 | `staging-shop-a` `admin` | Upload synthetic PNG to signed PUT URL (exact `Content-Length` + `Content-Type`), finalize | `200`, `reserved_bytes -> 0`, `used_bytes += exact_size` |
| E9 | `staging-shop-a` `admin` | Reuse finalized upload session | Rejected (`409` / already finalized) |
| E10 | `staging-shop-a` `admin` | Reserve upload exceeding remaining quota | Rejected (`413` / quota exceeded) |
| E11 | `staging-shop-b` `admin` | Delete synthetic Shop A object ID | `404`, Shop A object intact |
| E12 | `staging-shop-a` `admin` | Delete synthetic Shop A object ID | `200`, R2 object + DB row removed, `used_bytes` returns to `122616` |
| E13 | Browser (separate manual step) | Chrome upload/download without `--disable-web-security` | Confirms staging R2 CORS policy |

---

## 4. Cleanup & Abort Criteria

- **Cleanup order:** `disconnect-integration` + delete synthetic `integration_settings` rows (if any); delete exact synthetic `media_objects` ID via `media-storage` delete endpoint; verify `staging-shop-a` = `122616`/`0`, `staging-shop-b` = `6030`/`0`, C1/C2 SHA-256 exact match, `vault.secrets = 2`, `net.http_request_queue = 0`; zero & unlink `/dev/shm/.b29-jwt-*`.
- **Immediate abort triggers:** any cross-tenant `200`, any secret/signed-URL leak, any mutation to C1/C2, or any R2 delete failure.
