# Production Rollout: Platform Admin and Crash Reports

Project: `nmrnbwnyivxktbjukspu`

This checklist covers migrations `13` to `22`, the `submit-shop-request`,
`claim-shop-request`, `report-crash`, and `create-platform-admin` Edge
Functions, and the web app deploy.

## Production state (2026-12-22)

- [x] Migrations `13` to `20` are applied and recorded in the production migration history.
- [x] Migration `21_google_integration_ids.sql` is recorded as applied in production history. Production already has `appointments.google_event_id` and `clients.google_contact_resource_name` from the old remote entry `20260617201530`.
- [x] Local migrations `00` and `12` are recorded as applied because production already has the base tables and integration secrets.
- [x] The old remote-only history entries `20260617195506`, `20260617201444`, `20260617201449`, and `20260617201530` are marked reverted in the history table only. Their schema changes stay in production.
- [x] `submit-shop-request`, `claim-shop-request`, `report-crash`, and `create-platform-admin` are deployed.
- [x] `npx --yes supabase@3.7.0 migration list --remote` shows `00` to `21` matched.
- [x] `npx --yes supabase@3.7.0 db push --dry-run --remote` reports `Remote database is up to date.`
- [ ] Migration `22_platform_admin_shop_management.sql` is pending. Apply it before you deploy the separate Shops page. It lets platform admins view and edit settings and organization records for existing shops.

Production stores `public.users.id` and `public.requests.id` as `text`.
Migrations `13` and `15` cast IDs to `text`. Keep these casts: the same files
must also work with the `uuid` columns in the local baseline.

## Before you start

- [ ] Run the local checks: `npm run test:supabase:local` and `npm run test:alerts`.
- [ ] Confirm all 214 security checks and the alert tests pass.
- [ ] Take a production database backup in the Supabase dashboard.
- [ ] Keep the database password and service role key out of commits, logs, and shell history.
- [ ] Do not run `supabase db reset` or `npm run test:supabase` against production.

## 1. Apply migrations 13 to 22

- [ ] Log in to the Supabase CLI: `npx --yes supabase@3.7.0 login`
- [ ] Link the production project: `npx --yes supabase@3.7.0 link --project-ref nmrnbwnyivxktbjukspu`
- [ ] List remote migrations: `npx --yes supabase@3.7.0 migration list --remote`
- [ ] Check pending work: `npx --yes supabase@3.7.0 db push --dry-run --remote`
- [ ] If the history does not match the local files, repair only the history table first. Add `--yes` to these commands when running non-interactively.
  - Record migrations that are already in the database but missing from history:
    ```bash
    npx --yes supabase@3.7.0 migration repair --status applied 00 12 --remote --yes
    ```
  - Mark remote-only versions that have no local file as reverted in history:
    ```bash
    npx --yes supabase@3.7.0 migration repair --status reverted <versions...> --remote --yes
    ```
  - Migration history repair does not change schema or data.
  - Do not re-run migration `12` after migration `13`. Its old public policies would reopen access to the core tables.
- [ ] If the target does not have the shop-request functions yet, deploy `submit-shop-request` and `claim-shop-request` before migration `13` (see section 3). Migration `13` closes anonymous table access.
- [ ] Confirm the pending migrations are in this order:
  - `13_org_scoped_rls.sql`: org-scoped policies, platform admin helpers, and text ID casts
  - `14_unique_open_shop_request.sql`: unique index for one open request per shop
  - `15_platform_admins.sql`: `su` role rules, `promote_platform_admin` RPC, shop-admin limits
  - `16_crash_reports.sql`: `crash_reports` table, RLS policies, immutable trigger, platform admin shop read access
  - `17_crash_report_delete.sql`: platform-admin-only delete grant and policy
  - `18_crash_report_throttle.sql`: throttle columns, indexes, updated guard trigger, `store_crash_report` RPC
  - `19_crash_alert_cooldown.sql`: `crash_alert_state` table and service-role-only `claim_crash_alert` RPC
  - `20_crash_alert_state.sql`: alert result columns, platform admin read policy for `crash_alert_state`, and `claim_crash_alert` with `p_error_message` and `p_force`
  - `21_google_integration_ids.sql`: `appointments.google_event_id` and `clients.google_contact_resource_name` (already present in production)
  - `22_platform_admin_shop_management.sql`: platform admin select, insert, and update policies on `settings`, and update policy on `organizations`
- [ ] Apply the pending migrations:
  ```bash
  npx --yes supabase@3.7.0 db push --remote
  ```
- [ ] If `db push` cannot run because the history is still out of sync, run each pending file in order with `npx --yes supabase@3.7.0 db query --remote --file supabase/migrations/<file> --yes`, then record the versions with `migration repair --status applied <versions...> --remote --yes`.
- [ ] Reload the API schema cache after manual SQL:
  ```bash
  npx --yes supabase@3.7.0 db query --remote --yes "notify pgrst, 'reload schema';"
  ```
- [ ] Confirm `migration list --remote` shows `00` to `22` matched and `db push --dry-run --remote` reports `Remote database is up to date.`
- [ ] Do not deploy `report-crash` before migrations `18`, `19`, and `20` are applied. It calls `store_crash_report` and `claim_crash_alert`.

## 2. Promote the main platform admin

Migration `15` promotes `admin.ink.steel@gmail.com` automatically when the Auth account exists. It is a safe no-op when the account is missing. Production already has this account with role `su` (org `ADMIN`).

- [ ] Check that `admin.ink.steel@gmail.com` exists in **Authentication → Users**. Create it if missing.
- [ ] Run the setup step with the production URL and service role key:

```bash
SUPABASE_URL=https://nmrnbwnyivxktbjukspu.supabase.co \
SUPABASE_SERVICE_ROLE_KEY='<production service role key>' \
npm run setup:platform-admin
```

- [ ] Confirm the output says `admin.ink.steel@gmail.com has platform admin access (role su).`
- [ ] Run the setup step again. Confirm it prints the same message. This checks that it is safe to repeat.

## 3. Deploy the Edge Functions

Run these commands from the repo root so `supabase/config.toml` is used. Add `--use-api` to bundle without Docker, and `--yes` in non-interactive shells.

- [ ] If not already deployed, deploy the shop-request functions first (before migration `13`):

```bash
npx --yes supabase@3.7.0 functions deploy submit-shop-request claim-shop-request --remote=nmrnbwnyivxktbjukspu
```

- [ ] Optional: set chat or email alert secrets, `CRASH_ALERT_COOLDOWN_MINUTES`, and `CRASH_ALERT_DASHBOARD_URL` before the deploy. See [Crash Report Alerts](crash-report-alerts.md). The cooldown defaults to 60 minutes. Without alert secrets, no alerts are sent. Without the dashboard URL, the alert has no link.
- [ ] After migrations `15` to `20`, deploy the crash and platform admin functions:

```bash
npx --yes supabase@3.7.0 functions deploy report-crash create-platform-admin --remote=nmrnbwnyivxktbjukspu
```

- [ ] Confirm `verify_jwt` settings:
  - `submit-shop-request`: `verify_jwt = false`
  - `claim-shop-request`: `verify_jwt = false`
  - `report-crash`: `verify_jwt = false`
  - `create-platform-admin`: `verify_jwt = true`
- [ ] Confirm the hosted functions use the hosted `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY`. Alert secrets are optional.

## 4. Smoke checks

Use the production anon key for these checks.

- [ ] Confirm public table access is closed:
  - [ ] `GET /rest/v1/organizations?select=id&limit=1` returns `[]`.
  - [ ] `GET /rest/v1/requests?select=id&limit=1` returns `[]`.
  - [ ] `GET /rest/v1/crash_reports?select=id&limit=1` returns HTTP 401.
  - [ ] `GET /rest/v1/crash_alert_state?select=group_key&limit=1` returns HTTP 401.
- [ ] Confirm the shop-request functions respond with validation errors, not 404:
  - [ ] POST `submit-shop-request` with `{}` returns HTTP 400 `Enter a valid email address.`
  - [ ] POST `claim-shop-request` with `{}` returns HTTP 400 `Missing invitation details.`
  - [ ] Optional: test one full shop request submit and invite lookup, then remove the test request.
- [ ] Send an anonymous crash report:

```bash
curl -sS -X POST "https://nmrnbwnyivxktbjukspu.supabase.co/functions/v1/report-crash" \
  -H "apikey: <prod anon key>" \
  -H "Content-Type: application/json" \
  -d '{"errorMessage":"Production smoke test","platform":"web","appVersion":"1.0.4","route":"/login"}'
```

- [ ] Confirm HTTP 200 with `success: true` and an `id`.
- [ ] If alerts are configured, confirm the email or chat notice arrives once.
- [ ] Send a second report with the same error message and a different stack trace:

```bash
curl -sS -X POST "https://nmrnbwnyivxktbjukspu.supabase.co/functions/v1/report-crash" \
  -H "apikey: <prod anon key>" \
  -H "Content-Type: application/json" \
  -d '{"errorMessage":"Production smoke test","stackTrace":"Error: smoke 2","platform":"web","appVersion":"1.0.4","route":"/login"}'
```

- [ ] Confirm HTTP 200 with `success: true` and a new `id`.
- [ ] If alerts are configured, confirm no second notice arrives while the error group is in cooldown.
- [ ] Send the same request again.
- [ ] Confirm HTTP 200 with the same `id` and `duplicate: true`.
- [ ] Confirm the duplicate report does not send another alert.
- [ ] Optional: wait for `CRASH_ALERT_COOLDOWN_MINUTES` (default 60) and send another new report in the same error group. Confirm one new alert arrives.
- [ ] Confirm **Crash Reports** shows one error group with two reports. If alerts are configured, confirm the group card shows the last alert time.
- [ ] Optional: mark the smoke error group resolved in **Crash Reports**, then send a report with the same error message and a new stack trace. Confirm a new alert arrives during the cooldown and the card shows the new alert time. Reopen the group with the group menu if needed.
- [ ] Optional: send distinct crash reports until the 6th from the same client returns HTTP 429 with a `Retry-After` header. Confirm the 6th report is not stored.
- [ ] Call `create-platform-admin` with no `Authorization` header:

```bash
curl -sS -o /dev/null -w "%{http_code}\n" -X POST "https://nmrnbwnyivxktbjukspu.supabase.co/functions/v1/create-platform-admin" \
  -H "apikey: <prod anon key>" \
  -H "Content-Type: application/json" \
  -d '{}'
```

- [ ] Confirm the response is `401`.
- [ ] Sign in as `admin.ink.steel@gmail.com` in the production web app.
- [ ] Confirm `/home` shows the Platform Overview dashboard without an error banner.
- [ ] Confirm Crash Reports lists the smoke error group with two reports.
- [ ] Delete both smoke reports with confirmation. Confirm the group is removed. Or use the group menu to delete the error group at once.
- [ ] Optional: add a test platform admin from the Platform Admins page, sign in as it, and confirm it reaches `/home`.
- [ ] With a non-platform shop account, confirm there is no Crash Reports link and no platform overview.
- [ ] With a non-platform shop account, confirm direct REST reads and deletes on `crash_reports` return no rows or an error.

## 5. Deploy the frontend

- [ ] Deploy the backend (sections 1–4) before or with the frontend. The Crash Reports page needs the new tables and functions.
- [ ] Merge this branch into the production branch, or deploy this branch on Vercel.
- [ ] Confirm the Vercel build is green. The build pins Flutter `3.47.3`.
- [ ] Confirm the live site has the platform dashboard, crash capture, Crash Reports screen, and delete actions.
- [ ] If the frontend was already deployed before the backend, refresh the app and confirm Crash Reports loads without errors.

## 6. After deploy

- [ ] Confirm no new 500 errors or alert failures in the `report-crash`, `create-platform-admin`, and shop-request function logs.
- [ ] Confirm no errors in the Vercel deploy log.
- [ ] Remove any remaining test crash reports and test platform admin accounts.

## Rollback notes

- [ ] Bad `report-crash` deploy: redeploy the previous function version from the Supabase dashboard or a previous commit. If the old function inserts into `crash_reports` directly, it still works with migration `18` applied because the throttle columns are nullable.
- [ ] Bad `create-platform-admin` deploy: redeploy the previous function version. It does not change the schema.
- [ ] Bad shop-request deploy: redeploy the previous function version. Do not reopen anonymous table access as a rollback for migration `13`.
- [ ] Migration history repair changes only `supabase_migrations.schema_migrations`. It does not change schema or data. Do not re-run migration `12` after `13` to fix history; use `migration repair` instead.
- [ ] Do not drop `crash_reports`. It holds production crash data once the frontend is live.
- [ ] There are no down migrations in the repo. To revert schema changes, restore the backup or revert specific policies and functions with reviewed SQL.
- [ ] Remove `store_crash_report` only after the old `report-crash` function is back in service.
- [ ] Keep the throttle columns if you roll back the function. They are nullable and do not affect the old insert path.
- [ ] Keep the `crash_alert_state` columns and `claim_crash_alert` if you roll back the function. The old function does not call them, and they only affect alerts.
