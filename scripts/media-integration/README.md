# Media storage integration tests (isolated local stack)

These scripts verify the Cloudflare R2 media-storage implementation end to end
against a **local, isolated** PostgreSQL + PostgREST + S3-compatible server.
They never contact production Supabase, Cloudflare R2 or Vercel. Both the
database reset script and the suites refuse to run against a non-local host.

| Script | What it checks |
| --- | --- |
| `apply_migrations.ts` | Recreates the local test database and applies every migration in `supabase/migrations` in order (26 files: 00, 12–35 plus the `20261223182753` realtime mirror) on top of the local auth shim. |
| `sql_suite.ts` | Database-level checks: schema, RLS/grants (including `media_upload_sessions` org isolation), one-shop limit, 5 GiB initial quota, secret constraint, quota accounting boundaries (exact 5 GiB, over 5 GiB, real concurrent reservations), replacement, failed upload after reservation, upload + delete, expiry, reconciliation, uploads disabled, platform admin RPCs and `platform_storage_aggregates` authorization/totals. |
| `edge_suite.ts` | Real `handler.ts` + `supabase_store.ts` (supabase-js → PostgREST → PostgreSQL) + `S3CompatibleStorageProvider` (SigV4 presigned URLs → S3-compatible gateway): upload/download through staging keys + ETag-conditioned server-side copy, post-finalize upload-URL reuse (overwrite attempt), signed URL expiry and tampering, content validation, actual object sizes vs PostgreSQL accounting, size-mismatch detection, quota boundaries and warnings, concurrent uploads, cancellation/expiry recovery, replacement, deletion, cross-organization access, orphan reconciliation and audit logging. |

## Local prerequisites

- PostgreSQL 17 with the migrations reachable on localhost. Migration 12 needs
  a `pg_net` extension stub when running outside Supabase; the local test
  server used for the Phase 2 verification provides one.
- PostgREST with a JWT secret and `db-anon-role = "anon"`. The Edge suite was
  verified with `db-max-rows = 2` so that pagination in
  `listActiveObjectKeys` and `listMediaObjectSizes` is exercised beyond the
  PostgREST row cap. The suite protects active staging keys and finalized keys
  during reconcile with `cleanupOrphans` and `graceHours` set to 0.
- An S3-compatible server (verified with versitygw 1.12.0; start it with
  `--allow-any-region` because the provider signs Cloudflare R2's `auto`
  region, which versitygw otherwise rejects with 400) with a private bucket and
  access/secret keys (used for SigV4).
- A tiny HTTP proxy in front of PostgREST that strips `/rest/v1` because
  supabase-js appends that prefix (anything equivalent works).
- Deno 2.9.x and a local service-role JWT signed with the PostgREST JWT secret.

## Run

```bash
export DATABASE_URL=postgres://postgres:postgres@127.0.0.1:55432/infernal_test

# 1. Fresh test database with all migrations (destructive: local DB only)
deno run --node-modules-dir=auto --allow-net --allow-env --allow-read scripts/media-integration/apply_migrations.ts

# 2. SQL / RLS / quota suite
deno run --node-modules-dir=auto --allow-net --allow-env --allow-read scripts/media-integration/sql_suite.ts

# 3. Edge Function + PostgREST + S3 suite
export SUPABASE_URL=http://127.0.0.1:3003
export SUPABASE_SERVICE_ROLE_KEY="<local test service-role JWT>"
export S3_ENDPOINT=http://127.0.0.1:59000
export S3_BUCKET=infernal-media
export S3_ACCESS_KEY_ID=test-access-key
export S3_SECRET_ACCESS_KEY=test-secret-key
deno run --node-modules-dir=auto --allow-net --allow-env --allow-read \
  scripts/media-integration/edge_suite.ts
```

Both suites print one `PASS`/`FAIL` line per check, a summary
(`SQL_RESULTS passed=.. failed=..` / `EDGE_RESULTS passed=.. failed=..`) and
exit non-zero when any check fails.

Verified in Phase 4 (2026-12-24) on the isolated local stack: `MIGRATIONS_OK
25`, `SQL_RESULTS passed=84 failed=0`, `EDGE_RESULTS passed=67 failed=0`
(PostgREST capped at `db-max-rows=2`, versitygw 1.12.0). The local Supabase
security suite (`npm run test:supabase:local`) separately passed 386 checks.

Verified after the authorized A4 migration mirror (2026-12-24):
`apply_migrations.ts` applies the 26 migrations in version order
(`MIGRATIONS_OK 26`) and `sql_suite.ts` passes `SQL_RESULTS passed=86 failed=0`,
including the 26-file inventory, version ordering and 7-table
`supabase_realtime` publication checks. Hosted Supabase was not contacted.

## Notes

- The suites are integration tests, not unit tests. `sql_suite.ts` exercises
  storage-accounting boundaries with byte counts (including the exact
  5 GiB boundary) because uploading 5 GiB to the local S3 gateway is
  impractical; `edge_suite.ts` uploads real objects and verifies that HEAD sizes
  match PostgreSQL accounting on smaller quotas.
- `sql_suite.ts` resets and repopulates the test database. Run
  `apply_migrations.ts` first if you need a clean migration slate.
- Live Cloudflare R2 was not contacted by these scripts (no R2 credentials in
  the workspace). Run the same flows against a staging R2 bucket before relying
  on bucket CORS, R2 token permissions or `https` endpoint configuration.
