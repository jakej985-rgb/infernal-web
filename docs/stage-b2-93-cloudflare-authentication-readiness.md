# Stage B2.93 — Cloudflare Authentication Readiness & Read-Only Token Spec

**Date:** 2026-12-26 (UTC)  
**Wrangler Executable:** `/home/m3tal/.npm/_npx/32026684e21afda6/node_modules/.bin/wrangler` (**version `4.177.0`**, offline cached; zero install/update performed).

---

## 1. Current Authentication State (Updated Post-Login)
- **Method:** Operator-initiated interactive Wrangler OAuth login (`jakej985@gmail.com`). Credentials remain local in `/home/m3tal/.config/.wrangler/config/default.toml` (never read or printed).
- **Important security note:** The active OAuth token carries **broad write permissions** (`workers:write`, `workers_scripts:write`, `d1:write`, `queues:write`, `billing:write`, etc.). Only strictly **read-only** commands were executed (`whoami`, `r2 bucket list`, `r2 bucket {info,dev-url get,domain list,cors list,lifecycle list}` on `infernal-media-staging`, `deployments list`, `secret list`). Zero mutations occurred.
- **Env vars (presence only):** `CLOUDFLARE_API_TOKEN_SET=no`, `CLOUDFLARE_ACCOUNT_ID_SET=no`.

## 2. Recommended Least-Privilege Read-Only Token Spec (For Future Automation)
For future CI/preflight use, prefer a dedicated read-only API token scoped strictly to staging buckets (especially important because account `ed2576400ca84224f92d2ef3fbea5a19` is **shared** with non-staging `infernal-media`):
- `Account → Account Settings: Read`
- `Account → Workers R2 Storage: Read` (bucket-scoped to staging buckets when possible)
- `Account → Workers Scripts: Read`
- `Zone → Workers Routes: Read` *(optional, staging zone only)*
