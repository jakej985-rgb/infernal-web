import {
  buildChatPayload,
  buildCrashAlertText,
  DEFAULT_ALERT_COOLDOWN_MINUTES,
  type FetchLike,
  hasCrashAlertChannel,
  isCrashAlertRegression,
  notifyNewCrashReport,
  resolveAlertCooldownMinutes,
  resolveCrashReportLink,
  resolveEmailConfig,
} from "./alerts.ts";

function assert(condition: boolean, message: string): void {
  if (!condition) throw new Error(message);
}

function assertEquals(actual: unknown, expected: unknown, label: string): void {
  const actualJson = JSON.stringify(actual);
  const expectedJson = JSON.stringify(expected);
  if (actualJson !== expectedJson) {
    throw new Error(`${label}: expected ${expectedJson}, got ${actualJson}`);
  }
}

type RecordedCall = {
  url: string;
  headers: Record<string, string>;
  body: Record<string, unknown>;
};

function makeFetch(
  statusFor: (url: string) => number = () => 200,
  responseBody = "ok",
): { calls: RecordedCall[]; fetchImpl: FetchLike } {
  const calls: RecordedCall[] = [];
  const fetchImpl: FetchLike = async (input, init) => {
    const url = typeof input === "string"
      ? input
      : input instanceof URL
      ? input.toString()
      : input.url;
    calls.push({
      url,
      headers: { ...(init?.headers as Record<string, string> | undefined) },
      body: JSON.parse(String(init?.body ?? "null")),
    });
    return new Response(responseBody, { status: statusFor(url) });
  };
  return { calls, fetchImpl };
}

function envFrom(
  values: Record<string, string>,
): (name: string) => string | undefined {
  return (name) => values[name];
}

Deno.test("buildCrashAlertText includes safe fields and no stack trace", () => {
  const text = buildCrashAlertText({
    id: "report-123",
    errorMessage: "  Boom\n  at secret.ts:1  ",
    platform: "web",
    appVersion: "1.0.4",
    route: "/login",
    occurredAt: "2026-12-21T10:00:00.000Z",
  });

  assert(text.includes("Error: Boom at secret.ts:1"), "error is collapsed");
  assert(text.includes("Report ID: report-123"), "report id is present");
  assert(text.includes("Platform: web"), "platform is present");
  assert(text.includes("App version: 1.0.4"), "app version is present");
  assert(text.includes("Route: /login"), "route is present");
  assert(text.includes("Time: 2026-12-21T10:00:00.000Z"), "time is present");
  assert(!text.includes("\n  at secret.ts:1"), "error is single line");
});

Deno.test("buildCrashAlertText truncates long errors", () => {
  const text = buildCrashAlertText({
    id: "id",
    errorMessage: "x".repeat(500),
  });
  const errorLine = text.split("\n").find((line) => line.startsWith("Error: "));
  assert(errorLine !== undefined, "error line exists");
  assertEquals(errorLine!.length, "Error: ".length + 300, "error length");
  assert(errorLine!.endsWith("..."), "truncation marker is present");
});

Deno.test("buildChatPayload uses text for Slack and content for Discord", () => {
  assertEquals(
    buildChatPayload("https://hooks.slack.com/services/T/B/X", "hello"),
    { text: "hello" },
    "slack payload",
  );
  assertEquals(
    buildChatPayload(
      "https://chat.googleapis.com/v1/spaces/S/messages?key=K&token=T",
      "hello",
    ),
    { text: "hello" },
    "google chat payload",
  );
  assertEquals(
    buildChatPayload("https://discord.com/api/webhooks/1/token", "hello"),
    { content: "hello" },
    "discord payload",
  );
  assertEquals(
    buildChatPayload(
      "https://discord.com/api/webhooks/1/token",
      "x".repeat(2500),
    )
      .content.length,
    2000,
    "discord length cap",
  );
  assertEquals(
    buildChatPayload("https://hooks.slack.com/services/T/B/X", "x".repeat(5000))
      .text.length,
    4000,
    "chat length cap",
  );
});

Deno.test("resolveEmailConfig requires all email settings", () => {
  const complete = resolveEmailConfig(envFrom({
    RESEND_API_KEY: "re_test",
    CRASH_ALERT_EMAIL_TO: "a@example.com, b@example.com",
    CRASH_ALERT_EMAIL_FROM: "Alerts <alerts@example.com>",
  }));
  assert(complete.config !== null, "complete config is accepted");
  assertEquals(complete.partial, false, "complete config is not partial");
  assertEquals(
    complete.config!.recipients,
    ["a@example.com", "b@example.com"],
    "recipients",
  );

  const partial = resolveEmailConfig(envFrom({ RESEND_API_KEY: "re_test" }));
  assertEquals(partial.config, null, "partial config has no config");
  assertEquals(partial.partial, true, "partial config is flagged");

  const none = resolveEmailConfig(envFrom({}));
  assertEquals(none.config, null, "no config");
  assertEquals(none.partial, false, "no config is not partial");
});

Deno.test("resolveAlertCooldownMinutes uses the default for bad values", () => {
  assertEquals(resolveAlertCooldownMinutes(envFrom({})), 60, "default");
  assertEquals(
    resolveAlertCooldownMinutes(
      envFrom({ CRASH_ALERT_COOLDOWN_MINUTES: "15" }),
    ),
    15,
    "custom minutes",
  );
  assertEquals(
    resolveAlertCooldownMinutes(
      envFrom({ CRASH_ALERT_COOLDOWN_MINUTES: " 90 " }),
    ),
    90,
    "trimmed minutes",
  );
  assertEquals(
    resolveAlertCooldownMinutes(envFrom({ CRASH_ALERT_COOLDOWN_MINUTES: "0" })),
    DEFAULT_ALERT_COOLDOWN_MINUTES,
    "zero is rejected",
  );
  assertEquals(
    resolveAlertCooldownMinutes(
      envFrom({ CRASH_ALERT_COOLDOWN_MINUTES: "-5" }),
    ),
    DEFAULT_ALERT_COOLDOWN_MINUTES,
    "negative is rejected",
  );
  assertEquals(
    resolveAlertCooldownMinutes(
      envFrom({ CRASH_ALERT_COOLDOWN_MINUTES: "abc" }),
    ),
    DEFAULT_ALERT_COOLDOWN_MINUTES,
    "text is rejected",
  );
  assertEquals(
    resolveAlertCooldownMinutes(
      envFrom({ CRASH_ALERT_COOLDOWN_MINUTES: "999999" }),
    ),
    DEFAULT_ALERT_COOLDOWN_MINUTES,
    "too large is rejected",
  );
});

Deno.test("hasCrashAlertChannel needs a complete alert channel", () => {
  assertEquals(hasCrashAlertChannel(envFrom({})), false, "no channel");
  assertEquals(
    hasCrashAlertChannel(envFrom({ RESEND_API_KEY: "re_test" })),
    false,
    "partial email setup is not a channel",
  );
  assertEquals(
    hasCrashAlertChannel(
      envFrom({
        CRASH_ALERT_WEBHOOK_URL: "https://hooks.slack.com/services/T/B/X",
      }),
    ),
    true,
    "chat webhook is a channel",
  );
  assertEquals(
    hasCrashAlertChannel(
      envFrom({
        RESEND_API_KEY: "re_test",
        CRASH_ALERT_EMAIL_TO: "ops@example.com",
        CRASH_ALERT_EMAIL_FROM: "Alerts <alerts@example.com>",
      }),
    ),
    true,
    "complete email setup is a channel",
  );
});

Deno.test("notifyNewCrashReport sends nothing when no secret is set", async () => {
  const { calls, fetchImpl } = makeFetch();
  const outcome = await notifyNewCrashReport(
    { id: "id", errorMessage: "Boom" },
    { env: envFrom({}), fetchImpl },
  );
  assertEquals(calls.length, 0, "no requests");
  assertEquals(outcome, { ok: true, error: null, channels: [] }, "outcome");
});

Deno.test("notifyNewCrashReport sends to chat and email when both are set", async () => {
  const { calls, fetchImpl } = makeFetch();
  const outcome = await notifyNewCrashReport(
    {
      id: "id-1",
      errorMessage: "Boom",
      platform: "web",
      appVersion: "1.0.4",
      route: "/home",
    },
    {
      env: envFrom({
        CRASH_ALERT_WEBHOOK_URL: "https://hooks.slack.com/services/T/B/X",
        RESEND_API_KEY: "re_test_key",
        CRASH_ALERT_EMAIL_TO: "ops@example.com, owner@example.com",
        CRASH_ALERT_EMAIL_FROM: "Infernal Alerts <alerts@example.com>",
        CRASH_ALERT_DASHBOARD_URL: "https://app.example.com/",
      }),
      fetchImpl,
    },
  );

  assertEquals(calls.length, 2, "two requests");
  assertEquals(outcome.ok, true, "outcome is ok");
  assertEquals(outcome.channels.length, 2, "two channel results");
  const chat = calls.find((call) => call.url.includes("hooks.slack.com"));
  assert(chat !== undefined, "chat request exists");
  const chatText = String(chat!.body.text ?? "");
  assert(chatText.length > 0, "chat text exists");
  assert(chatText.includes("New crash report"), "chat has title");
  assert(chatText.includes("Report ID: id-1"), "chat has report id");
  assert(
    chatText.includes("Review it: https://app.example.com/admin/crash-reports"),
    "chat has the Crash Reports link",
  );
  assert(!chatText.includes("re_test_key"), "chat has no api key");

  const email = calls.find((call) =>
    call.url === "https://api.resend.com/emails"
  );
  assert(email !== undefined, "email request exists");
  assertEquals(
    email!.headers.Authorization,
    "Bearer re_test_key",
    "email auth header",
  );
  assertEquals(
    email!.body.from,
    "Infernal Alerts <alerts@example.com>",
    "email from",
  );
  assertEquals(
    email!.body.to,
    ["ops@example.com", "owner@example.com"],
    "email to",
  );
  assert(
    String(email!.body.subject).startsWith("New crash report: Boom"),
    "email subject",
  );
  assert(String(email!.body.text).includes("Report ID: id-1"), "email body");
});

Deno.test("notifyNewCrashReport sends Discord content payload", async () => {
  const { calls, fetchImpl } = makeFetch();
  await notifyNewCrashReport(
    { id: "id-2", errorMessage: "Boom" },
    {
      env: envFrom({
        CRASH_ALERT_WEBHOOK_URL: "https://discord.com/api/webhooks/1/token",
      }),
      fetchImpl,
    },
  );
  assertEquals(calls.length, 1, "one request");
  assert(typeof calls[0].body.content === "string", "discord content exists");
  assert(calls[0].body.text === undefined, "discord text is omitted");
});

Deno.test("chat failure does not stop email or throw", async () => {
  const { calls, fetchImpl } = makeFetch((url) =>
    url.includes("hooks.slack.com") ? 503 : 200
  );
  const errors: string[] = [];
  const outcome = await notifyNewCrashReport(
    { id: "id-3", errorMessage: "Boom" },
    {
      env: envFrom({
        CRASH_ALERT_WEBHOOK_URL:
          "https://hooks.slack.com/services/T/B/secret-token",
        RESEND_API_KEY: "re_test_key",
        CRASH_ALERT_EMAIL_TO: "ops@example.com",
        CRASH_ALERT_EMAIL_FROM: "Alerts <alerts@example.com>",
      }),
      fetchImpl,
      logError: (message) => errors.push(message),
      retryDelayMs: 0,
    },
  );

  assertEquals(calls.length, 3, "chat retried once, email still sent");
  assert(
    calls.some((call) => call.url === "https://api.resend.com/emails"),
    "email request",
  );
  assertEquals(errors.length, 1, "one error logged");
  assert(errors[0].includes("HTTP 503"), "error has status");
  assert(!errors[0].includes("secret-token"), "error has no webhook token");
  assertEquals(outcome.ok, false, "outcome is failed");
  assertEquals(
    outcome.error,
    "chat: HTTP 503",
    "outcome keeps the channel error",
  );
  assertEquals(
    outcome.channels.map((channel) => [channel.channel, channel.ok]),
    [["chat", false], ["email", true]],
    "channel results",
  );
});

Deno.test("partial email settings are skipped with a warning", async () => {
  const { calls, fetchImpl } = makeFetch();
  const warnings: string[] = [];
  await notifyNewCrashReport(
    { id: "id-4", errorMessage: "Boom" },
    {
      env: envFrom({ RESEND_API_KEY: "re_test_key" }),
      fetchImpl,
      logWarn: (message) => warnings.push(message),
    },
  );

  assertEquals(calls.length, 0, "no requests");
  assertEquals(warnings.length, 1, "one warning logged");
  assert(warnings[0].includes("RESEND_API_KEY"), "warning names the setting");
});

Deno.test("email failure is logged and does not throw", async () => {
  const { calls, fetchImpl } = makeFetch(
    () => 422,
    '{"message":"invalid from"}',
  );
  const errors: string[] = [];
  const outcome = await notifyNewCrashReport(
    { id: "id-5", errorMessage: "Boom" },
    {
      env: envFrom({
        RESEND_API_KEY: "re_test_key",
        CRASH_ALERT_EMAIL_TO: "ops@example.com",
        CRASH_ALERT_EMAIL_FROM: "Alerts <alerts@example.com>",
      }),
      fetchImpl,
      logError: (message) => errors.push(message),
      retryDelayMs: 0,
    },
  );

  assertEquals(calls.length, 2, "email retried once");
  assertEquals(errors.length, 1, "one error logged");
  assert(errors[0].includes("HTTP 422"), "error has status");
  assert(errors[0].includes("invalid from"), "error has response detail");
  assertEquals(outcome.ok, false, "outcome is failed");
  assert(outcome.error!.includes("HTTP 422"), "outcome has status");
  assert(outcome.error!.includes("invalid from"), "outcome has detail");
});

Deno.test("notifyNewCrashReport retries a failed channel once", async () => {
  let attempts = 0;
  const { calls, fetchImpl } = makeFetch(() => (attempts++ === 0 ? 503 : 200));
  const errors: string[] = [];
  const outcome = await notifyNewCrashReport(
    { id: "id-6", errorMessage: "Boom" },
    {
      env: envFrom({
        CRASH_ALERT_WEBHOOK_URL: "https://hooks.slack.com/services/T/B/X",
      }),
      fetchImpl,
      logError: (message) => errors.push(message),
      retryDelayMs: 0,
    },
  );

  assertEquals(calls.length, 2, "two attempts");
  assertEquals(errors.length, 0, "no error logged after the retry");
  assertEquals(outcome.ok, true, "outcome is ok");
  assertEquals(
    outcome.channels,
    [{ channel: "chat", ok: true, error: null }],
    "channel result",
  );
});

Deno.test("notifyNewCrashReport falls back to the plain review line", async () => {
  const { calls, fetchImpl } = makeFetch();
  await notifyNewCrashReport(
    { id: "id-7", errorMessage: "Boom" },
    {
      env: envFrom({
        CRASH_ALERT_WEBHOOK_URL: "https://hooks.slack.com/services/T/B/X",
      }),
      fetchImpl,
    },
  );
  const chatText = String(calls[0].body.text ?? "");
  assert(
    chatText.includes(
      "Open the Crash Reports page in the admin dashboard to review it.",
    ),
    "default review line",
  );
  assert(!chatText.includes("Review it:"), "no link line");
});

Deno.test("buildCrashAlertText includes the link when given", () => {
  const text = buildCrashAlertText(
    { id: "id", errorMessage: "Boom" },
    "https://app.example.com/admin/crash-reports",
  );
  assert(
    text.includes("Review it: https://app.example.com/admin/crash-reports"),
    "link line",
  );
  assert(
    !text.includes("Open the Crash Reports page"),
    "default line is replaced",
  );
});

Deno.test("resolveCrashReportLink builds a safe Crash Reports link", () => {
  assertEquals(
    resolveCrashReportLink(
      envFrom({ CRASH_ALERT_DASHBOARD_URL: "https://app.example.com/" }),
    ),
    "https://app.example.com/admin/crash-reports",
    "trailing slash",
  );
  assertEquals(
    resolveCrashReportLink(
      envFrom({ CRASH_ALERT_DASHBOARD_URL: "https://app.example.com/base" }),
    ),
    "https://app.example.com/base/admin/crash-reports",
    "base path",
  );
  assertEquals(
    resolveCrashReportLink(envFrom({ CRASH_ALERT_DASHBOARD_URL: " " })),
    null,
    "missing url",
  );
  assertEquals(
    resolveCrashReportLink(
      envFrom({ CRASH_ALERT_DASHBOARD_URL: "javascript:alert(1)" }),
    ),
    null,
    "non-http url",
  );
  assertEquals(
    resolveCrashReportLink(
      envFrom({ CRASH_ALERT_DASHBOARD_URL: "not a url" }),
    ),
    null,
    "bad url",
  );
});

Deno.test("isCrashAlertRegression needs only resolved reports before", () => {
  assertEquals(isCrashAlertRegression([]), false, "empty group");
  assertEquals(isCrashAlertRegression([true, true]), true, "all resolved");
  assertEquals(
    isCrashAlertRegression([true, false]),
    false,
    "open report in group",
  );
  assertEquals(isCrashAlertRegression([false]), false, "open group");
});
