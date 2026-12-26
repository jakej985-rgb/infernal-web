# Stage B2.62 — GAP 1: Organization & Storage-Class Provider Isolation

**Date:** 2026-12-26 (UTC)  
**Scope:** Local implementation in [broker_provider.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/shared/storage/broker_provider.ts) and tests in [broker_provider_test.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/shared/storage/broker_provider_test.ts). Active Edge Function callers intentionally untouched.

---

## 1. Root Cause & Fixes Implemented

1. **Payload override defect fixed:** In `BrokerStorageProvider.call()`, `...payload` previously came *after* `storageClass` and `organizationId` inside `JSON.stringify(...)`. Reordered so `operation`, `storageClass: this.storageClass`, and `organizationId: this.organizationId` are applied **last** and cannot be overwritten.
2. **Immutable frozen instances:** Constructor validates `storageClass` against `BROKER_STORAGE_CLASSES` (`portfolio`, `private_media`, `private_document`, `id_scan`), exposes `readonly boundOrganizationId` and `readonly boundStorageClass`, adds `assertScope(orgId, storageClass)` (throws `403 tenant_mismatch` / `storage_class_mismatch`), and calls `Object.freeze(this)`.
3. **Authorized per-request factory (`createAuthorizedBrokerStorageProvider`):**
   - Requires `authVerified === true` + non-empty `userId` (`401 unauthenticated_tenant_context`).
   - Rejects empty role and platform superuser roles (`su`, `platform_admin`, `super_admin`) (`403 role_forbidden`).
   - Requires `membershipVerified === true` (`403 membership_not_verified`).
   - Validates `organizationId` (`SAFE_ORG_ID`) and `storageClass` allowlist.
   - Rejects optional `requestedOrganizationId` / `requestedStorageClass` mismatch (`403 tenant_mismatch` / `storage_class_mismatch`).
   - Returns a fresh frozen instance per request — **zero shared mutable state across tenants**.
4. **Client-side prefix & range guards:** Added `assertSafePrefix(prefix)` in `listObjects` and integer/64-KiB bounds validation in `readRange` before issuing network requests.

## 2. Exact Trust Boundary (Where Auth Must Occur)

`JWT verification (auth.getUser)` → `DB users lookup (active, role, org_id)` → `DB entity ownership & quota/route resolution` → **construct `AuthorizedTenantContext`** → `createAuthorizedBrokerStorageProvider(context, config)`.

Authorization remains outside `BrokerStorageProvider`; the factory enforces fail-closed structural invariants only.

## 3. Classification
- **Implemented / Locally verified / Mock-tested:** Factory, payload ordering fix, `Object.freeze`, `assertScope`, prefix/range guards, and concurrent two-org isolation (`B2.16 GAP 1` test inside `131/131` Edge Function tests).
- **Not attempted / Requires separate authorization:** Wiring active callers (`media-storage`, `private-documents`, `id-scans`).
- **Hosted dependency:** Live multi-tenant staging JWT verification (Track E).
