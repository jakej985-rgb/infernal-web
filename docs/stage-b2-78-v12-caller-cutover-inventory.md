# Stage B2.78 — V-12 Active Caller & Cutover Inventory

**Date:** 2026-12-26 (UTC)  
**Scope:** Read-only audit across `supabase/functions/` and `app/lib/`. **Zero active callers modified; zero `R2_*` credentials removed.**

---

## 1. Direct `S3CompatibleStorageProvider` / `R2_*` Callers (Cutover Required)

| Function | File(s) | Current Env Namespace | Cutover Target | Notes |
|---|---|---|---|---|
| `media-storage` | `supabase/functions/media-storage/provider.ts:54-69`, `index.ts:75` | `R2_*` (`private_media`, serves `portfolio` + `private_media`) | `createAuthorizedBrokerStorageProvider` per-request/per-`(orgId, storageClass)` | Currently deployed `v4` on staging; **cut over first** (Stage D1). `listObjects` uses paginated `list_prefix`. |
| `private-documents` | `supabase/functions/private-documents/registry.ts:13-24`, `index.ts:77` | `R2_DOCS_*` (`private_document`) | `createAuthorizedBrokerStorageProvider` per-request | Absent from staging (deferred); PDF stays off; **cut over second** (Stage D2). |
| `id-scans` | `supabase/functions/id-scans/registry.ts:14-25`, `index.ts:76` | `R2_ID_SCANS_*` (`id_scan`) | `createAuthorizedBrokerStorageProvider` per-request | Absent from staging (hard-blocked on V-12); **cut over last** (Stage D3). |
| Shared S3 lib | `supabase/functions/shared/storage/provider.ts:116,198` | Parameterized prefix | Retain only for rollback window / future non-R2 providers | Zero direct `Deno.env` reads. |

*(Audit-bypass risk note: While `media-storage`, `private-documents`, and `id-scans` enforce Postgres fail-closed audits in their own handlers, any peer Edge Function holding project-wide `Deno.env` `R2_*` secrets could theoretically bypass the Worker broker and Postgres audit until Stage F removes static `R2_*` secrets!)*

## 2. Flutter Client Callers (Zero Changes Needed for Broker Cutover)

- `app/lib/features/media/data/media_edge_api.dart:24` & `app/lib/features/admin/data/storage_admin_providers.dart:650` → invoke Edge Function `'media-storage'`.
- `app/lib/features/private_documents/data/private_documents_api.dart:23` → invokes `'private-documents'`.
- `app/lib/features/id_scans/data/id_scans_api.dart:25` → invokes `'id-scans'` (`'list-id-scans'` on line 82 is an action parameter inside the `'id-scans'` call).
- **Zero** direct R2 URLs, S3 credentials, `BrokerStorageProvider`, or `broker-audit-writer` references exist in `app/lib/`.

## 3. Conditions Required Before Removing `R2_*` Secrets (Stage F)
1. Broker deployed and passed all 16+ hosted staging tests (B2.80).
2. `media-storage` cut over via explicit env toggle (no silent fallback) and passed Track E + reconcile.
3. Clean staging soak window completed with rollback window closed.
4. Confirm `R2_DOCS_*` and `R2_ID_SCANS_*` are never created in Supabase `Deno.env`.
5. Separate operator approval for staging secret deletion (`R2_*`).
