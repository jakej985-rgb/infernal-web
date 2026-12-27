# Stage B2.73 — V-12 Audit Writer Regression Evidence

**Date:** 2026-12-26 (UTC)  
**Worktree / Branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472`

---

## 1. Exact Commands, Exit Codes & Classification

| Command | Exit | Result | Classification |
|---|---:|---|---|
| `deno check --no-lock --config workers/r2-signing-broker/deno.json workers/r2-signing-broker/src/{index,audit,broker,durable_objects,broker_test,audit_contract_test,broker_compat_test}.ts` | `0` | Passed (`7/7`) | **Locally verified** |
| `deno test --config workers/r2-signing-broker/deno.json --allow-read --no-lock --node-modules-dir=none workers/r2-signing-broker/src/broker_test.ts workers/r2-signing-broker/src/audit_contract_test.ts workers/r2-signing-broker/src/broker_compat_test.ts` | `0` | **`21 passed \| 0 failed`** (`456ms`) | **Mock-tested** |
| `deno check --no-lock --node-modules-dir=none supabase/functions/*/index.ts supabase/functions/shared/storage/broker_provider.ts` | `0` | Passed (`21/21`, incl. `broker-audit-writer/index.ts`) | **Locally verified** |
| `deno test --allow-read --allow-net=127.0.0.1 --no-lock --node-modules-dir=none supabase/functions/` | `0` | **`133 passed \| 0 failed`** (`1s`, incl. `2` `broker-audit-writer/handler_test.ts` & `4` `broker_provider_test.ts`) | **Mock-tested** |
| `node --test scripts/v12-broker-preflight_test.mjs` | `0` | **`5 passed \| 0 failed`** (`91.1ms`) | **Locally verified** |
| `node scripts/v12-broker-preflight.mjs workers/r2-signing-broker/wrangler.staging.example.toml` | **`1`** | Expected fail-closed refusal | **Locally verified** |
| `apply_migrations.ts` (disposable `public.ecr.aws/supabase/postgres:17.12.0.012`) | `0` | **`MIGRATIONS_OK 36`** | **Real database tested** |
| `psql < supabase/migrations/45_broker_audit_logs.sql` (re-apply idempotency check) | `0` | **`MIGRATION_45_IDEMPOTENT_OK`** | **Real database tested** |
| `broker_audit_sql_suite.ts` (disposable `PostgreSQL 17.12`) | `0` | **`BROKER_AUDIT_SQL_RESULTS passed=24 failed=0`** | **Real database tested** |

*(Initial attempt using plain `postgres:17` failed on Migration 12 `extension "pg_net" is not available`; switched to cached `public.ecr.aws/supabase/postgres:17.12.0.012` matching staging PG 17.12 and verified clean `MIGRATIONS_OK 36` + `24/24`.)*

*(Not re-run in B2.17: `sql_suite.ts` `166/166` — note its legacy header/count expects `35` migrations; `npm run test:supabase:local` `455/455` and Flutter `244/244` were not re-run because zero existing tables, Flutter files, or prior migrations changed. Hosted staging/production testing was **Not attempted**.)*
