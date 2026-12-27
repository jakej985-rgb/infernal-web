# Stage B2.53 — `BrokerStorageProvider` Adapter (V12-S4 Local Completion)

**Date:** 2026-12-26 (UTC)  
**Scope:** Local-only adapter [broker_provider.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/shared/storage/broker_provider.ts) and unit tests [broker_provider_test.ts](file:///home/m3tal/apps/infernal-web-private-docs/supabase/functions/shared/storage/broker_provider_test.ts).  
**Active Callers:** `media-storage`, `private-documents`, `id-scans`, and Flutter callers are **intentionally untouched**; zero `R2_*` secrets removed or rotated.

---

## 1. Contract & Security Guarantees

`BrokerStorageProvider implements StorageProvider` (`supabase/functions/shared/storage/provider.ts`):

- **Zero `Deno.env` reads:** All configuration (`brokerUrl`, `keyId`, `secret`, `organizationId`, `storageClass`, `bucketKey`, optional `allowedOperations`, `fetchImpl`, `now`, `nonceGenerator`) is injected explicitly.
- **Zero fallback to direct R2 credentials:** Network or broker failures throw `StorageProviderError` (`503 broker_unreachable` or broker status/code); never falls back to `S3CompatibleStorageProvider`.
- **Transport & credential validation:** Enforces HTTPS (unless `allowInsecureLocalhost === true` for `127.0.0.1`/`localhost`), rejects URLs with embedded credentials, requires HMAC secret `>= 32` chars, and validates `organizationId` (`SAFE_ORG_ID`) and object keys (`SAFE_KEY`).
- **Operation allowlist enforcement:** Blocks disallowed operations with `403 operation_forbidden` before making any HTTP call.
- **Canonical HMAC signing:** Signs `POST\n/v1/storage\n<ts>\n<nonce>\n<keyId>\n<sha256(body)>` using `x-broker-key-id`, `x-broker-timestamp`, `x-broker-nonce`, and `x-broker-signature`.
- **Signed URL expiry validation:** Rejects `presign_put`/`presign_get` responses missing `url` or with `expiresAt <= now` (`502 invalid_broker_url`).
- **Idempotent-only retry policy:** Retries **only** `head`, `read_range`, and `list_prefix` **once** on `502`/`503`/network errors. Never retries `presign_put`, `presign_get`, `copy`, or `delete`.
- **Redaction:** Sanitizes broker error text via `redactSensitiveUrls` (truncated to `160` characters) so leaked signed URLs never propagate in error messages.

## 2. Verification

- Type-checked with `deno check --no-lock --node-modules-dir=none supabase/functions/*/index.ts supabase/functions/shared/storage/broker_provider.ts` (`FN_CHECK_EXIT=0`).
- Tested inside `deno test --allow-read --allow-net=127.0.0.1 --no-lock --node-modules-dir=none supabase/functions/` (`129 passed | 0 failed`, including the 2 new tests in `broker_provider_test.ts`).

## 3. Remaining Work (Separate Future Cutover)

- Wiring `media-storage`, `private-documents`, and `id-scans` to instantiate `BrokerStorageProvider` (behind explicit per-function config/toggle) was intentionally **not** performed in B2.14.
- Static `R2_*` secret removal from Supabase `Deno.env` remains the final step after hosted broker cutover and live soak verification.
