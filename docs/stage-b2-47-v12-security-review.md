# Stage B2.47 — Phases 5 & 7: V-12 Security Review & Hosted Test Package

**Date:** 2026-12-26 (UTC)  
**Scope:** Line-by-line audit of `workers/r2-signing-broker/src/{broker.ts,durable_objects.ts,index.ts}` (1,842 lines total) + `broker_test.ts`.

---

## 1. Mandatory Fail-Closed Requirements Audit (Phase 5)

| Control | Implementation Evidence | Status |
|---|---|---|
| Missing HMAC config rejects requests | `index.ts:30-48` returns `503 broker_unconfigured` | **PASS** |
| Invalid signatures reject requests | `broker.ts:749-764` (raw-bytes SHA-256 + `timingSafeEqualHex`) → `401 invalid_signature` | **PASS** |
| Invalid/replayed nonces reject requests | `broker.ts:715-717` (`400`), `broker.ts:766-769` (`409 replayed_nonce`), `broker.ts:1252-1258` (`409 capability_replayed`) | **PASS** (local/mock) |
| Missing required bindings reject requests | `index.ts:59-72` returns `503 prototype_not_deployable` | **PASS** (blocks deploy) |
| Audit persistence failure prevents signing | `broker.ts:645-672,822-823,847-855,887-895,968-976,1227-1248,1354-1375` (`503 audit_unavailable` if `logAudit` missing/false/throws) | **PASS** (local/mock) |
| Cross-tenant access denied | `broker.ts:373-417,804-809,917,926,945,965,989` | **PASS** |
| Failure paths never return signed URLs | Every rejection/catch branch returns `{ error, code, requestId }` only | **PASS** |
| Credentials/secrets/tokens/query params not logged | `BrokerAuditEvent` omits `objectKey`, signed URLs, capability tokens, credentials; zero `console.log` of request/headers | **PASS** |
| Timestamp skew & expiry | `SAFE_TIMESTAMP = /^\d{10}$/`, `60s` skew; capability `exp` checked; TTLs clamped (`id_scan` `180s/60s`, `docs` `300s/120s`) | **PASS** |
| Request size & streaming limits | Control body `<= 16 KiB` streaming cap; `read_range <= 64 KiB`; `FixedLengthStream` + exact byte caps (`10/15/20 MiB`) | **PASS** (real `workerd` RAM pending) |
| CORS & safe response headers | Strict `allowedOrigins` (never `*`), `no-store`, `nosniff`, `no-referrer`, `attachment`, `CORP: same-site` default | **PASS** (real Chrome pending) |
| Error handling & retry safety | Sanitized `502 storage_error`; `onlyIf: { etagDoesNotMatch: "*" }` prevents overwrite | **PASS** (real R2 pending) |

---

## 2. Specific Code Findings

| ID | Severity | Finding | Disposition |
|---|---|---|---|
| **V12-S1** | **High (blocker)** | `src/index.ts` is unwired (`503 prototype_not_deployable`) and no durable audit sink exists (`console.log` is insufficient). | Must resolve before any deploy |
| **V12-S2** | **Medium** | On control plane, `auditRequired` (`broker.ts:822-823`) covers `presign_put`, `presign_get`, and `delete` on `id_scan`, **not** `head`, `read_range`, `copy`, or `list_prefix`. Also `presign_put`/`presign_get`/`delete` pre-log `status: 200, code: "ok"` before executing `deps.storage.*` (if R2 throws, a second `502 storage_error` row is emitted — unlike data plane which logs `code: "authorized"`). | Explicit design review before live `id_scan` |
| **V12-S3** | **Medium** | `handleCapabilityPut` emits `"authorized"` audit event before `nonces.consume("cap_put", cap.jti, ...)`, so replayed PUTs record an `"authorized"` row prior to `409 capability_replayed`. | Clarify audit event status on replay |
| **V12-S4** | **Medium** | Edge Functions (`media-storage`, `private-documents`, `id-scans`) still use direct `Deno.env` `S3CompatibleStorageProvider`; no `BrokerStorageProvider` adapter exists. | Phase 6 integration item |
| **V12-S5** | **Low** | No dedicated metadata-free `/healthz` endpoint (`broker.ts:703` returns `404` for non-`/v1/*`). | Optional before staging ops monitoring |
| **V12-S6** | **Low** | Legacy `wrangler.example.toml` omits `CAPABILITY_SIGNING_SECRET`/`ALLOWED_ORIGINS` and still shows commented `R2_*_SIGNING_*` static keys (corrected in new `wrangler.staging.example.toml`). | Keep new staging template authoritative |
| **V12-S7** | **Low** | Deno fake-bucket RSS (`178.6 MiB` / `270.0 MiB` for 10/20 MiB objects) reflects in-memory `Map` storage, NOT Cloudflare Worker `128 MiB` isolate streaming RAM. | Requires real `workerd` load test |

---

## 3. Phase 7 — Hosted Test Package & Classification Matrix (16 Tests)

| # | Test | Classification | Command / Verification Method |
|---:|---|---|---|
| 1 | Worker health | **Requires Cloudflare staging** | `POST /v1/storage` w/ no headers → `401 missing_auth_headers` (or future `/healthz` → `200`) |
| 2 | Binding validation | **Requires Cloudflare staging** | `scripts/v12-broker-preflight.mjs` + staging smoke `head` on each of 3 buckets |
| 3 | Valid authenticated request | **Requires Cloudflare staging + operator input** | Signed `POST /v1/storage` (`presign_put` / `presign_get`) using staging HMAC key |
| 4 | Invalid HMAC | **Local-only + Mocked** (re-verify on staging) | `broker_test.ts` + bad `x-broker-signature` → `401 invalid_signature` |
| 5 | Expired timestamp | **Local-only + Mocked** (re-verify on staging) | `broker_test.ts` + skew `> 60s` → `401 timestamp_skew` |
| 6 | Nonce replay | **Mocked** (real DO test **Requires Cloudflare staging**) | Repeat same nonce → `409 replayed_nonce` |
| 7 | Durable Object failure | **Requires Cloudflare staging** | Simulate DO unavailability → fail closed `5xx`, zero URL issued |
| 8 | Audit sink failure | **Mocked** (real outage **Requires Cloudflare staging**) | Break Queue/sink binding on `id_scan` → `503 audit_unavailable`, zero URL issued |
| 9 | R2 unavailable | **Requires Cloudflare staging** | Unbind/deny bucket in test env → `502 storage_error`, zero URL issued |
| 10 | Cross-tenant access | **Local-only + Mocked** (re-verify on staging) | `broker_test.ts` + org A key targeting org B prefix → `403 invalid_object_key` |
| 11 | Malformed & traversal object keys | **Local-only + Mocked** | `broker_test.ts` (`..`, `//`, `%`, `\`, non-UUID) → `403 invalid_object_key` |
| 12 | Browser CORS | **Mocked** (real Chrome **Requires Cloudflare staging + operator input**) | Chrome upload/download without `--disable-web-security` against `ALLOWED_ORIGINS` |
| 13 | Concurrent nonce requests | **Requires Cloudflare staging** | `Promise.all` 10 identical signed POSTs → exactly `1` `200`, `9` `409` |
| 14 | Multi-POP behavior | **Requires Cloudflare staging** | Simultaneous identical nonce from 2 distinct CF colos → exactly `1` `200` |
| 15 | Signed URL expiration & scope | **Mocked** (real clock/R2 **Requires Cloudflare staging**) | Expired `?t=` → `401`, wrong `op` → `401`, wrong `Content-Type`/`Content-Length` → `415`/`400`, replay PUT → `409` |
| 16 | Cleanup & reconciliation | **Requires Cloudflare staging + operator input** | Delete exact synthetic staging object keys + verify bucket prefix empty & `broker_audit_logs` rows intact |

*Local mocks do **not** satisfy items marked **Requires Cloudflare staging** (real R2, `workerd` `< 128 MiB`, real DO, multi-POP, or real Chrome CORS).*
