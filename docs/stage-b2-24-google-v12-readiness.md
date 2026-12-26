# Stage B2.24 — Phase F: Google OAuth & V-12 Worker Broker Readiness

**Date:** 2026-12-26 (UTC)  
**Target Staging Project:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`)  
**Production (`nmrnbwnyivxktbjukspu`):** NOT accessed or modified.  
**Deployments / Credential Changes Executed:** **NONE**

---

## 1. Google OAuth (`auth-google`) Readiness

### Current State (Confirmed from Source + Staging Inventory)
- **Hosted staging:** `auth-google` remains at **stale pre-remediation `v4`** with **`verify_jwt = true`** (`updated_at = 1797933560450`).
- **Local source (`supabase/functions/auth-google/index.ts`, 278 lines):** Hardened with:
  - Step 1 (`!code`): strict `ALLOWED_ORIGINS`, Bearer JWT validation, active shop `admin` check (`isAuthorizedShopCaller`), `isAllowedRedirectUrl`, durable one-time `issue_oauth_state_nonce` RPC (`600s` TTL), `HMAC-SHA256` signed state (`GOOGLE_OAUTH_STATE_SECRET >= 32` chars).
  - Step 2 (`GET` callback): `verifyOAuthState`, atomic `consume_oauth_state_nonce` **before** initiator re-check and token exchange, active `admin` re-verification, atomic `set_shop_google_integration` RPC (clears stale SMTP creds; preserves existing refresh token when omitted).
  - Fails closed with **`503`** while `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`, or `GOOGLE_OAUTH_STATE_SECRET` (`>= 32`) are unset (all confirmed `False` in env).
- **Config flag mismatch to fix on eventual deploy:** `supabase/config.toml` sets **`verify_jwt = false`** (`[functions.auth-google]`) so Google's callback reaches Step 2; eventual authorized deployment **must** pass `--no-verify-jwt`.
- **Flutter caller gap:** `grep -rn "auth-google" app/lib/` returned **`ZERO_FLUTTER_AUTH_GOOGLE_CALLERS`** — no UI/service currently invokes authenticated Step 1 `POST`.

### Required Prerequisites Before Any Live Google OAuth Staging Test
1. Non-production Google Cloud OAuth 2.0 Web client (never production creds).
2. Exact authorized redirect URI: `https://lciosyezfsmbyyxhbonn.supabase.co/functions/v1/auth-google`.
3. Provision staging-only secrets: `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`, `GOOGLE_OAUTH_STATE_SECRET` (`>= 32`-byte CSPRNG), `GOOGLE_REDIRECT_URI`.
4. Explicit consent & least-privilege review of requested scopes in `auth-google/index.ts`:
   - `openid`, `email`, `profile`
   - `https://www.googleapis.com/auth/gmail.send`
   - `https://www.googleapis.com/auth/calendar`
   - `https://www.googleapis.com/auth/contacts`
   *(Restricted/sensitive Google scopes require OAuth verification review before public launch.)*
5. Dedicated non-customer test Google account.
6. Wire Flutter Step 1 `POST` caller (avoiding Bearer JWTs in query strings) + authorize staging redeploy with `--no-verify-jwt`.

---

## 2. V-12 Cloudflare Worker R2 Capability Broker Readiness

### Current State (Confirmed from `workers/r2-signing-broker/`)
- Files present: `README.md`, `deno.json`, `wrangler.example.toml` (no active `wrangler.toml`), `src/broker.ts`, `src/broker_test.ts`, `src/durable_objects.ts`, `src/index.ts`.
- **`src/index.ts` intentionally fails closed with `503 prototype_not_deployable` / `503 broker_unconfigured`** — NOT deployable and NOT deployed.
- Local prototype test suite: **`13 passed | 0 failed`** (`broker_test.ts`).
- `private-documents` remains deferred and `id-scans` remains **hard-blocked** (neither exists on hosted staging).

### Security Controls Already Implemented in Local Prototype
- **Authentication & request signing:** Per-function HMAC keys (`BROKER_HMAC_KEYS_JSON`), `METHOD\nPATH\nTS\nNONCE\nKEY_ID\nSHA256(BODY)`, exact 10-digit timestamp (`60s` skew), streaming `<= 16 KiB` control-plane body cap, constant-time HMAC check.
- **Tenant & operation binding:** Hard `callerService -> storageClass` & operation allowlist; org-scoped UUID keys; traversal/MIME/size checks; `allowPrivateDocPdf = false` default.
- **Replay protection & rate limits:** `NonceGuardDurableObject` (`new_sqlite_classes`, strongly consistent SQLite DO — never Workers KV) with DO-local `Date.now()`, `alarm()` GC, atomic single-use nonce + capability `jti` consumption, per-`(service, org, storageClass)` rate limits.
- **Data-plane hardening:** Short-lived capability URLs (`id_scan`: `180s` PUT / `60s` GET; `private_document`: `300s`/`120s`), `FixedLengthStream` pass-through, `onlyIf: { etagDoesNotMatch: "*" }`, strict `ALLOWED_ORIGINS` CORS, `no-store`/`private`/`nosniff`/`no-referrer`/`attachment`, default `CORP: same-site`.
- **Fail-closed audit contract:** Returns `503 audit_unavailable` on control- and data-plane `id_scan` operations if `logAudit` fails or is missing.

### Deployment Prerequisites Still Missing (Required Before `id-scans` / `private-documents`)
1. Provision three private R2 buckets (`BUCKET_MEDIA`, `BUCKET_DOCS`, `BUCKET_ID_SCANS`) — zero `r2.dev`, zero public domains, zero CDN.
2. Create real `wrangler.toml` binding `NonceGuardDurableObject` (`new_sqlite_classes`) and all three native `R2Bucket` bindings.
3. Replace `console.log` with a **durable fail-closed audit sink** (Cloudflare Queue + confirmed ack + Postgres writer, or Hyperdrive append-only `INSERT` into `broker_audit_logs`).
4. Run `workerd` load tests (5 concurrent 20 MiB uploads verifying flat RAM `< 128 MiB`), real-R2 precondition tests (`etagMatches` / `etagDoesNotMatch: "*"`), multi-POP Durable Object replay & alarm cleanup tests, and real-browser Chrome CORS tests without `--disable-web-security`.
5. Provision per-function `BROKER_HMAC_KEYS_JSON` + `CAPABILITY_SIGNING_SECRET` (`>= 32` bytes) exclusively in Wrangler secrets, build the Edge Function `BrokerStorageProvider` adapter, and remove static R2 keys from Supabase `Deno.env` after cutover.
