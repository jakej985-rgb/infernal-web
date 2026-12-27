# Stage B2.4 — Staging Deployment Manifest & Execution Preparation

**Status:** Manifest & commands prepared only. **NO deployment is authorized or executed.**  
**Target Project:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`)  
**Production (`nmrnbwnyivxktbjukspu`):** Strictly prohibited.  
**Precondition:** Migrations `00`–`43` (+ `20261223182753`) already applied and verified on `lciosyezfsmbyyxhbonn`.

---

## 1. Dependency Graph & Deterministic Deployment Order

```text
Phase 0: Operator approves B2.1–B2.5 & sets staging Edge Function secrets (ALLOWED_ORIGINS,
         INTERNAL_WEBHOOK_SECRET, SMTP_ENCRYPTION_KEY, PLATFORM_SMTP_ENCRYPTION_KEY,
         optional APP_URL + staging Google OAuth secrets)
   │
   ▼
Phase 1: Core platform/auth functions (no Vault/webhook dependency)
         • shop-user-auth-help (JWT)
         • update-recovery-password (JWT)
         • platform-email (JWT; requires PLATFORM_SMTP_ENCRYPTION_KEY + ALLOWED_ORIGINS)
   │
   ▼
Phase 2: Shop integration management functions (JWT; require ALLOWED_ORIGINS,
         SMTP_ENCRYPTION_KEY for save-smtp-config, GOOGLE_* for Google syncs)
         • disconnect-integration (fixes broken smtp_password: null + adds admin/org check)
         • save-smtp-config
         • test-smtp-connection
         • get-google-contacts
         • sync-all-appointments
   │
   ▼
Phase 3: Webhook receivers & OAuth callback (--no-verify-jwt; require INTERNAL_WEBHOOK_SECRET
         or GOOGLE_OAUTH_STATE_SECRET BEFORE Vault enables triggers!)
         • send-email (--no-verify-jwt)
         • sync-appointment (--no-verify-jwt)
         • sync-contact (--no-verify-jwt)
         • auth-google (--no-verify-jwt; only when staging Google OAuth creds are set)
   │
   ▼
Phase 4: Provision Vault entries (`functions_base_url`, `integration_webhook_secret`)
         — activates pg_net trigger dispatch ONLY AFTER Phase 3 hardened builds are live!
   │
   ▼
Phase 5: Media storage update (JWT; requires existing R2_* + ALLOWED_ORIGINS)
         • media-storage (upgrades stale v1 to Migration 36–43 schema)
   │
   ▼
Phase 6: INDEPENDENT / BLOCKED TRACK (DO NOT deploy in initial B2 window)
         • private-documents (JWT; deferred until R2_DOCS_* & V-12 review)
         • id-scans (JWT; HARD-BLOCKED until Worker broker is production-ready)
```

**Why Phase 3 MUST precede Phase 4:** Enabling Vault `integration_webhook_secret` while hosted `send-email` v2 / `sync-contact` v2 / `sync-appointment` v2 are still deployed would send the secret to unauthenticated, CBC/fallback-key, pre-remediation endpoints!

---

## 2. Explicit Deployment & JWT Manifest (All 19 Functions)

| Phase | Function | Action | `--no-verify-jwt` Flag? | `config.toml` `verify_jwt` | Previous Hosted Version | Authentication Model |
| --- | --- | --- | :---: | :---: | --- | --- |
| 1 | `shop-user-auth-help` | Deploy (new) | No | `true` | Absent | Gateway JWT + active `su` |
| 1 | `update-recovery-password` | Deploy (new) | No | `true` | Absent | Gateway JWT + recovery session |
| 1 | `platform-email` | Deploy (new) | No | `true` | Absent | Gateway JWT + active `su` |
| 2 | `disconnect-integration` | Redeploy | No | `true` | v2 (`731c23d5`) | Gateway JWT + active shop `admin` |
| 2 | `save-smtp-config` | Redeploy | No | `true` | v2 (`f2f49176`) | Gateway JWT + active shop `admin` |
| 2 | `test-smtp-connection` | Redeploy | No | `true` | v2 (`9259c3ef`) | Gateway JWT + active shop `admin` |
| 2 | `get-google-contacts` | Redeploy | No | `true` | v2 (`e9851c45`) | Gateway JWT + active shop `admin` |
| 2 | `sync-all-appointments` | Redeploy | No | `true` | v2 (`51100f0d`) | Gateway JWT + active shop `admin` |
| 3 | `send-email` | Redeploy | **YES** (`--no-verify-jwt`) | `false` | v2 (`75e68537`) | `x-webhook-secret` (`INTERNAL_WEBHOOK_SECRET`) |
| 3 | `sync-appointment` | Redeploy | **YES** (`--no-verify-jwt`) | `false` | v2 (`410694c7`) | `x-webhook-secret` (`INTERNAL_WEBHOOK_SECRET`) |
| 3 | `sync-contact` | Redeploy | **YES** (`--no-verify-jwt`) | `false` | v2 (`c94bccab`) | `x-webhook-secret` (`INTERNAL_WEBHOOK_SECRET`) |
| 3 | `auth-google` | Redeploy (opt.) | **YES** (`--no-verify-jwt`) | `false` | v2 (`6cde59b4`) | Step 1 JWT + active `admin`; Step 2 HMAC state + initiator re-check |
| 5 | `media-storage` | Redeploy | No | `true` | v1 (`e867a9e7`) | Gateway JWT + active `admin`/`artist` |
| 6 | `private-documents` | **DEFER** | No | `true` | Absent | Gateway JWT + active `admin` (R2_DOCS_* / V-12 review) |
| 6 | `id-scans` | **BLOCK** | No | `true` | Absent | Gateway JWT + active `admin` (V-12 Worker broker required) |
| — | `create-platform-admin` | Unchanged | No | `true` | v2 (`0163314f`) | Gateway JWT + active `su` |
| — | `claim-shop-request` | Unchanged | **YES** | `false` | v3 (`98a00282`) | Invite token + 7d expiry + atomic claim |
| — | `submit-shop-request` | Unchanged | **YES** | `false` | v2 (`2cb77fb9`) | Public validated form + unique open `shop_id` |
| — | `report-crash` | Unchanged | **YES** | `false` | v2 (`72f83f69`) | Optional JWT + DB dedupe/rate limit |

*(No blanket `supabase functions deploy` command is permitted!)*

---

## 3. Exact Staging Deployment Commands (DO NOT RUN UNTIL AUTHORIZED)

Every command explicitly targets **`lciosyezfsmbyyxhbonn`**:

```bash
cd /home/m3tal/apps/infernal-web-private-docs

# Phase 1 — Platform & Auth
npx --no-install supabase functions deploy shop-user-auth-help      --project-ref lciosyezfsmbyyxhbonn --use-api
npx --no-install supabase functions deploy update-recovery-password --project-ref lciosyezfsmbyyxhbonn --use-api
npx --no-install supabase functions deploy platform-email           --project-ref lciosyezfsmbyyxhbonn --use-api

# Phase 2 — Shop Integration Management (JWT required)
npx --no-install supabase functions deploy disconnect-integration --project-ref lciosyezfsmbyyxhbonn --use-api
npx --no-install supabase functions deploy save-smtp-config       --project-ref lciosyezfsmbyyxhbonn --use-api
npx --no-install supabase functions deploy test-smtp-connection   --project-ref lciosyezfsmbyyxhbonn --use-api
npx --no-install supabase functions deploy get-google-contacts    --project-ref lciosyezfsmbyyxhbonn --use-api
npx --no-install supabase functions deploy sync-all-appointments  --project-ref lciosyezfsmbyyxhbonn --use-api

# Phase 3 — Webhook Receivers & OAuth Callback (--no-verify-jwt; code verifies secret/HMAC)
npx --no-install supabase functions deploy send-email       --no-verify-jwt --project-ref lciosyezfsmbyyxhbonn --use-api
npx --no-install supabase functions deploy sync-appointment --no-verify-jwt --project-ref lciosyezfsmbyyxhbonn --use-api
npx --no-install supabase functions deploy sync-contact     --no-verify-jwt --project-ref lciosyezfsmbyyxhbonn --use-api
# Only if staging Google OAuth secrets are provisioned:
npx --no-install supabase functions deploy auth-google      --no-verify-jwt --project-ref lciosyezfsmbyyxhbonn --use-api

# Phase 5 — Media Storage (upgrades stale v1)
npx --no-install supabase functions deploy media-storage    --project-ref lciosyezfsmbyyxhbonn --use-api
```

*(Note: verify `--use-api` vs Docker bundling behavior in CLI `3.8.0` dry-check before executing. Verify `supabase/functions/shared/` imports bundle cleanly with `deno check` before each phase.)*

---

## 4. Preflight & Postflight Checks

### Preflight (Before Each Phase)
1. Confirm `get_project(id="lciosyezfsmbyyxhbonn")` → `infernal-web-preview`, `ACTIVE_HEALTHY`, `us-east-2`.
2. Confirm `list_migrations(project_id="lciosyezfsmbyyxhbonn")` → 34 migrations (`00`–`43` + `20261223182753`).
3. Confirm required Edge Function secret names exist (redacted `secrets list`) **before** Phase 1–3.
4. Confirm Vault remains **empty** until Phase 3 postflight passes.
5. Re-run `deno check` across targeted functions + `deno test` locally if any source file changed.

### Postflight (After Each Phase)
1. `list_edge_functions(project_id="lciosyezfsmbyyxhbonn")`: confirm exact version bump, `status = ACTIVE`, and exact `verify_jwt` flag (`false` ONLY for `send-email`, `sync-appointment`, `sync-contact`, `auth-google`, `claim-shop-request`, `submit-shop-request`, `report-crash`).
2. Confirm unauthenticated `POST` with `{}` returns:
   - `401` on `send-email`, `sync-appointment`, `sync-contact` (never `200`, never `500`, never secret echo).
   - `401` on `disconnect-integration`, `save-smtp-config`, `test-smtp-connection`, `get-google-contacts`, `sync-all-appointments`, `platform-email`, `media-storage`.
   - `400` on `auth-google?code=x&state=bad`.
3. Confirm disallowed `Origin: https://evil.example` returns `403` on all CORS-protected endpoints.
4. Confirm C1/C2 media fixtures and baseline counts remain unchanged.

---

## 5. Rollback & Recovery Strategy

> [!CAUTION]
> **Do NOT roll back Phase 2/3 functions to their previous hosted v2 versions** (`disconnect-integration`, `send-email`, `sync-appointment`, `sync-contact`, `auth-google`) — those v2 builds contain critical vulnerabilities (unauthenticated webhooks, hardcoded CBC key, unsigned OAuth CSRF, missing org/role check) and `disconnect-integration` v2 crashes against Migration 42's schema.

| Scenario | Safe Recovery Action | Data Impact |
| --- | --- | --- |
| Phase 3 webhook misbehaving after Vault enabled | **Immediate kill switch:** `DELETE FROM vault.secrets WHERE name = 'integration_webhook_secret';` (all 3 triggers immediately fail closed with `RAISE WARNING`). Fix code forward and redeploy. | Zero data loss; queued rows stop immediately. |
| Wrong `ALLOWED_ORIGINS` blocking legitimate staging browser | Update `ALLOWED_ORIGINS` via `supabase secrets set --project-ref lciosyezfsmbyyxhbonn ...` (no code rollback needed). | Zero data impact. |
| `save-smtp-config` / `platform-email` key mismatch | Verify `SMTP_ENCRYPTION_KEY` / `PLATFORM_SMTP_ENCRYPTION_KEY`; re-save test SMTP credentials. | Affects only test SMTP rows. |
| `media-storage` regression on C1/C2 reads | Disable new uploads (`organization_storage_usage.uploads_disabled = true`) if needed, diagnose read-only, fix forward. Never roll back to pre-Migration-36 v1. | Existing C1/C2 objects untouched. |
| New function (`platform-email`, `shop-user-auth-help`, `update-recovery-password`) breaks unexpectedly | Remove/pause via Dashboard (`functions delete <slug> --project-ref lciosyezfsmbyyxhbonn`) or fix forward. | Zero DB schema impact. |

---

## 6. Deployment Gate Checklist
- [x] B2.1 runtime audit complete.
- [x] B2.2 secret architecture reviewed & documented.
- [x] B2.3 local Edge Function hardening & negative tests pass (see [stage-b2-3-edge-function-remediation.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-3-edge-function-remediation.md)).
- [x] Migration 43 applied & verified on `lciosyezfsmbyyxhbonn`; temporary `pg_net 0.20.4` staging risk accepted.
- [ ] Separate explicit operator authorization for **Phase 0 (Secrets)**, **Phases 1–3 & 5 (Deploys)**, and **Phase 4 (Vault)**.
- [ ] Operator confirms exact staging web origin(s) for `ALLOWED_ORIGINS` and whether Google OAuth staging client credentials are ready.
- [ ] Separate authorization & Worker broker completion before Phase 6 (`id-scans` / real private documents).
