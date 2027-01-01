import { assertEquals, assertStringIncludes } from "https://deno.land/std@0.168.0/testing/asserts.ts";
import {
  buildIcsCalendar,
  escapeIcsText,
  FEED_TOKEN_PATTERN,
  foldIcsLine,
  formatIcsUtc,
  generateFeedToken,
  sha256Hex,
} from "./ics.ts";

Deno.test("escapes RFC 5545 special characters", () => {
  assertEquals(escapeIcsText("A\\B;C,D\nE\r\nF"), "A\\\\B\\;C\\,D\\nE\\nF");
});

Deno.test("formats UTC timestamps accurately", () => {
  assertEquals(
    formatIcsUtc(new Date("2026-12-31T08:05:09.000Z")),
    "20261231T080509Z",
  );
});

Deno.test("folds lines longer than 75 octets with CRLF space", () => {
  const folded = foldIcsLine(`SUMMARY:${"A".repeat(120)}`);
  const parts = folded.split("\r\n");
  assertEquals(parts.length >= 2, true);
  for (const part of parts) {
    assertEquals(new TextEncoder().encode(part).length <= 75, true);
  }
  assertEquals(parts[1].startsWith(" "), true);
});

Deno.test("builds valid CRLF calendar, omits cancelled, preserves privacy", () => {
  const ics = buildIcsCalendar({
    calendarName: "Ink & Steel",
    now: new Date("2026-12-31T00:00:00Z"),
    appointments: [
      {
        id: "appt-1",
        client_name: "Ada, Lovelace",
        title: "Sleeve",
        status: "Scheduled",
        start_time: "2027-01-02T18:00:00Z",
        end_time: "2027-01-02T20:00:00Z",
        updated_at: "2026-12-30T12:00:00Z",
      },
      {
        id: "appt-cancelled",
        client_name: "Hidden",
        title: "Cancel Me",
        status: "Cancelled",
        start_time: "2027-01-03T18:00:00Z",
        end_time: "2027-01-03T19:00:00Z",
      },
    ],
  });

  assertStringIncludes(ics, "BEGIN:VCALENDAR\r\n");
  assertStringIncludes(ics, "X-WR-CALNAME:Ink & Steel\r\n");
  assertStringIncludes(ics, "UID:appt-1@infernal-web\r\n");
  assertStringIncludes(ics, "SUMMARY:Ink & Steel — Ada\\, Lovelace (Sleeve)\r\n");
  assertEquals(ics.includes("appt-cancelled"), false);
  assertEquals(ics.includes("DESCRIPTION:"), false);
  assertEquals(ics.endsWith("END:VCALENDAR\r\n"), true);
});

Deno.test("generates 256-bit hex tokens matching pattern and SHA-256 hash", async () => {
  const token = generateFeedToken();
  assertEquals(FEED_TOKEN_PATTERN.test(token), true);
  const hash = await sha256Hex(token);
  assertEquals(FEED_TOKEN_PATTERN.test(hash), true);
  assertEquals(hash !== token, true);
});
