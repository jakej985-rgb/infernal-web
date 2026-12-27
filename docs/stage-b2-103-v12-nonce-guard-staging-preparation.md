# Stage B2.103 — V-12 `NONCE_GUARD` Durable Object Staging Preparation Report

**Date:** 2026-12-26 (UTC)  
**Scope:** **LOCAL PREPARATION ONLY** — zero Worker deployments, zero Durable Object namespace provisioning, zero secrets created/retrieved, zero remote Cloudflare or Supabase mutations.  
**Cloudflare Account:** `Jakej985@gmail.com's Account` (`ed2576400ca84224f92d2ef3fbea5a19`)  
**Target Worker:** `infernal-r2-signing-broker-staging` *(verified absent — Cloudflare API code `10007`)*  
**Status:** **`PASS — STAGING WRANGLER CONFIG & NONCE_GUARD PREPARED LOCALLY (READY FOR SEPARATELY AUTHORIZED SECRETS + ENTRYPOINT + DEPLOY)`**

---

## 1. Git State (Initial & Final)
- **Worktree / branch / HEAD / upstream:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472` / `none`
- **Initial state (pre-changes):** `staged=0`, `modified=56`, `untracked=177`, `short=189`, `stash=0`
- **Final state (post-changes):** `staged=0`, `modified=56`, `untracked=179`, `short=190`, `stash=0` *(+2 new untracked files: `workers/r2-signing-broker/wrangler.staging.toml` inside the already-untracked `workers/r2-signing-broker/` directory and `docs/stage-b2-103-v12-nonce-guard-staging-preparation.md`, so `untracked` grew by `2` and `short` grew by `1`; `docs/stage-b2-final-readiness-report.md` was already untracked)*
- **Primary worktree (`/home/m3tal/apps/infernal-web`):** `short=3` — untouched.
- **Checkpoint worktree (`/home/m3tal/apps/infernal-web-checkpoint`):** `short=0` — untouched.

## 2. Read-Only Cloudflare Inventory
Executed via cached `wrangler 4.177.0` from a cleaned-up temporary directory outside both worktrees:
- **Account verified:** `Jakej985@gmail.com's Account` (`ed2576400ca84224f92d2ef3fbea5a19`).
- **Worker `infernal-r2-signing-broker-staging`:** **`ABSENT`** (`wrangler deployments list --name infernal-r2-signing-broker-staging` returned API error `code: 10007`).
- **Staging R2 buckets verified present (`wrangler r2 bucket list`):**
  - `infernal-media-staging` (`2026-12-24T23:21:56.500Z`)
  - `infernal-docs-staging` (`2026-12-26T19:15:28.099Z`)
  - `infernal-id-scans-staging` (`2026-12-26T19:15:30.490Z`)
- **`infernal-media`:** Listed by name/timestamp only; **NOT inspected or modified**.

## 3. `NonceGuardDurableObject` Source Inspection
Inspected [index.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/index.ts), [durable_objects.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/durable_objects.ts), [broker.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/broker.ts), [broker_compat_test.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/broker_compat_test.ts), [wrangler.staging.example.toml](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/wrangler.staging.example.toml), [wrangler.example.toml](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/wrangler.example.toml), and [README.md](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/README.md):
- **Class name & export:** `NonceGuardDurableObject`, re-exported from `src/index.ts` line `33`.
- **SQLite backend:** Uses `this.storage.sql.exec(...)` for `nonces` and `rate_limits` tables; declared via `new_sqlite_classes = ["NonceGuardDurableObject"]` under `[[migrations]]` `tag = "v1"`. Zero legacy KV usage.
- **Binding name:** `NONCE_GUARD` (exact match in `src/index.ts` lines `45`, `117`, `165–166`, and Wrangler TOML).
- **Atomicity & replay protection:** Per-shard keys (`nonce:${keyId}:${nonce}` and `rl:${bucket}`); `SELECT` + `INSERT ... ON CONFLICT(id) DO UPDATE` executes synchronously with zero `await` between check and write.
  - *Minor hardening observation (no runtime change made):* `consume()`/`allow()` do not explicitly wrap execution in `blockConcurrencyWhile(...)` (Cloudflare DO input gates serialize storage I/O across `await getAlarm()`/`setAlarm()`, and real multi-POP concurrency should still be verified after staging deploy). `ttlSeconds` has no upper-bound cap inside `consume()` (bounded by callers in `broker.ts`).
- **Expiration & alarm cleanup:** `ensureAlarm()` schedules earliest expiry `+ 1000 ms`; `alarm()` deletes expired rows from `nonces` and `rate_limits` and reschedules for the minimum remaining row expiry.
- **Fail-closed storage errors:** `NonceGuardDurableObject.fetch()` catches errors and returns HTTP `500 { error: "durable_object_error" }`; `DurableObjectNonceStore.consume()` and `DurableObjectRateLimiter.allow()` throw on `!res.ok`, and `broker.ts` lets those errors propagate (no swallow-and-allow).
- **Clock handling:** `fetch()` ignores caller-supplied `nowMs` and uses DO-local `Date.now()`.
- **Data minimization:** Stores only `${keyId}:${nonce}` + `expires_at_ms` and `bucket` + `count` + `reset_at_ms` (zero object keys, tokens, secrets, URLs, or payloads).
- **No silent in-memory fallback:** `createWorkerFetch()` returns `503 missing_do_binding` when `env.NONCE_GUARD` is absent and unconditionally wires `DurableObjectNonceStore` + `DurableObjectRateLimiter`. `InMemoryNonceStore` / `InMemoryRateLimiter` are used strictly in unit tests.
- **Zero runtime code edits made.**

## 4. Critical Binding-Name Discrepancy Noted
- Prompt Section 6 referred to `R2_MEDIA`, `R2_DOCS`, and `R2_ID_SCANS`.
- The actual codebase (`src/index.ts`, `wrangler.staging.example.toml`, `wrangler.example.toml`, `README.md`, `scripts/v12-broker-preflight.mjs`) **requires `BUCKET_MEDIA`, `BUCKET_DOCS`, and `BUCKET_ID_SCANS`**.
- [wrangler.staging.toml](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/wrangler.staging.toml) uses **`BUCKET_MEDIA`**, **`BUCKET_DOCS`**, and **`BUCKET_ID_SCANS`** so it matches runtime and preflight contracts verbatim without breaking `createWorkerFetch()`.

## 5. Staging Configuration Prepared
Created [wrangler.staging.toml](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/wrangler.staging.toml) (deliberately **not** named `wrangler.toml` so accidental bare `wrangler deploy` cannot target staging; [wrangler.staging.example.toml](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/wrangler.staging.example.toml) left untouched so `v12-broker-preflight_test.mjs` continues passing):
- `name = "infernal-r2-signing-broker-staging"`
- `main = "src/index.ts"`
- `compatibility_date = "2026-12-01"` (matches template)
- `account_id = "ed2576400ca84224f92d2ef3fbea5a19"` *(note: `.gitignore` has no `wrangler` ignore entry; account ID is non-secret and kept only in `wrangler.staging.toml`, not the template)*
- `workers_dev = false`
- `[vars]`: `ENVIRONMENT = "staging"`, `CORP_POLICY = "same-site"`, `ALLOW_PRIVATE_DOC_PDF = "false"`
- `[[r2_buckets]]`: `BUCKET_MEDIA → infernal-media-staging`, `BUCKET_DOCS → infernal-docs-staging`, `BUCKET_ID_SCANS → infernal-id-scans-staging`
- `[[durable_objects.bindings]]`: `NONCE_GUARD → NonceGuardDurableObject`
- `[[migrations]]`: `tag = "v1"`, `new_sqlite_classes = ["NonceGuardDurableObject"]` *(preserves single existing migration history; no conflicting `exports` block; no `[env.*]` inheritance; no KV namespaces; no secrets/URLs)*

## 6. Offline Checks & Test Results
*(Did NOT run `wrangler deploy` or `wrangler deploy --dry-run`.)*
- `deno check --config workers/r2-signing-broker/deno.json --no-lock --node-modules-dir=none workers/r2-signing-broker/src/{index,durable_objects,broker,audit}.ts` → exit **`0`**.
- `deno test --config workers/r2-signing-broker/deno.json --allow-read --no-lock --node-modules-dir=none workers/r2-signing-broker/src/` → exit **`0`**, **`21 passed | 0 failed`** (`audit_contract_test.ts`: 2, `broker_compat_test.ts`: 3, `broker_test.ts`: 16).
- `node --test scripts/v12-broker-preflight_test.mjs` → exit **`0`**, **`5 passed | 0 failed`**.
- `V12_ENV=staging CF_ACCOUNT_ID=ed2576400ca84224f92d2ef3fbea5a19 node scripts/v12-broker-preflight.mjs --package-check workers/r2-signing-broker/wrangler.staging.toml`:
  - **`16/17` checks passed** (name, account ID format, no prod IDs, no static R2 keys, unambiguous config, `workers_dev=false`, `ENVIRONMENT=staging`, no public buckets, exact 3 R2 bindings, 3 distinct staging buckets, `NONCE_GUARD` DO binding, SQLite `v1` migration, template drift check, `prototype_not_deployable` guard retained).
  - **Only expected failure:** `required_secrets_present` (`BROKER_HMAC_KEYS_JSON`, `CAPABILITY_SIGNING_SECRET`, `ALLOWED_ORIGINS` intentionally unset).
  - **Expected warning:** `durable_audit_sink: not wired yet (acceptable for package-check only)` (`AUDIT_WRITER_URL`, `AUDIT_WRITER_AUTH_TOKEN` intentionally unset).
- Python `tomllib` assertion suite → **`TOMLLIB_ALL_ASSERTIONS_PASSED`** (exact values, zero `[env.*]`, zero `exports`, zero `kv_namespaces`, zero `REPLACE_ME`, zero prod refs, zero `infernal-media` production bucket reference).

## 7. Deployment Readiness Checklist & Remaining Blockers
- [x] Local Worker source files (`src/{index,broker,durable_objects,audit}.ts`) verified & tested (`21/21`).
- [x] Dedicated staging Wrangler config (`wrangler.staging.toml`) prepared & offline-validated (`16/17` package checks + `tomllib`).
- [x] Single `v1` SQLite DO migration (`new_sqlite_classes = ["NonceGuardDurableObject"]`) declared (namespace will be created automatically on first authorized Worker deploy).
- [x] Three private staging R2 buckets provisioned & bound (`BUCKET_MEDIA`, `BUCKET_DOCS`, `BUCKET_ID_SCANS`).
- [x] Durable audit writer backend (`broker-audit-writer` + Migration 45) deployed & live-verified on staging (B2.20A–D).
- [ ] **Blocker 1 — Entrypoint guard:** `src/index.ts` `default.fetch()` still returns `503 prototype_not_deployable` (must be switched to `createWorkerFetch()` only under deployment authorization).
- [ ] **Blocker 2 — Worker secrets (none provisioned yet):** `BROKER_HMAC_KEYS_JSON`, `CAPABILITY_SIGNING_SECRET`, `ALLOWED_ORIGINS`, `AUDIT_WRITER_URL` (`https://lciosyezfsmbyyxhbonn.supabase.co/functions/v1/broker-audit-writer`), and `AUDIT_WRITER_AUTH_TOKEN` *(must reuse the exact verified staging token retained in the local OS keyring from B2.20B/D)*.
- [ ] **Blocker 3 — Post-deploy verification:** Worker route/hostname policy (`workers_dev = false`), `workerd` 10–20 MiB streaming RSS test (< 128 MiB), real R2 conditional `put`/`get` checks, multi-POP DO replay & alarm tests, fail-closed `503` audit-outage check, CORS/browser tests, and caller cutover + legacy `R2_*` secret removal.

## 8. Exact Files Changed & Zero-Mutation Confirmations
- **Created locally:** [wrangler.staging.toml](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/wrangler.staging.toml), [stage-b2-103-v12-nonce-guard-staging-preparation.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-103-v12-nonce-guard-staging-preparation.md).
- **Updated locally:** [stage-b2-final-readiness-report.md](file:///home/m3tal/apps/infernal-web-private-docs/docs/stage-b2-final-readiness-report.md).
- **External mutations (Cloudflare, Worker deploy, DO namespace, Worker secrets, R2, Supabase, production, Git history, PR #172):** **`ZERO`**.
