# Stage B2.67 — V-12 Compatibility Regression Evidence

**Date:** 2026-12-26 (UTC)  
**Worktree / Branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472`

---

## 1. Exact Commands, Exit Codes & Totals

| Command | Exit | Result | Classification |
|---|---:|---|---|
| `deno check --no-lock --config workers/r2-signing-broker/deno.json workers/r2-signing-broker/src/{index,audit,broker,durable_objects,broker_test,audit_contract_test,broker_compat_test}.ts` | `0` | Passed (`7/7`) | **Locally verified** |
| `deno test --config workers/r2-signing-broker/deno.json --allow-read --no-lock --node-modules-dir=none workers/r2-signing-broker/src/broker_test.ts workers/r2-signing-broker/src/audit_contract_test.ts workers/r2-signing-broker/src/broker_compat_test.ts` | `0` | **`21 passed \| 0 failed`** (`490ms`: `16` `broker_test` + `2` `audit_contract_test` + `3` `broker_compat_test`) | **Mock-tested** |
| `deno check --no-lock --node-modules-dir=none supabase/functions/*/index.ts supabase/functions/shared/storage/broker_provider.ts` | `0` | Passed (`20/20`) | **Locally verified** |
| `deno test --allow-read --allow-net=127.0.0.1 --no-lock --node-modules-dir=none supabase/functions/` | `0` | **`131 passed \| 0 failed`** (`1s`, incl. `4` `broker_provider_test.ts` tests) | **Mock-tested** |
| `node --test scripts/v12-broker-preflight_test.mjs` | `0` | **`5 passed \| 0 failed`** (`99.6ms`) | **Locally verified** |
| `node scripts/v12-broker-preflight.mjs workers/r2-signing-broker/wrangler.staging.example.toml` | **`1`** | Expected refusal (6 blockers, 10 structural checks passed) | **Locally verified** |
| Static non-comment invariant check on `broker_provider.ts` | `0` | `ZERO_DENO_ENV_AND_S3_FALLBACK_OK` | **Locally verified** |
| Guard & template check | `0` | `prototype_not_deployable` at `index.ts:171`; `NO_ACTIVE_WRANGLER_TOML_OK` | **Locally verified** |

*(Fix during run: updated `broker_test.ts:714` from obsolete `502` to `409 copy_precondition_failed` after implementing GAP 2; re-ran Worker check + tests cleanly: `21/21`.)*

*(Deno mock RSS: `10MiB id_scan: put=14.1ms get=7.2ms rss=329.6MiB`; `20MiB private_document: put=27.8ms get=15.7ms rss=420.6MiB` — NOT `workerd` `< 128 MiB` proof.)*

*(Not re-run in B2.16: `npm run test:supabase:local` `455/455`, SQL suites, Flutter `244/244` — zero SQL, migration, RLS, shared-auth, or Flutter files changed. Real R2, live DO, multi-POP concurrency, `workerd` RAM, hosted durable audit writer, and real Chrome CORS remain **Hosted dependency / Not attempted**.)*

## 2. Invariants Verified
- Zero `Deno.env` reads & zero `S3CompatibleStorageProvider` fallback in `broker_provider.ts`.
- Zero cross-tenant provider reuse; frozen per-request instances.
- Zero false `completed` audit events on precondition `409`, infra `502`, or completion write failure.
- Zero silently incomplete pagination.
- Zero dropped supported copy metadata.
- Zero production configs accepted by staging preflight.
