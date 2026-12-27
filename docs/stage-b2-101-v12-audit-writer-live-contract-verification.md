# Stage B2.101 — V-12 `broker-audit-writer` Live Authenticated Contract Verification

**Date:** 2026-12-26 (UTC)  
**Target:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`, `ACTIVE_HEALTHY`, PostgreSQL `17.12.0.010`)  
**Endpoint:** `https://lciosyezfsmbyyxhbonn.supabase.co/functions/v1/broker-audit-writer`  
**Function Metadata:** `id=132571a6-322f-4cc9-b738-9579d0f89246`, `version=1`, `status=ACTIVE`, `verify_jwt=false`, `ezbr_sha256=d67eb4504e6621388269d803ff695a17275996306a2f3218e6315b094c14a3d0`  
**Production (`nmrnbwnyivxktbjukspu`):** NOT accessed or modified.  
**Status:** **`PASS — LIVE AUTHENTICATED WRITER CONTRACT VERIFIED ON STAGING`**

---

## 1. Git State (Initial & Final)
- **Worktree / branch / HEAD / upstream:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472` / `none`
- **Initial state (pre-report):** `staged=0`, `modified=56`, `untracked=175`, `short=187`, `stash=0`
- **Final state (post-report):** `staged=0`, `modified=56`, `untracked=176`, `short=188`, `stash=0` *(+1 new file: `docs/stage-b2-101-v12-audit-writer-live-contract-verification.md`; `docs/stage-b2-final-readiness-report.md` was already untracked)*
- **Primary worktree (`/home/m3tal/apps/infernal-web`):** `short=3` — untouched.
- **Checkpoint worktree (`/home/m3tal/apps/infernal-web-checkpoint`):** `short=0` — untouched.

## 2. Credential Handling
- **Source:** Existing `BROKER_AUDIT_WRITER_TOKEN` retained in the local OS keyring (`libsecret`) from B2.20B; keyring identifiers are omitted.
- **Precheck:** Secret inventory confirmed `18` secrets (`BROKER_AUDIT_WRITER_TOKEN` present, `BROKER_AUDIT_ALLOWED_ORGS` absent). Silent in-memory length/format check confirmed 64 lowercase hex characters.
- **Exposure controls:** Retrieved strictly in-memory inside Python; never printed, logged, passed in shell arguments, stored in temp files, hashed for verification, placed in URLs, or written to docs. Every HTTP response body was checked against the token substring prior to logging (`0` leaks).
- **Parity proven:** Test A (`201 persisted`) confirmed byte-for-byte parity between the retained local OS keyring token and the deployed Supabase staging `BROKER_AUDIT_WRITER_TOKEN` secret.

## 3. Synthetic Test Event Design
- **Verified staging organization:** `staging-shop-a` (obtained via read-only SQL `SELECT id, name FROM public.organizations`).
- **Pre-test `public.broker_audit_logs` row count:** `0`.
- **Base synthetic event (zero customer data, storage keys, URLs, documents, or ID scans):**
  - `eventId`: `b220d-synthetic-20261226:prepared:presign_get`
  - `requestId`: `b220d-synthetic-20261226`
  - `timestamp`: `2026-12-26T19:10:46.000Z`
  - `callerService`: `synthetic-verify`
  - `organizationId`: `staging-shop-a`
  - `storageClass`: `private_document` *(assigns `retention_class='standard'` rather than `'id_scan_compliance'`)*
  - `operation`: `presign_get`
  - `phase`: `prepared`
  - `status`: `0`
  - `code`: `prepared`
  - `schemaVersion`: `1`
  - `payloadHash` (B2.56 canonical SHA-256): `2a948e410f1dc8294861b8bcbf18109a47678a4d3a1548c36799373685812a0f`
- **Conflict variant (Test C):** Identical `eventId` and metadata except `status: 200`, `code: "synthetic_conflict"`, recomputed `payloadHash: 2fe2a293b4c34667f7901d36fe5308971ff6cf864efcc14eace364b6d7327125`.
- **Rejected synthetic identifiers (Tests D & I):** `b220d-should-not-exist-d:prepared:presign_get` and `b220d-should-not-exist-i:prepared:presign_get`.

## 4. Live Sequential Contract Test Results

| Test | Timestamp (UTC) | Expected | Actual | Sanitized Response Summary | Result |
| --- | --- | --- | --- | --- | --- |
| **A — Persisted event** | `19:11:06.100Z` | `201 persisted` | `201` | `status="persisted"`, matching `eventId` & `payloadHash`, `commitId="69b0f2b0-1e90-434b-8d63-df4da6e69808"`, `persistedAt="2026-12-26T19:11:07.768Z"` | **PASS** |
| **B — Exact duplicate** | `19:11:07.918Z` | `200 duplicate` | `200` | `status="duplicate"`, matching `eventId` & `payloadHash`, **identical** `commitId` & `persistedAt` | **PASS** |
| **C — Conflicting duplicate** | `19:11:08.759Z` | `409 conflict` | `409` | `{"status":"conflict","eventId":"b220d-synthetic-20261226:prepared:presign_get"}` *(no `commitId`/`persistedAt`)* | **PASS** |
| **D — Wrong bearer token** | `19:11:09.430Z` | `401` | `401` | `{"error":"Unauthorized.","code":"unauthorized"}` | **PASS** |
| **E — Invalid content type (`text/plain`)** | `19:11:09.751Z` | `415` | `415` | `{"error":"Content-Type must be application/json.","code":"unsupported_media_type"}` | **PASS** |
| **F — Invalid JSON (`{"broken":`)** | `19:11:10.078Z` | `400` | `400` | `{"error":"Invalid JSON payload.","code":"invalid_json"}` | **PASS** |
| **G — Oversized body (> 4096 bytes)** | `19:11:10.409Z` | `413` | `413` | `{"error":"Audit payload is too large.","code":"payload_too_large"}` | **PASS** |
| **H1 — Unsupported method (`GET`)** | `19:11:10.734Z` | `405` | `405` | `{"error":"Method not allowed.","code":"method_not_allowed"}` | **PASS** |
| **H2 — Unsupported method (`PUT`)** | `19:11:11.069Z` | `405` | `405` | `{"error":"Method not allowed.","code":"method_not_allowed"}` | **PASS** |
| **I — Invalid organization (`"invalid org!"`)** | `19:11:11.438Z` | `400` | `400` | `{"error":"Invalid organizationId.","code":"invalid_organization_id"}` | **PASS** |
| **I (allowlist variant — nonexistent valid org ID)** | — | `403` *(if allowlist set)* | **NOT TESTED** | `BROKER_AUDIT_ALLOWED_ORGS` is unset and `broker_audit_logs.organization_id` intentionally has no FK; sending a syntactically valid nonexistent org ID would permanently insert a second append-only row | **NOT TESTED** |
| **Storage failure (`503 audit_storage_unavailable`)** | — | `503` | **NOT TESTED live** | No safe fault-injection hook exists without staging outage/mutation; verified locally in `handler_test.ts` | **NOT TESTED live** |

## 5. Read-Only Database Verification
Queried `public.broker_audit_logs` via staging Supabase MCP (`lciosyezfsmbyyxhbonn`):
- **Counts:** `total_rows=1`, `target_rows=1`, `rejected_event_rows=0`.
- **Retained row (intentionally preserved — table is append-only; no UPDATE/DELETE/TRUNCATE attempted):**
  - `event_id`: `b220d-synthetic-20261226:prepared:presign_get`
  - `commit_id`: `69b0f2b0-1e90-434b-8d63-df4da6e69808` *(exact match with Tests A & B)*
  - `request_id`: `b220d-synthetic-20261226`
  - `event_timestamp_raw`: `2026-12-26T19:10:46.000Z`
  - `caller_service`: `synthetic-verify`
  - `organization_id`: `staging-shop-a`
  - `storage_class`: `private_document`
  - `operation`: `presign_get`
  - `phase`: `prepared`
  - `status`: `0` *(Test C did NOT overwrite)*
  - `code`: `prepared` *(Test C did NOT overwrite)*
  - `payload_hash`: `2a948e410f1dc8294861b8bcbf18109a47678a4d3a1548c36799373685812a0f` *(Test C did NOT overwrite)*
  - `schema_version`: `1`, `retention_class`: `standard`, `legal_hold`: `false`
  - `persisted_at_utc`: `2026-12-26T19:11:07.768Z` *(exact match with Tests A & B)*

## 6. Post-Test State & External Mutations
- **Infrastructure / config / secret / code mutations:** **`ZERO`** *(only the single authorized synthetic append-only audit row was written via Test A; Test B deduplicated and Tests C–I wrote zero rows)*.
- **Secrets count:** `18` (unchanged).
- **Edge Functions count:** `18` (`broker-audit-writer` remains `version=1`, `ACTIVE`, `verify_jwt=false`).
- **Cloudflare, R2, Worker, DO, Flutter, callers, migrations, `pg_net`, production (`nmrnbwnyivxktbjukspu`), Git history, PR #172:** **`UNCHANGED / NOT ACCESSED`**.
