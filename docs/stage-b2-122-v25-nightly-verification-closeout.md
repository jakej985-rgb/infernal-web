# Stage B2.122 (V-25) — Nightly Verification Closeout & Remaining Schema Decisions (B2.20W)

**Date:** 2026-12-27 (UTC)  
**Verdict:** **PARTIAL** — All Realtime, tenant-isolation, cache-isolation, and artist-restriction verification concerns are **resolved with definitive evidence** (`17/17 PASS`, `36/36` cold-boot `tester` channels cancelled, `0` stale subscriptions, `0` CSP/page/HTTP errors, `origin/nightly` CI green on `a52397b7`). Verdict is `PARTIAL` solely because a schema/product decision remains for `public.inventory` and `public.quotes` (absent from all migrations, Git history, and staging, while still linked from the UI).

---

## 1. Phase 1 — `settings:1` Transient Realtime Frame Investigation

### Root Cause
During direct cold boot onto `/settings/integrations`, `GoRouter` transiently builds the parent `/settings` route (`SettingsPage`, which watches `autoDispose` `shopSettingsProvider`) before authentication resolves. Consequently, `orgIdProvider` initially emits its fallback `'tester'`, opening three temporary channels (`organizations:0`, `settings:1`, `integration_settings:2`).

### Exact Historical Frame Sequence Observed (`b220w_verify_nightly.mjs`)

**`shopA:/settings/integrations`:**
```text
phx_join   realtime:public:organizations:0        tbl=organizations          org=tester          filter=id=eq.tester
phx_join   realtime:public:settings:1             tbl=settings               org=tester          filter=org_id=eq.tester
phx_join   realtime:public:integration_settings:2 tbl=integration_settings   org=tester          filter=org_id=eq.tester
phx_leave  realtime:public:organizations:0        tbl=organizations          org=tester
phx_leave  realtime:public:settings:1             tbl=settings               org=tester
phx_leave  realtime:public:integration_settings:2 tbl=integration_settings   org=tester
phx_join   realtime:public:organizations:4        tbl=organizations          org=staging-shop-a  filter=id=eq.staging-shop-a
phx_join   realtime:public:integration_settings:5 tbl=integration_settings   org=staging-shop-a  filter=org_id=eq.staging-shop-a
```

**`shopA:/settings`:**
```text
phx_join   realtime:public:organizations:0        tbl=organizations          org=tester          filter=id=eq.tester
phx_join   realtime:public:settings:1             tbl=settings               org=tester          filter=org_id=eq.tester
phx_leave  realtime:public:organizations:0        tbl=organizations          org=tester
phx_leave  realtime:public:settings:1             tbl=settings               org=tester
phx_join   realtime:public:organizations:3        tbl=organizations          org=staging-shop-a  filter=id=eq.staging-shop-a
phx_join   realtime:public:settings:4             tbl=settings               org=staging-shop-a  filter=org_id=eq.staging-shop-a
```

### Conclusion
- **Harmless initialization telemetry, NOT a stale subscription.**
- `settings:1` (`tester`) receives **`phx_leave`** immediately upon auth resolution and route settling. Because `shopSettingsProvider` is `autoDispose: true` (`settings_provider.g.dart:23`) and nothing on `/settings/integrations` keeps it alive, it does not re-subscribe.
- Cannot expose stale organization data: `tester` matches zero real tenant rows (and RLS restricts access), and the final active set on `/settings/integrations` is exclusively `staging-shop-a` (`organizations:4` + `integration_settings:5`).
- Why B2.20V reported `19/20`: B2.20V's verifier filtered out `phx_leave` events and asserted against the last historical `phx_join` for `settings` rather than tracking active subscriptions. No application code change was needed.

---

## 2. Upgraded Active-Subscription Browser Verification (`17/17 PASS`)

Executed via `b220w_verify_nightly.mjs` against live `https://infernal-web-git-nightly-m3tal-creates.vercel.app` (`dpl_EYnyrFGZaJ9W8ytiJfLkSRidCRuP`, `a52397b7a783c935edc488df726cfbea534ca13a`) in headless Chromium via `vc curl` (preserving live edge headers and origin; synthetic client `8555faba-d0cc-4714-9e8f-360dfa2491d0` temporarily un-deleted and re-soft-deleted via RLS).

- **Historical frames recorded:** `124` (`phx_join` + `phx_leave`)
- **Cancelled subscriptions recorded:** `40` (`phx_leave` / `ws_close`)
- **Cold-boot `tester` channels:** **`36` joined / `36` cancelled (`100%`)**
- **Settled snapshots with active `tester` or wrong-org subscription:** **`0 / 13`**

| Snapshot | Expected Org | Active Orgs | `activeTester` | `activeWrong` | Active Tables | Result |
|---|---|---|---|---|---|---|
| `shopA:/home` | `staging-shop-a` | `['staging-shop-a']` | `0` | `0` | `appointments`, `clients`, `organizations` | **PASS** (`1 Active Clients`) |
| `shopA:/settings` | `staging-shop-a` | `['staging-shop-a']` | `0` | `0` | `organizations`, `settings` | **PASS** (`Staging Shop A`) |
| `shopA:/settings/integrations` | `staging-shop-a` | `['staging-shop-a']` | `0` | `0` | `integration_settings`, `organizations` | **PASS** (`COMMUNICATION GATEWAYS`) |
| `shopA:/admin/users` | `staging-shop-a` | `['staging-shop-a']` | `0` | `0` | `organizations`, `users` | **PASS** (Shop A users only) |
| `shopA:/communications` | `staging-shop-a` | `['staging-shop-a']` | `0` | `0` | `communications`, `organizations` | **PASS** |
| `shopB:/home` | `staging-shop-b` | `['staging-shop-b']` | `0` | `0` | `appointments`, `clients`, `organizations` | **PASS** (`0 Active Clients`) |
| `shopB:/settings` | `staging-shop-b` | `['staging-shop-b']` | `0` | `0` | `organizations`, `settings` | **PASS** (`Staging Shop B`, no Shop A) |
| `shopB:/admin/users` | `staging-shop-b` | `['staging-shop-b']` | `0` | `0` | `organizations`, `users` | **PASS** (Shop B users only) |
| `shopA_back:/home` | `staging-shop-a` | `['staging-shop-a']` | `0` | `0` | `appointments`, `clients`, `organizations` | **PASS** (`1 Active Clients`) |
| `shopA_back:/settings` | `staging-shop-a` | `['staging-shop-a']` | `0` | `0` | `organizations`, `settings` | **PASS** (`Staging Shop A`, no Shop B) |
| `shopA_back:/home2` | `staging-shop-a` | `['staging-shop-a']` | `0` | `0` | `appointments`, `clients`, `organizations` | **PASS** (Admin restricted sections visible) |
| `artist:/home` | `staging-shop-a` | `['staging-shop-a']` | `0` | `0` | `appointments`, `clients`, `organizations` | **PASS** (Artist restricted sections hidden) |
| `artist:/documents` | `staging-shop-a` | `['staging-shop-a']` | `0` | `0` | `appointments`, `clients`, `organizations` | **PASS** (Redirected to `/home`) |

- **Cache isolation (same browser context across `A → B → A`):** `flutter.settings_staging-shop-a_shop_name="Staging Shop A"`, `flutter.settings_staging-shop-b_shop_name="Staging Shop B"`, `flutter.settings_shop_name=null`.
- **Errors:** `0` CSP violations, `0` page errors, `0` unexpected HTTP errors.

---

## 3. Phase 2 — `inventory` and `quotes` Staging `404` Investigation

### Findings (Read-Only)
- **Migrations present in repo (`36` files, `00_base_schema.sql`–`45_broker_audit_logs.sql`):** Exact `1:1` match with staging `supabase_migrations.schema_migrations` (`lciosyezfsmbyyxhbonn`). No migrations are missing from staging.
- **Tables created by migrations:**
  - `00_base_schema.sql`: `organizations`, `settings`, `users`, `requests`, `clients`, `appointments`, `communications` (7 tables).
  - `42_integration_settings_and_rls.sql`: `integration_settings`.
  - **Neither `public.inventory` nor `public.quotes` (nor any alias like `items`, `estimates`, `supply`, `supplies`) exists in any migration file, Git history, or staging `public` schema.**
- **Why `supabase_realtime` migrations mention them:** `29_enable_realtime_tables.sql` and `20261223182753_enable_realtime_tables.sql` both list `'quotes'` and `'inventory'` guarded by `IF to_regclass('public.' || t) IS NOT NULL`, so both were silently skipped on staging.
- **Are the services using obsolete table names?** No — `inventory_service.dart` targets `inventory` and `quote_service.dart` targets `quotes`, matching `29_enable_realtime_tables.sql`.
- **Are the features intentionally unavailable?** Contradictory state in the codebase:
  - `stats_repository.dart:45` comments `openScrolls: 0, // Quotes is fully deprecated/stubbed`.
  - Yet both features remain actively linked in navigation/dashboard:
    - `/quotes`: `app_shell.dart:58`, `dashboard_page.dart:122-123`, `quotes_list_page.dart`, `quote_details_page.dart`, `router.dart:220`.
    - `/inventory`: `dashboard_page.dart:279`, `tools_hub_page.dart:77`, `router.dart:365`.
- **Does production schema differ from staging?** **Not inspected** — production Supabase (`nmrnbwnyivxktbjukspu`) is strictly off-limits under B2.20W authorization boundaries.

### Required Decision (Before `rc` / `main` Promotion)
1. Authorize a read-only production schema check for `public.inventory` and `public.quotes` (and any row counts) to learn whether they exist manually in production.
2. **Option A (keep features):** Author forward-only migrations creating `public.inventory` and/or `public.quotes` with strict `org_id`-scoped RLS, Realtime publication membership, and staging validation.
3. **Option B (retire features):** Remove `/quotes` and/or `/inventory` routes and Dashboard/Sidebar/Tools Hub links in a separately scoped PR (and remove unused services/providers if confirmed unused in production).

---

## 4. Phase 3 — Regression, Deployment & Review Confirmation

- **Git ancestry (`origin/nightly` = `a52397b7a783c935edc488df726cfbea534ca13a`, tag `v1.0.18-nightly.8`):**
  - PR #176 (`d69f3a83`): **INTACT**
  - PR #177 (`00033c43`): **INTACT**
  - PR #178 (`a4e046a1`): **INTACT**
  - PR #179 (`a52397b7`): **INTACT**
  - `origin/rc`: `784998470ae17a581b5cd13801d3c454260586e0` (untouched)
  - `origin/main`: `3abd3c6254a995fc341bd593d69e990d347ce19c` (untouched)
- **Vercel deployment:** `dpl_EYnyrFGZaJ9W8ytiJfLkSRidCRuP` (`READY`, `a52397b7`), aliased to `https://infernal-web-git-nightly-m3tal-creates.vercel.app`.
- **GitHub Actions CI on exact merged `origin/nightly` (`a52397b7`):** `Flutter analyze and tests` (`success`), `Deno alert tests` (`success`), `Supabase security checks` (`success`), `Tag and publish release` (`success`, `v1.0.18-nightly.8`).
- **`m3tal-review` (`c1ab62b82b87d7f767d7760543d280819f08d663`):** `go test ./internal/review/rules/flutter/...` **`PASS`** (`0.024s`).
- **Tenant & cache isolation:** Verified intact across `A → B → A` transitions and artist restrictions.

---

## 5. Remaining Release Blockers & Safety Confirmation

- **Open before `rc` / `main` / production:**
  1. `inventory` / `quotes` schema vs. retirement decision (Section 3, preceded by separately authorized read-only production schema check).
  2. Minor `LOW code-slop` test deduplication notes (`org_context_providers_test.dart:87`, `settings_provider_org_watch_test.dart:192`).
  3. Optional staging Worker redeploy (`Access-Control-Expose-Headers`), manual Vercel Protection Bypass revocation, and optional docs PR for `stage-b2-117..122` + readiness report index entries `107.–112.`.
  4. Pre-existing production gates (`pg_net 0.20.4` `PUBLIC` grants, permanent Worker HTTPS route + prod broker CSP hostname, isolated R2/audit-writer outage fault injection, Google OAuth, SMTP Track D).
- **Safety confirmation:** No DB migrations, RLS changes, production access/changes, Cloudflare Worker deployment (confirmed dark: `404 error code: 1042`), R2/secret changes, `rc`/`main` promotions, PRs, commits, or pushes occurred. Temp `/dev/shm/b220w-*` removed (`SHM_CLEAN`).
