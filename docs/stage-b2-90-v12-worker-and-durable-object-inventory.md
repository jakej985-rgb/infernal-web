# Stage B2.90 — V-12 Worker & Durable Object Read-Only Inventory

**Date:** 2026-12-26 (UTC)  
**Account Access Status:** `BLOCKED_BY_ACCOUNT_ACCESS` (`wrangler whoami` unauthenticated). Zero Cloudflare API queries executed.

---

## 1. Worker Inventory
- **Intended Worker name (from template):** `infernal-r2-signing-broker-staging` (`workers_dev = false`, `ENVIRONMENT = "staging"`, `compatibility_date = "2026-12-01"`, `main = "src/index.ts"`).
- **Status:** **`CONFIGURED_LOCALLY_ONLY`** (hosted existence/deployment/routes/custom domains: **`UNVERIFIED`** due to `BLOCKED_BY_ACCOUNT_ACCESS`).
- **Local safety state:** No active `workers/r2-signing-broker/wrangler.toml`; `default.fetch()` retains `503 prototype_not_deployable` (`src/index.ts:193`).

## 2. Durable Object Inventory
- **Expected binding / class / storage:** `NONCE_GUARD` → `NonceGuardDurableObject` (SQLite-backed, migration `tag = "v1"`, `new_sqlite_classes = ["NonceGuardDurableObject"]`).
- **Layer-by-layer status:**
  - Declared in local source (`durable_objects.ts`, re-exported from `index.ts:32`): **Yes**
  - Declared in local staging template (`wrangler.staging.example.toml:43-49`): **Yes**
  - Included in a deployed Worker version: **`UNVERIFIED`** (`BLOCKED_BY_ACCOUNT_ACCESS`)
  - Hosted DO namespace / SQLite storage / multi-POP linearizability: **`UNVERIFIED`** (`BLOCKED_BY_ACCOUNT_ACCESS`)

## 3. Local Configuration Consistency Summary
Verified against `workers/r2-signing-broker/wrangler.staging.example.toml`:
- Exact 3 R2 bindings (`BUCKET_MEDIA`, `BUCKET_DOCS`, `BUCKET_ID_SCANS`) mapped to `portfolio`/`private_media`, `private_document`, `id_scan`.
- Exact single `NONCE_GUARD` DO binding + `new_sqlite_classes` migration `v1`.
- `compatibility_date = "2026-12-01"`, `workers_dev = false`, `CORP_POLICY = "same-site"`, `ALLOW_PRIVATE_DOC_PDF = "false"`.
- Audit writer env docs (`AUDIT_WRITER_URL`, `AUDIT_WRITER_AUTH_TOKEN`) and required secret names documented; zero production identifiers; zero placeholders treated as real resources.
