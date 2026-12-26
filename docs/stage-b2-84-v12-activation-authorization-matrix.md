# Stage B2.84 — V-12 Activation Sequence & Authorization Matrix

**Date:** 2026-12-26 (UTC)  
**Every action below requires its own separate explicit operator authorization (never bundled).**

---

## 1. Validated 17-Step Deployment Sequence (Acyclic — No Unsafe Activation Window)

1. Verify staging project identity (`lciosyezfsmbyyxhbonn`) — **done read-only in B2.19A**.
2. Obtain authorization **A** for Migration 45.
3. Apply Migration 45 (`45_broker_audit_logs.sql`, SHA-256 `52a6b42bb8642e0d7979ce5c46b04a6096d276f5d1a148c2bb0a8424ee4a04e4`).
4. Verify hosted append-only triggers, `FORCE ROW LEVEL SECURITY`, grants, and RPC (**B**).
5. Provision dedicated `BROKER_AUDIT_WRITER_TOKEN` (**C**).
6. Deploy `broker-audit-writer` with `--no-verify-jwt` (**D**; add `[functions.broker-audit-writer] verify_jwt = false` to `config.toml` during **D**).
7. Verify live `201`/`200`/`409`/`401`/`400`/`503` writer behavior (**E**).
8. Verify Cloudflare staging account ID + `wrangler` login; provision 3 private staging R2 buckets (**F**).
9. Provision SQLite-backed `NONCE_GUARD` Durable Object migration `v1` (**G**).
10. Prepare active staging `wrangler.toml` (**H**) and Wrangler secrets (**I**).
11. Run `node scripts/v12-broker-preflight.mjs` (`deploy-ready` must exit `0`; only after switching `default.fetch()` in step 13 — note: during step 10–11 run `--package-check` first, then switch `default.fetch()` in a reviewed diff immediately prior to deploy-ready check!).
12. Verify live `AUDIT_WRITER_URL` HTTPS reachability before Worker traffic activation.
13. Deploy/activate Worker while keeping active Edge Function callers unchanged (**J**).
14. Run full hosted Worker/R2/`workerd`/multi-POP/CORS/audit-outage test matrix (**K**).
15. Keep active callers unchanged until separately authorized.
16. Cut over Supabase callers one at a time (`media-storage` → `private-documents` → `id-scans`) (**L**).
17. Remove staging `R2_*` secrets only after clean soak and rollback window closure (**M**).

*(Ordering clarification: Because `v12-broker-preflight.mjs` in `deploy-ready` mode intentionally fails while `prototype_not_deployable` is present, **G/H/I** complete with `--package-check`, then **J** switches `default.fetch()` to `createWorkerFetch()` only after steps 1–9 + 12 pass, runs `deploy-ready`, and deploys.)*

## 2. Separate Authorization Matrix (A–M)

| ID | Action | Depends On | Current Status | Risk |
|---|---|---|---|---|
| **A** | Apply Migration 45 to `lciosyezfsmbyyxhbonn` | Identity verified | **Ready for auth** | Low (additive table/RPC) |
| **B** | Verify hosted M45 schema, RLS, triggers & grants (read-only) | A | Waiting A | None |
| **C** | Create staging `BROKER_AUDIT_WRITER_TOKEN` (and optional allowed orgs) | A/B | Waiting A/B | Low |
| **D** | Deploy `broker-audit-writer` (`--no-verify-jwt`) | A, B, C | Waiting C | Low |
| **E** | Verify live `broker-audit-writer` (`201/200/409/401/400/503`) | D | Waiting D | Low (synthetic rows) |
| **F** | Provision 3 private staging R2 buckets (approved names, zero `r2.dev`/CDN) | CF login + approved names | **Blocked** (names/CLI) | Low–Med |
| **G** | Provision `NONCE_GUARD` SQLite DO migration `v1` | CF login | **Blocked** (CLI) | Low–Med |
| **H** | Create staging `wrangler.toml` (non-placeholder, `workers_dev=false`) | F, G | Waiting F, G | Low |
| **I** | Provision Worker secrets (`HMAC`, `CAPABILITY`, `ALLOWED_ORIGINS`, `AUDIT_WRITER_AUTH_TOKEN`) | C, H | Waiting C, H | Med |
| **J** | Switch `default.fetch()` + deploy Worker (dark; callers unchanged) | E, F, G, H, I + preflight `0` | Waiting E–I | Med |
| **K** | Run hosted Worker/R2/`workerd`/multi-POP/CORS/outage matrix | J | Waiting J | Low (synthetic) |
| **L** | Cut over `media-storage` → `private-documents` → `id-scans` (one by one) | K + Track E JWTs | Waiting K | High (storage path) |
| **M** | Remove staging `R2_*` secrets | L + soak + rollback closed | Waiting L | High (irreversible rollback shift) |
