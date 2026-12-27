# Stage B2.48 — Phase 8: V-12 Future External Operations Authorization Manifest

**Date:** 2026-12-26 (UTC)  
**Authorization State:** **NONE of the operations below are authorized by Stage B2.13.** Every row requires separate explicit operator approval.

---

## 1. External Operations Manifest (Staging Only)

| # | Operation | Environment | Verified Resource Identifiers | Current State | Approval Required |
|---:|---|---|---|---|---|
| 1 | **Create 3 private R2 buckets** (no `r2.dev`, no public domain, no CDN) | Staging only | Logical `bucket_key`s: `private_media`, `private_document`, `id_scan`. Placeholders: `REPLACE_ME_INFERNAL_MEDIA_STAGING`, `REPLACE_ME_INFERNAL_DOCS_STAGING`, `REPLACE_ME_INFERNAL_ID_SCANS_STAGING` *(actual bucket names NOT yet decided or verified)* | Not created | Separate approval required |
| 2 | **Create Worker** (`workers_dev = false`) | Staging only | Candidate template name: `infernal-r2-signing-broker-staging` (from `wrangler.staging.example.toml`) | Not created | Separate approval required |
| 3 | **Configure Durable Object** (`new_sqlite_classes`, migration `v1`) | Staging only | Binding `NONCE_GUARD`, class `NonceGuardDurableObject` | Not created | Separate approval required |
| 4 | **Provision encrypted Wrangler secrets + durable audit sink** | Staging only | Secrets: `BROKER_HMAC_KEYS_JSON`, `CAPABILITY_SIGNING_SECRET`, `ALLOWED_ORIGINS`. Audit queue placeholder: `REPLACE_ME_INFERNAL_BROKER_AUDIT_STAGING` (or Hyperdrive target) | Not provisioned | Separate approval required |
| 5 | **Deploy Worker** (only after removing `503` guard & passing `scripts/v12-broker-preflight.mjs` + `workerd`/real-R2 tests) | Staging only | `infernal-r2-signing-broker-staging` | Blocked (`503` guard) | Separate approval required |
| 6 | **Modify Supabase Edge Functions** (`BrokerStorageProvider` adapter + broker URL/HMAC env vars; keep `id-scans`/`private-documents` gated) | Staging only (`lciosyezfsmbyyxhbonn`) | `media-storage` (`v4`), `private-documents` (absent), `id-scans` (absent) | Not implemented | Separate approval required |
| 7 | **Remove old static R2 credentials** (only after cutover & soak verification) | Staging only (`lciosyezfsmbyyxhbonn`) | `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_BUCKET_NAME`, `R2_ENDPOINT` | Present (in use by `media-storage` v4) | Separate approval required |

---

## 2. Independent Blockers Preserved Untouched (Phase 9)

1. **`pg_net 0.20.4` approval gate & Supabase Support execution** (B2.10 stopped at Phase B; zero `GRANT`/`REVOKE`/`ALTER EXTENSION` executed).
2. **Track C/E operator-supplied short-lived staging JWTs** (`BLOCKED — NO SAFE STAGING SESSIONS`).
3. **Track D approved SMTP sandbox & test inbox** (`BLOCKED — approved SMTP sandbox unavailable`).
4. **Google OAuth non-production credentials, Flutter Step 1 caller, and `--no-verify-jwt` deploy** (`auth-google` remains stale `v4` / deferred).
5. **Production (`nmrnbwnyivxktbjukspu` / production R2)** — strictly out of scope.
