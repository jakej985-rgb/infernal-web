# Stage B2.59 — `BrokerStorageProvider` Integration Contract

**Date:** 2026-12-26 (UTC)  
**Scope:** Read-only compatibility audit of [broker_provider.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/shared/storage/broker_provider.ts) against `media-storage`, `private-documents`, `id-scans`, and `broker.ts`. **Active callers and `R2_*` credentials intentionally untouched.**

---

## 1. Compatibility Matrix (Verified Against Source)

| Dimension | `media-storage` | `private-documents` | `id-scans` | `BrokerStorageProvider` / `broker.ts` | Status |
|---|---|---|---|---|---|
| Object key format | `shops/{org}/...` & `.staging/` | `docs/{org}/{uuid}` & `staging/{org}/{uuid}` | `o/{org}/{uuid}` & `staging/{org}/{uuid}` | Exact match (`broker.ts:377-407`) | **Match** |
| Max size / TTLs | `15 MiB`, `300s`/`300s` | `20 MiB`, `300s`/`120s` | `10 MiB`, `180s`/`60s` | Exact match (`broker.ts:219-231`) | **Match** |
| MIME / PDF default | `image/webp` | JPEG/PNG/WebP (`PDF` off) | JPEG/PNG/WebP (`PDF` never) | Exact match (`broker.ts:233-249`) | **Match** |
| Operations used | All 7 (`createUploadUrl`, `createDownloadUrl`, `headObject`, `readPrefix`, `copyObject`, `deleteObject`, `listObjects`) | All except `listObjects` | All except `listObjects` | All 7 mapped in `BrokerStorageProvider` | **Match** |
| **Per-request tenant scoping** | Multi-org + 2 classes (`portfolio`, `private_media`) | Multi-org (`private_document`) | Multi-org (`id_scan`) | Adapter binds single `(organizationId, storageClass)` at construction | **GAP 1 — fix at cutover** |
| **Precondition error codes** | Branches on `read_precondition_failed` & `copy_precondition_failed` (`handler.ts:690,720`) → `409` | Branches on `read_precondition_failed` (`handler.ts:355`) → `409` | Branches on precondition codes → `409` | `broker.ts:1036-1038` collapses both thrown errors into `502 storage_error` | **GAP 2 — fix before cutover** |
| **`copyObject` metadata options** | Passes `cacheControl: "no-store, private, max-age=0"` | Passes `cacheControl` + `contentDisposition: "attachment"` | Passes `cacheControl` + `contentDisposition` | `broker_provider.ts:326-332` & `broker.ts:984-991,1160-1163` drop both fields (though `cap_put`/`cap_get` enforce headers) | **GAP 3 — align before cutover** |
| **`listObjects` pagination** | `reconcile` calls `listObjects("shops/{org}/")` (`handler.ts:1330`) | Not called | Not called | `broker.ts:1169` calls `.list({ prefix, limit: 1000 })` with **no pagination** (`truncated`/`cursor`) | **GAP 4 — fix before `media-storage` cutover** |

*(Also minor: `BrokerStorageProvider.listObjects` delegates prefix validation to the broker rather than validating locally; `readRange` delegates range-bound validation to the broker.)*

---

## 2. Full 14-Point Integration Contract

1. **Authentication (Edge Function → Broker):** Per-service HMAC-SHA256 key (`BROKER_HMAC_KEY_ID`, `BROKER_HMAC_SECRET >= 32`) scoped in broker `BROKER_HMAC_KEYS_JSON` to exact `allowedStorageClasses` and `allowedOperations` (e.g., `media-storage` can **never** touch `id_scan` or `private_document`; `private-documents` can **never** touch `id_scan`).
2. **HMAC Signing & Timestamps:** Canonical string `POST\n/v1/storage\n<unix_10digit_ts>\n<nonce_16_128>\n<keyId>\n<sha256_raw_body>`; `60s` max skew; headers `x-broker-key-id`, `x-broker-timestamp`, `x-broker-nonce`, `x-broker-signature`.
3. **Organization Identity & Tenant Authorization:** Edge Functions remain sole JWT/RBAC/DB authority (`users.org_id`, role checks, client/appointment ownership, quota lock, fail-closed Postgres audit). Cutover factory **must** instantiate `BrokerStorageProvider` per-request using the DB-verified `organizationId` and route-verified `storageClass` (closing GAP 1).
4. **Storage-Class Selection:** Server-derived strictly from `storage_providers` / `resolveProviderForNewUpload` / `resolveProviderForExistingObject` (never from client payload).
5. **Operation Mapping:** `createUploadUrl → presign_put`, `createDownloadUrl → presign_get`, `headObject → head`, `readRange`/`readPrefix → read_range` (`<= 64 KiB`), `copyObject → copy`, `deleteObject → delete`, `listObjects → list_prefix`.
6. **Request & Response Schemas:** JSON `{ operation, storageClass, organizationId, ... }` (`<= 16 KiB`) → `{ status: "ok", url?, expiresAt?, head?, dataBase64?, objects?, requestId }` or sanitized `{ error, code, requestId }`.
7. **Signed URL Expiry:** `BrokerStorageProvider.validateSignedUrl` enforces `url` non-empty and `Date.parse(expiresAt) > now` (`502 invalid_broker_url` otherwise). Broker clamps TTLs (`id_scan` `180s/60s`, `private_document` `300s/120s`, media `300s/300s`).
8. **Error Mapping:** Non-2xx returns `StorageProviderError(redactedMessage, status, code)`. **Pre-cutover requirement:** fix GAP 2 so broker maps `read_precondition_failed` / `copy_precondition_failed` to HTTP `409` with matching `code` values.
9. **Idempotency:** Edge Functions send unique nonces per control call; `presign_put` capability URLs carry single-use `jti`; Postgres upload session `idempotency_key` governs reservation retries.
10. **Retry Policy:** `BrokerStorageProvider` retries **only** `head`, `read_range`, and `list_prefix` **once** on `502`/`503`/network errors. Zero retries on `presign_put`, `presign_get`, `copy`, or `delete`.
11. **Correlation IDs:** Broker generates `requestId` (`UUID`) returned in JSON and embedded in deterministic audit `eventId` (`${requestId}:${phase}:${operation}`). Edge Function logs should correlate its `requestId` with broker `requestId` (without logging URLs/keys).
12. **Audit Linkage:** Edge Function retains authoritative user/RBAC/quota Postgres audit; broker records service/storage-class/op/phase audit via durable writer (`B2.56`). Zero `objectKey` values leave the control plane into broker audit rows.
13. **Broker Outage Behavior (Zero Silent Fallback):** Network or broker failure throws `StorageProviderError(503, "broker_unreachable")` or broker status. `BrokerStorageProvider` contains **zero** imports of `S3CompatibleStorageProvider`, zero `Deno.env` reads, and **cannot silently fall back** to direct R2 credentials.
14. **Direct `R2_*` Credential Removal:** Retain staging `R2_*` only during Stage D/E rollback window (explicit env toggle, **never** automatic fallback on broker failure). Remove static `R2_*` from Supabase `Deno.env` only in Stage F after soak verification completes.
