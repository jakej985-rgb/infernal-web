import { assertEquals, assertStringIncludes } from "jsr:@std/assert@1";
import {
  escapeHtml,
  formatFromHeader,
  formatPlainTextEmailHtml,
  resolveFallbackSubject,
} from "./email_format.ts";

Deno.test("escapeHtml escapes dangerous HTML characters", () => {
  assertEquals(
    escapeHtml(`<script>alert("x" & 'y')</script>`),
    "&lt;script&gt;alert(&quot;x&quot; &amp; &#39;y&#39;)&lt;/script&gt;",
  );
});

Deno.test("formatPlainTextEmailHtml preserves paragraphs and line breaks", () => {
  const html = formatPlainTextEmailHtml(
    "Hi Alex,\n\nLine 1\nLine 2\n\nThanks,\nInk & Steel",
  );
  assertStringIncludes(html, "<p style=\"margin:0 0 12px 0;\">Hi Alex,</p>");
  assertStringIncludes(html, "Line 1<br>Line 2");
  assertStringIncludes(html, "Thanks,<br>Ink &amp; Steel");
});

Deno.test("formatFromHeader quotes sanitized display name or returns email", () => {
  assertEquals(
    formatFromHeader('Ink & Steel "Main"\r\n', "studio@example.com"),
    '"Ink & Steel Main" <studio@example.com>',
  );
  assertEquals(formatFromHeader("   ", "studio@example.com"), "studio@example.com");
  assertEquals(formatFromHeader(null, "studio@example.com"), "studio@example.com");
});

Deno.test("resolveFallbackSubject avoids legacy Ritual Confirmation jargon", () => {
  assertEquals(resolveFallbackSubject("  Hello there  ", "Ink & Steel"), "Hello there");
  assertEquals(resolveFallbackSubject("", "Ink & Steel"), "Message from Ink & Steel");
  assertEquals(resolveFallbackSubject(null, ""), "Studio Message");
});
