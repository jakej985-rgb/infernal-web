# Stage B2.86 — Staging Identity & Migration 45 Preflight

**Date:** 2026-12-26 (UTC)  
**Mode:** Strictly read-only. Production (`nmrnbwnyivxktbjukspu`) **never** queried or enumerated.

---

## 1. Staging Project Identity (Read-Only Verified)
- **Project name:** `infernal-web-preview`
- **Project ref:** `lciosyezfsmbyyxhbonn`
- **Region:** `us-east-2`
- **Status:** `ACTIVE_HEALTHY`
- **Database engine / version:** PostgreSQL `17.12.0.010` (`PostgreSQL 17.12 on aarch64-unknown-linux-gnu`)
- **Environment classification:** Non-production staging (`infernal-web-preview`)
- **Verified read-only state:** `pg_net = 0.20.4`, `vault.secrets = 2` (names/values not read), `storage_providers` active routes match `portfolio`/`private_media` → `private_media`, `private_document` → `private_document`, `id_scan` → `id_scan`.

## 2. Migration 45 Preflight Status
- **Status:** **`MIGRATION_45_PENDING_STAGING_AUTHORIZATION`**
- **Remote applied migrations:** **`35`** (`00`, `12`–`20`, `20261223182753`, `21`–`44`) — zero out-of-order/duplicate versions; exact match to local `00`–`44`.
- **Remote objects check:** `has_broker_audit_logs = 0`, `has_record_broker_audit_event = 0`.
- **Local migration count:** **`36`** (`00`–`45` + `20261223182753` mirror).
- **Local `45_broker_audit_logs.sql` SHA-256:** `52a6b42bb8642e0d7979ce5c46b04a6096d276f5d1a148c2bb0a8424ee4a04e4` (**64 hex chars**; note B2.19A prompt text again had 63 chars omitting trailing `4`).
- **Prepared future command (NOT executed):**
  `npx --no-install supabase db push --dry-run --remote=lciosyezfsmbyyxhbonn` (must show `45_broker_audit_logs.sql` only, `seeds: []`, `roles: []`).

## 3. `broker-audit-writer` Function Preflight Status
- **Hosted status:** **`NOT DEPLOYED`** (verified via `list_edge_functions` on `lciosyezfsmbyyxhbonn`: 17 active functions, `broker-audit-writer` absent).
- **Local readiness:** Source present (`handler.ts`, `index.ts`, `handler_test.ts`), `deno check` passed (`21/21`), `deno test` passed (`133/133`), `verify_jwt=false` deploy requirement documented, dedicated `BROKER_AUDIT_WRITER_TOKEN >= 32B`, HTTPS required, strict schema/hash checks, zero token/URL logging.
