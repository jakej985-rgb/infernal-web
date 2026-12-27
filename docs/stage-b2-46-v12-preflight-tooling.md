# Stage B2.46 — Phase 4: V-12 Safe Preflight Tooling

**Date:** 2026-12-26 (UTC)  
**Status:** Local read-only validator implemented and unit-tested. Never deploys, never touches network, never prints secret values.

---

## 1. Tooling Inventory

| File | Purpose |
|---|---|
| `scripts/v12-broker-preflight.mjs` | Read-only Node.js validator checking 12 safety gates on Wrangler TOML + env + entrypoint |
| `scripts/v12-broker-preflight_test.mjs` | `node --test` suite verifying refusals, prod-identifier blocking, secret redaction, and happy-path pass |
| `workers/r2-signing-broker/wrangler.staging.example.toml` | Staging-only template config (cannot be deployed accidentally) |

---

## 2. Refusal Rules Enforced by `scripts/v12-broker-preflight.mjs`

Exits non-zero (`1`) if **any** check fails:
1. `V12_ENV` is not exactly `"staging"`
2. `CF_ACCOUNT_ID` is missing, placeholder, or not valid 32-hex format
3. Config file missing
4. Any production identifier (`nmrnbwnyivxktbjukspu`, `inkandsteel.xyz`, `prod`, `production`) appears in active config or `V12_WORKER_NAME`
5. Top-level Worker `name` (before first TOML table header) is ambiguous, missing `"staging"`, or contains `REPLACE_ME`
6. `workers_dev` is not explicitly `false`
7. `[vars] ENVIRONMENT` is not exactly `"staging"`
8. R2 bindings are not **exactly** `BUCKET_MEDIA`, `BUCKET_DOCS`, `BUCKET_ID_SCANS` (no extras, no duplicates)
9. Any bucket name contains `REPLACE_ME` or omits `staging`
10. `NONCE_GUARD -> NonceGuardDurableObject` or `new_sqlite_classes = ["NonceGuardDurableObject"]` is missing
11. `AUDIT_QUEUE` durable sink binding is missing (in `deploy-ready` mode)
12. Any required secret name (`BROKER_HMAC_KEYS_JSON`, `CAPABILITY_SIGNING_SECRET >= 32 chars`, `ALLOWED_ORIGINS`) is missing (values never printed)
13. `src/index.ts` still contains `prototype_not_deployable` (in `deploy-ready` mode)

*(Note: during unit-test authoring, caught and fixed a bug where `name = "NONCE_GUARD"` inside `[[durable_objects.bindings]]` triggered ambiguous top-level `name` count; fixed by scoping top-level extraction before the first `[section]` header.)*

---

## 3. Documented Read-Only External Commands (Future — When Cloudflare Auth Exists)

```bash
# Confirm Cloudflare account identity (read-only; requires separate CF login)
npx wrangler whoami

# Confirm existing staging R2 buckets (read-only)
npx wrangler r2 bucket list

# Confirm Worker secrets exist by name only (read-only; never prints values)
npx wrangler secret list --config workers/r2-signing-broker/wrangler.toml

# Run local read-only safety validator (never deploys)
V12_ENV=staging CF_ACCOUNT_ID=<32-hex> node scripts/v12-broker-preflight.mjs workers/r2-signing-broker/wrangler.toml
```

---

## 4. Exact Verification Results (Executed in B2.13)

- `node --test scripts/v12-broker-preflight_test.mjs` → exit `0` (**`3 passed | 0 failed`**)
- `node scripts/v12-broker-preflight.mjs workers/r2-signing-broker/wrangler.staging.example.toml` → **`EXIT_CODE=1`** (correctly refused on all 6 expected gaps: `explicit_staging_env`, `cloudflare_account_identity`, `r2_bucket_names_resolved_staging`, `durable_audit_sink`, `required_secrets_present`, `entrypoint_wired`; all 8 structural checks passed).
