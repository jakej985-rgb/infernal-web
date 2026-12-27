# Stage B2.80 — V-12 Verification & Hosted Test Matrix

**Date:** 2026-12-26 (UTC)

---

## 1. Local Verification Executed in B2.18

| Check / Command | Exit | Result | Classification |
|---|---:|---|---|
| `sha256sum supabase/migrations/45_broker_audit_logs.sql` | `0` | `52a6b42bb8642e0d7979ce5c46b04a6096d276f5d1a148c2bb0a8424ee4a04e4` *(64 chars; prompt had 63-char typo omitting trailing `4`)* | **Local static validation** |
| `deno check` on 7 Worker modules (incl. `index.ts` `AUDIT_WRITER_*` wiring) | `0` | Passed (`7/7`) | **Local static validation** |
| `deno test` on `broker_test.ts`, `audit_contract_test.ts`, `broker_compat_test.ts` | `0` | **`21 passed \| 0 failed`** (`473ms`, incl. B2.18 env-driven writer & secret-reuse checks) | **Mock-tested** |
| `deno check` on 20 Edge Function entrypoints + `broker_provider.ts` | `0` | Passed (`21/21`) | **Local static validation** |
| `deno test supabase/functions/` | `0` | **`133 passed \| 0 failed`** (`1s`) | **Mock-tested** |
| `node --test scripts/v12-broker-preflight_test.mjs` | `0` | **`5 passed \| 0 failed`** (`97.0ms`, incl. queue-only, reused-token, public-bucket rejections) | **Local static validation** |
| `node scripts/v12-broker-preflight.mjs workers/r2-signing-broker/wrangler.staging.example.toml` | **`1`** | Expected refusal (`11` structural OK, `6` expected blockers) | **Local static validation** |
| `apply_migrations.ts` (disposable `public.ecr.aws/supabase/postgres:17.12.0.012`) | `0` | **`MIGRATIONS_OK 36`** | **Real PostgreSQL verified** |
| Re-apply `45_broker_audit_logs.sql` with `ON_ERROR_STOP=1` | `0` | **`MIGRATION_45_IDEMPOTENT_OK`** | **Real PostgreSQL verified** |
| `sql_suite.ts` (updated to expect `36` migrations incl. M45) | `0` | **`SQL_RESULTS passed=166 failed=0`** | **Real PostgreSQL verified** |
| `broker_audit_sql_suite.ts` (rollback, triggers, RLS, 10-way races, E2E) | `0` | **`BROKER_AUDIT_SQL_RESULTS passed=24 failed=0`** | **Real PostgreSQL verified** |

## 2. Hosted Tests NOT Performed (Require Cloudflare & Supabase Staging)

| Test | Classification | Required Infrastructure |
|---|---|---|
| Live `broker-audit-writer` HTTPS `201/200/409/401/400/503` | **Hosted dependency not tested** | M45 applied + Edge Function deployed + token |
| Real R2 `onlyIf` conditional `get`/`put`, metadata, pagination (`>1,000` keys) | **Hosted dependency not tested** | 3 private staging R2 buckets |
| Real `workerd` isolate streaming RAM (`< 128 MiB` for 10 & 20 MiB) | **Hosted dependency not tested** | Deployed Worker in Cloudflare `workerd` |
| Real `NonceGuardDurableObject` multi-POP concurrent replay (`1` `200`, `9` `409`) | **Hosted dependency not tested** | Live SQLite DO across `>= 2` CF colos |
| Real DO outage & hosted audit outage (`503` + burned `jti`) | **Hosted dependency not tested** | Deployed Worker + staging writer |
| Real Chrome CORS upload/download without flags | **Hosted dependency not tested** | Staging hostname + `ALLOWED_ORIGINS` |
| Live Track E authenticated end-to-end media/docs/id-scans via broker | **Hosted dependency not tested** | Staging JWTs + caller cutover |
