# Stage B2.70 — V-12 Audit Writer Endpoint (`broker-audit-writer`)

**Date:** 2026-12-26 (UTC)  
**Files:** [handler.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/broker-audit-writer/handler.ts), [index.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/broker-audit-writer/index.ts), [handler_test.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/broker-audit-writer/handler_test.ts).  
**Deployment Status:** **NOT deployed** (local only; `supabase/config.toml` untouched — required snippet documented in B2.74).

---

## 1. Authentication & Security Controls
- **Endpoint contract:** Matches B2.56 / `HttpDurableAuditSink` byte-for-byte.
- **Method & transport:** `POST` only (`405`); requires HTTPS (`x-forwarded-proto` / URL protocol; `403 https_required`) unless `allowInsecureLocalhost` is explicitly set for local tests.
- **Dedicated service-to-service auth:** Authenticates `Authorization: Bearer <token>` against `BROKER_AUDIT_WRITER_TOKEN` (`>= 32` UTF-8 bytes; `503 writer_unconfigured` if missing/short; `401 unauthorized` if invalid) using constant-time SHA-256 `timingSafeEqualStrings` (`shared/integration_security.ts`). **Never** accepts user JWTs, `service_role`, `INTERNAL_WEBHOOK_SECRET`, or R2/HMAC keys as the writer token.
- **Strict request validation:** `application/json` required (`415`); streaming body cap `4096` bytes (`413`); strict 12-key allowlist rejecting any extra/forbidden field (`400`, prevents `objectKey`/`url`/`token` smuggling); validates `schemaVersion === 1`, regexes on all identifiers, `phase ∈ {prepared, completed, failed, denied}`, `status ∈ 0..599`, ISO timestamp (`<= 40` chars), and `eventId.startsWith("${requestId}:${phase}:")` (matching both control-plane ops and `cap_put` `denied:capability_replayed`).
- **Hash verification:** Recomputes SHA-256 over fixed-key `canonicalAuditJson(...)` and checks constant-time equality against both body `payloadHash` and optional `x-audit-payload-sha256` header (`400 payload_hash_mismatch`); checks optional `x-idempotency-key` header against `eventId` (`400 idempotency_key_mismatch`).
- **Optional tenant restriction:** Supports `BROKER_AUDIT_ALLOWED_ORGS` allowlist (`403 organization_forbidden` if set and violated).
- **Redacted error handling:** DB throws and malformed RPC outcomes return generic `503 audit_storage_unavailable` with zero SQL details, auth headers, or credentials logged.

## 2. Response Mapping
- `persisted` → `201 { status: "persisted", eventId, payloadHash, commitId, persistedAt }`
- `duplicate` → `200 { status: "duplicate", eventId, payloadHash, commitId, persistedAt }`
- `conflict` → `409 { status: "conflict", eventId }`
- DB/unexpected error → `503 { error: "Audit storage unavailable.", code: "audit_storage_unavailable" }`

## 3. Trust Model Note
The Cloudflare Worker authenticates as a **trusted multi-tenant broker service** (end-users/browsers/Flutter never receive `BROKER_AUDIT_WRITER_TOKEN` and never call this endpoint). Tenant `organizationId` is validated by the Worker's per-service HMAC key scoping and key-prefix rules before submission.

## 4. Classification
- **Implemented / Locally verified / Mock-tested:** `deno check` (`21/21` functions) + `handler_test.ts` (2 tests inside `133/133` Edge Function tests).
- **Real database tested:** End-to-end `HttpDurableAuditSink → createBrokerAuditWriterHandler → real PG 17.12` (`broker_audit_sql_suite.ts`).
- **Hosted dependency / Not attempted:** Deploying `broker-audit-writer` to staging with `--no-verify-jwt` and provisioning `BROKER_AUDIT_WRITER_TOKEN`.
