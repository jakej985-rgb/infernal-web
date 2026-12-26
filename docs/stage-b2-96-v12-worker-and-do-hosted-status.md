# Stage B2.96 — V-12 Worker, Durable Object & Secret Hosted Status (B2.19C Live Read-Only)

**Date:** 2026-12-26 (UTC)  
**Account:** `Jakej985@gmail.com's Account` (`ed2576400ca84224f92d2ef3fbea5a19`)

---

## 1. Worker Inventory
- **Target name:** `infernal-r2-signing-broker-staging`
- **Hosted status:** **`VERIFIED_ABSENT`** — `wrangler deployments list --name infernal-r2-signing-broker-staging` returned API code `10007` (`This Worker does not exist on your account.`).
- **Local state:** No active `wrangler.toml`; `default.fetch()` retains `503 prototype_not_deployable` (`workers/r2-signing-broker/src/index.ts:193`).

## 2. Durable Object Inventory
- **Binding / Class / Storage:** `NONCE_GUARD` → `NonceGuardDurableObject` (SQLite-backed, migration `tag = "v1"`, `new_sqlite_classes = ["NonceGuardDurableObject"]`).
- **Hosted status:** **`VERIFIED_ABSENT`** on `infernal-r2-signing-broker-staging` (Worker does not exist; no unrelated account Workers/DOs were enumerated).
- **Local state:** Declared in `durable_objects.ts`, re-exported in `index.ts:32`, declared in `wrangler.staging.example.toml`. Multi-POP behavior remains **unverified**.

## 3. Secret Status (Names Only — Zero Values or Digests)
`wrangler secret list --name infernal-r2-signing-broker-staging` returned `Worker "infernal-r2-signing-broker-staging" not found.`
| Name | Hosted Status on Target Worker |
|---|---|
| `BROKER_HMAC_KEYS_JSON` | **`VERIFIED_ABSENT`** |
| `CAPABILITY_SIGNING_SECRET` | **`VERIFIED_ABSENT`** |
| `ALLOWED_ORIGINS` | **`VERIFIED_ABSENT`** |
| `AUDIT_WRITER_URL` | **`VERIFIED_ABSENT`** |
| `AUDIT_WRITER_AUTH_TOKEN` | **`VERIFIED_ABSENT`** |

## 4. Configuration Discrepancies (Hosted vs `wrangler.staging.example.toml`)
- `BUCKET_MEDIA` template still says `REPLACE_ME_INFERNAL_MEDIA_STAGING`, while live **`infernal-media-staging`** exists (`ENAM`, private, `4` objects / `129 kB`).
- `infernal-media-staging` lacks a `.staging/` lifecycle cleanup rule (only default 7-day multipart abort exists).
- `BUCKET_DOCS` and `BUCKET_ID_SCANS` staging buckets do not yet exist and lack approved final names.
- Note `infernal-media-staging` CORS includes `http://localhost:3000` (acceptable for local dev testing; Worker `ALLOWED_ORIGINS` enforces explicit HTTPS origins in `v12-broker-preflight.mjs`).
