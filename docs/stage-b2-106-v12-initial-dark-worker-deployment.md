# Stage B2.106 — V-12 Initial Dark Staging Worker Deployment Report (Blocked)

**Date:** 2026-12-26 (UTC)  
**Cloudflare Account:** `Jakej985@gmail.com's Account` (`ed2576400ca84224f92d2ef3fbea5a19`)  
**Target Worker:** `infernal-r2-signing-broker-staging`  
**Config:** [wrangler.staging.toml](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/wrangler.staging.toml)  
**Status:** **`BLOCKED — CLOUDFLARE ERROR 10063 (ACCOUNT HAS NO workers.dev SUBDOMAIN); ZERO REMOTE MUTATIONS`**

---

## 1. Git State (Initial & Final)
- **Worktree / branch / HEAD / upstream:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472` / `none`
- **Initial state:** `staged=0`, `modified=56`, `untracked=181`, `short=192`, `stash=0`
- **Final state (post-report):** `staged=0`, `modified=56`, `untracked=182`, `short=193`, `stash=0` *(+1 new file: `docs/stage-b2-106-v12-initial-dark-worker-deployment.md`; Wrangler created an empty untracked `workers/r2-signing-broker/.wrangler/tmp/` directory not counted by Git; `docs/stage-b2-final-readiness-report.md` was already untracked)*
- **Primary worktree (`/home/m3tal/apps/infernal-web`):** `short=3` — untouched.
- **Checkpoint worktree (`/home/m3tal/apps/infernal-web-checkpoint`):** `short=0` — untouched.

## 2. Pre-Deployment Verification (All Passed)
- **Account identity verified:** `Jakej985@gmail.com's Account` (`ed2576400ca84224f92d2ef3fbea5a19`).
- **TOML configuration (`tomllib`):** `TOMLLIB_PRE_OK` — `infernal-r2-signing-broker-staging`, `ed2576400ca84224f92d2ef3fbea5a19`, `compatibility_date = "2026-12-01"`, `workers_dev = false`, no `routes` / `route` / `custom_domains`, exact 3 staging R2 bindings (`BUCKET_MEDIA`, `BUCKET_DOCS`, `BUCKET_ID_SCANS`), `NONCE_GUARD` → `NonceGuardDurableObject`, `[[migrations]]` `tag = "v1"` SQLite.
- **Worker Deno tests:** `22 passed | 0 failed` (default `fetch()` fails closed `503 broker_unconfigured` without secrets).
- **Broker preflight (`deploy-ready` mode, no secrets):** `16/18` passed including `entrypoint_wired = true`; only `durable_audit_sink` and `required_secrets_present` failed (expected — all 5 secrets remain unprovisioned).
- **Pre-deploy Worker & secret state:** Worker absent (`code: 10007`), `wrangler secret list` returned `Worker "infernal-r2-signing-broker-staging" not found`.
- **Pre-deploy R2 staging baseline:** `infernal-media-staging` (`4` objects / `129 kB`), `infernal-docs-staging` (`0` objects / `0 B`), `infernal-id-scans-staging` (`0` objects / `0 B`). `infernal-media` was **not** inspected.
- **Wrangler binary note:** `npx --no-install wrangler` is not installed in the repository; used the existing cached `wrangler 4.177.0` binary.

## 3. Deployment Attempt & Failure
- **Command executed (at `2026-12-26T19:27:55Z`):**
  ```text
  wrangler deploy -c /home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/wrangler.staging.toml
  ```
- **Bundling succeeded cleanly:** `Total Upload: 74.01 KiB / gzip: 15.36 KiB` with all expected bindings (`NONCE_GUARD`, `BUCKET_MEDIA`, `BUCKET_DOCS`, `BUCKET_ID_SCANS`, `ENVIRONMENT="staging"`, `CORP_POLICY="same-site"`, `ALLOW_PRIVATE_DOC_PDF="false"`).
- **Exit code:** `1`
- **Cloudflare API error (`code: 10063`):**
  > `You need a workers.dev subdomain in order to proceed. Please go to the dashboard and open the Workers menu. Opening the Workers landing page for the first time will create a workers.dev subdomain automatically. [code: 10063]`
- Per Section 5, stopped immediately without attempting unrelated remediation or retries.

## 4. Post-Failure Remote Metadata & Preservation Verification
- **Worker `infernal-r2-signing-broker-staging`:** Still **absent** (`wrangler deployments list` → `code: 10007`; `wrangler secret list` → `Worker not found`).
- **Durable Object namespace `NONCE_GUARD`:** **NOT created** (Worker upload was rejected before creation; no DO namespace metadata exists).
- **Worker secrets:** **0 provisioned / 0 changed** (all 5 remain absent/unprovisioned).
- **Exposure:** Zero routes, zero custom domains, zero `workers.dev` exposure.
- **R2 staging preservation (verified identical pre vs. post):**
  - `infernal-media-staging`: `4` objects / `129 kB`.
  - `infernal-docs-staging`: `0` objects / `0 B`.
  - `infernal-id-scans-staging`: `0` objects / `0 B`.
  - `infernal-media`: **NOT inspected or modified**.
- **Unverified:** Dark-state HTTP response and live DO namespace metadata remain unverified until deployment succeeds after onboarding.

## 5. Required Operator Action to Unblock
1. Sign in to the **Cloudflare Dashboard** for account `Jakej985@gmail.com's Account` (`ed2576400ca84224f92d2ef3fbea5a19`).
2. Open **Workers & Pages** once so Cloudflare initializes the account-level `workers.dev` subdomain (required by Cloudflare even when the Worker sets `workers_dev = false`).
3. Leave `workers_dev = false` unchanged in [wrangler.staging.toml](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/wrangler.staging.toml), then re-authorize the initial dark deploy (`wrangler deploy -c wrangler.staging.toml`).

## 6. Exact External Mutations & Zero-Mutation Confirmations
- **External mutations committed:** **`ZERO`** (API returned `code: 10063` before creating the Worker or DO namespace).
- **Worker secrets, routes, custom domains, R2, Supabase, callers, Flutter, production (`nmrnbwnyivxktbjukspu`), Git history, PR #172:** **`ZERO`**.
