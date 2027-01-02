// End-to-end password reset check against a local Supabase stack.
//
// Run with `npm run test:password-reset:local`. The shell wrapper starts the
// local stack, applies migrations, builds the Flutter web app with the local
// Supabase URL and key, then runs this script.
//
// This script creates a platform admin and a shop user, asks the real
// shop-user-auth-help Edge Function to send a reset email, reads the email
// from local Mailpit, opens the real reset link in a headless browser, sets a
// new password on the app recovery screen, signs in with the new password,
// and checks the old password no longer works. It also checks direct
// /register reloads and invite claim links (legacy hash and direct paths).

import crypto from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import path from "node:path";
import { chromium } from "@playwright/test";

const PROD_REF = "nmrnbwnyivxktbjukspu";
const SUPABASE_URL = (
  process.env.SUPABASE_TEST_URL ||
  process.env.SUPABASE_URL ||
  ""
).replace(/\/+$/, "");
const ANON_KEY =
  process.env.SUPABASE_TEST_ANON_KEY || process.env.SUPABASE_ANON_KEY || "";
const SERVICE_KEY =
  process.env.SUPABASE_TEST_SERVICE_ROLE_KEY ||
  process.env.SUPABASE_SERVICE_ROLE_KEY ||
  "";
const MAILPIT_URL = (process.env.MAILPIT_URL || "").replace(/\/+$/, "");
const WEB_DIR = path.resolve(
  process.env.PASSWORD_RESET_E2E_WEB_DIR || "app/build/web",
);

function configError(message) {
  console.error(`Config error: ${message}`);
  process.exit(1);
}

function requireLocalUrl(name, value) {
  if (!value) configError(`${name} is missing.`);
  const parsed = new URL(value);
  if (
    parsed.protocol !== "http:" ||
    !["127.0.0.1", "localhost"].includes(parsed.hostname)
  ) {
    configError(`${name} must be a local http URL for this test.`);
  }
  return parsed;
}

if (!SUPABASE_URL || !ANON_KEY || !SERVICE_KEY || !MAILPIT_URL) {
  configError(
    "Set SUPABASE_TEST_URL, SUPABASE_TEST_ANON_KEY, " +
      "SUPABASE_TEST_SERVICE_ROLE_KEY and MAILPIT_URL.",
  );
}
if (SUPABASE_URL.includes(PROD_REF)) {
  configError("Refusing to run against the production Supabase project.");
}
const supabaseUrl = requireLocalUrl("SUPABASE_TEST_URL", SUPABASE_URL);
const mailpitUrl = requireLocalUrl("MAILPIT_URL", MAILPIT_URL);
// Use the fixed local host and port that the Auth redirect allowlist permits.
// An explicit URL must still use localhost and the fixed port.
const DEFAULT_APP_PORT = 3000;
function requireLocalAppUrl(name, value) {
  const url = requireLocalUrl(name, value);
  if (url.hostname !== "localhost") {
    configError(`${name} must use host localhost.`);
  }
  if (Number(url.port || 80) !== DEFAULT_APP_PORT) {
    configError(`${name} must use port ${DEFAULT_APP_PORT}.`);
  }
  return url;
}
const configuredAppUrl = process.env.PASSWORD_RESET_E2E_APP_URL
  ? requireLocalAppUrl(
      "PASSWORD_RESET_E2E_APP_URL",
      process.env.PASSWORD_RESET_E2E_APP_URL.replace(/\/+$/, ""),
    )
  : null;
if (!fs.existsSync(path.join(WEB_DIR, "index.html"))) {
  configError(`Flutter web build not found at ${WEB_DIR}.`);
}

const enc = encodeURIComponent;
const isJwt = (key) => key.split(".").length === 3;
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

function keyHeaders(key) {
  const headers = { apikey: key };
  if (isJwt(key)) headers.Authorization = `Bearer ${key}`;
  return headers;
}

async function httpJson(url, { method = "GET", headers = {}, body } = {}) {
  const finalHeaders = { ...headers };
  if (body !== undefined) {
    finalHeaders["Content-Type"] = finalHeaders["Content-Type"] || "application/json";
  }
  let res;
  try {
    res = await fetch(url, {
      method,
      headers: finalHeaders,
      body: body === undefined ? undefined : JSON.stringify(body),
    });
  } catch (error) {
    throw new Error(`Network error: ${method} ${url}: ${error.message}`);
  }
  const text = await res.text();
  let data = null;
  if (text) {
    try {
      data = JSON.parse(text);
    } catch {
      data = text;
    }
  }
  return { status: res.status, data, text };
}

const restUrl = (p) => `${SUPABASE_URL}/rest/v1/${p}`;
const authUrl = (p) => `${SUPABASE_URL}/auth/v1/${p}`;
const fnUrl = (name) => `${SUPABASE_URL}/functions/v1/${name}`;

const serviceRest = (method, p, options = {}) =>
  httpJson(restUrl(p), {
    method,
    ...options,
    headers: {
      ...keyHeaders(SERVICE_KEY),
      Prefer: "return=representation",
      ...(options.headers || {}),
    },
  });

const authAdmin = (method, p, options = {}) =>
  httpJson(authUrl(p), {
    method,
    ...options,
    headers: { ...keyHeaders(SERVICE_KEY), ...(options.headers || {}) },
  });

let passed = 0;
function check(name, condition, detail) {
  if (!condition) {
    const suffix = detail === undefined ? "" : `\n  Got: ${JSON.stringify(detail)}`;
    throw new Error(`FAIL: ${name}${suffix}`);
  }
  passed += 1;
  console.log(`PASS ${name}`);
}

async function serviceInsert(table, row) {
  const response = await serviceRest("POST", table, { body: row });
  if (![200, 201].includes(response.status)) {
    throw new Error(
      `Seed insert into ${table} failed: ${response.status} ${response.text}`,
    );
  }
  return response.data;
}

async function createAuthUser(email, password, label) {
  const response = await authAdmin("POST", "admin/users", {
    body: { email, password, email_confirm: true },
  });
  check(
    `create ${label} auth user`,
    [200, 201].includes(response.status) && Boolean(response.data?.id),
    response,
  );
  return response.data;
}

async function enableSemantics(page) {
  await page
    .locator("flt-semantics-placeholder")
    .waitFor({ state: "attached", timeout: 30000 });
  await page.locator("flt-semantics-placeholder").dispatchEvent("click");
}

async function waitForSemanticsText(page, text, timeout = 30000) {
  await page.waitForFunction(
    (expected) =>
      (document.querySelector("flt-semantics-host")?.textContent ?? "").includes(
        expected,
      ),
    text,
    { timeout },
  );
}

async function expectScreen(page, text) {
  await enableSemantics(page);
  await waitForSemanticsText(page, text);
  return (await page.getByText(text, { exact: true }).count()) === 1;
}

// Flutter web text fields receive keyboard input through the focused field.
// Click, wait for focus, clear, type, and confirm the field value.
async function typeInto(page, label, value) {
  const field = page.locator(`input[aria-label="${label}"]`);
  await field.waitFor({ state: "attached", timeout: 30000 });
  let actual = "";
  for (let attempt = 0; attempt < 3; attempt += 1) {
    await field.click();
    await page.waitForTimeout(500);
    await page.keyboard.press("Control+A");
    await page.keyboard.press("Backspace");
    await page.waitForTimeout(150);
    await page.keyboard.type(value, { delay: 30 });
    await page.waitForTimeout(400);
    actual = await field.inputValue();
    if (actual === value) return;
  }
  throw new Error(`Could not type into "${label}" field (got "${actual}").`);
}

function extractRecoveryLink(detail) {
  const html = String(detail.HTML ?? "");
  const hrefs = [...html.matchAll(/href="([^"]+)"/g)].map((match) => match[1]);
  let link = hrefs.find((href) => href.includes("/auth/v1/verify")) ?? null;
  if (!link) {
    const text = String(detail.Text ?? "");
    link =
      (text.match(/https?:\/\/[^\s)]+/g) ?? []).find((url) =>
        url.includes("/auth/v1/verify"),
      ) ?? null;
  }
  return link ? link.replaceAll("&amp;", "&") : null;
}

function createStaticServer() {
  const mimeTypes = {
    ".html": "text/html; charset=utf-8",
    ".js": "text/javascript; charset=utf-8",
    ".mjs": "text/javascript; charset=utf-8",
    ".json": "application/json; charset=utf-8",
    ".wasm": "application/wasm",
    ".css": "text/css; charset=utf-8",
    ".png": "image/png",
    ".jpg": "image/jpeg",
    ".svg": "image/svg+xml",
    ".ico": "image/x-icon",
    ".otf": "font/otf",
    ".ttf": "font/ttf",
    ".woff2": "font/woff2",
    ".bin": "application/octet-stream",
    ".symbols": "text/plain; charset=utf-8",
  };
  const indexFile = path.join(WEB_DIR, "index.html");
  return http.createServer((req, res) => {
    if (req.method !== "GET" && req.method !== "HEAD") {
      res.writeHead(405).end();
      return;
    }
    let pathname;
    try {
      pathname = decodeURIComponent(new URL(req.url, "http://127.0.0.1").pathname);
    } catch {
      res.writeHead(400).end();
      return;
    }
    const relative = pathname.replace(/^\/+/, "");
    let filePath = path.join(WEB_DIR, relative);
    if (relative && !filePath.startsWith(`${WEB_DIR}${path.sep}`)) {
      res.writeHead(403).end();
      return;
    }
    if (!relative || !fs.existsSync(filePath) || fs.statSync(filePath).isDirectory()) {
      // Flutter uses path URLs. Serve index.html for app routes, but keep
      // missing assets as real 404 responses.
      if (path.extname(pathname) && pathname !== "/index.html") {
        res.writeHead(404).end();
        return;
      }
      filePath = indexFile;
    }
    res.writeHead(200, {
      "Content-Type":
        mimeTypes[path.extname(filePath).toLowerCase()] ||
        "application/octet-stream",
      "Cache-Control": "no-store",
    });
    if (req.method === "HEAD") {
      res.end();
      return;
    }
    fs.createReadStream(filePath).pipe(res);
  });
}

async function main() {
  const runId = crypto.randomBytes(4).toString("hex");
  const tag = `pwr-${runId}`;
  const orgId = `${tag}-org`;
  const adminEmail = `${tag}-admin@example.com`;
  const targetEmail = `${tag}-user@example.com`;
  const oldPassword = `OldPass!${runId}-Aa1`;
  const newPassword = `NewPass!${runId}-Zz9`;
  // Lowercase only: fails the uppercase rule. Seven chars: fails the length rule.
  const weakPassword = oldPassword.toLowerCase();
  const shortPassword = oldPassword.slice(0, 7);
  const claimRequestId = crypto.randomUUID();
  const claimToken = crypto.randomUUID();

  const createdAuthUserIds = [];
  const createdProfileIds = [];
  let orgCreated = false;
  let settingsCreated = false;
  let browser = null;
  let server = null;

  const cleanup = async () => {
    const errors = [];
    const del = async (table, filter) => {
      const response = await serviceRest("DELETE", `${table}?${filter}`);
      if (response.status >= 300 && response.status !== 404) {
        errors.push(`${table} ${filter}: ${response.status} ${response.text}`);
      }
    };
    try {
      await del("requests", `id=eq.${enc(claimRequestId)}`);
      for (const id of createdProfileIds) {
        await del("users", `id=eq.${enc(id)}`);
      }
      if (settingsCreated) await del("settings", `org_id=eq.${enc(orgId)}`);
      if (orgCreated) await del("organizations", `id=eq.${enc(orgId)}`);
      for (const id of createdAuthUserIds) {
        await authAdmin("DELETE", `admin/users/${enc(id)}`);
      }
    } catch (error) {
      errors.push(String(error));
    }
    if (errors.length > 0) {
      console.warn(`Cleanup warnings:\n${errors.join("\n")}`);
    }
  };

  try {
    const admin = await createAuthUser(adminEmail, oldPassword, "platform admin");
    createdAuthUserIds.push(admin.id);
    const target = await createAuthUser(targetEmail, oldPassword, "shop user");
    createdAuthUserIds.push(target.id);

    await serviceInsert("organizations", { id: orgId, name: `Reset Test Shop ${runId}` });
    orgCreated = true;
    await serviceInsert("settings", {
      org_id: orgId,
      shop_name: `Reset Test Shop ${runId}`,
      logo_path: "",
      accent_color: "#FF0000",
      deposit_type: "percentage",
      deposit_amount: 20,
      tattoo_per_hour: 150,
      piercing_single: 50,
      piercing_multi: 80,
      shop_minimum_rate: 80,
      tax_rate: 0.08,
    });
    settingsCreated = true;
    const nowIso = new Date().toISOString();
    await serviceInsert("users", {
      id: admin.id,
      org_id: null,
      email: adminEmail,
      username: `admin-${runId}`,
      display_name: "Reset Test Admin",
      role: "su",
      hourly_rate: 0,
      is_deleted: false,
      created_at: nowIso,
      updated_at: nowIso,
    });
    createdProfileIds.push(admin.id);
    await serviceInsert("users", {
      id: target.id,
      org_id: orgId,
      email: targetEmail,
      username: `user-${runId}`,
      display_name: "Reset Test User",
      role: "artist",
      hourly_rate: 120,
      is_deleted: false,
      created_at: nowIso,
      updated_at: nowIso,
    });
    createdProfileIds.push(target.id);
    await serviceInsert("requests", {
      id: claimRequestId,
      email: `claim-${runId}@example.com`,
      shop_name: `Claim Test Shop ${runId}`,
      shop_id: `claim-test-${runId}`,
      display_name: "Claim Test Owner",
      status: "approved",
      invite_token: claimToken,
      requested_at: nowIso,
      approved_at: nowIso,
    });

    const adminSignIn = await httpJson(authUrl("token?grant_type=password"), {
      method: "POST",
      headers: keyHeaders(ANON_KEY),
      body: { email: adminEmail, password: oldPassword },
    });
    check(
      "seeded platform admin can sign in",
      adminSignIn.status === 200 && Boolean(adminSignIn.data?.access_token),
      adminSignIn,
    );

    const targetSignIn = await httpJson(authUrl("token?grant_type=password"), {
      method: "POST",
      headers: keyHeaders(ANON_KEY),
      body: { email: targetEmail, password: oldPassword },
    });
    check(
      "seeded shop user can sign in",
      targetSignIn.status === 200 && Boolean(targetSignIn.data?.access_token),
      targetSignIn,
    );

    const recoveryUpdateNoAuth = await httpJson(
      fnUrl("update-recovery-password"),
      {
        method: "POST",
        headers: keyHeaders(ANON_KEY),
        body: { password: newPassword },
      },
    );
    check(
      "recovery password function requires a session",
      recoveryUpdateNoAuth.status === 401,
      recoveryUpdateNoAuth,
    );

    const recoveryUpdateWeak = await httpJson(
      fnUrl("update-recovery-password"),
      {
        method: "POST",
        headers: {
          apikey: ANON_KEY,
          Authorization: `Bearer ${targetSignIn.data.access_token}`,
        },
        body: { password: weakPassword },
      },
    );
    check(
      "recovery password function rejects a weak password on the server",
      recoveryUpdateWeak.status === 400 &&
        /uppercase/i.test(recoveryUpdateWeak.data?.error ?? ""),
      recoveryUpdateWeak,
    );

    const recoveryUpdateShort = await httpJson(
      fnUrl("update-recovery-password"),
      {
        method: "POST",
        headers: {
          apikey: ANON_KEY,
          Authorization: `Bearer ${targetSignIn.data.access_token}`,
        },
        body: { password: shortPassword },
      },
    );
    check(
      "recovery password function rejects a short password on the server",
      recoveryUpdateShort.status === 400 &&
        /at least 8/i.test(recoveryUpdateShort.data?.error ?? ""),
      recoveryUpdateShort,
    );

    const shortAuthUpdate = await httpJson(authUrl("user"), {
      method: "PUT",
      headers: {
        ...keyHeaders(ANON_KEY),
        Authorization: `Bearer ${targetSignIn.data.access_token}`,
      },
      body: { password: shortPassword },
    });
    check(
      "Auth server rejects a password shorter than 8 characters",
      shortAuthUpdate.status >= 400 &&
        /8 characters|weak_password/i.test(shortAuthUpdate.text),
      shortAuthUpdate,
    );

    // Listen before the reset call so the email link points at this server.
    const host = configuredAppUrl?.hostname ?? "localhost";
    const port = DEFAULT_APP_PORT;
    const httpServer = createStaticServer();
    await new Promise((resolve, reject) => {
      httpServer.once("error", reject);
      httpServer.listen(port, host, resolve);
    });
    server = httpServer;
    const address = httpServer.address();
    if (!address || typeof address === "string") {
      throw new Error("Could not read the local app server port.");
    }
    const appUrl = new URL(`http://${host}:${address.port}`);

    const resetStartedAt = Date.now();
    const resetCall = await httpJson(fnUrl("shop-user-auth-help"), {
      method: "POST",
      headers: {
        apikey: ANON_KEY,
        Authorization: `Bearer ${adminSignIn.data.access_token}`,
        Origin: appUrl.origin,
      },
      body: { userId: target.id, action: "reset-password" },
    });
    check(
      "platform admin can request a password reset email",
      resetCall.status === 200 &&
        resetCall.data?.success === true &&
        resetCall.data?.action === "reset-password",
      resetCall,
    );

    let detail = null;
    const mailDeadline = Date.now() + 20000;
    while (Date.now() < mailDeadline && !detail) {
      const list = await httpJson(`${MAILPIT_URL}/api/v1/messages?limit=50`);
      const match = (list.data?.messages ?? []).find(
        (message) =>
          new Date(message.Created).getTime() >= resetStartedAt - 1000 &&
          (message.To ?? []).some(
            (to) => String(to.Address).toLowerCase() === targetEmail.toLowerCase(),
          ),
      );
      if (match) {
        const message = await httpJson(
          `${MAILPIT_URL}/api/v1/message/${enc(match.ID)}`,
        );
        if (message.status === 200) detail = message.data;
      }
      if (!detail) await sleep(500);
    }
    check("reset email arrives in local Mailpit", Boolean(detail), detail);

    const emailLink = extractRecoveryLink(detail);
    check("reset email contains a recovery link", Boolean(emailLink), detail?.Text);
    let emailUrl;
    try {
      emailUrl = new URL(emailLink);
    } catch {
      emailUrl = null;
    }
    check(
      "reset email link is a local Auth verify link to the app recovery page",
      emailUrl !== null &&
        emailUrl.origin === supabaseUrl.origin &&
        emailUrl.pathname === "/auth/v1/verify" &&
        emailUrl.searchParams.get("type") === "recovery" &&
        Boolean(emailUrl.searchParams.get("token")) &&
        emailUrl.searchParams.get("redirect_to") === `${appUrl.origin}/reset-password`,
      emailLink,
    );

    browser = await chromium.launch({ headless: true });
    const context = await browser.newContext({ viewport: { width: 1280, height: 900 } });

    const directContext = await browser.newContext({
      viewport: { width: 1280, height: 900 },
    });
    try {
      const registerPage = await directContext.newPage();
      const registerResponse = await registerPage.goto(
        `${appUrl.origin}/register`,
        { waitUntil: "domcontentloaded", timeout: 60000 },
      );
      check(
        "direct /register opens the registration screen",
        registerResponse?.status() === 200 &&
          new URL(registerPage.url()).pathname === "/register" &&
          (await expectScreen(registerPage, "REGISTER YOUR STUDIO")),
        { status: registerResponse?.status(), url: registerPage.url() },
      );

      const reloadResponse = await registerPage.reload({
        waitUntil: "domcontentloaded",
        timeout: 60000,
      });
      check(
        "reloading /register keeps the registration screen",
        reloadResponse?.status() === 200 &&
          new URL(registerPage.url()).pathname === "/register" &&
          (await expectScreen(registerPage, "REGISTER YOUR STUDIO")),
        { status: reloadResponse?.status(), url: registerPage.url() },
      );
      await registerPage.close();

      const claimPage = await directContext.newPage();
      await claimPage.goto(
        `${appUrl.origin}/#/register/claim?id=${claimRequestId}&token=${claimToken}`,
        { waitUntil: "domcontentloaded", timeout: 60000 },
      );
      await claimPage.waitForURL(
        (url) => url.pathname === "/register/claim",
        { timeout: 30000 },
      );
      const legacyClaimUrl = new URL(claimPage.url());
      check(
        "legacy hash invite claim link opens the claim screen",
        legacyClaimUrl.pathname === "/register/claim" &&
          legacyClaimUrl.searchParams.get("id") === claimRequestId &&
          legacyClaimUrl.searchParams.get("token") === claimToken &&
          (await expectScreen(claimPage, "CLAIM YOUR STUDIO")) &&
          (await claimPage
            .getByText("SET YOUR PASSWORD TO FINALIZE REGISTRATION", {
              exact: true,
            })
            .count()) === 1,
        claimPage.url(),
      );

      const claimResponse = await claimPage.goto(
        `${appUrl.origin}/register/claim?id=${claimRequestId}&token=${claimToken}`,
        { waitUntil: "domcontentloaded", timeout: 60000 },
      );
      check(
        "direct /register/claim invite link opens the claim screen",
        claimResponse?.status() === 200 &&
          new URL(claimPage.url()).pathname === "/register/claim" &&
          (await expectScreen(claimPage, "CLAIM YOUR STUDIO")),
        { status: claimResponse?.status(), url: claimPage.url() },
      );

      await typeInto(claimPage, "Set Password", "abc");
      await waitForSemanticsText(claimPage, "At least 8 characters");
      check(
        "claim screen shows weak strength and password rules",
        (await claimPage.getByText("WEAK", { exact: true }).count()) === 1 &&
          (await claimPage
            .getByText("One uppercase letter", { exact: true })
            .count()) === 1 &&
          (await claimPage
            .getByText("One lowercase letter", { exact: true })
            .count()) === 1 &&
          (await claimPage
            .getByText("One special character", { exact: true })
            .count()) === 1,
        await claimPage.locator("flt-semantics-host").innerText(),
      );

      await typeInto(claimPage, "Confirm Password", "abd");
      await waitForSemanticsText(claimPage, "Passwords do not match");
      check(
        "claim screen reports mismatched passwords",
        (await claimPage
          .getByText("Passwords do not match", { exact: true })
          .count()) === 1,
        await claimPage.locator("flt-semantics-host").innerText(),
      );

      await claimPage
        .getByRole("button", { name: "INITIALIZE SHOP", exact: true })
        .click();
      await waitForSemanticsText(claimPage, "Passwords must match");
      check(
        "claim submit shows a field error for mismatched passwords",
        (await claimPage
          .getByText("Passwords must match", { exact: true })
          .count()) === 1 &&
          new URL(claimPage.url()).pathname === "/register/claim",
        await claimPage.locator("flt-semantics-host").innerText(),
      );

      await typeInto(claimPage, "Set Password", "Abcdef1!");
      await typeInto(claimPage, "Confirm Password", "Abcdef1!");
      await waitForSemanticsText(claimPage, "Passwords match");
      check(
        "claim screen reports matching passwords with strong strength",
        (await claimPage.getByText("Passwords match", { exact: true }).count()) === 1 &&
          (await claimPage.getByText("STRONG", { exact: true }).count()) === 1,
        await claimPage.locator("flt-semantics-host").innerText(),
      );
      await claimPage.close();
    } finally {
      await directContext.close();
    }

    const page = await context.newPage();
    await page.goto(emailLink, { waitUntil: "domcontentloaded", timeout: 60000 });
    await enableSemantics(page);
    await page
      .locator('input[aria-label="New Password"]')
      .waitFor({ state: "attached", timeout: 30000 });

    const landed = new URL(page.url());
    check(
      "reset email link opens the app recovery screen",
      landed.origin === appUrl.origin &&
        landed.pathname === "/reset-password" &&
        (await page.getByText("RESET PASSWORD", { exact: true }).count()) === 1 &&
        (await page.getByText("UPDATE PASSWORD", { exact: true }).count()) === 1,
      page.url(),
    );

    await typeInto(page, "New Password", weakPassword);
    await typeInto(page, "Confirm Password", weakPassword);
    await page.getByRole("button", { name: "UPDATE PASSWORD", exact: true }).click();
    await waitForSemanticsText(page, "Password must include an uppercase letter");
    const weakAttemptText = await page
      .locator("flt-semantics-host")
      .innerText();
    check(
      "recovery screen rejects a weak password",
      weakAttemptText.includes("RESET PASSWORD") &&
        !weakAttemptText.includes("PASSWORD UPDATED") &&
        weakAttemptText.includes("Password must include an uppercase letter"),
      weakAttemptText,
    );

    await typeInto(page, "New Password", newPassword);
    await typeInto(page, "Confirm Password", newPassword);
    await page.getByRole("button", { name: "UPDATE PASSWORD", exact: true }).click();
    await waitForSemanticsText(page, "PASSWORD UPDATED");
    check(
      "recovery screen updates the password",
      (await page.getByText("PASSWORD UPDATED", { exact: true }).count()) === 1 &&
        (await page.getByText(/Sign in with your new password/).count()) === 1,
      await page.locator("flt-semantics-host").innerText(),
    );

    await page.getByRole("button", { name: "GO TO SIGN IN", exact: true }).click();
    await waitForSemanticsText(page, "SIGN IN TO YOUR STUDIO");
    check(
      "recovery success panel returns to sign in",
      new URL(page.url()).pathname === "/login" &&
        (await page.getByText("SIGN IN TO YOUR STUDIO", { exact: true }).count()) === 1,
      page.url(),
    );

    await typeInto(page, "Email", targetEmail);
    await typeInto(page, "Password", newPassword);
    await page.getByRole("button", { name: "SIGN IN", exact: true }).click();
    await page.waitForFunction(() => window.location.pathname === "/home", null, {
      timeout: 30000,
    });
    await waitForSemanticsText(page, "QUICK ACTIONS");
    check(
      "user signs in with the new password in the app",
      new URL(page.url()).pathname === "/home" &&
        (await page.getByText("SIGN IN TO YOUR STUDIO", { exact: true }).count()) === 0,
      page.url(),
    );

    const oldSignIn = await httpJson(authUrl("token?grant_type=password"), {
      method: "POST",
      headers: keyHeaders(ANON_KEY),
      body: { email: targetEmail, password: oldPassword },
    });
    check(
      "old password no longer signs in",
      oldSignIn.status >= 400 && !oldSignIn.data?.access_token,
      oldSignIn,
    );
    const newSignIn = await httpJson(authUrl("token?grant_type=password"), {
      method: "POST",
      headers: keyHeaders(ANON_KEY),
      body: { email: targetEmail, password: newPassword },
    });
    check(
      "new password signs in through the Auth API",
      newSignIn.status === 200 && Boolean(newSignIn.data?.access_token),
      newSignIn,
    );
  } finally {
    if (browser) await browser.close().catch(() => {});
    if (server) await new Promise((resolve) => server.close(resolve));
    await cleanup();
  }
}

main()
  .then(() => {
    console.log(`All ${passed} end-to-end checks passed.`);
  })
  .catch((error) => {
    console.error(error?.stack || String(error));
    process.exit(1);
  });
