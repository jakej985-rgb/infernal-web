# Stage B2.95 — V-12 R2 Bucket Inventory (B2.19C Live Read-Only)

**Date:** 2026-12-26 (UTC)  
**Account:** `Jakej985@gmail.com's Account` (`ed2576400ca84224f92d2ef3fbea5a19`) — shared account; `infernal-media` seen in name listing only and **NOT inspected**.

---

## 1. Staging Bucket Inventory

| Logical Class | Binding | Template Placeholder | Live Staging Bucket | Status |
|---|---|---|---|---|
| `portfolio` / `private_media` | `BUCKET_MEDIA` | `REPLACE_ME_INFERNAL_MEDIA_STAGING` | **`infernal-media-staging`** | **`VERIFIED_PRESENT`** *(confirm binding approval)* |
| `private_document` | `BUCKET_DOCS` | `REPLACE_ME_INFERNAL_DOCS_STAGING` | None exists | **`VERIFIED_ABSENT`** / **`BLOCKED_BY_APPROVED_RESOURCE_NAMES`** |
| `id_scan` | `BUCKET_ID_SCANS` | `REPLACE_ME_INFERNAL_ID_SCANS_STAGING` | None exists | **`VERIFIED_ABSENT`** / **`BLOCKED_BY_APPROVED_RESOURCE_NAMES`** |

## 2. Read-Only Metadata: `infernal-media-staging`
- **Created:** `2026-12-24T23:21:56.500Z`
- **Location / Storage class:** `ENAM` / `Standard`
- **Object count / size:** `4` objects, `129 kB` *(consistent with staging C1/C2 originals + thumbnails totaling `128,646` bytes — zero objects listed or downloaded)*
- **`r2.dev` public URL:** **Disabled** (`Public access via the r2.dev URL is disabled.`)
- **Custom domains:** **None**
- **CORS:** `allowed_origins`: `https://infernal-2emoenn9q-m3tal-creates.vercel.app`, `https://infernal-web-git-nightly-m3tal-creates.vercel.app`, `http://localhost:3000`, `https://infernal-8rsriq0pq-m3tal-creates.vercel.app`; `methods`: `PUT, GET, HEAD`; `allowed_headers`: `Content-Type`; `exposed_headers`: `ETag`; `max_age_seconds`: `3600` (zero wildcards).
- **Lifecycle:** `Default Multipart Abort Rule` only (7 days) — **gap noted:** no `.staging/` object expiration rule configured yet.

*(Note: `wrangler.staging.example.toml` was intentionally left untouched until final names for all 3 staging buckets — e.g., `infernal-media-staging`, plus approved `docs` and `id-scans` names — are explicitly confirmed.)*
