# Stage B2.76 — V-12 Staging Activation Dependency Graph

**Date:** 2026-12-26 (UTC)  
**Target:** Future staging environment only (`infernal-web-preview` / Cloudflare staging — **NOT provisioned or deployed**).

---

```mermaid
flowchart TD
  M45["1. Apply Migration 45 (broker_audit_logs)"] --> WFN["2. Deploy broker-audit-writer (verify_jwt=false)"]
  TOK["3. Provision BROKER_AUDIT_WRITER_TOKEN (CSPRNG >=32B)"] --> WFN
  WFN --> VER["Verify writer 201/200/409/401/400"]
  R2["4. Create 3 private staging R2 buckets"] --> WCFG["6. Create staging wrangler.toml"]
  DO["5. NONCE_GUARD SQLite DO migration (v1)"] --> WCFG
  TOK --> WSEC["7. Provision Worker secrets (HMAC, cap, origins, writer token)"]
  WCFG --> WSEC
  VER --> AUD["8. Enable HttpDurableAuditSink in Worker env"]
  WSEC --> AUD
  AUD --> ACT["9. Switch default.fetch() away from 503 prototype_not_deployable"]
  ACT --> HOST["Run hosted workerd/R2/multi-POP/CORS/outage tests"]
  HOST --> CUT["10. Migrate callers one by one (media -> docs -> id-scans)"]
  CUT --> REM["11. Remove staging R2_* static secrets (Stage F)"]
```

| # | Dependency | Status | Gate / Blocker |
|---:|---|---|---|
| 1 | Migration 45 (`45_broker_audit_logs.sql`) | **Locally complete (Real PG 17.12 verified)** | Awaiting explicit authorization to apply to staging |
| 2 | `broker-audit-writer` Edge Function | **Locally complete (`verify_jwt=false` doc complete)** | Awaiting Migration 45 + staging deploy auth |
| 3 | `BROKER_AUDIT_WRITER_TOKEN` (dedicated CSPRNG `>= 32B`) | **Documentation complete** | Awaiting external secret provisioning |
| 4 | 3 private staging R2 buckets (`MEDIA`, `DOCS`, `ID_SCANS`) | **Documentation complete (placeholders)** | Awaiting external Cloudflare provisioning |
| 5 | `NONCE_GUARD` SQLite DO + migration `v1` | **Locally complete (mock-tested)** | Awaiting Cloudflare staging deploy |
| 6 | Staging `wrangler.toml` (no prod IDs, `workers_dev=false`) | **Documentation complete** | Awaiting steps 4–5 + operator `CF_ACCOUNT_ID` |
| 7 | Worker secrets (`BROKER_HMAC_KEYS_JSON`, `CAPABILITY_SIGNING_SECRET`, `ALLOWED_ORIGINS`, `AUDIT_WRITER_AUTH_TOKEN`) | **Documentation complete** | Awaiting step 3 & step 6 |
| 8 | `HttpDurableAuditSink` wired via `BrokerEnv` | **Locally complete (B2.18 `index.ts`)** | Awaiting steps 2, 3, 7 |
| 9 | Replace `default.fetch()` `503 prototype_not_deployable` | **Blocked intentionally** | MUST NOT happen until steps 1–8 verified |
| 10 | Caller migration (`media-storage` → `private-documents` → `id-scans`) | **Locally ready (`BrokerStorageProvider`)** | Blocked by step 9 + hosted tests + Track E JWTs |
| 11 | Remove staging static `R2_*` credentials | **Blocked** | Blocked by step 10 + clean soak window |
