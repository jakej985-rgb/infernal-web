# Stage B2.82 — V-12 Staging Resource Inventory

**Date:** 2026-12-26 (UTC)  
**Target Staging Project:** `infernal-web-preview` (`lciosyezfsmbyyxhbonn`, `us-east-2`, `ACTIVE_HEALTHY`, PostgreSQL `17.12.0.010`)  
**Production (`nmrnbwnyivxktbjukspu` / production R2):** NOT accessed, queried, enumerated, or modified.

---

## 1. Supabase Hosted Resources (Read-Only Verified)

| Resource | Status | Verified Detail |
|---|---|---|
| Project identity | **Verified** | `infernal-web-preview` (`lciosyezfsmbyyxhbonn`), `us-east-2`, `ACTIVE_HEALTHY`, PG `17.12.0.010` |
| Applied migrations | **Verified** | `35` applied (`00`, `12`–`20`, `20261223182753`, `21`–`44`); **Migration 45 NOT applied** |
| `public.broker_audit_logs` / `record_broker_audit_event` | **Verified absent** | `has_broker_audit_logs = 0`, `has_record_broker_audit_event = 0` |
| `pg_net` / `vault.secrets` | **Verified** | `pg_net 0.20.4`; `vault_secret_count = 2` (values not read) |
| Logical `storage_providers` routes | **Verified** | `portfolio → private_media`, `private_media → private_media`, `private_document → private_document`, `id_scan → id_scan` (all `cloudflare_r2`, `is_active: true`) |
| `broker-audit-writer` Edge Function | **`NOT DEPLOYED`** | Absent from 17 active staging functions |
| `private-documents` / `id-scans` | **`NOT DEPLOYED`** | Absent from 17 active staging functions |
| Active staging Edge Functions (`17`) | **Verified** | `auth-google` v4, `media-storage` v4, `send-email` v5, `sync-appointment` v5, `sync-contact` v5, `disconnect-integration` v5, `get-google-contacts` v5, `save-smtp-config` v5, `test-smtp-connection` v5, `sync-all-appointments` v5, `submit-shop-request` v5, `create-platform-admin` v5, `claim-shop-request` v6, `shop-user-auth-help` v3, `report-crash` v5, `update-recovery-password` v3, `platform-email` v2 |

## 2. Cloudflare Hosted Resources (Unverified — CLI / Credentials Unavailable)

- **`wrangler` CLI:** **`UNAVAILABLE`** locally; zero Cloudflare API credentials inspected.
- **R2 Buckets:** **`BLOCKED / UNVERIFIED`** — no approved final staging bucket names; placeholders remain `REPLACE_ME_INFERNAL_MEDIA_STAGING`, `REPLACE_ME_INFERNAL_DOCS_STAGING`, `REPLACE_ME_INFERNAL_ID_SCANS_STAGING`. Private/public status, `r2.dev`, custom domains, and account/location are **unverified** externally.
- **Durable Object `NONCE_GUARD` (`NonceGuardDurableObject`):** **`NOT PROVISIONED`** (unverified externally; local class + migration `tag = "v1"`, `new_sqlite_classes = ["NonceGuardDurableObject"]`, `compatibility_date = "2026-12-01"`, alarm GC, DO-local clock, and fail-closed `nonce_guard_unavailable` verified in source). Multi-POP behavior **not** verified.
- **Worker `infernal-r2-signing-broker-staging`:** **`NOT DEPLOYED`** (no active `wrangler.toml`; `default.fetch()` keeps `503 prototype_not_deployable` at `index.ts:193`).
