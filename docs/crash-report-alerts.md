# Crash Report Alerts

`report-crash` can send a short notice when a new crash error group appears.
You can use chat, email, or both. Alerts are off until you set the secrets below.

## When an alert is sent

- Error groups match the Crash Reports page: reports with the same trimmed error message are one group.
- The first stored report in a group claims the alert and sends the notice.
- Later reports in the same group send no alert until the cooldown time has passed since the last alert for that group. After that, the next new report in the group can send an alert again and starts a new cooldown.
- A **regression** is a new report in a group that was fully resolved before it. A regression sends an alert even during the cooldown.
- The cooldown is set by `CRASH_ALERT_COOLDOWN_MINUTES`. It takes a whole number of minutes from 1 to 43200. The default is 60 minutes.
- A duplicate within 10 minutes sends no alert and does not use the cooldown.
- A rate-limited report (HTTP 429) is not stored and sends no alert.
- If no alert channel is set, no alert is claimed and no cooldown state is saved.
- An alert failure never stops report storage and does not change the response. A failed channel is tried once more after a short pause. If it still fails, the error is logged and saved on the alert state, and the cooldown is freed. The next report in the group can alert at once.
- The notice holds the error summary (up to 300 characters), report ID, platform, app version, route, and time. It does not hold the stack trace or user email.
- If `CRASH_ALERT_DASHBOARD_URL` is set, the notice has a link to the Crash Reports page. The link is `<base URL>/admin/crash-reports`.
- If both channels are set, both notices are sent.
- A partial email setup sends no email and logs a warning.
- The Crash Reports page shows the last alert time for each group. A failed alert shows in red with the error.

## Option A: Chat webhook

Set one secret: `CRASH_ALERT_WEBHOOK_URL`. It works with Slack, Discord, or Google Chat incoming webhooks.

- **Slack:** Create a Slack app for your workspace, turn on **Incoming Webhooks**, click **Add New Webhook to Workspace**, pick the channel, and copy the webhook URL.
- **Discord:** In your server, open **Server Settings → Integrations → Webhooks**, click **New Webhook**, pick the channel, and copy the webhook URL.
- **Google Chat:** In the space, open **Apps & integrations → Webhooks**, click **Add webhook**, and copy the URL.

The webhook URL is a secret. Anyone with it can post to your channel. Do not commit it or paste it in a chat.

## Option B: Email with Resend

Email alerts use [Resend](https://resend.com). Set these three secrets together:

- `RESEND_API_KEY`: API key from Resend. Create it under **API Keys**, choose **Sending access**, and copy it. It starts with `re_`.
- `CRASH_ALERT_EMAIL_TO`: one address, or comma-separated addresses.
- `CRASH_ALERT_EMAIL_FROM`: sender on a verified domain, for example `Infernal Alerts <alerts@yourdomain.com>`.

Setup steps:

1. Create a Resend account.
2. Under **Domains**, add the domain you will send from. Add the DNS records Resend shows, then wait for the domain to show **Verified**.
3. For a quick test, Resend lets you send from `onboarding@resend.dev`. In test mode it only delivers to the email address of the Resend account owner.
4. Create an API key with **Sending access**.

## Set the secrets

Run these commands from the repo root. Use only the option you chose. Add `--yes` if the CLI asks for confirmation.

Chat:

```bash
npx --yes supabase@3.7.0 secrets set --yes --remote=nmrnbwnyivxktbjukspu \
  CRASH_ALERT_WEBHOOK_URL='https://hooks.slack.com/services/...'
```

Email:

```bash
npx --yes supabase@3.7.0 secrets set --yes --remote=nmrnbwnyivxktbjukspu \
  RESEND_API_KEY='re_...' \
  CRASH_ALERT_EMAIL_TO='admin@yourdomain.com' \
  CRASH_ALERT_EMAIL_FROM='Infernal Alerts <alerts@yourdomain.com>'
```

Both channels in one command:

```bash
npx --yes supabase@3.7.0 secrets set --yes --remote=nmrnbwnyivxktbjukspu \
  CRASH_ALERT_WEBHOOK_URL='https://hooks.slack.com/services/...' \
  RESEND_API_KEY='re_...' \
  CRASH_ALERT_EMAIL_TO='admin@yourdomain.com' \
  CRASH_ALERT_EMAIL_FROM='Infernal Alerts <alerts@yourdomain.com>'
```

Optional cooldown:

```bash
npx --yes supabase@3.7.0 secrets set --yes --remote=nmrnbwnyivxktbjukspu \
  CRASH_ALERT_COOLDOWN_MINUTES='60'
```

Use a whole number of minutes from 1 to 43200. The default is 60.

Optional dashboard link (the public base URL of the web app):

```bash
npx --yes supabase@3.7.0 secrets set --yes --remote=nmrnbwnyivxktbjukspu \
  CRASH_ALERT_DASHBOARD_URL='https://your-app.example.com'
```

Then deploy `report-crash` again so new instances use the secrets:

```bash
npx --yes supabase@3.7.0 functions deploy report-crash --project-ref nmrnbwnyivxktbjukspu
```

If the project is already linked, you can omit `--remote=...` from the secrets command.

## Test it

1. Send a crash report with a new error message, as in the rollout checklist smoke test.
2. Confirm the chat or email notice arrives once.
3. Send a different report with the same error message and a new stack trace. Confirm it is stored and no notice arrives while the group is in cooldown.
4. Send the same report again. Confirm the response has `duplicate: true` and no second notice arrives.
5. If you set both channels, confirm both notices arrive.
6. Optional: wait for `CRASH_ALERT_COOLDOWN_MINUTES` minutes and send another new report in the same group. Confirm one new notice arrives. Or use a new error message to test a new group at once.
7. Optional: resolve the error group in the Crash Reports page, then send a new report in that group during the cooldown. Confirm the notice arrives at once and the group card shows the new alert time.

## Turn alerts off or fix problems

- To turn alerts off, delete the alert secrets in **Supabase Dashboard → Edge Functions → Secrets**, then deploy `report-crash` again.
- If no notice arrives, check **Edge Functions → report-crash → Logs** for:
  - `Crash chat alert failed` with an HTTP status.
  - `Crash email alert failed` with an HTTP status and Resend error.
  - `Crash email alert skipped` when one of the three email secrets is missing.
  - `report-crash alert error: alert cooldown check failed` when migration `19_crash_alert_cooldown.sql` or `20_crash_alert_state.sql` is missing, or when the `claim_crash_alert` RPC is missing.
  - `report-crash alert error: alert send failed` when all retries of a channel failed. The same error shows on the Crash Reports page.
- The `crash_alert_state` table keeps the last alert time and result for each error group. Platform admins can read it; only the service role can write it. Delete one row with the service role only if you need to reset that group's cooldown and clear its failed status.
- For a Resend `403` or `422`, check that `CRASH_ALERT_EMAIL_FROM` uses a verified domain and that `CRASH_ALERT_EMAIL_TO` is allowed.
- For a chat `403` or `404`, create a new webhook URL and set the secret again.
- If a webhook URL or API key leaks, revoke it in that service and set a new secret.
