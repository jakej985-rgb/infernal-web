import { sanitizeHeaderValue } from "./integration_security.ts";

/** Escapes HTML special characters to prevent broken rendering or injection. */
export function escapeHtml(text: string): string {
  return text
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");
}

/**
 * Converts plain-text outbound emails (multi-line reminders, confirmations,
 * and quick studio messages) into clean, readable HTML paragraphs with `<br>`
 * line breaks so Gmail and Outlook preserve formatting safely.
 */
export function formatPlainTextEmailHtml(plainText: string): string {
  const normalized = plainText.replace(/\r\n/g, "\n").replace(/\r/g, "\n").trim();
  if (!normalized) return "";
  const paragraphs = normalized
    .split(/\n{2,}/)
    .map((block) => block.trim())
    .filter((block) => block.length > 0)
    .map(
      (block) =>
        `<p style="margin:0 0 12px 0;">${escapeHtml(block).replaceAll("\n", "<br>")}</p>`,
    )
    .join("");
  return (
    '<div style="font-family:-apple-system,BlinkMacSystemFont,\'Segoe UI\',' +
    'Roboto,Arial,sans-serif;font-size:15px;line-height:1.5;color:#1a1a1a;">' +
    `${paragraphs}</div>`
  );
}

/**
 * Formats a safe RFC-5322 `From` header including the studio display name
 * when present, falling back to the bare email address.
 */
export function formatFromHeader(
  displayName: string | null | undefined,
  email: string,
): string {
  const safeEmail = sanitizeHeaderValue(email, 254);
  const cleanName = sanitizeHeaderValue(displayName ?? "", 100)
    .replace(/["<>\\]/g, "")
    .trim();
  if (!cleanName) return safeEmail;
  return `"${cleanName}" <${safeEmail}>`;
}

/**
 * Resolves an outbound email subject without occult fallback jargon.
 */
export function resolveFallbackSubject(
  rawSubject: string | null | undefined,
  shopName: string | null | undefined,
): string {
  const cleanSubject = sanitizeHeaderValue(rawSubject ?? "", 200);
  if (cleanSubject) return cleanSubject;
  const cleanShop = sanitizeHeaderValue(shopName ?? "", 100);
  return cleanShop ? `Message from ${cleanShop}` : "Studio Message";
}
