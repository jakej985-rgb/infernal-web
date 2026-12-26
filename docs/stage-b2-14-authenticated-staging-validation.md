# Stage B2.14 — Authenticated Staging Validation & SMTP Sandbox Report

**Date:** 2026-12-26 (UTC)  
**Target Staging Project:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`, PostgreSQL `17.12.0.010`, `pg_net 0.20.4`)  
**Production (`nmrnbwnyivxktbjukspu`):** NOT accessed or modified.  
**Verdict:** `BLOCKED — SAFE TEST IDENTITY OR SANDBOX UNAVAILABLE`

---

## 1. Scope & Safety Rules

Stage B2.6 Phases A–D attempted to close three remaining validation gaps from Stage B2.13 (`docs/stage-b2-13-phase6-b2-5-staging-validation.md`):
1. **Phase A/B — Live JWT-authenticated Track C** (integration management Edge Functions: C1–C6, C9, C11).
2. **Phase C — Live JWT-authenticated Track E** (`media-storage` v4 signed downloads and synthetic R2 upload/finalize/delete).
3. **Phase D — Track D controlled SMTP sandbox** (end-to-end outbound email verification).

Hard safety rules honored strictly:
- Existing staging users' passwords were NOT changed, reset, or read.
- `SUPABASE_SERVICE_ROLE_KEY` was NOT exported, provisioned, or bypassed.
- No unapproved emails were triggered (no GoTrue signup mail, no SMTP sends).
- No production credentials, customer accounts, or real email addresses were used.
- Active `INTERNAL_WEBHOOK_SECRET` and Vault entries (`vault.secrets = 2`) were NOT rotated or modified.

---

## 2. Phase A — Dedicated Staging Test Identity Feasibility (`BLOCKED`)

### Checked Runtime Inputs (presence only; zero values printed)
| Variable / Capability | Present in Shell Environment? |
|---|---|
| `SUPABASE_ACCESS_TOKEN` | `False` |
| `SUPABASE_SERVICE_ROLE_KEY` | `False` |
| `SUPABASE_ANON_KEY` | `False` |
| `SUPABASE_URL` | `False` |
| `SMTP_HOST` / `SMTP_USER` / `SMTP_PASS` | `False` |

### GoTrue Public Auth Configuration (`lciosyezfsmbyyxhbonn`)
Queried read-only against `/auth/v1/settings` using the project's public publishable key (key not printed):
- `disable_signup`: `false`
- **`mailer_autoconfirm`: `false`**
- `phone_autoconfirm`: `false`

### Why Safe Autonomous User Creation Is Blocked
- Because `mailer_autoconfirm = false`, calling `/auth/v1/signup` would attempt to dispatch an unapproved confirmation email (explicitly prohibited) and would leave the account unconfirmed anyway.
- Supported email-free confirmed user creation requires either the Auth Admin API (`SUPABASE_SERVICE_ROLE_KEY`, intentionally unavailable to this session) or operator-supplied staging test-user sessions/JWTs.
- No existing staging user's password was altered, reset, or probed.

---

## 3. Track-by-Track Status

| Track | Scope | Live HTTP Status in B2.6 | Prior Verified Evidence | Exact Blocker / Missing Dependency |
|---|---|---|---|---|
| **Track C** (Live JWT) | C1–C6, C9, C11 on `save-smtp-config`, `test-smtp-connection`, `disconnect-integration`, `get-google-contacts`, `sync-all-appointments` | **`BLOCKED`** | **B2.13 DB/RLS/RPC rolled-back `PASS`** (`integration_settings` RLS isolation, `42501` denial on secret/M44 tables & RPCs, `gcm:v1:` check, Google↔SMTP atomic swaps, `oauth_state_nonces` single-use) + **B2.10** unauthenticated `401` & CORS `403`/`200` + **B2.3/B2.7** local HTTP auth suites | Dedicated staging test user sessions (e.g., `staging-shop-a` `admin`, `staging-shop-a` `artist`, `staging-shop-b` `admin`, `su`) or supported admin auth provisioning |
| **Track E** (Live JWT) | Signed C1/C2 download URLs, cross-org `404`, `su` denial, synthetic R2 upload/finalize/delete, quota accounting on `media-storage` v4 | **`BLOCKED`** | **B2.13 DB/RLS/Fixture `PASS`** (`42501` on `media_reconcile_usage`, `media_objects` RLS `1`/`0`/`0`, `NULL` finalizing token rejected, C1/C2 bytes & SHA-256 hashes unchanged) + **B2.12** `media-storage` v4 review & unauthenticated/CORS HTTP checks | Same dedicated staging test user sessions; no user JWTs available |
| **Track D** (SMTP Sandbox) | Controlled `save-smtp-config`, `test-smtp-connection`, and `send-email` delivery to test inbox | **`BLOCKED`** | **B2.7** local Nodemailer IP-pinning & TLS cert rejection proofs + **B2.13** Track B3 `email_delivery_claims` fail-closed/idempotency check (`FAILED`, duplicate `already_handled`) | Approved non-production SMTP sandbox host/port/TLS/credentials and dedicated test sender/recipient inbox |
| **Track F** (Google OAuth) | `auth-google`, Calendar sync, Contacts sync | **Deferred / Out of Scope** | `auth-google` intentionally remains undeployed at stale `v4` | Non-production Google OAuth client credentials, `GOOGLE_OAUTH_STATE_SECRET`, `GOOGLE_REDIRECT_URI`, Flutter Step 1 caller |

---

## 4. Database Baseline Unchanged
Zero synthetic rows, zero Auth users (`auth.users = 6`, `public.users = 6`), zero emails, zero R2 uploads, and zero integration records were created during Phases A–D. See [stage-b2-16-final-staging-regression.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-16-final-staging-regression.md) for the complete post-B2.6 baseline verification.

---

## 5. Exact Operator Actions Required to Unblock
1. **For Track C & Track E live JWT HTTP tests:** Provide short-lived staging-only test credentials or pre-authenticated sessions for dedicated non-customer test accounts (Shop A `admin`, Shop A `artist`, Shop B `admin`, and optionally `su`), or run the authenticated Track C/E checks directly from an authorized staging browser session.
2. **For Track D SMTP sandbox validation:** Supply an approved staging-only SMTP sandbox (e.g., Mailtrap/Ethanol/dedicated test relay) with explicit sender/recipient addresses and authorization to dispatch controlled test messages.
3. Keep `id-scans` / `private-documents` gated on V-12 Worker broker completion and `auth-google` deferred until non-production Google OAuth credentials + Flutter Step 1 caller exist.

---

## 6. Verdict

`BLOCKED — SAFE TEST IDENTITY OR SANDBOX UNAVAILABLE`
