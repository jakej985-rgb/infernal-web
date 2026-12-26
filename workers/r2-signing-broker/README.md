# Cloudflare Worker R2 Capability-URL Broker (Local Prototype — NOT Deployed)

> **Status:** Local design + tested prototype (`workers/r2-signing-broker/`).
> **Deployment:** NOT deployed. Zero live credentials provisioned. Zero R2 buckets modified.
> **Fail-Closed Guard:** `src/index.ts` intentionally returns `503 prototype_not_deployable`.

## Preferred Architecture: Worker-Proxied Capability URLs + Native R2 Bindings

Using **Worker-proxied capability URLs backed by native `R2Bucket` bindings** eliminates static R2 S3 API access keys completely — both from Supabase project-wide `Deno.env` **and** from the Worker itself.

```text
Flutter App
   │  (Supabase JWT)
   ▼
Supabase Edge Functions (media-storage | private-documents | id-scans)
   │  - Authenticates caller JWT, enforces RBAC/org/client ownership
   │  - Writes fail-closed DB audit & locks quota
   │  - Holds ONLY a per-function HMAC key (NO R2 keys in Supabase Deno.env!)
   │  - Calls POST /v1/storage signed with METHOD\nPATH\nTS\nNONCE\nKEY_ID\nSHA256(BODY)
   ▼
Cloudflare Worker Capability Broker (native R2Bucket bindings + SQLite Durable Objects)
   │  Control plane (/v1/storage):
   │    - Validates exact 10-digit timestamp (60s skew), streaming <=16 KiB body limit
   │    - Constant-time HMAC verification + SQLite Durable Object single-use nonce
   │    - Mandatory per-(service, org, storageClass) Durable Object rate limiting
   │    - Hard callerService -> storageClass & operation allowlist
   │    - Strict org-scoped UUID keys for id_scan/private_document
   │    - Fail-closed broker audit for id_scan presign_put / presign_get / delete (503 if audit fails)
   │  Data plane (/v1/cap/put?t=..., /v1/cap/get?t=...):
   │    - Short-lived HMAC capability tokens (id_scan: 180s PUT / 60s GET; docs: 300s/120s)
   │    - Single-use jti consumption on PUT (prevents replay/overwrite)
   │    - Exact Content-Type match + bounded exact Content-Length verification
   │    - Strict CORS allowlist (never *)
   │    - Safe GET headers: no-store, private, max-age=0, nosniff, no-referrer, attachment
   ▼
Private Cloudflare R2 Buckets (bound natively via wrangler.toml; zero public domains)
  - BUCKET_MEDIA     (portfolio / private_media)
  - BUCKET_DOCS      (private_document)
  - BUCKET_ID_SCANS  (id_scan)
```

## Platform Limits & Production Caveats

1. **Request body size limit:** Cloudflare Workers Free/Pro plans cap HTTP request bodies at **100 MiB** (Business 200 MiB, Enterprise up to 500 MiB). Both **10 MiB ID scans** and **20 MiB private documents** fit under the request body cap.
2. **Isolate memory limit (128 MiB):**
   - `/v1/cap/put` now streams `req.body` through `FixedLengthStream(expectedLen)` on `workerd` (with an exact-length `TransformStream` fallback in non-`workerd` Deno unit tests) directly into `R2Bucket.put(..., { onlyIf: { etagDoesNotMatch: "*" } })` with zero full-body merging in `broker.ts`.
   - **Important:** Deno fake-bucket benchmarks hold objects inside an in-process `Map`, so their RSS does **not** prove Cloudflare Worker 128 MiB memory compliance. You must load-test concurrent 10–20 MiB uploads in `workerd` / real staging.
3. **CORP header & custom domain:**
   - Default `Cross-Origin-Resource-Policy` is `same-site`. Host the Worker on a same-site custom domain (e.g. `storage.<app-domain>`) or explicitly opt into `corpPolicy: "cross-origin"` only with strict CORS allowlisting.
4. **PDF policy:**
   - `private_document` PDF uploads remain disabled by default (`allowPrivateDocPdf = false`) to match the `private-documents` Edge Function.
5. **CPU execution time:** HMAC verification and streaming pass-through are lightweight, though Free tier 10 ms CPU limits must be measured in `workerd`.
6. **Replay resistance across Worker locations:**
   - Implemented in `src/durable_objects.ts` (`NonceGuardDurableObject` backed by SQLite `new_sqlite_classes` with strict RPC input type validation, DO-local `Date.now()`, and `alarm()` GC).
   - Workers KV MUST NOT be used for nonce replay protection because KV is eventually consistent.
7. **Durable audit strategy (Blocker before production ID scans):**
   - Control-plane **and** data-plane (`/v1/cap/put`, `/v1/cap/get`) `id_scan` operations fail closed with `503 audit_unavailable` if `logAudit` fails or is missing.
   - `console.log` is not a durable fail-closed audit store. Before storing live ID scans, bind a durable audit sink (Cloudflare Queue with confirmed ack + Postgres writer, or Hyperdrive + direct append-only `INSERT` into `broker_audit_logs`) returning `false` on write failure.
8. **Remaining blocker in `src/index.ts`:**
   - `src/index.ts` keeps its `503 prototype_not_deployable` guard until Wrangler bindings (`NONCE_GUARD`, `BUCKET_MEDIA`, `BUCKET_DOCS`, `BUCKET_ID_SCANS`), `workerd`/real-R2 streaming verification, and the durable audit sink are wired and staging-tested.

## Readiness Checklist Before Hosted Staging

- [ ] Provision three private R2 buckets (no `r2.dev`, no custom domain, no CDN).
- [ ] Bind `NonceGuardDurableObject` (`new_sqlite_classes`), `BUCKET_MEDIA`, `BUCKET_DOCS`, `BUCKET_ID_SCANS`.
- [ ] Run `workerd` load tests: 5 concurrent 20 MiB uploads through `FixedLengthStream` confirming flat isolate RAM (< 128 MiB).
- [ ] Run real-R2 tests: `get(..., { onlyIf: { etagMatches } })` precondition mismatch returning `R2Object` without `.body`, and `put(..., { onlyIf: { etagDoesNotMatch: "*" } })` conflict rejection.
- [ ] Run multi-POP Durable Object replay & alarm cleanup tests.
- [ ] Wire durable fail-closed audit sink (`broker_audit_logs`) and verify simulated sink outage returns `503` on control and data planes.
- [ ] Provision distinct `BROKER_HMAC_KEYS_JSON` secrets (one key per Edge Function) and `CAPABILITY_SIGNING_SECRET` (>= 32 bytes) in Wrangler secrets only.
- [ ] Remove static R2 S3 credentials from Supabase Edge Function `Deno.env` once cutover completes.
- [ ] Run real-browser Chrome upload/download tests without `--disable-web-security` against explicit staging `ALLOWED_ORIGINS`.

## Local Verification

```bash
deno check --no-lock --config workers/r2-signing-broker/deno.json workers/r2-signing-broker/src/index.ts
deno test --no-lock --config workers/r2-signing-broker/deno.json workers/r2-signing-broker/src/broker_test.ts
```
