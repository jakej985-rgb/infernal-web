# Stage B2.52 — V-12 Audit Correctness (V12-S2 & V12-S3)

**Date:** 2026-12-26 (UTC)  
**Scope:** Local-only fixes in [broker.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/broker.ts) and [broker_test.ts](file:///home/m3tal/apps/infernal-web-private-docs/workers/r2-signing-broker/src/broker_test.ts).

---

## 1. Summary of Fixes

- **V12-S2 (Incomplete `id_scan` coverage & premature success events):**
  - `auditRequired` is now `storageClass === "id_scan"` (`broker.ts:843`), covering **all 7** control-plane operations (not only `presign_put`/`presign_get`/`delete`).
  - Pre-operation fail-closed events now emit `phase: "prepared", status: 0, code: "prepared"` (never `status: 200, code: "ok"`).
  - Post-operation `phase: "completed", status: 200, code: "ok"` is emitted **only after** the storage operation succeeds.
  - Thrown storage errors emit `phase: "failed", status: 502, code: "storage_error"` (control plane `broker.ts:1036-1038`; data-plane `cap_get` now wrapped in `try/catch` at `broker.ts:1450-1472`; `cap_put` emits `413`/`400`/`409`/`502` on stream/precondition failure).
- **V12-S3 (Replay PUT emitting `"authorized"` before nonce check):**
  - In `handleCapabilityPut` (`broker.ts:1271-1316`), `deps.nonces.consume("cap_put", cap.jti, ttlRemaining, nowMs)` now runs **before** `emitDataPlaneAudit(prepared, true)`.
  - Replayed PUTs emit `phase: "denied", status: 409, code: "capability_replayed"` (best-effort) and **never** emit `"prepared"`, `"authorized"`, or `"completed"`.
  - **Security tradeoff (burned `jti` on `503` audit outage):** If `emitDataPlaneAudit(prepared, true)` fails after `consume`, the PUT returns `503 audit_unavailable` without writing to R2, and the `jti` remains burned (`409` on retry) so an interrupted capability URL cannot be silently reused; the caller must mint a fresh upload grant. Covered by `broker_test.ts:809-817`.

## 2. Operation-to-Audit Policy Matrix

| Plane | Operation | `id_scan` Pre-Op Audit | `id_scan` Post-Op Success | `id_scan` Error / Replay Outcome | Non-`id_scan` Classes |
|---|---|---|---|---|---|
| Control | `presign_put` | `prepared:0:prepared` (**fail-closed** `503`) | `completed:200:ok` (best-effort) | `failed:502:storage_error` (best-effort) | Post-op best-effort |
| Control | `presign_get` | `prepared:0:prepared` (**fail-closed** `503`) | `completed:200:ok` (best-effort) | `failed:502:storage_error` (best-effort) | Post-op best-effort |
| Control | `head` | `prepared:0:prepared` (**fail-closed** `503`) | `completed:200:ok` (best-effort) | `failed:502:storage_error` (best-effort) | Post-op best-effort |
| Control | `read_range` | `prepared:0:prepared` (**fail-closed** `503`) | `completed:200:ok` (best-effort) | `failed:502:storage_error` (best-effort) | Post-op best-effort |
| Control | `copy` | `prepared:0:prepared` (**fail-closed** `503`) | `completed:200:ok` (best-effort) | `failed:502:storage_error` (best-effort) | Post-op best-effort |
| Control | `delete` | `prepared:0:prepared` (**fail-closed** `503`) | `completed:200:ok` (best-effort) | `failed:502:storage_error` (best-effort) | Post-op best-effort |
| Control | `list_prefix` | `prepared:0:prepared` (**fail-closed** `503`) | `completed:200:ok` (best-effort) | `failed:502:storage_error` (best-effort) | Post-op best-effort |
| Data | `cap_put` | `nonces.consume` first, then `prepared:0:prepared` (**fail-closed** `503`, `jti` burned) | `completed:200:ok` (best-effort) | Replay: `denied:409:capability_replayed` (no `prepared`); storage error: `failed:{400,409,413,502}` | Post-op best-effort |
| Data | `cap_get` | `prepared:0:prepared` (**fail-closed** `503`) | `completed:200:ok` (best-effort) | Missing: `failed:404:not_found`; missing `.body`/throw: `failed:502:storage_error` | Post-op best-effort |

*(Note: Pre-operation `prepared` audit is **fail-closed** (`required = true`) on `id_scan`. Post-operation `completed` and `failed` notifications are best-effort (`required = false`) so completed R2 side effects or error responses are not masked by a secondary audit outage.)*

## 3. Residual Limitations

- Real end-to-end audit outage recovery and alert firing on a hosted durable audit store remain pending Cloudflare staging.
- On `cap_get`, `completed:200:ok` is recorded immediately after R2 returns a readable stream object and before the HTTP client finishes consuming the body stream (mid-stream client disconnects are not separately audited).
