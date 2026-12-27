# Stage B2.50 — V-12 Worker Entrypoint Wiring

**Date:** 2026-12-26 (UTC)  
**Worktree / Branch / HEAD:** `/home/m3tal/apps/infernal-web-private-docs` / `feature/private-documents-id-scans` / `f592badf497b135b7b7fd68d2b94b767c3809472`  
**Scope:** Local-only implementation ([index.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/index.ts)); **zero Cloudflare deployment**.

---

## 1. Entrypoint Architecture

`workers/r2-signing-broker/src/index.ts` now separates the **deploy-time safety guard** from the **wired, locally testable Worker request path**:

1. **`createWorkerFetch(options)` (exported, `index.ts:100-155`):**
   - Validates `BROKER_HMAC_KEYS_JSON` via `validateCallerServiceConfigs`, `CAPABILITY_SIGNING_SECRET` (`>= 32` chars), and `ALLOWED_ORIGINS` (non-empty, wildcard-free, HTTPS-only except `localhost`/`127.0.0.1`) → otherwise returns `503 broker_unconfigured`.
   - Validates native R2 bindings `BUCKET_MEDIA`, `BUCKET_DOCS`, and `BUCKET_ID_SCANS` → otherwise returns `503 missing_r2_binding`.
   - Validates Durable Object binding `NONCE_GUARD` → otherwise returns `503 missing_do_binding`.
   - Resolves an `AuditSink` from `options.auditSink` (or `QueueAuditSink` **only** when `options.allowQueueAuditOnly === true`; defaults to `false`) → otherwise returns `503 missing_audit_sink`.
   - Exposes metadata-free `GET /healthz` returning `200 { "status": "ok" }` with `Cache-Control: no-store`, `X-Content-Type-Options: nosniff`, and `Referrer-Policy: no-referrer` **only after** all binding, secret, and audit-sink checks pass.
   - Wires `DurableObjectNonceStore(env.NONCE_GUARD)`, `DurableObjectRateLimiter(env.NONCE_GUARD)`, `createLogAuditAdapter(auditSink, { requireDurable: options.allowQueueAuditOnly !== true })`, `CORP_POLICY` (`"same-site"` default unless explicitly `"cross-origin"`), and `ALLOW_PRIVATE_DOC_PDF` (`false` default unless `"true"`) into `createR2CapabilityBroker(...)`.
2. **Default `export default { fetch }` (`index.ts:157-174`):**
   - **Intentionally retained fail-closed.** Returns `503 broker_unconfigured` if secrets are absent/short, and `503 prototype_not_deployable` otherwise.
   - `scripts/v12-broker-preflight.mjs` therefore continues to refuse deploy-ready promotion (`EXIT_CODE=1`, `entrypoint_wired` check fails closed).

## 2. Verification & Limitations

- Verified by `deno check` (`WORKER_CHECK_EXIT=0`) and `broker_test.ts` (`16 passed | 0 failed`), including `B2.14: createWorkerFetch checks bindings/secrets/audit sink and serves signed request via DO + R2 mocks` (missing R2 → `503`, missing DO → `503`, missing audit sink → `503`, `/healthz` → `200 { status: "ok" }`, signed `head` → `200` through DO mock + R2 mock + `InMemoryDurableAuditSink`, oversized control payload → `413`).
- **Still blocked by hosted infra:** Default `fetch()` cannot be switched to `createWorkerFetch()` until real staging R2 buckets, `NonceGuardDurableObject` (`new_sqlite_classes`), Wrangler secrets, and a real durable audit sink are provisioned and separately authorized. Cloudflare `workerd` runtime behavior and `128 MiB` isolate memory remain untested locally.
