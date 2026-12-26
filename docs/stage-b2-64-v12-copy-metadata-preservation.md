# Stage B2.64 — GAP 3: Copy Metadata Preservation

**Date:** 2026-12-26 (UTC)  
**Scope:** Local implementation in [broker_provider.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/shared/storage/broker_provider.ts), [broker.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/broker.ts), [broker_provider_test.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/shared/storage/broker_provider_test.ts), and [broker_compat_test.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/broker_compat_test.ts).

---

## 1. Implementation

- Extended `BrokerRequestBody` and `BrokerStorageAdapter.copy` input with optional `cacheControl?: string` and `contentDisposition?: string`.
- **Client & broker defense-in-depth validation:**
  - `cacheControl`: optional (`undefined` omitted, never blank `""`), max `128` chars, `/^[A-Za-z0-9,= _-]+$/`, no CR/LF/NUL. For `id_scan`/`private_document`, rejects `public`, `s-maxage`, `immutable`, and (broker-side) `max-age > 0` (`400 invalid_metadata`).
  - `contentDisposition`: optional, max `160` chars, no CR/LF/NUL, strictly `"attachment"` or `attachment; filename="[A-Za-z0-9._ -]{1,120}"` (`inline` rejected with `400 invalid_metadata`).
- **`adapter.copy` metadata propagation:** Copies validated `cacheControl`/`contentDisposition` into R2 `httpMetadata`; when omitted in the request, preserves existing non-empty `src.httpMetadata?.cacheControl` / `src.httpMetadata?.contentDisposition` without overwriting with empty values.
- **Tenant scope preserved:** Cross-tenant copy attempts remain denied (`403 invalid_object_key`) prior to `prepareAudit()` and storage execution.

## 2. S3-Compatible vs. Cloudflare R2 Metadata Differences (Documented)

- **S3 (`S3CompatibleStorageProvider`):** Uses `x-amz-metadata-directive: REPLACE` when overriding `content-type`, which replaces **all** metadata headers unless explicitly re-sent.
- **Cloudflare R2 (`bucket.put` in Worker):** Creates the destination object from `src.body` with explicit `httpMetadata`; omitted `cacheControl`/`contentDisposition` inherit from `src.httpMetadata` in `adapter.copy` (if present), matching safer non-destructive preservation. Note that `cap_get` also enforces `no-store, private, max-age=0` and `attachment` on response headers for `id_scan`/`private_document`.

## 3. Classification
- **Implemented / Mock-tested:** Both supplied, `cacheControl` only, `contentDisposition` only, neither supplied, invalid `public`/`inline` (`400`), cross-tenant copy (`403`), and audit denial (`B2.16 GAP 3` in both `broker_provider_test.ts` and `broker_compat_test.ts`).
- **Hosted dependency:** Real Cloudflare R2 `httpMetadata` persistence verified on staging.
- **Not attempted:** Active Edge Function caller edits.
