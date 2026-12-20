# Production Rollout: Platform Admin and Crash Reports

Project: `nmrnbwnyivxktbjukspu`

This checklist covers migrations `15` to `18`, the `create-platform-admin` and
`report-crash` Edge Functions, and the web app deploy.

## Before you start

- [ ] Run the local security checks: `npm run test:supabase:local`.
- [ ] Confirm all 195 checks pass.
- [ ] Take a production database backup in the Supabase dashboard.
- [ ] Keep the database password and service role key out of commits, logs, and shell history.
- [ ] Do not run `supabase db reset` or `npm run test:supabase` against production.

## 1. Apply migrations 15 to 18

- [ ] Log in to the Supabase CLI: `npx --yes supabase@3.7.0 login`
- [ ] Link the production project: `npx --yes supabase@3.7.0 link --project-ref nmrnbwnyivxktbjukspu`
- [ ] List migrations: `npx --yes supabase@3.7.0 migration list`
- [ ] Check pending work: `npx --yes supabase@3.7.0 db push --dry-run`
- [ ] Confirm only these four migrations are pending, in this order:
  - [ ] `15_platform_admins.sql`: `su` role rules, `promote_platform_admin` RPC, shop-admin limits
  - [ ] `16_crash_reports.sql`: `crash_reports` table, RLS policies, immutable trigger, platform admin shop read access
  - [ ] `17_crash_report_delete.sql`: platform-admin-only delete grant and policy
  - [ ] `18_crash_report_throttle.sql`: throttle columns, indexes, updated guard trigger, `store_crash_report` RPC
- [ ] If migrations `00`, `12`, `13`, and `14` were applied outside the CLI, do not run `db push`. Run the SQL of migrations `15`, `16`, `17`, and `18` in the Supabase SQL Editor, in that order, one at a time.
- [ ] Otherwise apply the migrations: `npx --yes supabase@3.7.0 db push`
- [ ] Confirm the migration list shows no pending migrations.
- [ ] Do not deploy the new `report-crash` function before migration `18` is applied.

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

- [ ] Deploy `report-crash`: `npx --yes supabase@3.7.0 functions deploy report-crash --project-ref nmrnbwnyivxktbjukspu`
- [ ] Deploy `create-platform-admin`: `npx --yes supabase@3.7.0 functions deploy create-platform-admin --project-ref nmrnbwnyivxktbjukspu`
- [ ] Confirm `report-crash` has `verify_jwt = false`. It must accept requests with no user session.
- [ ] Confirm `create-platform-admin` has `verify_jwt = true`. It needs a signed-in platform admin.
- [ ] Confirm no extra function secrets are needed. Both functions use the hosted `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY`.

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
- [ ] Send the same request again.
- [ ] Confirm HTTP 200 with the same `id` and `duplicate: true`.
- [ ] Confirm only one row exists in **Crash Reports**.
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
- [ ] Confirm Crash Reports lists the smoke report.
- [ ] Delete the smoke report with confirmation. Confirm it is removed.
- [ ] Optional: add a test platform admin from the Platform Admins page, sign in as it, and confirm it reaches `/home`.
- [ ] With a non-platform shop account, confirm there is no Crash Reports link and no platform overview.
- [ ] With a non-platform shop account, confirm direct REST reads and deletes on `crash_reports` return no rows or an error.

## 5. Deploy the frontend

- [ ] Merge this branch into the production branch, or deploy this branch on Vercel.
- [ ] Confirm the Vercel build is green. The build pins Flutter `3.47.3`.
- [ ] Confirm the live site has the platform dashboard, crash capture, Crash Reports screen, and delete actions.

## 6. After deploy

- [ ] Confirm no new 500 errors in the `report-crash` and `create-platform-admin` function logs.
- [ ] Confirm no errors in the Vercel deploy log.
- [ ] Remove any remaining test crash reports and test platform admin accounts.

## Rollback notes

- [ ] Bad `report-crash` deploy: redeploy the previous function version from the Supabase dashboard or a previous commit. The old direct insert still works with migration `18` applied.
- [ ] Bad `create-platform-admin` deploy: redeploy the previous function version. It does not change the schema.
- [ ] Do not drop `crash_reports`. It holds production crash data once the frontend is live.
- [ ] There are no down migrations in the repo. To revert schema changes, restore the backup or revert specific policies and functions with reviewed SQL.
- [ ] Remove `store_crash_report` only after the old `report-crash` function is back in service.
- [ ] Keep the throttle columns if you roll back the function. They are nullable and do not affect the old insert path.
