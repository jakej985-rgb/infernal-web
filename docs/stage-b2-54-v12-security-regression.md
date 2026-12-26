# Stage B2.54 — V-12 Security Regression & Verification Evidence

**Date:** 2026-12-26 (UTC)  
**Worktree / Branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472`

---

## 1. Exact Commands & Exit Codes

| Command | Exit Code | Result |
|---|---:|---|
| `deno check --no-lock --config workers/r2-signing-broker/deno.json workers/r2-signing-broker/src/index.ts workers/r2-signing-broker/src/audit.ts workers/r2-signing-broker/src/broker.ts workers/r2-signing-broker/src/durable_objects.ts` | `0` | Passed (all 4 Worker modules) |
| `deno test --config workers/r2-signing-broker/deno.json --allow-read --no-lock --node-modules-dir=none workers/r2-signing-broker/src/broker_test.ts` | `0` | **`16 passed \| 0 failed`** (`201ms`) |
| `deno check --no-lock --node-modules-dir=none supabase/functions/*/index.ts supabase/functions/shared/storage/broker_provider.ts` | `0` | Passed (20 files: 19 function entrypoints + `broker_provider.ts`) |
| `deno test --allow-read --allow-net=127.0.0.1 --no-lock --node-modules-dir=none supabase/functions/` | `0` | **`129 passed \| 0 failed`** (`1s`, incl. 2 `broker_provider_test.ts` tests) |
| `node --test scripts/v12-broker-preflight_test.mjs` | `0` | **`3 passed \| 0 failed`** |
| `node scripts/v12-broker-preflight.mjs workers/r2-signing-broker/wrangler.staging.example.toml` | **`1`** *(expected refusal)* | Failed closed on 6 blockers (`V12_ENV`, `CF_ACCOUNT_ID`, placeholder R2 buckets, `AUDIT_QUEUE`, required secrets, `prototype_not_deployable`); 8 structural checks passed |

### Fix Applied During Test Verification
- Initial run of `broker_test.ts` failed `15 passed | 1 failed` (`nonce_guard_unavailable`) because the test's `fakeNamespace.get()` returned the raw `NonceGuardDurableObject` instance instead of a `workerd`-compatible stub wrapping `stub.fetch(input, init)` into `inst.fetch(new Request(input, init))`. Fixed in `broker_test.ts:1086-1094`.
- Simultaneously wrapped `handleCapabilityGet`'s `bucket.get()` call in `try/catch` (`broker.ts:1450-1472`) so thrown R2 read errors emit `failed:502:storage_error` instead of leaving an unhandled exception and dangling `prepared` audit row, and added a matching assertion in `broker_test.ts:1080-1118`. Re-ran Worker check + tests: **`16 passed | 0 failed`**.

## 2. Benchmark Note (V12-S7 — Not `workerd` Proof)

Deno mock-bucket output from `broker_test.ts`:
- `BENCHMARK 10MiB id_scan: put=14.1ms get=6.9ms rss=335.7MiB`
- `BENCHMARK 20MiB private_document: put=31.2ms get=15.0ms rss=426.8MiB`

This measures Deno + in-memory `Map` test storage, **not** Cloudflare Workers `workerd` streaming isolate memory (`128 MiB` limit). Real `workerd` + R2 load testing remains required in staging.

## 3. Security Coverage Classification

| Area | Status | Evidence |
|---|---|---|
| Entrypoint binding/secret/audit checks & `/healthz` | **Local-only + Mocked** | `createWorkerFetch` test (`broker_test.ts`); default `fetch()` stays `503 prototype_not_deployable` |
| HMAC auth, timestamp skew, raw-byte hashing, nonce replay | **Local-only + Mocked** | `broker_test.ts` + `broker_provider_test.ts` |
| Org prefix, UUID keys, staging/final separation, traversal, MIME, size caps, PDF default off | **Local-only + Mocked** | `broker_test.ts` |
| Rate limiting (`control`, `cap_put`, `cap_get`) | **Local-only + Mocked** | `broker_test.ts` + `NonceGuardDurableObject` mock |
| Durable audit semantics (queue `durable:false`, HTTP `persisted`/`duplicate`, sanitization, dedupe) | **Local-only + Mocked** | `broker_test.ts` (`B2.14` audit test) |
| All 7 `id_scan` control-plane ops fail-closed + storage throw `failed:502` | **Local-only + Mocked** | `broker_test.ts` (`B2.14` V12-S2 test) |
| `cap_put` replay `denied:409` (no `prepared`/`authorized`) & burned `jti` after `503` | **Local-only + Mocked** | `broker_test.ts` (`B2.14` V12-S3 + line `809-817`) |
| `cap_get` missing/non-body/thrown R2 error `failed` audit | **Local-only + Mocked** | `broker_test.ts` (`B2.14` V12-S2 `cap_get` throw test) |
| `BrokerStorageProvider` HTTPS, allowlist, expiry check, idempotent-only retries, no fallback, URL redaction | **Local-only + Mocked** | `broker_provider_test.ts` (`2` tests in `129/129`) |
| Preflight fail-closed gating | **Local CLI verified** | `v12-broker-preflight_test.mjs` (`3/3`) + live refusal (`EXIT_CODE=1`) |
| Edge Function existing suites (`id-scans`, `private-documents`, `media-storage`, CORS/parity/security) | **Local-only + Mocked** | `129/129` passed, `20/20` `deno check` passed |
| Real Cloudflare R2, real SQLite DO, multi-POP concurrency, `workerd` `< 128 MiB` RAM, hosted durable audit outage, real Chrome CORS | **Pending hosted Cloudflare staging** | Cannot be proven locally |

*(Not re-run in B2.14: `npm run test:supabase:local` `455/455`, SQL suites, and Flutter `244/244` — zero SQL, migration, RLS, shared-auth, or Flutter files changed.)*
