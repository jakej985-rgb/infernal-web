# Stage B2.29 — Phase D: Google OAuth (`auth-google`) Implementation Plan

**Date:** 2026-12-26 (UTC)  
**Target Staging Project:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`)  
**Production (`nmrnbwnyivxktbjukspu`):** NOT accessed or modified.  
**Changes Executed:** **NONE** (no credentials created, no deploy executed).

---

## 1. Verified Current State vs. Gaps

| Layer | Verified State | Gap |
|---|---|---|
| Hosted staging `auth-google` | Stale `v4`, **`verify_jwt = true`** (`updated_at=1797933560450`) | Pre-remediation build; wrong JWT flag |
| Local `auth-google/index.ts` | Hardened (Step 1 Bearer JWT + active shop `admin` + `issue_oauth_state_nonce` + HMAC state; Step 2 atomic `consume_oauth_state_nonce` + initiator re-check + `set_shop_google_integration`; `503` fail-closed when secrets unset) | Undeployed |
| `supabase/config.toml` | `[functions.auth-google] verify_jwt = false` | Must deploy with `--no-verify-jwt` |
| Migration 44 RPCs | `oauth_state_nonces`, `issue_oauth_state_nonce`, `consume_oauth_state_nonce`, `set_shop_google_integration` applied on staging | Ready |
| Environment secrets | `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`, `GOOGLE_OAUTH_STATE_SECRET`, `GOOGLE_REDIRECT_URI` all `False` | External prerequisite |
| Flutter app (`app/lib/`) | **`ZERO_FLUTTER_AUTH_GOOGLE_CALLERS`** | Caller not implemented |

---

## 2. Ordered Delivery Sequence (9 Steps)

1. **Create non-production Google OAuth 2.0 Web Client** (separate staging GCP project; never reuse production credentials).
2. **Approve exact callback URI** in Google Cloud Console:
   - `https://lciosyezfsmbyyxhbonn.supabase.co/functions/v1/auth-google`
   - Ensure `ALLOWED_ORIGINS` includes the staging web origin for browser `redirectUrl` validation.
3. **Review requested OAuth scopes** (`openid`, `email`, `profile`, `gmail.send`, `calendar`, `contacts`): confirm least privilege (sensitive/restricted scopes require Google verification review before public launch).
4. **Provision staging-only secrets** via Supabase secrets (separate approval; never in Git or chat):
   - `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`, `GOOGLE_OAUTH_STATE_SECRET` (CSPRNG `>= 32` bytes), `GOOGLE_REDIRECT_URI`.
5. **Implement Flutter Step 1 caller** using authenticated `POST` `{ orgId, redirectUrl }` (never pass Bearer JWT in query string) → open returned `authUrl` → handle `?google_connected=true` callback state safely.
6. **Add automated local tests** covering:
   - `signOAuthState` / `verifyOAuthState` HMAC integrity, `600s` expiry, wrong secret, redirect allowlist rejection.
   - Durable `issue_oauth_state_nonce` / `consume_oauth_state_nonce` single-use + concurrent replay rejection.
   - Step 1 non-`admin` / cross-org `403`, missing JWT `401`, malformed JSON `400`.
   - Step 2 revoked initiator `403` after nonce consumption (state not reusable), atomic `set_shop_google_integration` preserving refresh token when omitted & clearing stale SMTP creds.
7. **Verify Edge Function JWT behavior** locally & in review: gateway `verify_jwt = false` is safe **only** because Step 1 enforces Bearer JWT + `auth.getUser()` + active shop `admin` in code and Step 2 enforces HMAC state + atomic nonce + initiator re-check.
8. **Deploy `auth-google` with `--no-verify-jwt`** to `lciosyezfsmbyyxhbonn` only after separate explicit authorization (confirm `503` if secrets unset, `401` on Step 1 without JWT, `400` on Step 2 with tampered/expired state).
9. **Execute live staging OAuth tests** using a dedicated non-customer Google test account (connect, refresh-token preservation, Calendar/Contacts synthetic sync, disconnect clearing tokens, replay rejected `400`).

---

## 3. Required Approvals & Unverified Assumptions

- **Unverified:** Google OAuth consent screen verification timeline and whether `calendar` / `contacts` scopes can be narrowed to `calendar.events` / `contacts.readonly` depending on product requirements.
- **Approvals required:** (a) GCP staging OAuth client & test account, (b) staging secret provisioning, (c) Flutter Step 1 PR, (d) `auth-google --no-verify-jwt` deploy, (e) live OAuth test execution.
