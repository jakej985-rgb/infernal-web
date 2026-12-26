# Stage B2.79 — V-12 Security Boundaries, Non-V12 Blockers & Rollback Plan

**Date:** 2026-12-26 (UTC)  
**Production Safety:** `nmrnbwnyivxktbjukspu` and production R2 are **NOT** accessed, referenced in active templates, or modified.

---

## 1. Authentication & Secret Independence Matrix

| Secret | Location | Purpose | Independence Requirement |
|---|---|---|---|
| `BROKER_AUDIT_WRITER_TOKEN` / `AUDIT_WRITER_AUTH_TOKEN` | Supabase `Deno.env` + Wrangler secret | Dedicated bearer token (`>= 32B` CSPRNG) Worker → `broker-audit-writer` | Verified distinct from `CAPABILITY_SIGNING_SECRET` & all `BROKER_HMAC_KEYS_JSON` secrets in **both** `index.ts` & `v12-broker-preflight.mjs` |
| `BROKER_HMAC_KEYS_JSON` | Wrangler secret (+ per-service subsets in Edge Functions) | Per-service HMAC-SHA256 signing & class/op allowlists | Distinct key per service (`media-storage`, `private-documents`, `id-scans`) |
| `CAPABILITY_SIGNING_SECRET` | Wrangler secret only | Signs `/v1/cap/{put,get}` short-lived tokens | Never exposed to Supabase, browsers, or Flutter |
| `ALLOWED_ORIGINS` | Wrangler secret | Explicit HTTPS staging origins (no `*`, no HTTP, no prod domains) | Enforced by both `index.ts` and `v12-broker-preflight.mjs` |
| `BROKER_AUDIT_ALLOWED_ORGS` (optional) | Supabase `Deno.env` | Optional extra tenant allowlist on `broker-audit-writer` | Restricts accepted `organizationId` values if set |

- **Browser/Flutter exposure:** End-user clients cannot call `broker-audit-writer` without `BROKER_AUDIT_WRITER_TOKEN` (`401`), and `broker-audit-writer` requires HTTPS (`403`) with `verify_jwt = false` (explicitly documented for `--no-verify-jwt` deploy because auth uses dedicated service token, NOT user JWT; `supabase/config.toml` untouched locally).
- **Zero secret logging:** Verified zero auth headers, tokens, SQL errors, or signed URLs returned/logged.

## 2. Preserved Non-V12 Blockers (Unresolved — NOT Solved by V-12)
1. **`pg_net 0.20.4` `PUBLIC` grants** (B2.10): Unresolved; requires Supabase Support execution before production (zero live `GRANT`/`REVOKE`/`ALTER EXTENSION` run).
2. **Operator staging JWT sessions:** Required for live Track C and Track E testing.
3. **Approved SMTP sandbox & inbox:** Required for Track D email validation.
4. **Google OAuth credentials + Flutter Step 1 caller + `--no-verify-jwt` deploy:** Required for deferred `auth-google` rollout.

## 3. Rollback Plan
- **Worker activation rollback:** Redeploy `503 prototype_not_deployable` build or revoke HMAC keys in `BROKER_HMAC_KEYS_JSON`.
- **Audit writer rollback:** Rotate/remove `BROKER_AUDIT_WRITER_TOKEN` (fails closed `401`/`503`). **Never drop/truncate `broker_audit_logs`.**
- **Caller cutover rollback (pre-Stage F):** Switch explicit env toggle back to retained `S3CompatibleStorageProvider` / `R2_*` (object keys unchanged — zero data loss).
