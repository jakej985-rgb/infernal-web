// Optional new-crash alerts for report-crash.
//
// Both channels stay off until secrets are set:
//   Chat:     CRASH_ALERT_WEBHOOK_URL (Slack, Discord, or Google Chat webhook)
//   Email:    RESEND_API_KEY, CRASH_ALERT_EMAIL_TO, CRASH_ALERT_EMAIL_FROM
//   Cooldown: CRASH_ALERT_COOLDOWN_MINUTES (default 60)
//
// Alerts are best effort. A failed alert must never stop crash report storage.

export type CrashAlertReport = {
  id: string;
  errorMessage: string;
  platform?: string | null;
  appVersion?: string | null;
  route?: string | null;
  occurredAt?: string | null;
};

export type AlertEnv = (name: string) => string | undefined;
export type FetchLike = (
  input: string | URL | Request,
  init?: RequestInit,
) => Promise<Response>;
export type AlertLogger = (message: string) => void;

export type EmailConfig = {
  apiKey: string;
  from: string;
  recipients: string[];
};

type NotifyOptions = {
  env?: AlertEnv;
  fetchImpl?: FetchLike;
  logError?: AlertLogger;
  logWarn?: AlertLogger;
};

const ALERT_TIMEOUT_MS = 5000;
const MAX_ERROR_PREVIEW = 300;
const MAX_CHAT_TEXT = 4000;
const MAX_DISCORD_TEXT = 2000;
const RESEND_API_URL = "https://api.resend.com/emails";
export const DEFAULT_ALERT_COOLDOWN_MINUTES = 60;
const MAX_ALERT_COOLDOWN_MINUTES = 43200;

function clean(value: string | null | undefined): string {
  return typeof value === "string" ? value.trim() : "";
}

function collapse(value: string): string {
  return value.replace(/\s+/g, " ").trim();
}

// Whole minutes from 1 to 43200 (30 days). Any other value uses the default.
export function resolveAlertCooldownMinutes(env: AlertEnv): number {
  const raw = clean(env("CRASH_ALERT_COOLDOWN_MINUTES"));
  if (!/^\d+$/.test(raw)) return DEFAULT_ALERT_COOLDOWN_MINUTES;
  const minutes = Number(raw);
  if (minutes < 1 || minutes > MAX_ALERT_COOLDOWN_MINUTES) {
    return DEFAULT_ALERT_COOLDOWN_MINUTES;
  }
  return minutes;
}

export function buildCrashAlertText(report: CrashAlertReport): string {
  const error = collapse(report.errorMessage);
  const preview = error.length > MAX_ERROR_PREVIEW
    ? `${error.slice(0, MAX_ERROR_PREVIEW - 3)}...`
    : error;

  const lines = [
    "New crash report",
    `Error: ${preview || "(empty)"}`,
    `Report ID: ${report.id}`,
  ];

  const platform = clean(report.platform);
  const appVersion = clean(report.appVersion);
  const route = clean(report.route);
  const occurredAt = clean(report.occurredAt);

  if (platform) lines.push(`Platform: ${platform}`);
  if (appVersion) lines.push(`App version: ${appVersion}`);
  if (route) lines.push(`Route: ${route}`);
  if (occurredAt) lines.push(`Time: ${occurredAt}`);
  lines.push(
    "Open the Crash Reports page in the admin dashboard to review it.",
  );

  return lines.join("\n");
}

export function buildChatPayload(
  webhookUrl: string,
  text: string,
): Record<string, string> {
  let hostname = "";
  try {
    hostname = new URL(webhookUrl).hostname.toLowerCase();
  } catch {
    // Keep the default text payload.
  }

  const isDiscord = hostname === "discord.com" ||
    hostname.endsWith(".discord.com") ||
    hostname === "discordapp.com" ||
    hostname.endsWith(".discordapp.com");

  if (isDiscord) {
    return { content: text.slice(0, MAX_DISCORD_TEXT) };
  }
  return { text: text.slice(0, MAX_CHAT_TEXT) };
}

export function resolveEmailConfig(
  env: AlertEnv,
): { config: EmailConfig | null; partial: boolean } {
  const apiKey = clean(env("RESEND_API_KEY"));
  const from = clean(env("CRASH_ALERT_EMAIL_FROM"));
  const rawTo = clean(env("CRASH_ALERT_EMAIL_TO"));
  const recipients = rawTo
    .split(",")
    .map((item) => item.trim())
    .filter(Boolean);

  const hasAny = Boolean(apiKey || from || rawTo);
  const config = apiKey && from && recipients.length > 0
    ? { apiKey, from, recipients }
    : null;

  return { config, partial: hasAny && !config };
}

export function hasCrashAlertChannel(env: AlertEnv): boolean {
  if (clean(env("CRASH_ALERT_WEBHOOK_URL"))) return true;
  return resolveEmailConfig(env).config !== null;
}

export function logPartialEmailSetup(
  env: AlertEnv,
  logWarn: AlertLogger,
): void {
  if (resolveEmailConfig(env).partial) {
    logWarn(
      "Crash email alert skipped: set RESEND_API_KEY, " +
        "CRASH_ALERT_EMAIL_TO, and CRASH_ALERT_EMAIL_FROM together.",
    );
  }
}

async function postJson(
  fetchImpl: FetchLike,
  url: string,
  body: unknown,
  headers: Record<string, string> = {},
): Promise<Response> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), ALERT_TIMEOUT_MS);
  try {
    return await fetchImpl(url, {
      method: "POST",
      headers: { "Content-Type": "application/json", ...headers },
      body: JSON.stringify(body),
      signal: controller.signal,
    });
  } finally {
    clearTimeout(timer);
  }
}

async function sendChatAlert(
  webhookUrl: string,
  text: string,
  fetchImpl: FetchLike,
): Promise<void> {
  const response = await postJson(
    fetchImpl,
    webhookUrl,
    buildChatPayload(webhookUrl, text),
  );
  if (!response.ok) {
    throw new Error(`HTTP ${response.status}`);
  }
}

async function sendEmailAlert(
  config: EmailConfig,
  text: string,
  report: CrashAlertReport,
  fetchImpl: FetchLike,
): Promise<void> {
  const error = collapse(report.errorMessage);
  const subjectPreview = error.length > 100
    ? `${error.slice(0, 97)}...`
    : error || "Unknown error";

  const response = await postJson(
    fetchImpl,
    RESEND_API_URL,
    {
      from: config.from,
      to: config.recipients,
      subject: `New crash report: ${subjectPreview}`,
      text,
    },
    { Authorization: `Bearer ${config.apiKey}` },
  );

  if (!response.ok) {
    const detail = collapse(await response.text().catch(() => "")).slice(
      0,
      300,
    );
    throw new Error(
      `HTTP ${response.status}${detail ? `: ${detail}` : ""}`,
    );
  }
}

function defaultEnv(name: string): string | undefined {
  return typeof Deno !== "undefined" ? Deno.env.get(name) : undefined;
}

export async function notifyNewCrashReport(
  report: CrashAlertReport,
  options: NotifyOptions = {},
): Promise<void> {
  const env = options.env ?? defaultEnv;
  const fetchImpl: FetchLike = options.fetchImpl ??
    ((input, init) => fetch(input, init));
  const logError = options.logError ??
    ((message: string) => console.error(message));
  const logWarn = options.logWarn ??
    ((message: string) => console.warn(message));

  const text = buildCrashAlertText(report);
  const jobs: Promise<void>[] = [];

  const webhookUrl = clean(env("CRASH_ALERT_WEBHOOK_URL"));
  if (webhookUrl) {
    jobs.push(
      sendChatAlert(webhookUrl, text, fetchImpl).catch((error) => {
        const detail = error instanceof Error ? error.message : String(error);
        logError(`Crash chat alert failed: ${detail}`);
      }),
    );
  }

  const { config: emailConfig } = resolveEmailConfig(env);
  logPartialEmailSetup(env, logWarn);
  if (emailConfig) {
    jobs.push(
      sendEmailAlert(emailConfig, text, report, fetchImpl).catch((error) => {
        const detail = error instanceof Error ? error.message : String(error);
        logError(`Crash email alert failed: ${detail}`);
      }),
    );
  }

  await Promise.all(jobs);
}
