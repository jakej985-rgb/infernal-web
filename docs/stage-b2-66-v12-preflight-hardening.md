# Stage B2.66 — V-12 Staging Preflight Tooling Hardening

**Date:** 2026-12-26 (UTC)  
**Scope:** Local read-only validator [v12-broker-preflight.mjs](file:///home/m3tal/apps/infernal-web-private-docs/scripts/v12-broker-preflight.mjs) and [v12-broker-preflight_test.mjs](file:///home/m3tal/apps/infernal-web-private-docs/scripts/v12-broker-preflight_test.mjs).

---

## 1. Checks Added Against B2.58 Checklist (All Read-Only, Zero Secrets Printed)

| New / Hardened Check | What It Enforces |
|---|---|
| `no_static_r2_keys` | Rejects static R2 S3 API key references (`R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_DOCS_*`, `R2_ID_SCANS_*`, `R2_*_SIGNING_*`) in active config or check env. |
| `config_unambiguous` | Rejects duplicate `[vars]`, duplicate top-level `name`/`main`/`compatibility_date`/`workers_dev`, non-`src/index.ts` `main`, invalid `compatibility_date`, duplicate `[[migrations]]` tags, and duplicate `[[queues.producers]]` bindings. |
| `r2_bucket_names_resolved_staging` | Also verifies 3 **distinct** bucket names (no shared bucket across bindings). |
| `durable_object_binding` | Requires **exactly 1** `NONCE_GUARD -> NonceGuardDurableObject` binding (no duplicates). |
| `durable_audit_sink` | Validates HTTPS `AUDIT_WRITER_URL` (no creds, no prod patterns) + `AUDIT_WRITER_AUTH_TOKEN >= 32` chars **or** non-placeholder staging `AUDIT_QUEUE`; rejects `ALLOW_QUEUE_AUDIT_ONLY=true`. |
| `required_secrets_present` | Parses `BROKER_HMAC_KEYS_JSON` schema (non-empty array, unique `keyId`, `secret >= 32`, valid classes/ops), verifies `CAPABILITY_SIGNING_SECRET >= 32`, and validates `ALLOWED_ORIGINS` (HTTPS-only, zero `*`, zero prod domains) without printing any values. |
| `template_drift_check` | Compares active config against `wrangler.staging.example.toml` (`compatibility_date`, R2 binding names, `CORP_POLICY`). |
| `prototype_guard_retained` (`package-check`) / `entrypoint_wired` (`deploy-ready`) | Confirms `prototype_not_deployable` has **not** been removed prematurely in `package-check` mode, while still refusing deploy in `deploy-ready` mode until explicitly removed at cutover. |

## 2. Classification
- **Implemented / Locally verified:** `node --test scripts/v12-broker-preflight_test.mjs` (`5 passed | 0 failed`); live refusal against `wrangler.staging.example.toml` exits `1` (6 expected blockers, 10 structural checks passed).
- **Hosted dependency:** Real staging `wrangler.toml`, real bucket names, live Cloudflare account ID, and real secrets require separate authorization.
- **Not attempted:** Any deployment or Wrangler network call.
