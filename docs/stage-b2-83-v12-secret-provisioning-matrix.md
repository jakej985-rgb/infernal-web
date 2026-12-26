# Stage B2.83 — V-12 Secret Provisioning Matrix (Names Only)

**Date:** 2026-12-26 (UTC)  
**Zero secret values or SHA-256 digests were retrieved, printed, created, or rotated.**

---

## 1. Current Staging Supabase Secret Names (`17`, Read-Only Verified)
- **Supabase auto-injected (`7`):** `SUPABASE_ANON_KEY`, `SUPABASE_DB_URL`, `SUPABASE_JWKS`, `SUPABASE_PUBLISHABLE_KEYS`, `SUPABASE_SECRET_KEYS`, `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_URL`
- **Stage B2 integration (`5`):** `ALLOWED_ORIGINS`, `APP_URL`, `INTERNAL_WEBHOOK_SECRET`, `PLATFORM_SMTP_ENCRYPTION_KEY`, `SMTP_ENCRYPTION_KEY`
- **Legacy direct R2 media (`5`):** `R2_ACCESS_KEY_ID`, `R2_ACCOUNT_ID`, `R2_BUCKET_NAME`, `R2_ENDPOINT`, `R2_SECRET_ACCESS_KEY`
- **Confirmed absent:** `BROKER_AUDIT_WRITER_TOKEN`, `BROKER_AUDIT_ALLOWED_ORGS`, `R2_DOCS_*`, `R2_ID_SCANS_*`

## 2. Required V-12 Secrets (Future Provisioning — Names Only)

| Secret Name | Owning Service | Purpose | Format / Min Length | Independence / Pairing | Provisioned In |
|---|---|---|---|---|---|
| `BROKER_AUDIT_WRITER_TOKEN` | Supabase Edge Function (`broker-audit-writer`) | Authenticates Worker → writer requests | CSPRNG `>= 32` UTF-8 bytes | **Paired** with Worker `AUDIT_WRITER_AUTH_TOKEN`; distinct from HMAC, cap, `INTERNAL_WEBHOOK_SECRET`, `service_role`, & R2 keys | Authorization **C** |
| `BROKER_AUDIT_ALLOWED_ORGS` *(optional)* | Supabase Edge Function (`broker-audit-writer`) | Extra tenant allowlist | Comma-separated `SAFE_ORG_ID`s | Optional | Authorization **C** (if used) |
| `AUDIT_WRITER_AUTH_TOKEN` | Cloudflare Worker | Bearer token sent by `HttpDurableAuditSink` | Identical value to `BROKER_AUDIT_WRITER_TOKEN` (`>= 32B`) | Enforced distinct from `CAPABILITY_SIGNING_SECRET` & all `BROKER_HMAC_KEYS_JSON` secrets in `index.ts` & preflight | Authorization **I** |
| `AUDIT_WRITER_URL` | Cloudflare Worker env/var | HTTPS writer endpoint | `https://lciosyezfsmbyyxhbonn.supabase.co/functions/v1/broker-audit-writer` | Staging ref only; HTTPS required | Authorization **H** |
| `BROKER_HMAC_KEYS_JSON` | Cloudflare Worker secret | Per-service HMAC auth + class/op allowlists | Non-empty JSON array; unique `keyId`; `secret >= 32` | Unique per service (`media-storage`, `private-documents`, `id-scans`) | Authorization **I** |
| `CAPABILITY_SIGNING_SECRET` | Cloudflare Worker secret | Signs `/v1/cap/{put,get}` tokens | CSPRNG `>= 32` bytes | Unique; Worker-only | Authorization **I** |
| `ALLOWED_ORIGINS` | Cloudflare Worker secret | Strict CORS origin allowlist | Comma-separated HTTPS staging origins (no `*`, no HTTP, no prod) | Staging origins only | Authorization **I** |

*(Also note: legacy `R2_*` remains in staging `Deno.env` until Authorization **M** after caller cutover and rollback window closure.)*
