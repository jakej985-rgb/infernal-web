# Stage B2.85 — V-12 Rollback Execution Runbook

**Date:** 2026-12-26 (UTC)  
**Status:** **RUNBOOK ONLY — ZERO ROLLBACK ACTIONS EXECUTED.**  
**Hard Rule:** Never delete/truncate `public.broker_audit_logs` rows or disable append-only triggers to roll back. Never remove `R2_*` secrets prior to independently proven caller cutover.

---

| Target | Reversible? | Preconditions & Exact Target | Expected Effect | Data-Loss Risk | Required Approval | Verification Step |
|---|---|---|---|---|---|---|
| **Migration 45** (`broker_audit_logs`) | Forward-only (do **not** drop) | Staging `lciosyezfsmbyyxhbonn`; leave table intact; revoke/disable writer via Auth **C/D** rollback | Zero new writes; existing audit history preserved | **None** (zero rows lost) | Operator (if disabling RPC access) | Confirm writer returns `401`/`503` and `broker_audit_logs` count unchanged |
| **`broker-audit-writer` Edge Function** | Yes (config/token) | Staging function slug `broker-audit-writer` | Delete/disable function or rotate token out of sync | None (audit table intact; Worker fails closed `503`) | Operator | `POST` returns `401`/`404`/`503`; Worker refuses `id_scan` signing |
| **Writer token** (`BROKER_AUDIT_WRITER_TOKEN` / `AUDIT_WRITER_AUTH_TOKEN`) | Yes | Both Supabase secret & Worker secret | Immediate revocation of compromised/stale token | None | Operator | Old token returns `401 unauthorized`; new token returns `201`/`200` |
| **3 Private R2 Buckets** | Do not delete with objects | Only empty synthetic staging buckets after verification | Leave empty or delete only zero-object synthetic buckets | High if non-empty (manual check required) | Separate CF Operator approval | Confirm object count `0` before any deletion |
| **`NONCE_GUARD` DO Migration** | Forward-only | `NonceGuardDurableObject` (`v1`) | Keep DO deployed even if Worker returns `503` (do not delete SQLite state prematurely) | Replays possible if active nonce state dropped | Separate CF Operator approval | Confirm Worker returns `503 prototype_not_deployable` |
| **Worker Activation** | Yes | `infernal-r2-signing-broker-staging` | Redeploy fail-closed `503 prototype_not_deployable` build or revoke `BROKER_HMAC_KEYS_JSON` | None (active Edge callers unaffected during dark deploy) | Operator | `POST /v1/storage` returns `503` or `401`; `media-storage` unaffected |
| **Caller Cutover (Stage D/E)** | Yes (pre-Stage F) | Affected Edge Function (`media-storage` / `private-documents` / `id-scans`) | Flip explicit routing toggle back to `S3CompatibleStorageProvider` using retained `R2_*` | **None** (object keys in R2 & DB identical) | Operator | Smoke upload/finalize/download on C1/C2 succeeds; zero key mismatch |
