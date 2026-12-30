import { assertEquals, assertRejects } from "jsr:@std/assert@1";
import {
  buildPinnedSmtpTransportOptions,
  decryptSecretGcm,
  encodeGoogleContactPath,
  encryptSecretGcm,
  fetchOrganizationStatus,
  isAllowedRedirectUrl,
  isAuthorizedShopCaller,
  isBlockedIpAddress,
  isJsonContentType,
  isValidEmailAddress,
  isValidGoogleCalendarId,
  isValidGoogleContactResourceName,
  isValidGoogleEventId,
  MIN_WEBHOOK_SECRET_BYTES,
  parseAndValidateSmtpPort,
  sanitizeHeaderValue,
  sha256Hex,
  signOAuthState,
  validateSmtpHostAndResolve,
  validateSmtpHostSyntax,
  verifyOAuthState,
  verifyWebhookRequest,
} from "./integration_security.ts";

const TEST_KEY = "unit-test-encryption-key-with-plenty-of-entropy-1234";
const TEST_WEBHOOK_SECRET = "unit-test-webhook-secret-entropy-56789";
const TEST_OAUTH_SECRET = "unit-test-oauth-state-secret-entropy-0123456789abcdef";
const ALLOWED_ORIGINS = ["https://www.inkandsteel.xyz", "http://localhost:3000"];

Deno.test("AES-256-GCM round-trips, uses random IV, rejects tampering, rejects missing key, and rejects legacy CBC", async () => {
  const ct1 = await encryptSecretGcm("s3cr3t-smtp-pass!", TEST_KEY);
  const ct2 = await encryptSecretGcm("s3cr3t-smtp-pass!", TEST_KEY);
  assertEquals(ct1.startsWith("gcm:v1:"), true);
  assertEquals(ct1 === ct2, false);
  assertEquals(await decryptSecretGcm(ct1, TEST_KEY), "s3cr3t-smtp-pass!");

  // Tamper one hex byte in ciphertext/auth tag.
  const flipped = ct1.slice(0, -1) + (ct1.endsWith("a") ? "b" : "a");
  await assertRejects(() => decryptSecretGcm(flipped, TEST_KEY));

  // Wrong key fails closed.
  await assertRejects(() => decryptSecretGcm(ct1, "different-key-with-enough-length-9999"));

  // Missing or short key fails closed (no hardcoded fallback).
  await assertRejects(() => encryptSecretGcm("secret", undefined));
  await assertRejects(() => encryptSecretGcm("secret", "short"));
  await assertRejects(() => decryptSecretGcm(ct1, undefined));

  // Legacy unauthenticated AES-CBC format is rejected.
  await assertRejects(() => decryptSecretGcm("00112233445566778899aabbccddeeff:deadbeef", TEST_KEY));
});

Deno.test("verifyWebhookRequest fails closed when unset and rejects missing/wrong secrets", async () => {
  const noSecretReq = new Request("https://example.test/webhook", { method: "POST" });
  const unconfigured = await verifyWebhookRequest(noSecretReq, undefined);
  assertEquals(unconfigured.ok, false);
  if (!unconfigured.ok) assertEquals(unconfigured.status, 503);

  const missingHeader = await verifyWebhookRequest(noSecretReq, TEST_WEBHOOK_SECRET);
  assertEquals(missingHeader.ok, false);
  if (!missingHeader.ok) assertEquals(missingHeader.status, 401);

  const wrongReq = new Request("https://example.test/webhook", {
    method: "POST",
    headers: { "x-webhook-secret": "wrong-secret" },
  });
  const wrong = await verifyWebhookRequest(wrongReq, TEST_WEBHOOK_SECRET);
  assertEquals(wrong.ok, false);
  if (!wrong.ok) assertEquals(wrong.status, 401);

  const okReq = new Request("https://example.test/webhook", {
    method: "POST",
    headers: { "x-webhook-secret": TEST_WEBHOOK_SECRET },
  });
  assertEquals((await verifyWebhookRequest(okReq, TEST_WEBHOOK_SECRET)).ok, true);
});

Deno.test("isAuthorizedShopCaller denies deleted, su, cross-org, non-admin, and inactive-org callers", async () => {
  assertEquals(isAuthorizedShopCaller({ org_id: "org-a", role: "admin", is_deleted: false }, "org-a", ["admin"], "active"), true);
  assertEquals(isAuthorizedShopCaller({ org_id: "org-a", role: " Admin ", is_deleted: false }, "org-a", ["admin"], "ACTIVE"), true);
  assertEquals(isAuthorizedShopCaller({ org_id: "org-a", role: "admin", is_deleted: false }, "org-a", ["admin"], "suspended"), false);
  assertEquals(isAuthorizedShopCaller({ org_id: "org-a", role: "admin", is_deleted: false }, "org-a", ["admin"], "pending_delete"), false);
  assertEquals(isAuthorizedShopCaller({ org_id: "org-a", role: "admin", is_deleted: false }, "org-a", ["admin"], null), false);
  assertEquals(isAuthorizedShopCaller({ org_id: "org-a", role: "admin", is_deleted: false }, "org-a", ["admin"], ""), false);
  assertEquals(isAuthorizedShopCaller({ org_id: "org-a", role: "artist", is_deleted: false }, "org-a", ["admin"], "active"), false);
  assertEquals(isAuthorizedShopCaller({ org_id: "org-a", role: "SU", is_deleted: false }, "org-a", ["su", "admin"], "active"), false);
  assertEquals(isAuthorizedShopCaller({ org_id: "org-a", role: "admin", is_deleted: true }, "org-a", ["admin"], "active"), false);
  assertEquals(isAuthorizedShopCaller({ org_id: "org-b", role: "admin", is_deleted: false }, "org-a", ["admin"], "active"), false);
  assertEquals(isAuthorizedShopCaller(null, "org-a", ["admin"], "active"), false);

  const mockAdmin = (status: string | null, error: unknown = null) => ({
    from: (_table: string) => ({
      select: (_cols: string) => ({
        eq: (_col: string, _val: string) => ({
          maybeSingle: async () => ({
            data: status === null ? null : { status },
            error,
          }),
        }),
      }),
    }),
  });
  assertEquals(await fetchOrganizationStatus(mockAdmin("active"), "org-a"), "active");
  assertEquals(await fetchOrganizationStatus(mockAdmin("SUSPENDED"), "org-a"), "suspended");
  assertEquals(await fetchOrganizationStatus(mockAdmin("pending_delete"), "org-a"), "pending_delete");
  assertEquals(await fetchOrganizationStatus(mockAdmin(null), "org-a"), null);
  assertEquals(await fetchOrganizationStatus(mockAdmin("active", new Error("boom")), "org-a"), null);
  assertEquals(await fetchOrganizationStatus(mockAdmin("active"), "   "), null);
});

Deno.test("SMTP port, header sanitization, email validation, and SSRF protection block internal targets", async () => {
  assertEquals(parseAndValidateSmtpPort(587), 587);
  assertEquals(parseAndValidateSmtpPort("465"), 465);
  assertEquals(parseAndValidateSmtpPort(22), null);
  assertEquals(parseAndValidateSmtpPort(6379), null);
  assertEquals(parseAndValidateSmtpPort("587abc"), null);

  assertEquals(sanitizeHeaderValue("Hello\r\nBcc: evil@attacker.test\0"), "HelloBcc: evil@attacker.test");
  assertEquals(isValidEmailAddress("client@example.com"), true);
  assertEquals(isValidEmailAddress("client@example.com\r\nBcc:x@y.com"), false);

  for (const blocked of [
    "127.0.0.1",
    "10.0.0.5",
    "172.16.0.1",
    "192.168.1.1",
    "169.254.169.254",
    "100.64.0.1",
    "0.0.0.0",
    "224.0.0.1",
    "::1",
    "::",
    "fe80::1",
    "fc00::1",
    "fd12:3456::1",
    "::ffff:127.0.0.1",
    "::ffff:169.254.169.254",
    "::ffff:7f00:1",
    "64:ff9b::127.0.0.1",
    "2002:7f00:1::",
  ]) {
    assertEquals(isBlockedIpAddress(blocked), true, `Expected blocked IP: ${blocked}`);
  }
  assertEquals(isBlockedIpAddress("93.184.216.34"), false);
  assertEquals(isBlockedIpAddress("2606:2800:220:1:248:1893:25c8:1946"), false);

  for (const badHost of [
    "localhost",
    "sub.localhost",
    "metadata.google.internal",
    "metadata",
    "printer.local",
    "db.internal",
    "redis",
    "2130706433",
    "0x7f000001",
    "127.1",
    "user@smtp.gmail.com",
    "smtp.gmail.com:25",
    "https://smtp.gmail.com",
    "169.254.169.254",
    "[::1]",
  ]) {
    assertEquals(validateSmtpHostSyntax(badHost).ok, false, `Expected rejected host: ${badHost}`);
  }

  // DNS rebinding / private A or AAAA resolution rejected.
  const privateResolve = await validateSmtpHostAndResolve("smtp.evil.example", async () => ["169.254.169.254"]);
  assertEquals(privateResolve.ok, false);
  const emptyResolve = await validateSmtpHostAndResolve("smtp.nxdomain.example", async () => []);
  assertEquals(emptyResolve.ok, false);
  const publicResolve = await validateSmtpHostAndResolve("smtp.example.com", async (_h, type) =>
    type === "A" ? ["93.184.216.34"] : []
  );
  assertEquals(publicResolve.ok, true);
});

Deno.test("Google resource ID validators prevent path traversal and injection", () => {
  assertEquals(isValidGoogleEventId("abcde_123-XYZ"), true);
  assertEquals(isValidGoogleEventId("../other"), false);
  assertEquals(isValidGoogleEventId("ev?foo=bar"), false);

  assertEquals(isValidGoogleCalendarId("primary"), true);
  assertEquals(isValidGoogleCalendarId("abc123@group.calendar.google.com"), true);
  assertEquals(isValidGoogleCalendarId("../users/me"), false);

  assertEquals(isValidGoogleContactResourceName("people/c1234567890"), true);
  assertEquals(isValidGoogleContactResourceName("people/../../me"), false);
  assertEquals(isValidGoogleContactResourceName("other/c123"), false);
  assertEquals(encodeGoogleContactPath("people/c12345"), "people/c12345");
});

Deno.test("OAuth state HMAC signing rejects tampering, expiration, unsigned state, and disallowed redirects", async () => {
  const nowMs = Date.parse("2026-12-25T18:00:00Z");
  const state = await signOAuthState(
    {
      orgId: "org-alpha",
      userId: "11111111-1111-4111-8111-111111111111",
      redirectUrl: "https://www.inkandsteel.xyz/settings/integrations",
      nonce: "oauth-nonce-1234567890",
    },
    TEST_OAUTH_SECRET,
    nowMs,
    600,
  );

  const ok = await verifyOAuthState(state, TEST_OAUTH_SECRET, ALLOWED_ORIGINS, nowMs + 10_000);
  assertEquals(ok.ok, true);

  // Tampered payload fails signature check.
  const [, sig] = state.split(".");
  const forged = `${btoa(JSON.stringify({ orgId: "org-evil", userId: "11111111-1111-4111-8111-111111111111", redirectUrl: "", nonce: "oauth-nonce-1234567890", exp: 9999999999 }))}.${sig}`;
  assertEquals((await verifyOAuthState(forged, TEST_OAUTH_SECRET, ALLOWED_ORIGINS, nowMs)).ok, false);

  // Unsigned JSON rejected.
  assertEquals((await verifyOAuthState(JSON.stringify({ orgId: "org-alpha" }), TEST_OAUTH_SECRET, ALLOWED_ORIGINS, nowMs)).ok, false);

  // Expired state rejected.
  assertEquals((await verifyOAuthState(state, TEST_OAUTH_SECRET, ALLOWED_ORIGINS, nowMs + 601_000)).ok, false);

  // Redirect allowlist blocks evil origins and javascript: URLs.
  assertEquals(isAllowedRedirectUrl("https://www.inkandsteel.xyz/settings", ALLOWED_ORIGINS), true);
  assertEquals(isAllowedRedirectUrl("http://localhost:3000/settings", ALLOWED_ORIGINS), true);
  assertEquals(isAllowedRedirectUrl("https://evil.example/steal", ALLOWED_ORIGINS), false);
  assertEquals(isAllowedRedirectUrl("javascript:alert(1)", ALLOWED_ORIGINS), false);
  assertEquals(isAllowedRedirectUrl("https://user:pass@www.inkandsteel.xyz/", ALLOWED_ORIGINS), false);
  assertEquals(isAllowedRedirectUrl("http://www.inkandsteel.xyz/settings", ALLOWED_ORIGINS), false);

  // Wrong signing secret fails verification.
  const wrongKeyRes = await verifyOAuthState(
    state,
    "different-oauth-state-secret-entropy-0123456789abcdef",
    ALLOWED_ORIGINS,
    nowMs + 1000,
  );
  assertEquals(wrongKeyRes.ok, false);

  // Unconfigured / short signing secret fails closed.
  const shortKeyRes = await verifyOAuthState(state, "too-short", ALLOWED_ORIGINS, nowMs + 1000);
  assertEquals(shortKeyRes.ok, false);
  if (!shortKeyRes.ok) assertEquals(shortKeyRes.code, "oauth_state_unconfigured");

  // Signed state with short nonce or disallowed redirect origin fails verification.
  const shortNonceState = await signOAuthState(
    {
      orgId: "org-alpha",
      userId: "11111111-1111-4111-8111-111111111111",
      redirectUrl: "",
      nonce: "short",
    },
    TEST_OAUTH_SECRET,
    nowMs,
    600,
  );
  assertEquals((await verifyOAuthState(shortNonceState, TEST_OAUTH_SECRET, ALLOWED_ORIGINS, nowMs + 1000)).ok, false);

  const badRedirectState = await signOAuthState(
    {
      orgId: "org-alpha",
      userId: "11111111-1111-4111-8111-111111111111",
      redirectUrl: "https://evil.example/steal",
      nonce: "oauth-nonce-1234567890",
    },
    TEST_OAUTH_SECRET,
    nowMs,
    600,
  );
  const badRedirectRes = await verifyOAuthState(badRedirectState, TEST_OAUTH_SECRET, ALLOWED_ORIGINS, nowMs + 1000);
  assertEquals(badRedirectRes.ok, false);
  if (!badRedirectRes.ok) assertEquals(badRedirectRes.code, "invalid_redirect");
});

Deno.test("isJsonContentType accepts application/json and rejects non-JSON media types", () => {
  assertEquals(
    isJsonContentType(new Request("https://example.test", { method: "POST", headers: { "Content-Type": "application/json" } })),
    true,
  );
  assertEquals(
    isJsonContentType(new Request("https://example.test", { method: "POST", headers: { "Content-Type": "APPLICATION/JSON; charset=utf-8" } })),
    true,
  );
  assertEquals(isJsonContentType(new Request("https://example.test", { method: "POST" })), false);
  assertEquals(
    isJsonContentType(new Request("https://example.test", { method: "POST", headers: { "Content-Type": "text/plain" } })),
    false,
  );
  assertEquals(
    isJsonContentType(new Request("https://example.test", { method: "POST", headers: { "Content-Type": "application/json-patch+json" } })),
    false,
  );
});

Deno.test("verifyWebhookRequest enforces >= 32 UTF-8 byte boundary and rejects short/whitespace secrets", async () => {
  assertEquals(MIN_WEBHOOK_SECRET_BYTES, 32);

  // 31 bytes fails closed (503) even if header matches.
  const secret31 = "a".repeat(31);
  const res31 = await verifyWebhookRequest(
    new Request("https://example.test", { method: "POST", headers: { "x-webhook-secret": secret31 } }),
    secret31,
  );
  assertEquals(res31.ok, false);
  if (!res31.ok) assertEquals(res31.status, 503);

  // Exactly 32 bytes succeeds when header matches, rejects mismatch (401).
  const secret32 = "a".repeat(32);
  const res32Ok = await verifyWebhookRequest(
    new Request("https://example.test", { method: "POST", headers: { "x-webhook-secret": secret32 } }),
    secret32,
  );
  assertEquals(res32Ok.ok, true);

  const res32Bad = await verifyWebhookRequest(
    new Request("https://example.test", { method: "POST", headers: { "x-webhook-secret": "b".repeat(32) } }),
    secret32,
  );
  assertEquals(res32Bad.ok, false);
  if (!res32Bad.ok) assertEquals(res32Bad.status, 401);

  // 64 hex chars (32 random bytes hex-encoded) succeeds.
  const secret64 = "0123456789abcdef".repeat(4);
  assertEquals(
    (await verifyWebhookRequest(
      new Request("https://example.test", { method: "POST", headers: { "x-webhook-secret": secret64 } }),
      secret64,
    )).ok,
    true,
  );

  // Whitespace-padded short secret fails closed (trimmed length < 32 bytes).
  const paddedShort = `  ${"a".repeat(30)}  `;
  const paddedRes = await verifyWebhookRequest(
    new Request("https://example.test", { method: "POST", headers: { "x-webhook-secret": "a".repeat(30) } }),
    paddedShort,
  );
  assertEquals(paddedRes.ok, false);
  if (!paddedRes.ok) assertEquals(paddedRes.status, 503);

  const blankHeader = await verifyWebhookRequest(
    new Request("https://example.test", { method: "POST", headers: { "x-webhook-secret": "   " } }),
    TEST_WEBHOOK_SECRET,
  );
  assertEquals(blankHeader.ok, false);
  if (!blankHeader.ok) assertEquals(blankHeader.status, 401);
});

Deno.test("sha256Hex returns deterministic 64-char lowercase hex digest", async () => {
  const h1 = await sha256Hex("oauth-nonce-example");
  const h2 = await sha256Hex("oauth-nonce-example");
  assertEquals(h1, h2);
  assertEquals(/^[0-9a-f]{64}$/.test(h1), true);
  assertEquals(h1 === await sha256Hex("different"), false);
});

Deno.test("buildPinnedSmtpTransportOptions pins validated IP, preserves TLS SNI/verify, and blocks rebinding", async () => {
  // Simulate DNS rebinding: first resolution returns public IP, second returns metadata IP.
  let callCount = 0;
  const rebindingResolver = async (_host: string, type: "A" | "AAAA") => {
    callCount++;
    if (type === "AAAA") return [];
    return callCount <= 2 ? ["93.184.216.34"] : ["169.254.169.254"];
  };

  const validated = await validateSmtpHostAndResolve("smtp.example.com", rebindingResolver);
  assertEquals(validated.ok, true);
  if (!validated.ok) return;

  // Transport options pin directly to IP literal 93.184.216.34 — no second DNS lookup.
  const opts = buildPinnedSmtpTransportOptions(validated, 465, { user: "u@example.com", pass: "pw" });
  assertEquals(opts.host, "93.184.216.34");
  assertEquals(opts.port, 465);
  assertEquals(opts.secure, true);
  assertEquals(opts.name, "smtp.example.com");
  assertEquals(opts.tls.servername, "smtp.example.com");
  assertEquals(opts.tls.rejectUnauthorized, true);

  // Confirm a subsequent rebind to metadata IP is rejected by validateSmtpHostAndResolve.
  const rebound = await validateSmtpHostAndResolve("smtp.example.com", rebindingResolver);
  assertEquals(rebound.ok, false);

  // Even if called directly with a blocked IP inside resolvedAddresses, builder fails closed.
  let threw = false;
  try {
    buildPinnedSmtpTransportOptions(
      { ok: true, host: "smtp.example.com", isIpLiteral: false, resolvedAddresses: ["93.184.216.34", "127.0.0.1"] },
      587,
      { user: "u@example.com", pass: "pw" },
    );
  } catch {
    threw = true;
  }
  assertEquals(threw, true);

  // IPv4 literal omits SNI servername per RFC 6066 while keeping rejectUnauthorized true.
  const literalOpts = buildPinnedSmtpTransportOptions(
    { ok: true, host: "93.184.216.34", isIpLiteral: true, resolvedAddresses: ["93.184.216.34"] },
    587,
    { user: "u@example.com", pass: "pw" },
  );
  assertEquals(literalOpts.host, "93.184.216.34");
  assertEquals(literalOpts.tls.servername, undefined);
  assertEquals(literalOpts.tls.rejectUnauthorized, true);
});

Deno.test("SMTP pinned TCP connection connects only to pinned IP literal (zero secondary DNS)", async () => {
  const listener = Deno.listen({ hostname: "127.0.0.1", port: 0 });
  const addr = listener.addr as Deno.NetAddr;
  let connectedRemote = "";
  const acceptDone = (async () => {
    const conn = await listener.accept();
    connectedRemote = (conn.remoteAddr as Deno.NetAddr).hostname;
    await conn.write(new TextEncoder().encode("220 pinned.test ESMTP\r\n"));
    conn.close();
  })();

  const opts = buildPinnedSmtpTransportOptions(
    { ok: true, host: "rebind.invalid", isIpLiteral: false, resolvedAddresses: ["127.0.0.1"] },
    addr.port,
    { user: "u@example.com", pass: "pw" },
    { allowLoopbackForTest: true },
  );
  assertEquals(opts.host, "127.0.0.1");
  assertEquals(opts.tls.servername, "rebind.invalid");
  assertEquals(opts.tls.rejectUnauthorized, true);

  const client = await Deno.connect({ hostname: opts.host, port: opts.port });
  const buf = new Uint8Array(64);
  const n = await client.read(buf);
  client.close();
  await acceptDone;
  listener.close();

  assertEquals(connectedRemote, "127.0.0.1");
  assertEquals(new TextDecoder().decode(buf.subarray(0, n ?? 0)).startsWith("220 pinned.test"), true);
});
