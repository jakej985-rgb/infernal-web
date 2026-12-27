# Stage B2.107 — V-12 Initial Dark Staging Worker Deployment Report (Retry)

**Date:** 2026-12-26 (UTC)  
**Cloudflare Account:** `Jakej985@gmail.com's Account` (`ed2576400ca84224f92d2ef3fbea5a19`, `workers.dev` subdomain `jakej985.workers.dev` initialized)  
**Target Worker:** `infernal-r2-signing-broker-staging`  
**Config:** [wrangler.staging.toml](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/wrangler.staging.toml) (SHA-256 `a88b5c2fc820d2fd288cfe96f1f4f19346c21a4be5d16eafd7f72fdbcf0a4553`, unchanged)  
**Status:** **`PASS — DARK STAGING WORKER & NONCE_GUARD SQLITE DO DEPLOYED AND VERIFIED (0 SECRETS, 0 PUBLIC EXPOSURE)`**

---

## 1. Git State (Initial & Final)
- **Worktree / branch / HEAD / upstream:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472` / `none`
- **Initial state:** `staged=0`, `modified=56`, `untracked=182`, `short=193`, `stash=0`
- **Final state (post-report):** `staged=0`, `modified=56`, `untracked=183`, `short=194`, `stash=0` *(+1 new file: `docs/stage-b2-107-v12-initial-dark-worker-deployment-retry.md`; `docs/stage-b2-final-readiness-report.md` was already untracked)*
- **Primary worktree (`/home/m3tal/apps/infernal-web`):** `short=3` — untouched.
- **Checkpoint worktree (`/home/m3tal/apps/infernal-web-checkpoint`):** `short=0` — untouched.

## 2. Pre-Deployment Verification
- **Account identity verified:** `Jakej985@gmail.com's Account` (`ed2576400ca84224f92d2ef3fbea5a19`).
- **Config check (`tomllib`):** `TOMLLIB_OK` (`infernal-r2-signing-broker-staging`, `2026-12-01`, `workers_dev = false`, zero routes/custom domains, 3 staging R2 bindings, `NONCE_GUARD` → `NonceGuardDurableObject`, SQLite `v1`).
- **Local Worker tests:** `22 passed | 0 failed` (`528ms`).
- **Pre-deploy Worker inventory:**
  - `infernal-r2-signing-broker-staging`: **absent** (`code: 10007`).
  - `infernal-bootstrap`: version `f386cb28-6bb6-4ca7-8109-3dcd8665afe3` (`2026-12-26T19:36:57.418Z`).
- **Pre-deploy R2 staging baseline:** `infernal-media-staging` (`4` / `129 kB`), `infernal-docs-staging` (`0` / `0 B`), `infernal-id-scans-staging` (`0` / `0 B`).

## 3. Deployment Execution
- **Binary note:** `npx --no-install wrangler` is not installed in the repository; used the cached `wrangler 4.177.0` binary from a cleaned-up temporary directory passing `-c /home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/wrangler.staging.toml`.
- **Window (UTC):** `2026-12-26T19:38:14Z` → `2026-12-26T19:38:19Z` (exit **`0`**).
- **Bundle / startup:** `Total Upload: 74.01 KiB / gzip: 15.36 KiB`, `Worker Startup Time: 1 ms`.
- **CLI outcome:**
  - `Uploaded infernal-r2-signing-broker-staging (2.77 sec)`
  - `No targets deployed for infernal-r2-signing-broker-staging (0.50 sec)`
  - `Current Version ID: feba914c-7781-4bdf-94d1-77eea3193722`

## 4. Post-Deployment Metadata Verification (CLI + Read-Only Cloudflare API)
- **Worker deployment & version:**
  - Active deployment: `100%` version `feba914c-7781-4bdf-94d1-77eea3193722` (`Created: 2026-12-26T19:38:18.496Z`, `Handlers: fetch`, `Compatibility Date: 2026-12-01`).
  - Account scripts (`GET /accounts/{id}/workers/scripts`): `['infernal-bootstrap', 'infernal-r2-signing-broker-staging']`.
  - **`infernal-bootstrap` unchanged:** still `f386cb28-6bb6-4ca7-8109-3dcd8665afe3` (`2026-12-26T19:36:57.418Z`).
- **`NONCE_GUARD` Durable Object namespace (`GET /accounts/{id}/workers/durable_objects/namespaces`):**
  - `id`: `e05005fe7a9e405099e14ebdbdc25904`
  - `name`: `infernal-r2-signing-broker-staging_NonceGuardDurableObject`
  - `script`: `infernal-r2-signing-broker-staging`
  - `class`: `NonceGuardDurableObject`
  - **`use_sqlite`: `true`** *(directly verified)*
  - *(Note: `GET .../settings` returned `migration_tag=None` on that endpoint; SQLite backing and `namespace_id` binding are directly verified via the DO namespaces and settings APIs.)*
- **Verified bindings (`GET .../settings` + `wrangler versions view`):**
  - `NONCE_GUARD` (`durable_object_namespace` → `NonceGuardDurableObject`, `e05005fe7a9e405099e14ebdbdc25904`)
  - `BUCKET_MEDIA` (`r2_bucket` → `infernal-media-staging`)
  - `BUCKET_DOCS` (`r2_bucket` → `infernal-docs-staging`)
  - `BUCKET_ID_SCANS` (`r2_bucket` → `infernal-id-scans-staging`)
  - Plain-text `[vars]`: `ENVIRONMENT="staging"`, `CORP_POLICY="same-site"`, `ALLOW_PRIVATE_DOC_PDF="false"`
- **Worker secrets (`wrangler secret list`):** **`[]`** (`0` secrets — all 5 required secrets remain unprovisioned).
- **Exposure verification:**
  - `GET .../subdomain`: `{'enabled': False, 'previews_enabled': False}`.
  - `GET .../workers/domains/records` matching Worker: **`0`**.
  - CLI: `No targets deployed for infernal-r2-signing-broker-staging`.
  - HTTPS probe (`User-Agent: curl/8.5.0`) to `https://infernal-r2-signing-broker-staging.jakej985.workers.dev/healthz`: **`404 error code: 1042`** *(dark — not publicly routed)*.
  - Zone-level routes: none configured in `wrangler.staging.toml`; zone-level `/zones/{id}/workers/routes` API was **not** queried (marked `NOT VERIFIED`).
- **Dark-state fail-closed behavior:** Verified unreachable publicly (`404 error code: 1042`), `0` secrets present, and local Deno tests (`22/22`) verify `default.fetch()` fails closed `503 broker_unconfigured` with zero secrets.
- **R2 staging preservation (identical pre vs. post):**
  - `infernal-media-staging`: `4` objects / `129 kB`.
  - `infernal-docs-staging`: `0` objects / `0 B`.
  - `infernal-id-scans-staging`: `0` objects / `0 B`.
  - `infernal-media`: **NOT inspected or modified**.

## 5. Exact External Mutations & Zero-Mutation Confirmations
- **Authorized remote mutations executed:** Initial dark deployment of `infernal-r2-signing-broker-staging` (version `feba914c-7781-4bdf-94d1-77eea3193722`) and creation of its SQLite Durable Object namespace `infernal-r2-signing-broker-staging_NonceGuardDurableObject` (`e05005fe7a9e405099e14ebdbdc25904`).
- **Worker secrets, `infernal-bootstrap`, routes, custom domains, `workers.dev` exposure, R2, Supabase, callers, Flutter, legacy `R2_*` secrets, production (`nmrnbwnyivxktbjukspu`), Git history, PR #172:** **`ZERO`**.
- **Unblocked next step:** Re-running **B2.20H** (provisioning the 5 staging Worker secrets) is now unblocked.
