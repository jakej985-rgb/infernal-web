# Stage B2.60 — V-12 Staging Cutover & Rollback Plan

**Date:** 2026-12-26 (UTC)  
**Status:** **PLAN ONLY — ZERO STAGING OR PRODUCTION CUTOVER EXECUTED.** Every stage below requires separate explicit operator authorization.

---

## 1. Staged Migration Sequence

| Stage | Objective | Entry Gate / Operator Approval | Exit Criteria |
|---|---|---|---|
| **Stage A** — Infra Provisioning | Create 3 private staging R2 buckets (no `r2.dev`/CDN), `NONCE_GUARD` SQLite DO migration, durable Postgres audit writer (`broker_audit_logs` + HTTPS endpoint per B2.56), staging `wrangler.toml`, and encrypted Wrangler secrets (`BROKER_HMAC_KEYS_JSON`, `CAPABILITY_SIGNING_SECRET`, `ALLOWED_ORIGINS`, audit bearer token). | Explicit Cloudflare + Supabase staging infra approval; confirm zero prod IDs. | Bucket names verified private; audit writer passes contract test (persisted, duplicate, `409` conflict, `401` unauth); `v12-broker-preflight.mjs` exits `0`. |
| **Stage B** — Broker Deploy (Dark) | Fix B2.59 GAPs 2–4 locally, switch `default.fetch` to `createWorkerFetch()`, deploy Worker to staging hostname (`workers_dev = false`) with **zero** Edge Function callers cut over. | Stage A complete + explicit Worker deploy approval. | `GET /healthz` returns `200 { status: "ok" }`; unauthenticated `POST /v1/storage` returns `401`; existing callers (`media-storage` v4) unaffected. |
| **Stage C** — Hosted Broker Validation | Run real-R2, real-DO, real-audit-writer, `workerd` `< 128 MiB` RAM (10 MiB & 20 MiB), multi-POP concurrent nonce replay (`1` `200` / `9` `409`), audit outage (`503` + burned `jti`), and Chrome CORS tests. | Stage B complete + synthetic-only test data. | All 16 B2.47 hosted tests + B2.57 audit integrity checks pass on real Cloudflare staging; synthetic objects cleaned. |
| **Stage D** — Single-Function Cutover | Integrate **one** function at a time using explicit operator-controlled routing toggle (never silent fallback): **(1)** `media-storage` (C1/C2 intact), **(2)** `private-documents` (PDF still off), **(3)** `id-scans` (last, strictest). | Stage C passed + GAPs 1–4 fixed + per-function deploy approval. | Smoke upload/finalize/download/delete/reconcile pass via broker; audit rows match both Supabase & broker durable writer. |
| **Stage E** — Tenant & Workflow Validation | Run full Track E JWT tests, cross-tenant `404`/`403` isolation, `su` denial, replacement/abort races, and reconcile pagination check (`> 1,000` synthetic keys if tested). | Stage D passed + dedicated staging JWTs. | Zero cross-tenant leak, zero false `completed` audit rows, quotas & fixtures reconciled cleanly. |
| **Stage F** — Remove Direct `R2_*` Secrets | Delete static `R2_*` (and ensure `R2_DOCS_*`/`R2_ID_SCANS_*` are never added) from staging Supabase Edge Function `Deno.env` after agreed clean soak window. | Stage E passed + rollback window expired + secret-removal approval. | `supabase secrets list` confirms zero `R2_*` static S3 keys; all storage traffic succeeds purely via broker. |
| **Stage G** — Production Readiness (Separate) | Author fresh production plan, separate prod Cloudflare account/buckets/secrets/audit DB, and resolve `pg_net 0.20.4` `PUBLIC` grants first. **Do not execute.** | Separate future production change window. | N/A (strictly out of scope). |

## 2. Rollback Criteria & Exact Recovery Steps

**Trigger Rollback Immediately If:**
- Any cross-tenant access, leaked signed URL, or `id_scan` access without a durable `prepared` audit row.
- `workerd` OOM / CPU limit errors on 10–20 MiB uploads or downloads.
- Elevated `503 audit_unavailable` or `502 storage_error` exceeding staging threshold.
- Nonce replay accepted (`> 1` `200` on identical concurrent requests).

**Recovery Steps (Data-Safe — Zero Object Key Changes):**
1. **Stage B/C rollback:** Re-deploy fail-closed `503 prototype_not_deployable` Worker version or revoke HMAC keys in `BROKER_HMAC_KEYS_JSON` (active Edge Functions remain unaffected).
2. **Stage D/E rollback (before Stage F):** Flip the explicit routing toggle back to direct `S3CompatibleStorageProvider` (still using retained `R2_*` secrets — **object keys in R2 and `media_objects` remain identical**, so zero data migration is needed), redeploy affected Edge Function, and verify baseline C1/C2 access.
3. **Stage F rollback:** If `R2_*` was already removed, re-provision least-privilege staging-only scoped R2 API token (explicit operator action) only as emergency rollback while diagnosing broker issue; revoke immediately after broker recovery.
4. **Incident cleanup:** Never delete `broker_audit_logs` rows during rollback; rotate `CAPABILITY_SIGNING_SECRET` / `BROKER_HMAC_KEYS_JSON` if any token/key compromise is suspected; preserve orphaned `prepared` audit rows for investigation.
