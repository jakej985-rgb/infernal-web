# Production Rollout: Platform Admin and Crash Reports

Project: `nmrnbwnyivxktbjukspu`

This checklist covers migrations `15` to `20`, the `create-platform-admin` and
`report-crash` Edge Functions, and the web app deploy.

## Before you start

- [ ] Run the local checks: `npm run test:supabase:local` and `npm run test:alerts`.
- [ ] Confirm all 214 security checks and the alert tests pass.
- [ ] Take a production database backup in the Supabase dashboard.
- [ ] Keep the database password and service role key out of commits, logs, and shell history.
- [ ] Do not run `supabase db reset` or `npm run test:supabase` against production.

## 1. Apply migrations 15 to 20

- [ ] Log in to the Supabase CLI: `npx --yes supabase@3.7.0 login`
- [ ] Link the production project: `npx --yes supabase@3.7.0 link --project-ref nmrnbwnyivxktbjukspu`
- [ ] List migrations: `npx --yes supabase@3.7.0 migration list`
- [ ] Check pending work: `npx --yes supabase@3.7.0 db push --dry-run`
- [ ] Confirm only these six migrations are pending, in this order:
  - [ ] `15_platform_admins.sql`: `su` role rules, `promote_platform_admin` RPC, shop-admin limits
  - [ ] `16_crash_reports.sql`: `crash_reports` table, RLS policies, immutable trigger, platform admin shop read access
  - [ ] `17_crash_report_delete.sql`: platform-admin-only delete grant and policy
  - [ ] `18_crash_report_throttle.sql`: throttle columns, indexes, updated guard trigger, `store_crash_report` RPC
  - [ ] `19_crash_alert_cooldown.sql`: `crash_alert_state` table and service-role-only `claim_crash_alert` RPC
  - [ ] `20_crash_alert_state.sql`: alert result columns, platform admin read policy for `crash_alert_state`, and `claim_crash_alert` with `p_error_message` and `p_force`
- [ ] If migrations `00`, `12`, `13`, and `14` were applied outside the CLI, do not run `db push`. Run the SQL of migrations `15`, `16`, `17`, `18`, `19`, and `20` in the Supabase SQL Editor, in that order, one at a time.
- [ ] Otherwise apply the migrations: `npx --yes supabase@3.7.0 db push`
- [ ] Confirm the migration list shows no pending migrations.
- [ ] Do not deploy the new `report-crash` function before migrations `19` and `20` are applied.

## 2. Promote the main platform admin

Migration `15` promotes `admin.ink.steel@gmail.com` automatically when the Auth account exists. It is a safe no-op when the account is missing.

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

Run these commands from the repo root so `supabase/config.toml` is used.

- [ ] Optional: set chat or email alert secrets, `CRASH_ALERT_COOLDOWN_MINUTES`, and `CRASH_ALERT_DASHBOARD_URL` before the deploy. See [Crash Report Alerts](crash-report-alerts.md). The cooldown defaults to 60 minutes. Without alert secrets, no alerts are sent. Without the dashboard URL, the alert has no link.
- [ ] Deploy `report-crash`: `npx --yes supabase@3.7.0 functions deploy report-crash --project-ref nmrnbwnyivxktbjukspu`
- [ ] Deploy `create-platform-admin`: `npx --yes supabase@3.7.0 functions deploy create-platform-admin --project-ref nmrnbwnyivxktbjukspu`
- [ ] Confirm `report-crash` has `verify_jwt = false`. It must accept requests with no user session.
- [ ] Confirm `create-platform-admin` has `verify_jwt = true`. It needs a signed-in platform admin.
- [ ] Confirm both functions use the hosted `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY`. Alert secrets are optional.

## 4. Smoke checks

Use the production anon key for these checks.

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
- [ ] Confirm `/home` shows the Platform Overview dashboard.
- [ ] Confirm Crash Reports lists the smoke error group with two reports.
- [ ] Delete both smoke reports with confirmation. Confirm the group is removed. Or use the group menu to delete the error group at once.
- [ ] Optional: add a test platform admin from the Platform Admins page, sign in as it, and confirm it reaches `/home`.
- [ ] With a non-platform shop account, confirm there is no Crash Reports link and no platform overview.
- [ ] With a non-platform shop account, confirm direct REST reads and deletes on `crash_reports` return no rows or an error.

## 5. Deploy the frontend

- [ ] Merge this branch into the production branch, or deploy this branch on Vercel.
- [ ] Confirm the Vercel build is green. The build pins Flutter `3.47.3`.
- [ ] Confirm the live site has the platform dashboard, crash capture, Crash Reports screen, and delete actions.

## 6. After deploy

- [ ] Confirm no new 500 errors or alert failures in the `report-crash` and `create-platform-admin` function logs.
- [ ] Confirm no errors in the Vercel deploy log.
- [ ] Remove any remaining test crash reports and test platform admin accounts.

## Rollback notes

- [ ] Bad `report-crash` deploy: redeploy the previous function version from the Supabase dashboard or a previous commit. The old direct insert still works with migration `18` applied.
- [ ] Bad `create-platform-admin` deploy: redeploy the previous function version. It does not change the schema.
- [ ] Do not drop `crash_reports`. It holds production crash data once the frontend is live.
- [ ] There are no down migrations in the repo. To revert schema changes, restore the backup or revert specific policies and functions with reviewed SQL.
- [ ] Remove `store_crash_report` only after the old `report-crash` function is back in service.
- [ ] Keep the throttle columns if you roll back the function. They are nullable and do not affect the old insert path.
- [ ] Keep the `crash_alert_state` columns and `claim_crash_alert` if you roll back the function. The old function does not call them, and they only affect alerts.
