# Stage B2.100 — V-12 `broker-audit-writer` Staging Deployment Report

**Date:** 2026-12-26 (UTC)  
**Target:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`, `ACTIVE_HEALTHY`, PostgreSQL `17.12.0.010`)  
**Production (`nmrnbwnyivxktbjukspu`):** NOT accessed or modified.  
**Authorized Mutation Executed:** **Exactly one** — deployed Edge Function `broker-audit-writer` (`--no-verify-jwt`) to `infernal-web-preview`.  
**Status:** **`PASS — BROKER-AUDIT-WRITER DEPLOYED & UNAUTHENTICATED CHECKS VERIFIED ON STAGING`**

---

## 1. Git State (Initial & Final)
- **Worktree / branch / HEAD / upstream:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472` / `none`
- **Initial state (pre-report):** `staged=0`, `modified=56`, `untracked=174`, `short=186`, `stash=0`
- **Final state (post-report):** `staged=0`, `modified=56`, `untracked=175`, `short=187`, `stash=0` *(+1 new file: `docs/stage-b2-100-v12-audit-writer-staging-deployment.md`; `docs/stage-b2-final-readiness-report.md` was already untracked)*
- **Primary worktree (`/home/m3tal/apps/infernal-web`):** `short=3` (`M app/analysis_options.yaml`, `M app/pubspec.lock`, `?? .wrangler/`) — untouched.
- **Checkpoint worktree (`/home/m3tal/apps/infernal-web-checkpoint`):** `short=0` — untouched.

## 2. Verified Staging Project Identity
- **Project name / ref:** `infernal-web-preview` / `lciosyezfsmbyyxhbonn`
- **Region / status / database:** `us-east-2` / `ACTIVE_HEALTHY` / PostgreSQL `17.12.0.010`
- *(Note: The Supabase CLI prints `· production` as the project's default-branch label even for staging project `infernal-web-preview` (`lciosyezfsmbyyxhbonn`).)*

## 3. Local Source & Contract Verification
Inspected [handler.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/broker-audit-writer/handler.ts), [index.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/broker-audit-writer/index.ts), [handler_test.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/broker-audit-writer/handler_test.ts), [audit.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/audit.ts), and [stage-b2-56-v12-audit-writer-contract.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-56-v12-audit-writer-contract.md):
- **Controls confirmed in source:** dedicated constant-time bearer-token auth (`BROKER_AUDIT_WRITER_TOKEN`, `>= 32` bytes; `503 writer_unconfigured` if unset/short, `401 unauthorized` if invalid), HTTPS enforcement (`403 https_required`, `allowInsecureLocalhost` not enabled in `index.ts`), `POST`-only (`405`), `application/json` check (`415`), bounded 4096-byte body reader (`413`), strict 12-field allowlist (`400 forbidden_or_unexpected_field`), canonical SHA-256 `payloadHash` recomputation (`400 payload_hash_mismatch`), `eventId`/`requestId`/`phase` correlation validation and optional `x-idempotency-key` / `x-audit-payload-sha256` checks, optional `BROKER_AUDIT_ALLOWED_ORGS` allowlist (`403 organization_forbidden`), redacted DB error handling (`503 audit_storage_unavailable`), and exact B2.56 `HttpDurableAuditSink` contract (`201 persisted`, `200 duplicate`, `409 conflict`, `401 unauthorized`, `400 invalid`, `503 audit_storage_unavailable`).
- **Deno check:** `deno check --no-lock --node-modules-dir=none supabase/functions/broker-audit-writer/index.ts supabase/functions/broker-audit-writer/handler.ts` → exit `0` (`DENO_CHECK_OK`).
- **Deno tests:** `deno test --no-lock --node-modules-dir=none supabase/functions/broker-audit-writer/handler_test.ts` → exit `0` (`2 passed | 0 failed`, covering handler security controls and `HttpDurableAuditSink` E2E contract).

## 4. Secret Presence Verification (Name Only)
- Pre-deployment and post-deployment `supabase secrets list --remote=lciosyezfsmbyyxhbonn -o json`: `18` secrets, `BROKER_AUDIT_WRITER_TOKEN` present, exact name set unchanged.
- Secret value was **NOT** retrieved from the OS keyring, printed, hashed, or modified.

## 5. Deployment Execution & JWT Configuration
- **Configuration note:** [config.toml](file:///home/m3tal/apps/infernal-web-private-docs/supabase/config.toml) does **not** currently contain a `[functions.broker-audit-writer]` stanza; `verify_jwt = false` was supplied explicitly via `--no-verify-jwt`. Follow-up hygiene: add `[functions.broker-audit-writer]` with `verify_jwt = false` in a future config-edit pass so no bare redeploy can inadvertently enable gateway JWT verification.
- **Consent-gate precheck:** Running without `--yes` returned `HostedMutationConsentRequiredError` (`Deploy 1 Function`, `Nothing was changed`) and confirmed `--project-ref` is accepted with a deprecation warning pointing to `--remote=<ref>` in v4.
- **Exact deployment command:**
  ```text
  npx --no-install supabase functions deploy broker-audit-writer --no-verify-jwt --project-ref lciosyezfsmbyyxhbonn --yes
  ```
- **Start / End (UTC):** `2026-12-26T19:05:30Z` → `2026-12-26T19:05:47Z` (17s)
- **Exit code / bundle size:** `0` / `105 kB`
- **CLI result:** `{"project_ref":"lciosyezfsmbyyxhbonn","functions":["broker-audit-writer"],"message":"Deployed Functions."}`

## 6. Function Inventory Before & After
Confirmed via both `supabase functions list --remote=lciosyezfsmbyyxhbonn` and `supabase_mcp/list_edge_functions`:
- **Pre-deployment:** `17` `ACTIVE` functions (`broker-audit-writer` absent).
- **Post-deployment:** **`18`** `ACTIVE` functions; `ADDED=['broker-audit-writer']`, `REMOVED=[]`, `CHANGED_EXISTING=[]` (all 17 pre-existing functions retained identical `version`, `status`, `verify_jwt`, and `updated_at` values).
- **Deployed metadata for `broker-audit-writer`:**
  - `id`: `132571a6-322f-4cc9-b738-9579d0f89246`
  - `version`: `1`
  - `status`: `ACTIVE`
  - `verify_jwt`: `false`
  - `created_at` / `updated_at`: `1798311944977`
  - `ezbr_sha256`: `d67eb4504e6621388269d803ff695a17275996306a2f3218e6315b094c14a3d0`
- **Database rows:** `SELECT count(*) FROM public.broker_audit_logs` = **`0`**.

## 7. Endpoint Verification Results
Target: `https://lciosyezfsmbyyxhbonn.supabase.co/functions/v1/broker-audit-writer`

| Probe | Expected | Actual | Result |
| --- | --- | --- | --- |
| `GET` (unsupported method) | `405` | `405 {"error":"Method not allowed.","code":"method_not_allowed"}` | **PASS** *(also confirms `verify_jwt=false`)* |
| `PUT` (unsupported method) | `405` | `405 {"error":"Method not allowed.","code":"method_not_allowed"}` | **PASS** |
| `POST` no `Authorization`, `application/json` | `401` | `401 {"error":"Unauthorized.","code":"unauthorized"}` | **PASS** *(confirms `BROKER_AUDIT_WRITER_TOKEN` loaded `>= 32` bytes; otherwise `503 writer_unconfigured`)* |
| `POST` wrong dummy `Authorization: Bearer ...` | `401` | `401 {"error":"Unauthorized.","code":"unauthorized"}` | **PASS** |
| `POST` no auth, `Content-Type: text/plain` | `401` *(auth precedes CT)* | `401 {"error":"Unauthorized.","code":"unauthorized"}` | **PASS** |
| `POST` no auth, malformed JSON | `401` *(auth precedes parse)* | `401 {"error":"Unauthorized.","code":"unauthorized"}` | **PASS** |
| `POST` plain `http://` (no redirects followed) | Blocked / HTTPS redirect | `301` → `https://lciosyezfsmbyyxhbonn.supabase.co/functions/v1/broker-audit-writer` (Cloudflare edge) | **PASS** |
| `POST` HTTPS with spoofed `X-Forwarded-Proto: http` | `401` or `403` | `401` *(edge overwrites `X-Forwarded-Proto` with `https`)* | **PASS** |
| Authenticated `415` (`text/plain`), `413` (oversized), `400` (malformed / forbidden field / hash mismatch), `403` (`BROKER_AUDIT_ALLOWED_ORGS`) | `415`/`413`/`400`/`403` | **NOT TESTED** | **NOT TESTED** *(Section 6 forbids retrieving the secret value in B2.20C)* |
| Authenticated `201 persisted`, `200 duplicate`, `409 conflict` | `201`/`200`/`409` | **NOT TESTED** | **NOT TESTED** *(token non-retrieval + `broker_audit_logs` is append-only; deferred to step **E**)* |
| Hosted DB failure `503 audit_storage_unavailable` | `503` | **NOT TESTED** | **NOT TESTED** *(cannot trigger safely without staging outage; verified in unit tests)* |

## 8. Unverified Hosted Behavior
- Authenticated request-to-database parity (`BROKER_AUDIT_WRITER_TOKEN` exact match with OS keyring copy), `201 persisted`, `200 duplicate`, `409 conflict`, authenticated `415`/`413`/`400`/`403`, and live DB failure redaction (`503 audit_storage_unavailable`) remain unverified on hosted staging until separately authorized step **E**.
- Handler-level `403 https_required` behind plain HTTP is unreachable through Supabase's TLS edge (`301` redirect and header overwrite); verified locally via `handler_test.ts`.
- `BROKER_AUDIT_ALLOWED_ORGS` is not provisioned on staging (optional allowlist inactive).

## 9. External Mutations & Zero-Mutation Confirmations
- **Only external mutation executed:** Deployed `broker-audit-writer` v1 (`--no-verify-jwt`) to `infernal-web-preview` (`lciosyezfsmbyyxhbonn`).
- **Other Edge Functions deployed / modified:** `ZERO`.
- **Supabase secrets changed / retrieved:** `ZERO`.
- **Database / migration / row / `pg_net` changes:** `ZERO` (`broker_audit_logs` = `0` rows).
- **Cloudflare / R2 / Durable Object / Worker mutations:** `ZERO`.
- **Flutter / active caller changes:** `ZERO`.
- **Production access / modifications (`nmrnbwnyivxktbjukspu`):** `ZERO`.
- **Git commits / pushes / merges / PR #172 / other worktree changes:** `ZERO`.
