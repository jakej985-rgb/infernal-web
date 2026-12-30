// Shared security utilities for peer integration Edge Functions
// (send-email, sync-appointment, sync-contact, auth-google, save-smtp-config,
// disconnect-integration, get-google-contacts, sync-all-appointments,
// test-smtp-connection, shared/google-client.ts).
//
// Zero Deno.env reads inside pure helpers so every control is unit-testable.

import {
  buildCorsHeaders as baseBuildCorsHeaders,
  isOriginAllowed,
  parseAllowedOrigins,
  redactSensitiveUrls,
  SECURITY_RESPONSE_HEADERS,
} from "./storage/security_utils.ts";

export {
  isOriginAllowed,
  parseAllowedOrigins,
  redactSensitiveUrls,
  SECURITY_RESPONSE_HEADERS,
};

const encoder = new TextEncoder();
const decoder = new TextDecoder();

export const SAFE_ORG_ID_REGEX = /^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$/;
const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const GOOGLE_EVENT_ID_REGEX = /^[A-Za-z0-9_-]{5,1024}$/;
const GOOGLE_CONTACT_RESOURCE_REGEX = /^people\/[A-Za-z0-9._-]{1,256}$/;
const GOOGLE_CALENDAR_EMAIL_REGEX = /^[A-Za-z0-9._%+-]{1,200}@[A-Za-z0-9.-]{1,120}$/;
const GOOGLE_CALENDAR_ID_REGEX = /^[A-Za-z0-9._-]{5,256}$/;
const SIMPLE_EMAIL_REGEX = /^[^\s@<>(),;:"'\\]+@[^\s@<>(),;:"'\\]+\.[^\s@<>(),;:"'\\]+$/;
const HOSTNAME_LABEL_REGEX = /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/i;

export const ALLOWED_SMTP_PORTS = new Set([25, 465, 587, 2525]);

const GCM_PREFIX = "gcm:v1:";
const GCM_HKDF_SALT = encoder.encode("infernal-ink-steel:integration-secrets:v1");
const GCM_HKDF_INFO = encoder.encode("aes-256-gcm-encryption-key");

export function isSafeOrgId(value: unknown): value is string {
  return typeof value === "string" && SAFE_ORG_ID_REGEX.test(value);
}

export function isUuid(value: unknown): value is string {
  return typeof value === "string" && UUID_REGEX.test(value.trim());
}

export function buildIntegrationCorsHeaders(
  req: Request,
  allowedOrigins: readonly string[],
  methods = "POST, OPTIONS",
): Record<string, string> {
  return {
    ...baseBuildCorsHeaders(req, allowedOrigins),
    "Access-Control-Allow-Methods": methods,
  };
}

export function safeJsonResponse(
  status: number,
  body: Record<string, unknown>,
  corsHeaders: Record<string, string> = {},
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeaders,
      ...SECURITY_RESPONSE_HEADERS,
      "Content-Type": "application/json",
    },
  });
}

export function safeTextResponse(
  status: number,
  body: string,
  extraHeaders: Record<string, string> = {},
): Response {
  return new Response(body, {
    status,
    headers: {
      ...SECURITY_RESPONSE_HEADERS,
      "Content-Type": "text/plain; charset=utf-8",
      ...extraHeaders,
    },
  });
}

export function sanitizeHeaderValue(value: unknown, maxLength = 256): string {
  if (typeof value !== "string") return "";
  return value.replace(/[\r\n\0]/g, "").trim().slice(0, maxLength);
}

/**
 * Checks that an incoming webhook request advertises an application/json
 * Content-Type (parameters such as `; charset=utf-8` are permitted).
 */
export function isJsonContentType(req: Request): boolean {
  const raw = (req.headers.get("content-type") ?? "").trim().toLowerCase();
  const mediaType = raw.split(";", 1)[0].trim();
  return mediaType === "application/json";
}

export function isValidEmailAddress(value: unknown): value is string {
  if (typeof value !== "string") return false;
  if (value.length > 254 || /[\r\n\0]/.test(value)) return false;
  return SIMPLE_EMAIL_REGEX.test(value.trim());
}

function bytesToHex(bytes: Uint8Array): string {
  return [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function hexToBytes(hex: string): Uint8Array | null {
  if (hex.length === 0 || hex.length % 2 !== 0 || !/^[0-9a-f]+$/i.test(hex)) return null;
  const out = new Uint8Array(hex.length / 2);
  for (let i = 0; i < out.length; i++) {
    out[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  }
  return out;
}

function base64UrlEncode(bytes: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function base64UrlDecode(input: string): Uint8Array | null {
  if (!/^[A-Za-z0-9_-]+$/.test(input)) return null;
  try {
    const padded = input.replace(/-/g, "+").replace(/_/g, "/") + "=".repeat((4 - (input.length % 4)) % 4);
    const binary = atob(padded);
    const out = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i++) out[i] = binary.charCodeAt(i);
    return out;
  } catch {
    return null;
  }
}

export const MIN_WEBHOOK_SECRET_BYTES = 32;

async function sha256Bytes(input: string): Promise<Uint8Array> {
  const digest = await crypto.subtle.digest("SHA-256", encoder.encode(input));
  return new Uint8Array(digest);
}

/**
 * Returns the lowercase 64-character hex SHA-256 digest of a UTF-8 string.
 * Used to avoid storing raw OAuth nonces in the database.
 */
export async function sha256Hex(input: string): Promise<string> {
  return bytesToHex(await sha256Bytes(input));
}

/**
 * Constant-time string comparison via SHA-256 digest comparison so neither
 * character mismatches nor length differences leak through timing.
 */
export async function timingSafeEqualStrings(a: string, b: string): Promise<boolean> {
  const [da, db] = await Promise.all([sha256Bytes(a), sha256Bytes(b)]);
  let diff = 0;
  for (let i = 0; i < da.length; i++) {
    diff |= da[i] ^ db[i];
  }
  return diff === 0;
}

async function deriveGcmKey(
  rawKey: string | undefined,
  keyLabel = "SMTP_ENCRYPTION_KEY",
): Promise<CryptoKey> {
  const keyMaterial = (rawKey ?? "").trim();
  if (keyMaterial.length < 16) {
    throw new Error(`${keyLabel} is missing or too short.`);
  }
  const baseKey = await crypto.subtle.importKey(
    "raw",
    encoder.encode(keyMaterial),
    "HKDF",
    false,
    ["deriveKey"],
  );
  return crypto.subtle.deriveKey(
    {
      name: "HKDF",
      hash: "SHA-256",
      salt: GCM_HKDF_SALT,
      info: GCM_HKDF_INFO,
    },
    baseKey,
    { name: "AES-GCM", length: 256 },
    false,
    ["encrypt", "decrypt"],
  );
}

/**
 * Encrypts a secret using AES-256-GCM (12-byte random IV, 128-bit auth tag).
 * Never uses a hardcoded fallback key.
 */
export async function encryptSecretGcm(
  plaintext: string,
  rawKey: string | undefined,
  keyLabel = "SMTP_ENCRYPTION_KEY",
): Promise<string> {
  const key = await deriveGcmKey(rawKey, keyLabel);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const encrypted = await crypto.subtle.encrypt(
    { name: "AES-GCM", iv, tagLength: 128 },
    key,
    encoder.encode(plaintext),
  );
  return `${GCM_PREFIX}${bytesToHex(iv)}:${bytesToHex(new Uint8Array(encrypted))}`;
}

/**
 * Decrypts an AES-256-GCM secret produced by encryptSecretGcm.
 * Fails closed on missing/short keys, tampered ciphertexts, and legacy
 * unauthenticated AES-CBC values.
 */
export async function decryptSecretGcm(
  encoded: string,
  rawKey: string | undefined,
  keyLabel = "SMTP_ENCRYPTION_KEY",
): Promise<string> {
  if (typeof encoded !== "string" || !encoded.startsWith(GCM_PREFIX)) {
    throw new Error("Unsupported or unauthenticated secret format; re-save credentials.");
  }
  const rest = encoded.slice(GCM_PREFIX.length);
  const parts = rest.split(":");
  if (parts.length !== 2) {
    throw new Error("Invalid encrypted secret format.");
  }
  const iv = hexToBytes(parts[0]);
  const ciphertext = hexToBytes(parts[1]);
  if (!iv || iv.length !== 12 || !ciphertext || ciphertext.length < 16) {
    throw new Error("Invalid encrypted secret payload.");
  }
  const key = await deriveGcmKey(rawKey, keyLabel);
  const ivBuf = new Uint8Array(iv.length);
  ivBuf.set(iv);
  const ctBuf = new Uint8Array(ciphertext.length);
  ctBuf.set(ciphertext);
  const plaintext = await crypto.subtle.decrypt(
    { name: "AES-GCM", iv: ivBuf, tagLength: 128 },
    key,
    ctBuf,
  );
  return decoder.decode(plaintext);
}

/**
 * Verifies internal database webhook calls using a mandatory shared secret
 * header (`x-webhook-secret`). Requires at least 32 UTF-8 bytes
 * (`MIN_WEBHOOK_SECRET_BYTES`, matching SQL `octet_length(secret_val) >= 32`;
 * recommended: 32 random bytes hex-encoded = 64 ASCII chars/bytes).
 * Fails closed (503) if unset or insufficient.
 */
export async function verifyWebhookRequest(
  req: Request,
  expectedSecret: string | undefined,
): Promise<{ ok: true } | { ok: false; status: 401 | 503; code: string; message: string }> {
  const configured = (expectedSecret ?? "").trim();
  if (encoder.encode(configured).byteLength < MIN_WEBHOOK_SECRET_BYTES) {
    return {
      ok: false,
      status: 503,
      code: "webhook_auth_unconfigured",
      message: "Webhook authentication is not configured.",
    };
  }
  const provided = (req.headers.get("x-webhook-secret") ?? "").trim();
  if (!provided || !(await timingSafeEqualStrings(provided, configured))) {
    return {
      ok: false,
      status: 401,
      code: "unauthorized_webhook",
      message: "Unauthorized webhook invocation.",
    };
  }
  return { ok: true };
}

export type CallerProfileLike = {
  org_id: string | null;
  role: string | null;
  is_deleted: boolean | null;
};

/**
 * Active-account, non-deleted, role-scoped, org-scoped caller check.
 * Platform role `su` is explicitly excluded from shop integration access.
 * When `orgStatus` is provided (including null), requires `orgStatus === "active"`.
 */
export function isAuthorizedShopCaller(
  profile: CallerProfileLike | null | undefined,
  orgId: string,
  allowedRoles: readonly string[] = ["admin"],
  orgStatus?: string | null,
): boolean {
  if (!profile || profile.is_deleted === true) return false;
  const targetOrgId = typeof orgId === "string" ? orgId.trim() : "";
  const profileOrgId = typeof profile.org_id === "string" ? profile.org_id.trim() : "";
  if (!targetOrgId || !profileOrgId || profileOrgId !== targetOrgId) return false;

  const normalizedRole = typeof profile.role === "string"
    ? profile.role.trim().toLowerCase()
    : "";
  if (!normalizedRole || normalizedRole === "su") return false;

  const normalizedAllowed = allowedRoles.map((r) => r.trim().toLowerCase());
  if (!normalizedAllowed.includes(normalizedRole)) return false;

  if (orgStatus !== undefined) {
    const normalizedStatus = typeof orgStatus === "string"
      ? orgStatus.trim().toLowerCase()
      : "";
    if (normalizedStatus !== "active") return false;
  }

  return true;
}

/**
 * Checks whether an organization exists and is strictly in `status = 'active'`.
 * Fails closed on database errors, missing rows, or any non-active status.
 */
export type OrganizationStatusClient = {
  // deno-lint-ignore no-explicit-any
  from: (table: string) => any;
};

export async function fetchOrganizationStatus(
  supabaseAdmin: OrganizationStatusClient,
  orgId: string,
): Promise<string | null> {
  const cleanOrgId = typeof orgId === "string" ? orgId.trim() : "";
  if (!cleanOrgId) return null;
  const { data, error } = await supabaseAdmin
    .from("organizations")
    .select("status")
    .eq("id", cleanOrgId)
    .maybeSingle();
  const status = (data && typeof data === "object" && "status" in data)
    ? (data as { status?: unknown }).status
    : null;
  if (error || typeof status !== "string") return null;
  return status.trim().toLowerCase();
}

export function parseAndValidateSmtpPort(raw: unknown): number | null {
  const port = typeof raw === "number"
    ? raw
    : typeof raw === "string" && /^\d+$/.test(raw.trim())
    ? parseInt(raw.trim(), 10)
    : NaN;
  if (!Number.isInteger(port) || !ALLOWED_SMTP_PORTS.has(port)) return null;
  return port;
}

function parseIpv4Octets(ip: string): number[] | null {
  const parts = ip.split(".");
  if (parts.length !== 4) return null;
  const nums: number[] = [];
  for (const part of parts) {
    if (!/^(?:0|[1-9]\d{0,2})$/.test(part)) return null;
    const n = parseInt(part, 10);
    if (n < 0 || n > 255) return null;
    nums.push(n);
  }
  return nums;
}

function isBlockedIpv4Octets(o: number[]): boolean {
  const [a, b, c] = o;
  if (a === 0) return true; // 0.0.0.0/8 ("this host")
  if (a === 10) return true; // 10.0.0.0/8 RFC1918
  if (a === 100 && b >= 64 && b <= 127) return true; // 100.64.0.0/10 CGNAT
  if (a === 127) return true; // 127.0.0.0/8 loopback
  if (a === 169 && b === 254) return true; // 169.254.0.0/16 link-local & cloud metadata
  if (a === 172 && b >= 16 && b <= 31) return true; // 172.16.0.0/12 RFC1918
  if (a === 192 && b === 0 && c === 0) return true; // 192.0.0.0/24 IETF protocol
  if (a === 192 && b === 0 && c === 2) return true; // 192.0.2.0/24 TEST-NET-1
  if (a === 192 && b === 168) return true; // 192.168.0.0/16 RFC1918
  if (a === 198 && (b === 18 || b === 19)) return true; // 198.18.0.0/15 benchmarking
  if (a === 198 && b === 51 && c === 100) return true; // 198.51.100.0/24 TEST-NET-2
  if (a === 203 && b === 0 && c === 113) return true; // 203.0.113.0/24 TEST-NET-3
  if (a >= 224) return true; // 224.0.0.0/4 multicast + 240.0.0.0/4 reserved/broadcast
  return false;
}

function expandIpv6(raw: string): number[] | null {
  let addr = raw.toLowerCase().trim();
  if (addr.startsWith("[") && addr.endsWith("]")) addr = addr.slice(1, -1);
  if (addr.includes("%")) addr = addr.split("%")[0];
  if (!addr || !/^[0-9a-f:.]+$/.test(addr)) return null;

  // Convert trailing dotted-quad IPv4 (e.g. ::ffff:127.0.0.1) to two 16-bit hextets.
  const lastColon = addr.lastIndexOf(":");
  if (addr.includes(".") && lastColon >= 0) {
    const v4Part = addr.slice(lastColon + 1);
    const octets = parseIpv4Octets(v4Part);
    if (!octets) return null;
    const h1 = ((octets[0] << 8) | octets[1]).toString(16);
    const h2 = ((octets[2] << 8) | octets[3]).toString(16);
    addr = `${addr.slice(0, lastColon + 1)}${h1}:${h2}`;
  }

  const dblSplit = addr.split("::");
  if (dblSplit.length > 2) return null;
  const left = dblSplit[0] ? dblSplit[0].split(":") : [];
  const right = dblSplit.length === 2 && dblSplit[1] ? dblSplit[1].split(":") : [];
  const missing = 8 - (left.length + right.length);
  if (dblSplit.length === 1 && missing !== 0) return null;
  if (dblSplit.length === 2 && missing < 0) return null;

  const groups = [
    ...left,
    ...Array.from({ length: Math.max(0, missing) }, () => "0"),
    ...right,
  ];
  if (groups.length !== 8) return null;

  const parsed: number[] = [];
  for (const g of groups) {
    if (!/^[0-9a-f]{1,4}$/.test(g)) return null;
    parsed.push(parseInt(g, 16));
  }
  return parsed;
}

export function isBlockedIpAddress(ip: string): boolean {
  const trimmed = ip.trim();
  const v4 = parseIpv4Octets(trimmed);
  if (v4) return isBlockedIpv4Octets(v4);

  const v6 = expandIpv6(trimmed);
  if (!v6) return true; // Fail closed on unparseable IP representations.

  const allZeroExceptLast = v6.slice(0, 7).every((g) => g === 0);
  if (allZeroExceptLast && (v6[7] === 0 || v6[7] === 1)) return true; // :: and ::1
  if ((v6[0] & 0xfe00) === 0xfc00) return true; // fc00::/7 ULA
  if ((v6[0] & 0xffc0) === 0xfe80) return true; // fe80::/10 link-local
  if ((v6[0] & 0xff00) === 0xff00) return true; // ff00::/8 multicast
  if (v6[0] === 0x2001 && v6[1] === 0x0db8) return true; // 2001:db8::/32 doc
  // NAT64 well-known prefix 64:ff9b::/96 and 6to4 2002::/16 — block to prevent IPv4 smuggling.
  if (v6[0] === 0x0064 && v6[1] === 0xff9b) return true;
  if (v6[0] === 0x2002) return true;
  // IPv4-mapped IPv6 ::ffff:0:0/96 (also deprecated ::a.b.c.d IPv4-compatible).
  const isV4Mapped = v6.slice(0, 5).every((g) => g === 0) && v6[5] === 0xffff;
  const isV4Compatible = v6.slice(0, 6).every((g) => g === 0);
  if (isV4Mapped || isV4Compatible) {
    const octets = [
      (v6[6] >> 8) & 0xff,
      v6[6] & 0xff,
      (v6[7] >> 8) & 0xff,
      v6[7] & 0xff,
    ];
    return isBlockedIpv4Octets(octets);
  }
  return false;
}

export function validateSmtpHostSyntax(
  rawHost: unknown,
): { ok: true; host: string; isIpLiteral: boolean } | { ok: false; message: string } {
  if (typeof rawHost !== "string") {
    return { ok: false, message: "Invalid SMTP host." };
  }
  const host = rawHost.trim().toLowerCase().replace(/\.$/, "");
  if (!host || host.length > 253) {
    return { ok: false, message: "Invalid SMTP host." };
  }
  if (/[\r\n\0\s/@?#\\]/.test(host) || host.includes("://")) {
    return { ok: false, message: "Invalid SMTP host." };
  }

  // Bracketed or bare IPv6 literal.
  if (host.includes(":")) {
    const unbracketed = host.startsWith("[") && host.endsWith("]") ? host.slice(1, -1) : host;
    if (isBlockedIpAddress(unbracketed)) {
      return { ok: false, message: "SMTP host address is not permitted." };
    }
    return { ok: true, host: unbracketed, isIpLiteral: true };
  }

  // Dotted-quad IPv4 literal.
  if (/^\d+\.\d+\.\d+\.\d+$/.test(host)) {
    const octets = parseIpv4Octets(host);
    if (!octets || isBlockedIpv4Octets(octets)) {
      return { ok: false, message: "SMTP host address is not permitted." };
    }
    return { ok: true, host, isIpLiteral: true };
  }

  // Reject integer/hex/octal obfuscated IPv4 literals such as 2130706433 or 0x7f000001.
  if (/^(?:0x[0-9a-f]+|\d+)$/i.test(host) || /^\d+\.\d+$/.test(host) || /^\d+\.\d+\.\d+$/.test(host)) {
    return { ok: false, message: "SMTP host address is not permitted." };
  }

  // Block localhost, mDNS, and internal/cloud-metadata names.
  if (
    host === "localhost" ||
    host.endsWith(".localhost") ||
    host.endsWith(".local") ||
    host.endsWith(".internal") ||
    host.endsWith(".arpa") ||
    host === "metadata" ||
    host === "metadata.google.internal" ||
    !host.includes(".")
  ) {
    return { ok: false, message: "SMTP host is not permitted." };
  }

  const labels = host.split(".");
  if (labels.some((label) => !HOSTNAME_LABEL_REGEX.test(label))) {
    return { ok: false, message: "Invalid SMTP hostname." };
  }
  // Reject all-numeric TLD (catches obfuscated decimal/octal IPv4).
  if (/^\d+$/.test(labels[labels.length - 1])) {
    return { ok: false, message: "Invalid SMTP hostname." };
  }

  return { ok: true, host, isIpLiteral: false };
}

export type DnsResolver = (hostname: string, recordType: "A" | "AAAA") => Promise<string[]>;

const defaultDnsResolver: DnsResolver = async (hostname, recordType) => {
  return await Deno.resolveDns(hostname, recordType);
};

export type ValidatedSmtpHost = {
  ok: true;
  host: string;
  isIpLiteral: boolean;
  resolvedAddresses: string[];
};

/**
 * Validates SMTP host syntax and resolves A/AAAA records to fail closed against
 * SSRF targeting localhost, RFC1918/ULA, link-local, CGNAT, and metadata IPs.
 *
 * Pair with `buildPinnedSmtpTransportOptions()` so Nodemailer connects directly
 * to a validated IP literal (preventing secondary DNS lookups / rebinding) while
 * preserving TLS SNI and certificate verification for the original hostname.
 */
export async function validateSmtpHostAndResolve(
  rawHost: unknown,
  resolver: DnsResolver = defaultDnsResolver,
): Promise<ValidatedSmtpHost | { ok: false; message: string }> {
  const syntax = validateSmtpHostSyntax(rawHost);
  if (!syntax.ok) return syntax;
  if (syntax.isIpLiteral) {
    return {
      ok: true,
      host: syntax.host,
      isIpLiteral: true,
      resolvedAddresses: [syntax.host],
    };
  }

  const [v4Res, v6Res] = await Promise.allSettled([
    resolver(syntax.host, "A"),
    resolver(syntax.host, "AAAA"),
  ]);
  const addresses: string[] = [];
  if (v4Res.status === "fulfilled" && Array.isArray(v4Res.value)) addresses.push(...v4Res.value);
  if (v6Res.status === "fulfilled" && Array.isArray(v6Res.value)) addresses.push(...v6Res.value);

  const unique = [...new Set(addresses.map((a) => a.trim()).filter(Boolean))];
  if (unique.length === 0) {
    return { ok: false, message: "SMTP host could not be resolved." };
  }
  for (const addr of unique) {
    if (isBlockedIpAddress(addr)) {
      return { ok: false, message: "SMTP host resolves to a restricted address." };
    }
  }
  return {
    ok: true,
    host: syntax.host,
    isIpLiteral: false,
    resolvedAddresses: unique,
  };
}

export type PinnedSmtpTransportOptions = {
  host: string;
  port: number;
  secure: boolean;
  name?: string;
  tls: { servername?: string; rejectUnauthorized: true };
  auth: { user: string; pass: string };
  connectionTimeout: number;
  greetingTimeout: number;
  socketTimeout: number;
};

/**
 * Selects a validated IP literal (preferring IPv4) and constructs Nodemailer
 * transport options that bypass secondary DNS lookups while preserving TLS SNI
 * and certificate verification (`rejectUnauthorized: true`) against the
 * original hostname. Fails closed if any resolved address is prohibited.
 */
export function buildPinnedSmtpTransportOptions(
  hostCheck: ValidatedSmtpHost,
  port: number,
  auth: { user: string; pass: string },
  options: {
    connectionTimeout?: number;
    greetingTimeout?: number;
    socketTimeout?: number;
    allowLoopbackForTest?: boolean;
  } = {},
): PinnedSmtpTransportOptions {
  if (!Array.isArray(hostCheck.resolvedAddresses) || hostCheck.resolvedAddresses.length === 0) {
    throw new Error("No validated SMTP target address available.");
  }
  const allowLoopback = options.allowLoopbackForTest === true;
  const candidates: string[] = [];
  for (const rawAddr of hostCheck.resolvedAddresses) {
    const addr = rawAddr.trim();
    if (!addr) throw new Error("Empty SMTP target address.");
    if (!allowLoopback && isBlockedIpAddress(addr)) {
      throw new Error("SMTP target address is restricted.");
    }
    if (parseIpv4Octets(addr) === null && expandIpv6(addr) === null) {
      throw new Error("SMTP target address is not a valid IP literal.");
    }
    candidates.push(addr);
  }
  const pinnedIp = candidates.find((addr) => parseIpv4Octets(addr) !== null) ?? candidates[0];
  const tls: { servername?: string; rejectUnauthorized: true } = {
    rejectUnauthorized: true,
  };
  if (!hostCheck.isIpLiteral) {
    tls.servername = hostCheck.host;
  }
  return {
    host: pinnedIp,
    port,
    secure: port === 465,
    ...(hostCheck.isIpLiteral ? {} : { name: hostCheck.host }),
    tls,
    auth,
    connectionTimeout: options.connectionTimeout ?? 10000,
    greetingTimeout: options.greetingTimeout ?? 10000,
    socketTimeout: options.socketTimeout ?? 15000,
  };
}

export function isValidGoogleEventId(value: unknown): value is string {
  return typeof value === "string" && GOOGLE_EVENT_ID_REGEX.test(value);
}

export function isValidGoogleCalendarId(value: unknown): value is string {
  if (typeof value !== "string") return false;
  if (value === "primary") return true;
  if (value.includes("..") || value.includes("/") || value.includes("\\")) return false;
  return GOOGLE_CALENDAR_EMAIL_REGEX.test(value) || GOOGLE_CALENDAR_ID_REGEX.test(value);
}

export function isValidGoogleContactResourceName(value: unknown): value is string {
  if (typeof value !== "string") return false;
  if (value.includes("..") || value.includes("\\")) return false;
  return GOOGLE_CONTACT_RESOURCE_REGEX.test(value);
}

export function encodeGoogleContactPath(resourceName: string): string {
  if (!isValidGoogleContactResourceName(resourceName)) {
    throw new Error("Invalid Google contact resource name.");
  }
  const suffix = resourceName.slice("people/".length);
  return `people/${encodeURIComponent(suffix)}`;
}

export function isAllowedRedirectUrl(
  rawUrl: string,
  allowedOrigins: readonly string[],
): boolean {
  if (!rawUrl || /[\r\n\0]/.test(rawUrl)) return false;
  let parsed: URL;
  try {
    parsed = new URL(rawUrl);
  } catch {
    return false;
  }
  if (parsed.username || parsed.password) return false;
  const isLoopback = parsed.hostname === "localhost" || parsed.hostname === "127.0.0.1";
  if (parsed.protocol !== "https:" && !(parsed.protocol === "http:" && isLoopback)) {
    return false;
  }
  return allowedOrigins.includes(parsed.origin);
}

export type OAuthStatePayload = {
  orgId: string;
  userId: string;
  redirectUrl: string;
  nonce: string;
  exp: number;
};

async function importHmacKey(secret: string | undefined): Promise<CryptoKey> {
  const material = (secret ?? "").trim();
  if (material.length < 32) {
    throw new Error("GOOGLE_OAUTH_STATE_SECRET is missing or too short.");
  }
  return crypto.subtle.importKey(
    "raw",
    encoder.encode(material),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
}

export async function signOAuthState(
  input: Omit<OAuthStatePayload, "exp">,
  secret: string | undefined,
  nowMs = Date.now(),
  ttlSeconds = 600,
): Promise<string> {
  const key = await importHmacKey(secret);
  const payload: OAuthStatePayload = {
    orgId: input.orgId,
    userId: input.userId,
    redirectUrl: input.redirectUrl,
    nonce: input.nonce,
    exp: Math.floor(nowMs / 1000) + ttlSeconds,
  };
  const encodedPayload = base64UrlEncode(encoder.encode(JSON.stringify(payload)));
  const sigBuf = await crypto.subtle.sign("HMAC", key, encoder.encode(encodedPayload));
  return `${encodedPayload}.${base64UrlEncode(new Uint8Array(sigBuf))}`;
}

export async function verifyOAuthState(
  stateStr: string,
  secret: string | undefined,
  allowedOrigins: readonly string[],
  nowMs = Date.now(),
): Promise<{ ok: true; payload: OAuthStatePayload } | { ok: false; code: string; message: string }> {
  if (!stateStr || stateStr.length > 4096) {
    return { ok: false, code: "invalid_state", message: "Invalid OAuth state." };
  }
  const parts = stateStr.split(".");
  if (parts.length !== 2) {
    return { ok: false, code: "invalid_state", message: "Invalid OAuth state." };
  }
  const [encodedPayload, providedSig] = parts;
  let key: CryptoKey;
  try {
    key = await importHmacKey(secret);
  } catch {
    return { ok: false, code: "oauth_state_unconfigured", message: "OAuth state signing is not configured." };
  }
  const expectedSigBuf = await crypto.subtle.sign("HMAC", key, encoder.encode(encodedPayload));
  const expectedSig = base64UrlEncode(new Uint8Array(expectedSigBuf));
  if (!(await timingSafeEqualStrings(providedSig, expectedSig))) {
    return { ok: false, code: "invalid_state_signature", message: "Invalid OAuth state signature." };
  }

  const decodedBytes = base64UrlDecode(encodedPayload);
  if (!decodedBytes) {
    return { ok: false, code: "invalid_state", message: "Invalid OAuth state payload." };
  }
  let parsed: Partial<OAuthStatePayload>;
  try {
    parsed = JSON.parse(decoder.decode(decodedBytes));
  } catch {
    return { ok: false, code: "invalid_state", message: "Invalid OAuth state payload." };
  }

  if (
    !isSafeOrgId(parsed.orgId) ||
    !isUuid(parsed.userId) ||
    typeof parsed.nonce !== "string" ||
    parsed.nonce.length < 16 ||
    typeof parsed.exp !== "number" ||
    !Number.isInteger(parsed.exp) ||
    parsed.exp <= Math.floor(nowMs / 1000)
  ) {
    return { ok: false, code: "invalid_state", message: "Invalid or expired OAuth state." };
  }

  const redirectUrl = typeof parsed.redirectUrl === "string" ? parsed.redirectUrl : "";
  if (redirectUrl && !isAllowedRedirectUrl(redirectUrl, allowedOrigins)) {
    return { ok: false, code: "invalid_redirect", message: "Redirect destination is not allowed." };
  }

  return {
    ok: true,
    payload: {
      orgId: parsed.orgId,
      userId: parsed.userId.trim().toLowerCase(),
      redirectUrl,
      nonce: parsed.nonce,
      exp: parsed.exp,
    },
  };
}
