// Pure RFC 5545 iCalendar (.ics) builder for studio subscription feeds.
// Privacy boundary: emits only date/time, shop label, client display name,
// service title, and appointment status. Never emits phone, email, price,
// deposit details, or private internal notes.

export interface IcsAppointmentRow {
  id: string;
  client_name?: string | null;
  title?: string | null;
  status?: string | null;
  start_time: string;
  end_time: string;
  updated_at?: string | null;
}

export function escapeIcsText(value: string): string {
  return value
    .replaceAll("\\", "\\\\")
    .replaceAll(";", "\\;")
    .replaceAll(",", "\\,")
    .replaceAll(/\r?\n/g, "\\n");
}

export function formatIcsUtc(date: Date): string {
  const pad = (n: number) => String(n).padStart(2, "0");
  return (
    `${date.getUTCFullYear()}` +
    `${pad(date.getUTCMonth() + 1)}` +
    `${pad(date.getUTCDate())}T` +
    `${pad(date.getUTCHours())}` +
    `${pad(date.getUTCMinutes())}` +
    `${pad(date.getUTCSeconds())}Z`
  );
}

// Folds RFC 5545 content lines to <= 75 UTF-8 octets using CRLF + single space.
export function foldIcsLine(line: string): string {
  const encoder = new TextEncoder();
  if (encoder.encode(line).length <= 75) return line;

  const chunks: string[] = [];
  let current = "";
  let currentBytes = 0;
  let limit = 75;

  for (const ch of line) {
    const chBytes = encoder.encode(ch).length;
    if (currentBytes + chBytes > limit && current.length > 0) {
      chunks.push(current);
      current = ` ${ch}`;
      currentBytes = 1 + chBytes;
      limit = 75;
    } else {
      current += ch;
      currentBytes += chBytes;
    }
  }
  if (current.length > 0) chunks.push(current);
  return chunks.join("\r\n");
}

export function buildIcsCalendar(params: {
  calendarName: string;
  appointments: IcsAppointmentRow[];
  now?: Date;
}): string {
  const now = params.now ?? new Date();
  const calName = params.calendarName.trim() || "Studio Calendar";
  const lines: string[] = [
    "BEGIN:VCALENDAR",
    "VERSION:2.0",
    "PRODID:-//Infernal Ink & Steel//Studio Calendar Feed//EN",
    "CALSCALE:GREGORIAN",
    "METHOD:PUBLISH",
    `X-WR-CALNAME:${escapeIcsText(calName)}`,
    "REFRESH-INTERVAL;VALUE=DURATION:PT1H",
    "X-PUBLISHED-TTL:PT1H",
  ];

  for (const appt of params.appointments) {
    const statusLower = (appt.status ?? "").trim().toLowerCase();
    if (statusLower === "cancelled" || statusLower === "canceled") continue;
    const start = new Date(appt.start_time);
    const end = new Date(appt.end_time);
    if (Number.isNaN(start.getTime()) || Number.isNaN(end.getTime())) continue;
    if (end.getTime() < start.getTime()) continue;

    const updated = appt.updated_at ? new Date(appt.updated_at) : now;
    const dtStamp = Number.isNaN(updated.getTime()) ? now : updated;

    const client = (appt.client_name ?? "").trim() || "Client";
    const service = (appt.title ?? "").trim() || "Appointment";
    const summary = `${calName} — ${client} (${service})`;
    const icsStatus = statusLower === "completed" ? "CONFIRMED" : "CONFIRMED";

    lines.push("BEGIN:VEVENT");
    lines.push(`UID:${escapeIcsText(appt.id)}@infernal-web`);
    lines.push(`DTSTAMP:${formatIcsUtc(dtStamp)}`);
    lines.push(`DTSTART:${formatIcsUtc(start)}`);
    lines.push(`DTEND:${formatIcsUtc(end)}`);
    lines.push(`SUMMARY:${escapeIcsText(summary)}`);
    lines.push(`STATUS:${icsStatus}`);
    lines.push("TRANSP:OPAQUE");
    lines.push("END:VEVENT");
  }

  lines.push("END:VCALENDAR");
  return `${lines.map(foldIcsLine).join("\r\n")}\r\n`;
}

export async function sha256Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(value),
  );
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

export function generateFeedToken(): string {
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  return Array.from(bytes)
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

export const FEED_TOKEN_PATTERN = /^[0-9a-f]{64}$/;
