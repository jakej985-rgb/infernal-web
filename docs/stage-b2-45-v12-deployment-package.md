# Stage B2.45 — V-12 Worker Broker Deployment Package & Integration Prep

**Date:** 2026-12-26 (UTC)  
**Target Environment:** Future non-production Cloudflare staging only (**NOT created or deployed**).  
**Production (`nmrnbwnyivxktbjukspu` / production R2):** Strictly prohibited and untouched.  
**Package Status:** **`PARTIAL — PACKAGE PREPARED; DOCUMENTED BLOCKERS REMAIN`**

---

## 1. B2.11 & B2.12 Prior Evidence Assessment (Verified on Disk)

All **9** expected B2.11 / B2.12 reports are **`MISSING`** (never created / not executed):
- `docs/stage-b2-36-v12-local-implementation.md` — **MISSING**
- `docs/stage-b2-37-v12-security-test-results.md` — **MISSING**
- `docs/stage-b2-38-v12-deployment-readiness.md` — **MISSING**
- `docs/stage-b2-39-final-b2-11-regression.md` — **MISSING**
- `docs/stage-b2-40-v12-hosted-architecture-review.md` — **MISSING**
- `docs/stage-b2-41-v12-staging-resource-plan.md` — **MISSING**
- `docs/stage-b2-42-v12-supabase-integration-contract.md` — **MISSING**
- `docs/stage-b2-43-v12-hosted-test-plan.md` — **MISSING**
- `docs/stage-b2-44-final-b2-12-readiness.md` — **MISSING**

All implementation evidence below is therefore derived directly from the existing Dec 25 prototype files in `workers/r2-signing-broker/`, the staging `public.storage_providers` table, and `supabase/functions/`.

---

## 2. Requirements Matrix

| Requirement | Implementation Location | Test Evidence | Status | Remaining Risk | Hosted Dependency |
|---|---|---|---|---|---|
| Control-plane HMAC auth & canonical signing | `workers/r2-signing-broker/src/broker.ts` (`canonicalBrokerString`, `timingSafeEqualHex`, raw-bytes SHA-256) | `broker_test.ts` (13/13) | **Implemented & locally tested** | Real HMAC keys not provisioned | Wrangler secret `BROKER_HMAC_KEYS_JSON` |
| Timestamp skew & format (`^\d{10}$`, `60s`) | `broker.ts:718-725` | `broker_test.ts` | **Implemented & locally tested** | NTP drift in hosted env | Hosted smoke test |
| Linearizable single-use nonce & PUT `jti` replay rejection | `durable_objects.ts` (`NonceGuardDurableObject`, SQLite `sql.exec`, DO-local `Date.now()`) | Fake SQLite DO mock (`broker_test.ts`) | **Implemented (mock-tested)** | Not tested on real Cloudflare DO/multi-POP | `NONCE_GUARD` + `new_sqlite_classes` |
| Per-`(service, org, storageClass)` & data-plane rate limits | `broker.ts:811,1189,1341` + `durable_objects.ts:96` | Fake DO mock (`broker_test.ts`) | **Implemented (mock-tested)** | Tuning under real traffic | Real `NONCE_GUARD` |
| Hard `callerService -> storageClass` & op allowlists + org-scoped UUID keys | `broker.ts:373-417,804-809` | `broker_test.ts` | **Implemented & locally tested** | None in logic | Config correctness in `BROKER_HMAC_KEYS_JSON` |
| Worker-proxied capability URLs + `FixedLengthStream` | `broker.ts:529-635,1047-1452` | Deno `Map` bucket (`broker_test.ts`) | **Implemented (mock-tested)** | Real `workerd` `< 128 MiB` RAM unproven (Deno RSS was `178–270 MiB`) | `workerd` / real-R2 load test |
| Native `R2Bucket` bindings (`BUCKET_MEDIA`, `BUCKET_DOCS`, `BUCKET_ID_SCANS`) | `wrangler.staging.example.toml` (template only) | None | **Proposed (template only)** | Real bucket names unconfirmed/unprovisioned | 3 private staging R2 buckets |
| Durable fail-closed audit sink | Interface `BrokerDeps.logAudit` only (`broker.ts:183,645,1036`) | Simulated outage mock (`broker_test.ts`) | **BLOCKED — not wired** | `console.log` is NOT durable | CF Queue + Postgres writer or Hyperdrive |
| Wired Worker entrypoint (`src/index.ts`) | `workers/r2-signing-broker/src/index.ts` | Returns `503 prototype_not_deployable` | **Intentionally fail-closed** | Cannot serve requests yet | All bindings + audit sink |
| Edge Function `BrokerStorageProvider` adapter | Not present in `supabase/functions/` | None | **Not implemented** | Direct `Deno.env` `R2_*` remains | Phase 6 integration PR |
| Remove static `R2_*` from Supabase `Deno.env` | Staging still has 5 `R2_*` media secrets | Names verified read-only | **Blocked (last step)** | Compromised peer could read `R2_*` | Broker cutover complete |

---

## 3. Staging Configuration Package Inventory

- **New template created:** [wrangler.staging.example.toml](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/wrangler.staging.example.toml) (NOT named `wrangler.toml`, cannot accidentally deploy).
- **Entry point:** `src/index.ts` (`compatibility_date = "2026-12-01"`, `workers_dev = false`, `ENVIRONMENT = "staging"`, `CORP_POLICY = "same-site"`, `ALLOW_PRIVATE_DOC_PDF = "false"`).
- **Verified staging `public.storage_providers` logical `bucket_key`s (read-only):**
  1. `private_media` (used by `portfolio` and `private_media` — 4 rows active on staging)
  2. `private_document` (used by `private_document` — 2 rows active on staging)
  3. `id_scan` (used by `id_scan` — 2 rows active on staging)
- **Cloudflare R2 bucket names (NOT verified or provisioned — placeholders from `wrangler.example.toml` verbatim):**
  - `BUCKET_MEDIA` → `REPLACE_ME_INFERNAL_MEDIA_STAGING`
  - `BUCKET_DOCS` → `REPLACE_ME_INFERNAL_DOCS_STAGING`
  - `BUCKET_ID_SCANS` → `REPLACE_ME_INFERNAL_ID_SCANS_STAGING`
- **Durable Object:** `NONCE_GUARD` → `NonceGuardDurableObject`, migration `tag = "v1"`, `new_sqlite_classes = ["NonceGuardDurableObject"]`.
- **Durable audit sink:** Commented placeholder `AUDIT_QUEUE` (`REPLACE_ME_INFERNAL_BROKER_AUDIT_STAGING`).
- **Required Wrangler secret names (values NEVER in Git):** `BROKER_HMAC_KEYS_JSON`, `CAPABILITY_SIGNING_SECRET` (`>= 32` bytes), `ALLOWED_ORIGINS`.
- **Resource limits & observability:** Cloudflare Workers 100 MiB body cap (Free/Pro), 128 MiB isolate RAM budget, CPU limit to measure in `workerd`; never log query strings (`?t=`), capability tokens, headers, or `objectKey`.
- **Rollback & recovery:** Keep `src/index.ts` fail-closed / redeploy previous Worker version; rotate `BROKER_HMAC_KEYS_JSON` / `CAPABILITY_SIGNING_SECRET` to invalidate tokens; retain Supabase `media-storage` static `R2_*` until post-cutover verification succeeds.

---

## 4. Phase 6 — Supabase Integration Preparation (Documentation ONLY — Zero Code Changes)

### Existing Edge Functions & Secret Namespaces
| Function | File | Env Namespace | Currently on Staging? |
|---|---|---|---|
| `media-storage` | `supabase/functions/media-storage/provider.ts` | `R2_*` (`private_media`) | Yes (`v4`, 5 `R2_*` secrets present) |
| `private-documents` | `supabase/functions/private-documents/registry.ts` | `R2_DOCS_*` (`private_document`) | Absent (deferred; `R2_DOCS_*` absent) |
| `id-scans` | `supabase/functions/id-scans/registry.ts` | `R2_ID_SCANS_*` (`id_scan`) | Absent (hard-blocked; `R2_ID_SCANS_*` absent) |

### Broker Request/Response Contract & Authorization Handoff
- Supabase Edge Functions remain the **sole user-auth & RBAC authority** (JWT validation, `users` role/org lookup, client/appointment ownership, quota lock, fail-closed Postgres audit).
- Edge Function calls `POST /v1/storage` signed with per-service HMAC key (`METHOD\nPATH\nTS\nNONCE\nKEY_ID\nSHA256(BODY)`), headers `x-broker-key-id`, `x-broker-timestamp`, `x-broker-nonce`, `x-broker-signature`.
- JSON body `{ operation, storageClass, organizationId, objectKey | sourceKey/destinationKey | prefix, contentType?, contentLengthBytes?, ttlSeconds?, ifMatchEtag?, ifNoneMatchStar?, startByte?, endByte?, responseContentDisposition?, responseCacheControl? }`.
- Response: `{ status: "ok", url?, expiresAt?, head?, dataBase64?, objects?, requestId }` or sanitized `{ error, code, requestId }`.
- **Future secret removal sequence (after cutover & verification):** (1) implement `BrokerStorageProvider` implementing `StorageProvider`, (2) add per-function `BROKER_URL` / `BROKER_KEY_ID` / `BROKER_HMAC_SECRET` to Edge Functions (keep `id-scans`/`private-documents` gated), (3) deploy & run real-R2 + Track E browser tests, (4) only after clean soak, remove static `R2_*` S3 keys from Supabase `Deno.env`.
- **Rollback strategy:** Retain static `R2_*` during staging cutover behind explicit env routing toggle so `media-storage` can roll back without data loss (`media_objects` keys remain identical!).
