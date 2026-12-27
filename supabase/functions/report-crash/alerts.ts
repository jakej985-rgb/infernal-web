// Optional new-crash alerts for report-crash.
//
// Both channels stay off until secrets are set:
//   Chat:     CRASH_ALERT_WEBHOOK_URL (Slack, Discord, or Google Chat webhook)
//   Email:    RESEND_API_KEY, CRASH_ALERT_EMAIL_TO, CRASH_ALERT_EMAIL_FROM
//   Cooldown: CRASH_ALERT_COOLDOWN_MINUTES (default 60)
//   Link:     CRASH_ALERT_DASHBOARD_URL (optional app base URL)
//
// Alerts are best effort. A failed alert must never stop crash report storage.

import { redactSensitiveUrls } from "../shared/storage/security_utils.ts";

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

export type AlertChannelOutcome = {
  channel: "chat" | "email";
  ok: boolean;
  error: string | null;
};

export type AlertOutcome = {
  ok: boolean;
  error: string | null;
  channels: AlertChannelOutcome[];
};

type NotifyOptions = {
  env?: AlertEnv;
  fetchImpl?: FetchLike;
  logError?: AlertLogger;
  logWarn?: AlertLogger;
  retryDelayMs?: number;
};

const ALERT_TIMEOUT_MS = 5000;
const ALERT_RETRY_DELAY_MS = 1000;
const MAX_ERROR_PREVIEW = 300;
const MAX_CHAT_TEXT = 4000;
const MAX_DISCORD_TEXT = 2000;
const RESEND_API_URL = "https://api.resend.com/emails";
const CRASH_REPORTS_PATH = "/admin/crash-reports";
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

// Link to the Crash Reports page, or null when the base URL is missing or not
// http(s).
export function resolveCrashReportLink(env: AlertEnv): string | null {
  const raw = clean(env("CRASH_ALERT_DASHBOARD_URL"));
  if (!raw) return null;
  let url: URL;
  try {
    url = new URL(raw);
  } catch {
    return null;
  }
  if (url.protocol !== "https:" && url.protocol !== "http:") return null;
  const basePath = url.pathname.replace(/\/+$/, "");
  return `${url.origin}${basePath}${CRASH_REPORTS_PATH}`;
}

// A regression is a new report in a group that only had resolved reports
// before this report.
export function isCrashAlertRegression(previousResolved: boolean[]): boolean {
  return previousResolved.length > 0 &&
    previousResolved.every((resolved) => resolved === true);
}

export function buildCrashAlertText(
  report: CrashAlertReport,
  link?: string | null,
): string {
  const error = collapse(redactSensitiveUrls(report.errorMessage));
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
  const route = clean(redactSensitiveUrls(report.route ?? ""));
  const occurredAt = clean(report.occurredAt);

  if (platform) lines.push(`Platform: ${platform}`);
  if (appVersion) lines.push(`App version: ${appVersion}`);
  if (route) lines.push(`Route: ${route}`);
  if (occurredAt) lines.push(`Time: ${occurredAt}`);
  const cleanLink = clean(link);
  if (cleanLink) {
    lines.push(`Review it: ${cleanLink}`);
  } else {
    lines.push(
      "Open the Crash Reports page in the admin dashboard to review it.",
    );
  }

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
  const error = collapse(redactSensitiveUrls(report.errorMessage));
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

// Runs one channel. A failed send is tried once more after a short pause.
async function runChannel(
  channel: "chat" | "email",
  send: () => Promise<void>,
  retryDelayMs: number,
): Promise<AlertChannelOutcome> {
  let lastError = "Unknown error";
  for (let attempt = 0; attempt < 2; attempt += 1) {
    try {
      await send();
      return { channel, ok: true, error: null };
    } catch (error) {
      lastError = redactSensitiveUrls(
        error instanceof Error ? error.message : String(error),
      );
      if (attempt === 0 && retryDelayMs > 0) {
        await new Promise((resolve) => setTimeout(resolve, retryDelayMs));
      }
    }
  }
  return { channel, ok: false, error: lastError };
}

function defaultEnv(name: string): string | undefined {
  return typeof Deno !== "undefined" ? Deno.env.get(name) : undefined;
}

export async function notifyNewCrashReport(
  report: CrashAlertReport,
  options: NotifyOptions = {},
): Promise<AlertOutcome> {
  const env = options.env ?? defaultEnv;
  const fetchImpl: FetchLike = options.fetchImpl ??
    ((input, init) => fetch(input, init));
  const logError = options.logError ??
    ((message: string) => console.error(message));
  const logWarn = options.logWarn ??
    ((message: string) => console.warn(message));
  const retryDelayMs = options.retryDelayMs ?? ALERT_RETRY_DELAY_MS;

  const text = buildCrashAlertText(report, resolveCrashReportLink(env));
  const jobs: Promise<AlertChannelOutcome>[] = [];

  const webhookUrl = clean(env("CRASH_ALERT_WEBHOOK_URL"));
  if (webhookUrl) {
    jobs.push(
      runChannel(
        "chat",
        () => sendChatAlert(webhookUrl, text, fetchImpl),
        retryDelayMs,
      ),
    );
  }

  const { config: emailConfig } = resolveEmailConfig(env);
  logPartialEmailSetup(env, logWarn);
  if (emailConfig) {
    jobs.push(
      runChannel(
        "email",
        () => sendEmailAlert(emailConfig, text, report, fetchImpl),
        retryDelayMs,
      ),
    );
  }

  const channels = await Promise.all(jobs);
  const failed = channels.filter((channel) => !channel.ok);
  for (const channel of failed) {
    logError(`Crash ${channel.channel} alert failed: ${channel.error}`);
  }

  return {
    ok: failed.length === 0,
    error: failed.length === 0
      ? null
      : failed.map((channel) => `${channel.channel}: ${channel.error}`).join(
        "; ",
      ),
    channels,
  };
}
