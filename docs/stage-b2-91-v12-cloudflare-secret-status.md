# Stage B2.91 — V-12 Cloudflare Secret Status (Names Only)

**Date:** 2026-12-26 (UTC)  
**Zero secret values, credential files, or digests were retrieved or printed.**

---

| Secret / Var Name | Documented Locally? | Hosted Cloudflare Status | Notes |
|---|---|---|---|
| `BROKER_HMAC_KEYS_JSON` | Yes (`wrangler.staging.example.toml`, B2.83) | **`UNVERIFIED`** (`BLOCKED_BY_ACCOUNT_ACCESS`) | Wrangler secret; provisioned in Authorization **I** |
| `CAPABILITY_SIGNING_SECRET` | Yes | **`UNVERIFIED`** (`BLOCKED_BY_ACCOUNT_ACCESS`) | Wrangler secret (`>= 32B`); Authorization **I** |
| `ALLOWED_ORIGINS` | Yes | **`UNVERIFIED`** (`BLOCKED_BY_ACCOUNT_ACCESS`) | Wrangler secret (HTTPS staging only, no `*`); Authorization **I** |
| `AUDIT_WRITER_URL` | Yes | **`UNVERIFIED`** (`BLOCKED_BY_ACCOUNT_ACCESS`) | Worker var (`https://lciosyezfsmbyyxhbonn.supabase.co/functions/v1/broker-audit-writer`); Authorization **H** |
| `AUDIT_WRITER_AUTH_TOKEN` | Yes | **`UNVERIFIED`** (`BLOCKED_BY_ACCOUNT_ACCESS`) | Wrangler secret matching Supabase `BROKER_AUDIT_WRITER_TOKEN` (distinct from HMAC/cap); Authorization **I** |

*(Reminder from B2.19A read-only Supabase inventory: `BROKER_AUDIT_WRITER_TOKEN` is confirmed absent on staging `lciosyezfsmbyyxhbonn`.)*
