// Security checks for a Supabase test project.
// Run with `node scripts/test_supabase_security.mjs` or npm scripts.
//
// Local Supabase CLI:
//   npm run test:supabase:local
//   Starts the local stack, resets the database (applying all migrations),
//   runs these checks, then stops the stack.
//
// Hosted test project:
//   1. Apply all migrations in supabase/migrations/ to the test project.
//   2. Deploy submit-shop-request, claim-shop-request and report-crash with
//      verify_jwt disabled (supabase/config.toml sets verify_jwt = false for
//      all three).
//   3. Set the test project values:
//        SUPABASE_URL=https://<test-ref>.supabase.co
//        SUPABASE_ANON_KEY=...
//        SUPABASE_SERVICE_ROLE_KEY=...
//      SUPABASE_TEST_URL, SUPABASE_TEST_ANON_KEY and
//      SUPABASE_TEST_SERVICE_ROLE_KEY are also accepted and take precedence.
//   4. Run: npm run test:supabase
//
// The script creates temporary orgs, users, settings, requests and auth
// accounts, runs the checks, then removes them. It refuses to run against the
// production project. It uses built-in fetch only; no packages are needed.

import crypto from "node:crypto";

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

function configError(message) {
  console.error(`Config error: ${message}`);
  process.exit(1);
}

if (!SUPABASE_URL || !ANON_KEY || !SERVICE_KEY) {
  configError(
    "Set SUPABASE_URL, SUPABASE_ANON_KEY and SUPABASE_SERVICE_ROLE_KEY " +
      "(or the SUPABASE_TEST_* versions).",
  );
}
if (SUPABASE_URL.includes(PROD_REF)) {
  configError(
    "Refusing to run against the production Supabase project. Use a test project.",
  );
}
const parsedUrl = new URL(SUPABASE_URL);
if (
  parsedUrl.protocol !== "https:" &&
  !["127.0.0.1", "localhost"].includes(parsedUrl.hostname)
) {
  configError("SUPABASE_URL must use https for a hosted test project.");
}

const runId = crypto.randomBytes(4).toString("hex");
const tag = `reltest-${runId}`;
const platformSmtpPassword = `SmtpPass!${runId}-Aa1`;
const orgA = `${tag}-org-a`;
const orgB = `${tag}-org-b`;
const orgC = `${tag}-org-c`;
const shopOne = `${tag}-shop-one`;
const shopTwo = `${tag}-shop-two`;
const shopThree = `${tag}-shop-three`;
const rollbackShop = `${tag}-rollback`;
const anonOrg = `${tag}-anon-org`;
const shopOneName = `Test Shop One ${runId}`;
const shopTwoName = `Test Shop Two ${runId}`;

const createdOrgIds = new Set([anonOrg]);
const createdRequestIds = new Set();
const createdCrashReportIds = new Set();
const createdAlertGroupKeys = new Set();
const createdAuthUserIds = new Set();
const createdUserProfileIds = new Set();
let passed = 0;
let originalMaxActiveShops = null;
let raisedActiveShopLimit = false;

const enc = encodeURIComponent;
const isJwt = (key) => key.split(".").length === 3;

function keyHeaders(key) {
  const headers = { apikey: key };
  if (isJwt(key)) headers.Authorization = `Bearer ${key}`;
  return headers;
}

async function httpJson(url, { method = "GET", headers = {}, body, prefer } = {}) {
  const finalHeaders = { ...headers };
  if (body !== undefined) {
    finalHeaders["Content-Type"] = finalHeaders["Content-Type"] || "application/json";
  }
  if (prefer) finalHeaders.Prefer = prefer;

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
  return { status: res.status, data, text, headers: res.headers };
}

const restUrl = (path) => `${SUPABASE_URL}/rest/v1/${path}`;
const authUrl = (path) => `${SUPABASE_URL}/auth/v1/${path}`;
const fnUrl = (name) => `${SUPABASE_URL}/functions/v1/${name}`;

// Anonymous REST calls send only the project API key. No user session token.
const anonRest = (method, path, options = {}) =>
  httpJson(restUrl(path), {
    method,
    ...options,
    headers: { apikey: ANON_KEY, ...(options.headers || {}) },
  });

const userRest = (method, path, token, options = {}) =>
  httpJson(restUrl(path), {
    method,
    ...options,
    headers: {
      apikey: ANON_KEY,
      Authorization: `Bearer ${token}`,
      ...(options.headers || {}),
    },
  });

const serviceRest = (method, path, options = {}) =>
  httpJson(restUrl(path), {
    method,
    ...options,
    headers: { ...keyHeaders(SERVICE_KEY), ...(options.headers || {}) },
  });

const authAdmin = (method, path, options = {}) =>
  httpJson(authUrl(path), {
    method,
    ...options,
    headers: { ...keyHeaders(SERVICE_KEY), ...(options.headers || {}) },
  });

async function callFunction(name, body) {
  const response = await httpJson(fnUrl(name), {
    method: "POST",
    headers: { apikey: ANON_KEY },
    body,
  });
  if (response.status === 401) {
    throw new Error(
      `${name} returned 401. Deploy it with verify_jwt = false on the test project.`,
    );
  }
  return response;
}

function check(name, condition, detail) {
  if (!condition) {
    const suffix = detail === undefined ? "" : `\n  Got: ${JSON.stringify(detail)}`;
    throw new Error(`FAIL: ${name}${suffix}`);
  }
  passed += 1;
  console.log(`PASS ${name}`);
}

const blocked = (response) =>
  response.status >= 400 ||
  (Array.isArray(response.data) && response.data.length === 0);

async function insertService(table, row) {
  const response = await serviceRest("POST", table, {
    body: row,
    prefer: "return=representation",
  });
  if (![200, 201].includes(response.status)) {
    throw new Error(
      `Seed insert into ${table} failed: ${response.status} ${response.text}`,
    );
  }
  return response.data;
}

async function serviceRows(table, query) {
  const response = await serviceRest("GET", `${table}?${query}`);
  if (response.status !== 200 || !Array.isArray(response.data)) {
    throw new Error(
      `Service read from ${table} failed: ${response.status} ${response.text}`,
    );
  }
  return response.data;
}

async function createAuthUser(label) {
  const email = `${tag}-${label}@example.com`;
  const password = `TestPass!${runId}-${label}Aa1`;
  const response = await authAdmin("POST", "admin/users", {
    body: { email, password, email_confirm: true },
  });
  check(
    `create ${label} auth user`,
    [200, 201].includes(response.status) && Boolean(response.data?.id),
    response,
  );
  const id = response.data.id;
  createdAuthUserIds.add(id);
  return { id, email, password };
}

async function signIn(email, password) {
  const response = await httpJson(authUrl("token?grant_type=password"), {
    method: "POST",
    headers: keyHeaders(ANON_KEY),
    body: { email, password },
  });
  if (response.status !== 200 || !response.data?.access_token) {
    throw new Error(
      `Sign-in failed for ${email}: ${response.status} ${response.text}`,
    );
  }
  return response.data.access_token;
}

function openRequests(rows) {
  return rows.filter((row) => ["pending", "approved"].includes(row.status));
}

async function cleanup() {
  const errors = [];
  const del = async (table, filter) => {
    const response = await serviceRest("DELETE", `${table}?${filter}`);
    if (response.status >= 300 && response.status !== 404) {
      errors.push(`${table} ${filter}: ${response.status} ${response.text}`);
    }
  };

  for (const requestId of createdRequestIds) {
    await del("requests", `id=eq.${enc(requestId)}`);
  }
  for (const crashId of createdCrashReportIds) {
    await del("crash_reports", `id=eq.${enc(crashId)}`);
  }
  for (const groupKey of createdAlertGroupKeys) {
    await del("crash_alert_state", `group_key=eq.${enc(groupKey)}`);
  }
  for (const orgId of createdOrgIds) {
    // storage_audit_logs is append-only (migration 36 trigger) and carries no FK.
    await del("media_upload_sessions", `organization_id=eq.${enc(orgId)}`);
    await del("media_objects", `organization_id=eq.${enc(orgId)}`);
    await del("storage_providers", `organization_id=eq.${enc(orgId)}`);
    await del("organization_storage_usage", `organization_id=eq.${enc(orgId)}`);
  }
  for (const orgId of createdOrgIds) {
    await del("integration_settings", `org_id=eq.${enc(orgId)}`);
    await del("integration_secrets", `org_id=eq.${enc(orgId)}`);
    await del("settings", `org_id=eq.${enc(orgId)}`);
    await del("appointments", `org_id=eq.${enc(orgId)}`);
    await del("communications", `org_id=eq.${enc(orgId)}`);
    await del("clients", `org_id=eq.${enc(orgId)}`);
    await del("users", `org_id=eq.${enc(orgId)}`);
  }
  for (const orgId of createdOrgIds) {
    await del("organizations", `id=eq.${enc(orgId)}`);
  }
  for (const userId of createdUserProfileIds) {
    await del("users", `id=eq.${enc(userId)}`);
  }
  for (const userId of createdAuthUserIds) {
    const response = await authAdmin("DELETE", `admin/users/${enc(userId)}`);
    if (response.status >= 300 && response.status !== 404) {
      errors.push(`auth user ${userId}: ${response.status} ${response.text}`);
    }
  }
  if (raisedActiveShopLimit && originalMaxActiveShops !== null) {
    const restore = await serviceRest("PATCH", "platform_settings?id=eq.1", {
      body: { max_active_shops: originalMaxActiveShops },
      prefer: "return=minimal",
    });
    if (restore.status >= 300) {
      errors.push(`restore max_active_shops: ${restore.status} ${restore.text}`);
    }
  }
  if (errors.length > 0) {
    console.warn(`Cleanup warnings:\n${errors.join("\n")}`);
  }
}

async function main() {
  console.log(`Testing Supabase project: ${SUPABASE_URL} (run ${tag})`);

  createdOrgIds.add(orgA);
  createdOrgIds.add(orgB);
  createdOrgIds.add(orgC);

  // -------------------------------------------------------------------------
  // Media storage initial configuration (migrations 33-39).
  // -------------------------------------------------------------------------
  const platformSettingsBefore = await serviceRows(
    "platform_settings",
    "id=eq.1&select=*",
  );
  check(
    "platform_settings singleton row exists",
    platformSettingsBefore.length === 1,
    platformSettingsBefore,
  );
  const initialSettings = platformSettingsBefore[0];
  originalMaxActiveShops = initialSettings.max_active_shops;
  check(
    "initial shop storage quota is 5 GiB (5368709120 bytes)",
    Number(initialSettings.initial_storage_quota_bytes) === 5368709120,
    initialSettings,
  );
  check(
    "initial default storage provider is Cloudflare R2",
    initialSettings.default_storage_provider === "cloudflare_r2",
    initialSettings,
  );
  check(
    "platform starts with at least one active shop slot",
    Number(initialSettings.max_active_shops) >= 1,
    initialSettings,
  );
  const anonPlatformSettings = await anonRest(
    "GET",
    "platform_settings?select=*",
  );
  check(
    "anon cannot read platform_settings",
    blocked(anonPlatformSettings),
    anonPlatformSettings,
  );
  // The test run creates several temporary shops; raise the limit while the
  // checks run (cleanup restores the original value).
  const raiseShopLimit = await serviceRest("PATCH", "platform_settings?id=eq.1", {
    body: { max_active_shops: 50 },
    prefer: "return=minimal",
  });
  check(
    "active shop limit raised for test seeding",
    raiseShopLimit.status < 300,
    raiseShopLimit,
  );
  raisedActiveShopLimit = true;

  // -------------------------------------------------------------------------
  // Seed two orgs, users, settings and one pending request.
  // -------------------------------------------------------------------------
  const users = {};
  for (const [name, label] of [
    ["adminA", "admin-a"],
    ["adminB", "admin-b"],
    ["artistA", "artist-a"],
    ["artistB", "artist-b"],
    ["su", "platform-su"],
  ]) {
    const user = await createAuthUser(label);
    users[name] = {
      ...user,
      username: `${label}-${runId}`,
      displayName: label.replace(/-/g, " "),
    };
  }

  await insertService("organizations", { id: orgA, name: `Org A ${runId}` });
  await insertService("organizations", { id: orgB, name: `Org B ${runId}` });
  await insertService("organizations", { id: orgC, name: `Org C ${runId}` });
  for (const [orgId, shopName] of [
    [orgA, `Org A Shop ${runId}`],
    [orgB, `Org B Shop ${runId}`],
  ]) {
    await insertService("settings", {
      org_id: orgId,
      shop_name: shopName,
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
  }
  const nowIso = new Date().toISOString();
  for (const [name, orgId, role] of [
    ["adminA", orgA, "admin"],
    ["adminB", orgB, "admin"],
    ["artistA", orgA, "artist"],
    ["artistB", orgB, "artist"],
    ["su", orgA, "su"],
  ]) {
    await insertService("users", {
      id: users[name].id,
      org_id: orgId,
      email: users[name].email,
      username: users[name].username,
      display_name: users[name].displayName,
      role,
      hourly_rate: role === "artist" ? 120 : 150,
      is_deleted: false,
      created_at: nowIso,
      updated_at: nowIso,
    });
  }
  // Seed clients for the per-shop database usage checks.
  await insertService("clients", { org_id: orgA });
  await insertService("clients", { org_id: orgA });
  await insertService("clients", { org_id: orgB });
  const seedRequestId = crypto.randomUUID();
  createdRequestIds.add(seedRequestId);
  await insertService("requests", {
    id: seedRequestId,
    email: `${tag}-seed@example.com`,
    shop_name: `Seed Shop ${runId}`,
    shop_id: `${tag}-seed`,
    display_name: "Seed Owner",
    status: "pending",
  });

  for (const user of Object.values(users)) {
    user.token = await signIn(user.email, user.password);
  }

  // -------------------------------------------------------------------------
  // Anonymous access is blocked.
  // -------------------------------------------------------------------------
  for (const table of [
    "organizations",
    "settings",
    "clients",
    "appointments",
    "communications",
    "integration_settings",
    "integration_secrets",
    "users",
    "requests",
    "crash_reports",
    "crash_alert_state",
    "platform_settings",
    "storage_providers",
    "organization_storage_usage",
    "media_objects",
    "media_upload_sessions",
    "storage_audit_logs",
    "client_documents",
    "document_upload_sessions",
    "document_audit_logs",
    "client_id_scans",
    "id_scan_upload_sessions",
    "id_scan_audit_logs",
  ]) {
    const response = await anonRest("GET", `${table}?select=*`);
    check(`anon GET ${table} returns no rows`, blocked(response), response);
  }

  const anonRequestId = crypto.randomUUID();
  createdRequestIds.add(anonRequestId);
  const anonInserts = [
    ["organizations", { id: anonOrg, name: "Anon Org" }],
    ["settings", { org_id: orgA, shop_name: "Anon Shop" }],
    [
      "users",
      {
        id: crypto.randomUUID(),
        org_id: orgA,
        email: `${tag}-anon-user@example.com`,
        username: `anon-${runId}`,
        display_name: "Anon User",
        role: "artist",
      },
    ],
    [
      "requests",
      {
        id: anonRequestId,
        email: `${tag}-anon-request@example.com`,
        shop_name: "Anon Request",
        shop_id: `${tag}-anon-request`,
        display_name: "Anon Requester",
      },
    ],
  ];
  for (const [table, body] of anonInserts) {
    const response = await anonRest("POST", table, {
      body,
      prefer: "return=representation",
    });
    check(`anon INSERT ${table} blocked`, response.status >= 400, response);
  }

  const anonUpdate = await anonRest(
    "PATCH",
    `requests?id=eq.${enc(seedRequestId)}`,
    { body: { status: "approved" }, prefer: "return=representation" },
  );
  check("anon UPDATE requests blocked", blocked(anonUpdate), anonUpdate);

  const anonDelete = await anonRest(
    "DELETE",
    `requests?id=eq.${enc(seedRequestId)}`,
    { prefer: "return=representation" },
  );
  check("anon DELETE requests blocked", blocked(anonDelete), anonDelete);

  const anonSettingsUpdate = await anonRest(
    "PATCH",
    `settings?org_id=eq.${enc(orgA)}`,
    { body: { shop_name: "ANON HACKED" }, prefer: "return=representation" },
  );
  check("anon UPDATE settings blocked", blocked(anonSettingsUpdate), anonSettingsUpdate);

  const anonOrgUpdate = await anonRest(
    "PATCH",
    `organizations?id=eq.${enc(orgA)}`,
    { body: { name: "ANON HACKED" }, prefer: "return=representation" },
  );
  check("anon UPDATE organizations blocked", blocked(anonOrgUpdate), anonOrgUpdate);

  const seedAfterAnon = await serviceRows(
    "requests",
    `id=eq.${enc(seedRequestId)}&select=status`,
  );
  check(
    "anon writes did not change seed request",
    seedAfterAnon.length === 1 && seedAfterAnon[0].status === "pending",
    seedAfterAnon,
  );
  const anonOrgRows = await serviceRows(
    "organizations",
    `id=eq.${enc(anonOrg)}&select=id`,
  );
  check("anon insert created no organization", anonOrgRows.length === 0, anonOrgRows);

  // -------------------------------------------------------------------------
  // Two orgs cannot see or change each other's data.
  // -------------------------------------------------------------------------
  for (const [label, token, orgId] of [
    ["org A admin", users.adminA.token, orgA],
    ["org B admin", users.adminB.token, orgB],
  ]) {
    const response = await userRest("GET", "organizations?select=id", token);
    check(
      `${label} sees only own organization`,
      response.status === 200 &&
        response.data.length === 1 &&
        response.data[0].id === orgId,
      response,
    );
  }

  for (const [label, token, orgId] of [
    ["org A admin", users.adminA.token, orgA],
    ["org B admin", users.adminB.token, orgB],
  ]) {
    const response = await userRest(
      "GET",
      "settings?select=org_id,shop_name",
      token,
    );
    check(
      `${label} sees only own settings`,
      response.status === 200 &&
        response.data.length === 1 &&
        response.data[0].org_id === orgId,
      response,
    );
  }

  const orgAUsers = await userRest(
    "GET",
    "users?select=id,org_id,role",
    users.adminA.token,
  );
  check(
    "org A admin sees only org A users",
    orgAUsers.status === 200 &&
      orgAUsers.data.length === 3 &&
      orgAUsers.data.every((user) => user.org_id === orgA),
    orgAUsers,
  );
  const orgBUsers = await userRest(
    "GET",
    "users?select=id,org_id,role",
    users.adminB.token,
  );
  check(
    "org B admin sees only org B users",
    orgBUsers.status === 200 &&
      orgBUsers.data.length === 2 &&
      orgBUsers.data.every((user) => user.org_id === orgB),
    orgBUsers,
  );

  const artistCross = await userRest(
    "PATCH",
    `users?id=eq.${enc(users.artistB.id)}`,
    users.artistA.token,
    { body: { display_name: "HACKED" }, prefer: "return=representation" },
  );
  check("org A artist cannot update org B user", blocked(artistCross), artistCross);
  const artistBAfter = await serviceRows(
    "users",
    `id=eq.${enc(users.artistB.id)}&select=display_name`,
  );
  check(
    "org B user is unchanged",
    artistBAfter[0]?.display_name === users.artistB.displayName,
    artistBAfter,
  );

  const crossSettings = await userRest(
    "PATCH",
    `settings?org_id=eq.${enc(orgB)}`,
    users.adminA.token,
    { body: { shop_name: "HACKED BY A" }, prefer: "return=representation" },
  );
  check(
    "org A admin cannot update org B settings",
    blocked(crossSettings),
    crossSettings,
  );
  const orgBSettingsAfter = await serviceRows(
    "settings",
    `org_id=eq.${enc(orgB)}&select=shop_name`,
  );
  check(
    "org B settings unchanged",
    orgBSettingsAfter[0]?.shop_name === `Org B Shop ${runId}`,
    orgBSettingsAfter,
  );

  const ownSettings = await userRest(
    "PATCH",
    `settings?org_id=eq.${enc(orgA)}`,
    users.adminA.token,
    { body: { shop_name: "Org A Shop Updated" }, prefer: "return=representation" },
  );
  check(
    "org A admin can update org A settings",
    ownSettings.status === 200 &&
      ownSettings.data.length === 1 &&
      ownSettings.data[0].shop_name === "Org A Shop Updated",
    ownSettings,
  );
  const artistSettings = await userRest(
    "PATCH",
    `settings?org_id=eq.${enc(orgA)}`,
    users.artistA.token,
    { body: { shop_name: "ARTIST CHANGED" }, prefer: "return=representation" },
  );
  check(
    "org A artist cannot update org A settings",
    blocked(artistSettings),
    artistSettings,
  );
  const orgASettingsAfterArtist = await serviceRows(
    "settings",
    `org_id=eq.${enc(orgA)}&select=shop_name`,
  );
  check(
    "org A settings unchanged by artist",
    orgASettingsAfterArtist[0]?.shop_name === "Org A Shop Updated",
    orgASettingsAfterArtist,
  );
  await userRest("PATCH", `settings?org_id=eq.${enc(orgA)}`, users.adminA.token, {
    body: { shop_name: `Org A Shop ${runId}` },
    prefer: "return=representation",
  });

  const crossOrg = await userRest(
    "PATCH",
    `organizations?id=eq.${enc(orgB)}`,
    users.adminA.token,
    { body: { name: "HACKED" }, prefer: "return=representation" },
  );
  check(
    "org A admin cannot update org B organization",
    blocked(crossOrg),
    crossOrg,
  );
  const orgBAfter = await serviceRows(
    "organizations",
    `id=eq.${enc(orgB)}&select=name`,
  );
  check(
    "org B organization unchanged",
    orgBAfter[0]?.name === `Org B ${runId}`,
    orgBAfter,
  );

  const ownOrg = await userRest(
    "PATCH",
    `organizations?id=eq.${enc(orgA)}`,
    users.adminA.token,
    { body: { name: `Org A ${runId} Updated` }, prefer: "return=representation" },
  );
  check(
    "org A admin can update org A organization",
    ownOrg.status === 200 &&
      ownOrg.data.length === 1 &&
      ownOrg.data[0].name === `Org A ${runId} Updated`,
    ownOrg,
  );
  const artistOrg = await userRest(
    "PATCH",
    `organizations?id=eq.${enc(orgA)}`,
    users.artistA.token,
    { body: { name: "ARTIST CHANGED" }, prefer: "return=representation" },
  );
  check(
    "org A artist cannot update org A organization",
    blocked(artistOrg),
    artistOrg,
  );
  const orgAAfterArtist = await serviceRows(
    "organizations",
    `id=eq.${enc(orgA)}&select=name`,
  );
  check(
    "org A organization unchanged by artist",
    orgAAfterArtist[0]?.name === `Org A ${runId} Updated`,
    orgAAfterArtist,
  );
  await userRest("PATCH", `organizations?id=eq.${enc(orgA)}`, users.adminA.token, {
    body: { name: `Org A ${runId}` },
    prefer: "return=representation",
  });

  const crossSettingsInsert = await userRest("POST", "settings", users.adminA.token, {
    body: { org_id: orgB, shop_name: "Injected" },
    prefer: "return=representation",
  });
  check(
    "org A admin cannot insert settings for org B",
    crossSettingsInsert.status >= 400,
    crossSettingsInsert,
  );

  const insertOrg = await userRest("POST", "organizations", users.adminA.token, {
    body: { id: `${tag}-client-org`, name: "Injected" },
    prefer: "return=representation",
  });
  check("client cannot insert organizations", insertOrg.status >= 400, insertOrg);

  // -------------------------------------------------------------------------
  // User admin policies and role escalation.
  // -------------------------------------------------------------------------
  const extra = await createAuthUser("extra");

  const makeSu = await userRest("POST", "users", users.adminA.token, {
    body: {
      id: extra.id,
      org_id: orgA,
      email: extra.email,
      username: `extra-${runId}`,
      display_name: "Extra",
      role: "su",
    },
    prefer: "return=representation",
  });
  check("org A admin cannot create a su user", makeSu.status >= 400, makeSu);

  const crossUser = await userRest("POST", "users", users.adminA.token, {
    body: {
      id: extra.id,
      org_id: orgB,
      email: extra.email,
      username: `extra-${runId}`,
      display_name: "Extra",
      role: "artist",
    },
    prefer: "return=representation",
  });
  check("org A admin cannot create an org B user", crossUser.status >= 400, crossUser);

  const validUser = await userRest("POST", "users", users.adminA.token, {
    body: {
      id: extra.id,
      org_id: orgA,
      email: extra.email,
      username: `extra-${runId}`,
      display_name: "Extra",
      role: "artist",
    },
    prefer: "return=representation",
  });
  check(
    "org A admin can create an org A artist",
    validUser.status === 201 &&
      validUser.data.length === 1 &&
      validUser.data[0].org_id === orgA,
    validUser,
  );
  await serviceRest("DELETE", `users?id=eq.${enc(extra.id)}`);

  const escalate = await userRest(
    "PATCH",
    `users?id=eq.${enc(users.adminA.id)}`,
    users.adminA.token,
    { body: { role: "su" }, prefer: "return=representation" },
  );
  check("org A admin cannot promote themselves to su", escalate.status >= 400, escalate);
  const adminARole = await serviceRows(
    "users",
    `id=eq.${enc(users.adminA.id)}&select=role`,
  );
  check("admin A role is still admin", adminARole[0]?.role === "admin", adminARole);

  const artistInsert = await userRest("POST", "users", users.artistA.token, {
    body: {
      id: extra.id,
      org_id: orgA,
      email: extra.email,
      username: `extra-${runId}`,
      display_name: "Extra",
      role: "artist",
    },
    prefer: "return=representation",
  });
  check("org A artist cannot create users", artistInsert.status >= 400, artistInsert);

  // -------------------------------------------------------------------------
  // Platform admin team and setup rules.
  // -------------------------------------------------------------------------
  const suHelper = await createAuthUser("su-helper");
  const suInsert = await userRest("POST", "users", users.su.token, {
    body: {
      id: suHelper.id,
      org_id: null,
      email: suHelper.email,
      username: `su-helper-${runId}`,
      display_name: "SU Helper",
      role: "su",
      hourly_rate: 0,
      is_deleted: false,
    },
    prefer: "return=representation",
  });
  check(
    "platform admin can add a platform admin profile",
    suInsert.status === 201 &&
      suInsert.data.length === 1 &&
      suInsert.data[0].role === "su" &&
      suInsert.data[0].org_id === null,
    suInsert,
  );
  createdUserProfileIds.add(suHelper.id);

  const suInsertWithOrg = await userRest("POST", "users", users.su.token, {
    body: {
      id: extra.id,
      org_id: orgA,
      email: extra.email,
      username: `extra-su-${runId}`,
      display_name: "Extra SU",
      role: "su",
    },
    prefer: "return=representation",
  });
  check(
    "platform admin cannot attach a new platform admin to a shop org",
    suInsertWithOrg.status >= 400,
    suInsertWithOrg,
  );

  const suList = await userRest(
    "GET",
    "users?select=id,role,org_id&role=eq.su",
    users.su.token,
  );
  check(
    "platform admin sees platform admins across orgs",
    suList.status === 200 &&
      suList.data.some((row) => row.id === suHelper.id) &&
      suList.data.some((row) => row.id === users.su.id) &&
      suList.data.every((row) => row.role === "su"),
    suList,
  );

  const suOrgs = await userRest("GET", "organizations?select=id", users.su.token);
  check(
    "platform admin sees shops across orgs",
    suOrgs.status === 200 &&
      suOrgs.data.some((row) => row.id === orgA) &&
      suOrgs.data.some((row) => row.id === orgB),
    suOrgs,
  );

  // Platform admin shop view: platform admins read users in any shop.
  const suShopAUsers = await userRest(
    "GET",
    `users?select=id,org_id,role,is_deleted&org_id=eq.${enc(orgA)}`,
    users.su.token,
  );
  check(
    "platform admin sees shop users in org A",
    suShopAUsers.status === 200 &&
      suShopAUsers.data.length === 3 &&
      suShopAUsers.data.every((row) => row.org_id === orgA) &&
      suShopAUsers.data.some((row) => row.id === users.adminA.id && row.role === "admin") &&
      suShopAUsers.data.some((row) => row.id === users.artistA.id && row.role === "artist"),
    suShopAUsers,
  );
  const suShopBUsers = await userRest(
    "GET",
    `users?select=id,org_id,role&org_id=eq.${enc(orgB)}`,
    users.su.token,
  );
  check(
    "platform admin sees shop users in org B",
    suShopBUsers.status === 200 &&
      suShopBUsers.data.length === 2 &&
      suShopBUsers.data.every((row) => row.org_id === orgB) &&
      suShopBUsers.data.some((row) => row.id === users.adminB.id) &&
      suShopBUsers.data.some((row) => row.id === users.artistB.id),
    suShopBUsers,
  );
  const suAllShopUsers = await userRest(
    "GET",
    "users?select=id,org_id,role&org_id=not.is.null",
    users.su.token,
  );
  check(
    "platform admin sees shop users across orgs",
    suAllShopUsers.status === 200 &&
      suAllShopUsers.data.some((row) => row.org_id === orgA) &&
      suAllShopUsers.data.some((row) => row.org_id === orgB),
    suAllShopUsers,
  );
  const shopAdminCrossUsers = await userRest(
    "GET",
    `users?select=id,org_id&org_id=eq.${enc(orgB)}`,
    users.adminA.token,
  );
  check(
    "shop admin still cannot read another shop users after platform read policy",
    blocked(shopAdminCrossUsers),
    shopAdminCrossUsers,
  );
  const artistCrossUsers = await userRest(
    "GET",
    `users?select=id,org_id&org_id=eq.${enc(orgB)}`,
    users.artistA.token,
  );
  check(
    "artist still cannot read another shop users after platform read policy",
    blocked(artistCrossUsers),
    artistCrossUsers,
  );

  // Platform admin shop view: database usage per shop (migrations 25 and 30).
  const suDbStatsA = await userRest(
    "POST",
    "rpc/platform_shop_db_stats",
    users.su.token,
    { body: { p_org_id: orgA } },
  );
  const suDbTablesA = Array.isArray(suDbStatsA.data?.tables)
    ? suDbStatsA.data.tables
    : [];
  const suDbTable = (name) =>
    suDbTablesA.find((row) => row.table_name === name);
  check(
    "platform admin reads database usage for a shop",
    suDbStatsA.status === 200 &&
      Number(suDbStatsA.data?.total_rows) === 6 &&
      Number(suDbStatsA.data?.total_deleted) === 0 &&
      Number(suDbStatsA.data?.total_bytes) > 0 &&
      Number(suDbTable("users")?.row_count) === 3 &&
      Number(suDbTable("users")?.size_bytes) > 0 &&
      Number(suDbTable("clients")?.row_count) === 2 &&
      Number(suDbTable("clients")?.size_bytes) > 0 &&
      Number(suDbTable("settings")?.row_count) === 1 &&
      Number(suDbTable("settings")?.size_bytes) > 0,
    suDbStatsA,
  );
  check(
    "shop database usage has no raw client rows",
    suDbTablesA.every((row) => Object.keys(row).sort().join(",") ===
      "deleted_count,last_activity,row_count,size_bytes,table_name"),
    suDbTablesA,
  );
  check(
    "shop database usage size total matches table sizes",
    Number(suDbStatsA.data?.total_bytes) === suDbTablesA.reduce(
      (sum, row) => sum + Number(row.size_bytes || 0),
      0,
    ),
    suDbStatsA,
  );
  const suDbStatsB = await userRest(
    "POST",
    "rpc/platform_shop_db_stats",
    users.su.token,
    { body: { p_org_id: orgB } },
  );
  const suDbTablesB = Array.isArray(suDbStatsB.data?.tables)
    ? suDbStatsB.data.tables
    : [];
  check(
    "platform admin shop database usage stays scoped to one shop",
    suDbStatsB.status === 200 &&
      Number(suDbStatsB.data?.total_rows) === 4 &&
      Number(suDbTablesB.find((row) => row.table_name === "clients")?.row_count) === 1 &&
      Number(suDbTablesB.find((row) => row.table_name === "users")?.row_count) === 2,
    suDbStatsB,
  );
  const shopAdminDbStats = await userRest(
    "POST",
    "rpc/platform_shop_db_stats",
    users.adminA.token,
    { body: { p_org_id: orgA } },
  );
  check(
    "shop admin cannot read platform shop database usage",
    shopAdminDbStats.status >= 400,
    shopAdminDbStats,
  );
  const artistDbStats = await userRest(
    "POST",
    "rpc/platform_shop_db_stats",
    users.artistA.token,
    { body: { p_org_id: orgA } },
  );
  check(
    "artist cannot read platform shop database usage",
    artistDbStats.status >= 400,
    artistDbStats,
  );
  const anonDbStats = await anonRest("POST", "rpc/platform_shop_db_stats", {
    body: { p_org_id: orgA },
  });
  check(
    "anon cannot read platform shop database usage",
    anonDbStats.status >= 400,
    anonDbStats,
  );

  // Database usage must count deleted rows and last activity from the same
  // single pass over each table (migration 32).
  const dbStatsDeletedOrg = `${tag}-org-db-deleted`;
  createdOrgIds.add(dbStatsDeletedOrg);
  await insertService("organizations", {
    id: dbStatsDeletedOrg,
    name: `Org DB Deleted ${runId}`,
  });
  await insertService("settings", {
    org_id: dbStatsDeletedOrg,
    shop_name: `Org DB Deleted Shop ${runId}`,
    created_at: "2026-01-01T03:04:05.000Z",
    updated_at: "2026-01-01T03:04:05.000Z",
  });
  const dbStatsDeletedUserId = crypto.randomUUID();
  createdUserProfileIds.add(dbStatsDeletedUserId);
  await insertService("users", {
    id: dbStatsDeletedUserId,
    org_id: dbStatsDeletedOrg,
    email: `${tag}-db-deleted@example.com`,
    username: `db-deleted-${runId}`,
    display_name: "DB Deleted User",
    role: "artist",
    is_deleted: true,
    created_at: "2026-01-02T03:04:05.000Z",
    updated_at: "2026-01-03T03:04:05.000Z",
  });
  const suDbStatsDeleted = await userRest(
    "POST",
    "rpc/platform_shop_db_stats",
    users.su.token,
    { body: { p_org_id: dbStatsDeletedOrg } },
  );
  const suDbTablesDeleted = Array.isArray(suDbStatsDeleted.data?.tables)
    ? suDbStatsDeleted.data.tables
    : [];
  const deletedUserTable = suDbTablesDeleted.find(
    (row) => row.table_name === "users",
  );
  const deletedSettingsTable = suDbTablesDeleted.find(
    (row) => row.table_name === "settings",
  );
  check(
    "shop database usage counts deleted rows and last activity",
    suDbStatsDeleted.status === 200 &&
      Number(suDbStatsDeleted.data?.total_rows) === 2 &&
      Number(suDbStatsDeleted.data?.total_deleted) === 1 &&
      Number(suDbStatsDeleted.data?.total_bytes) > 0 &&
      Number(deletedUserTable?.row_count) === 1 &&
      Number(deletedUserTable?.deleted_count) === 1 &&
      Number(deletedUserTable?.size_bytes) > 0 &&
      String(deletedUserTable?.last_activity || "").startsWith(
        "2026-01-03T03:04:05",
      ) &&
      Number(deletedSettingsTable?.row_count) === 1 &&
      Number(deletedSettingsTable?.deleted_count) === 0 &&
      String(suDbStatsDeleted.data?.last_activity || "").startsWith(
        "2026-01-03T03:04:05",
      ),
    suDbStatsDeleted,
  );

  // Platform admin shop view: user access actions (migration 26).
  const shopUserAction = (user, body) =>
    userRest("POST", "rpc/platform_update_shop_user", user.token, { body });

  const shopAdminUserAction = await shopUserAction(users.adminA, {
    p_user_id: users.artistB.id,
    p_role: "admin",
    p_is_deleted: false,
  });
  check(
    "shop admin cannot run a platform shop user action",
    shopAdminUserAction.status >= 400,
    shopAdminUserAction,
  );
  const artistUserAction = await shopUserAction(users.artistA, {
    p_user_id: users.artistB.id,
    p_role: "admin",
    p_is_deleted: false,
  });
  check(
    "artist cannot run a platform shop user action",
    artistUserAction.status >= 400,
    artistUserAction,
  );
  const anonUserAction = await anonRest("POST", "rpc/platform_update_shop_user", {
    body: { p_user_id: users.artistB.id, p_role: "admin", p_is_deleted: false },
  });
  check(
    "anon cannot run a platform shop user action",
    anonUserAction.status >= 400,
    anonUserAction,
  );

  // Direct profile edits by a platform admin with an org_id must not skip the
  // shop user actions RPC or the last-admin guard.
  const directRoleEdit = await userRest(
    "PATCH",
    `users?id=eq.${enc(users.artistA.id)}`,
    users.su.token,
    { body: { role: "admin" }, prefer: "return=representation" },
  );
  check(
    "platform admin cannot change a shop user role through direct profile edit",
    blocked(directRoleEdit),
    directRoleEdit,
  );
  const directDeactivate = await userRest(
    "PATCH",
    `users?id=eq.${enc(users.adminA.id)}`,
    users.su.token,
    { body: { is_deleted: true }, prefer: "return=representation" },
  );
  check(
    "platform admin cannot deactivate a shop user through direct profile edit",
    blocked(directDeactivate),
    directDeactivate,
  );
  const directEditAfter = await serviceRows(
    "users",
    `org_id=eq.${enc(orgA)}&select=email,role,is_deleted`,
  );
  check(
    "shop user roles unchanged by direct profile edits",
    directEditAfter.some(
      (row) => row.email === users.artistA.email && row.role === "artist",
    ) &&
      directEditAfter.some(
        (row) => row.email === users.adminA.email &&
          row.role === "admin" &&
          !row.is_deleted,
      ),
    directEditAfter,
  );

  const suRoleAttempt = await shopUserAction(users.su, {
    p_user_id: users.artistA.id,
    p_role: "su",
    p_is_deleted: false,
  });
  check(
    "platform admin cannot set the su role through a shop user action",
    suRoleAttempt.status >= 400,
    suRoleAttempt,
  );
  const artistAAfterSuAttempt = await serviceRows(
    "users",
    `id=eq.${enc(users.artistA.id)}&select=role,is_deleted`,
  );
  check(
    "artist A role unchanged by su role attempt",
    artistAAfterSuAttempt[0]?.role === "artist" &&
      artistAAfterSuAttempt[0]?.is_deleted === false,
    artistAAfterSuAttempt,
  );

  const targetSuAttempt = await shopUserAction(users.su, {
    p_user_id: users.su.id,
    p_role: "artist",
    p_is_deleted: false,
  });
  check(
    "platform admin cannot change a platform admin profile through a shop user action",
    targetSuAttempt.status >= 400,
    targetSuAttempt,
  );
  const targetNoOrgAttempt = await shopUserAction(users.su, {
    p_user_id: suHelper.id,
    p_role: "admin",
    p_is_deleted: false,
  });
  check(
    "platform admin cannot change a user outside a shop",
    targetNoOrgAttempt.status >= 400,
    targetNoOrgAttempt,
  );
  const suHelperAfterActions = await serviceRows(
    "users",
    `id=eq.${enc(suHelper.id)}&select=role,org_id,is_deleted`,
  );
  check(
    "platform admin profiles unchanged by shop user actions",
    suHelperAfterActions[0]?.role === "su" &&
      suHelperAfterActions[0]?.org_id === null &&
      suHelperAfterActions[0]?.is_deleted === false,
    suHelperAfterActions,
  );

  // Last active shop admin guard: org B has adminB as the only active admin.
  const lastAdminDemote = await shopUserAction(users.su, {
    p_user_id: users.adminB.id,
    p_role: "artist",
    p_is_deleted: false,
  });
  check(
    "platform admin cannot remove the last active shop admin",
    lastAdminDemote.status >= 400 &&
      /last active shop admin/i.test(lastAdminDemote.text),
    lastAdminDemote,
  );
  const lastAdminDeactivate = await shopUserAction(users.su, {
    p_user_id: users.adminB.id,
    p_role: "admin",
    p_is_deleted: true,
  });
  check(
    "platform admin cannot deactivate the last active shop admin",
    lastAdminDeactivate.status >= 400,
    lastAdminDeactivate,
  );
  const adminBAfterGuard = await serviceRows(
    "users",
    `id=eq.${enc(users.adminB.id)}&select=role,is_deleted`,
  );
  check(
    "last active shop admin unchanged by blocked actions",
    adminBAfterGuard[0]?.role === "admin" &&
      adminBAfterGuard[0]?.is_deleted === false,
    adminBAfterGuard,
  );

  const deactivateArtistB = await shopUserAction(users.su, {
    p_user_id: users.artistB.id,
    p_role: "artist",
    p_is_deleted: true,
  });
  check(
    "platform admin can deactivate a shop user",
    deactivateArtistB.status === 200 && deactivateArtistB.data?.is_deleted === true,
    deactivateArtistB,
  );
  const artistBAfterDeactivate = await serviceRows(
    "users",
    `id=eq.${enc(users.artistB.id)}&select=role,is_deleted`,
  );
  check(
    "deactivated shop user is marked deleted",
    artistBAfterDeactivate[0]?.is_deleted === true &&
      artistBAfterDeactivate[0]?.role === "artist",
    artistBAfterDeactivate,
  );
  const reactivateArtistB = await shopUserAction(users.su, {
    p_user_id: users.artistB.id,
    p_role: "artist",
    p_is_deleted: false,
  });
  check(
    "platform admin can reactivate a shop user",
    reactivateArtistB.status === 200 && reactivateArtistB.data?.is_deleted === false,
    reactivateArtistB,
  );
  const artistBAfterReactivate = await serviceRows(
    "users",
    `id=eq.${enc(users.artistB.id)}&select=role,is_deleted`,
  );
  check(
    "reactivated shop user is active again",
    artistBAfterReactivate[0]?.is_deleted === false &&
      artistBAfterReactivate[0]?.role === "artist",
    artistBAfterReactivate,
  );

  // Make an artist a shop admin, then check the two-admin flow on org A.
  const promoteArtistA = await shopUserAction(users.su, {
    p_user_id: users.artistA.id,
    p_role: "admin",
    p_is_deleted: false,
  });
  check(
    "platform admin can make an artist a shop admin",
    promoteArtistA.status === 200 &&
      promoteArtistA.data?.role === "admin" &&
      promoteArtistA.data?.is_deleted === false,
    promoteArtistA,
  );
  const artistAAfterPromote = await serviceRows(
    "users",
    `id=eq.${enc(users.artistA.id)}&select=role,is_deleted`,
  );
  check(
    "promoted artist is a shop admin in the database",
    artistAAfterPromote[0]?.role === "admin" &&
      artistAAfterPromote[0]?.is_deleted === false,
    artistAAfterPromote,
  );
  const demoteAdminA = await shopUserAction(users.su, {
    p_user_id: users.adminA.id,
    p_role: "artist",
    p_is_deleted: false,
  });
  check(
    "platform admin can remove a shop admin when another admin remains",
    demoteAdminA.status === 200 && demoteAdminA.data?.role === "artist",
    demoteAdminA,
  );
  const demoteLastAdminA = await shopUserAction(users.su, {
    p_user_id: users.artistA.id,
    p_role: "artist",
    p_is_deleted: false,
  });
  check(
    "platform admin cannot remove the remaining shop admin",
    demoteLastAdminA.status >= 400,
    demoteLastAdminA,
  );
  const restoreAdminA = await shopUserAction(users.su, {
    p_user_id: users.adminA.id,
    p_role: "admin",
    p_is_deleted: false,
  });
  check(
    "platform admin can restore a shop admin",
    restoreAdminA.status === 200 && restoreAdminA.data?.role === "admin",
    restoreAdminA,
  );
  const restoreArtistA = await shopUserAction(users.su, {
    p_user_id: users.artistA.id,
    p_role: "artist",
    p_is_deleted: false,
  });
  check(
    "platform admin can remove a shop admin when another admin remains after restore",
    restoreArtistA.status === 200 && restoreArtistA.data?.role === "artist",
    restoreArtistA,
  );
  const orgARolesRestored = await serviceRows(
    "users",
    `org_id=eq.${enc(orgA)}&select=email,role,is_deleted`,
  );
  check(
    "org A roles restored after platform shop user action checks",
    orgARolesRestored.some((row) => row.email === users.adminA.email && row.role === "admin" && row.is_deleted === false) &&
      orgARolesRestored.some((row) => row.email === users.artistA.email && row.role === "artist" && row.is_deleted === false),
    orgARolesRestored,
  );

  // Platform admin shop view: sign-in help through an Edge Function (migration 27).
  const authHelpUser = await createAuthUser("auth-help");
  createdUserProfileIds.add(authHelpUser.id);
  await insertService("users", {
    id: authHelpUser.id,
    org_id: orgA,
    email: authHelpUser.email,
    username: `auth-help-${runId}`,
    display_name: "Auth Help Target",
    role: "artist",
    hourly_rate: 120,
    is_deleted: false,
  });
  const authHelpSession = await httpJson(authUrl("token?grant_type=password"), {
    method: "POST",
    headers: keyHeaders(ANON_KEY),
    body: { email: authHelpUser.email, password: authHelpUser.password },
  });
  check(
    "sign-in help target can sign in",
    authHelpSession.status === 200 &&
      Boolean(authHelpSession.data?.access_token) &&
      Boolean(authHelpSession.data?.refresh_token),
    authHelpSession,
  );

  const shopAuthHelp = (token, body) =>
    httpJson(fnUrl("shop-user-auth-help"), {
      method: "POST",
      headers: { apikey: ANON_KEY, Authorization: `Bearer ${token}` },
      body,
    });
  const anonAuthHelp = (body) =>
    httpJson(fnUrl("shop-user-auth-help"), {
      method: "POST",
      headers: { apikey: ANON_KEY },
      body,
    });

  const anonAuthHelpCall = await anonAuthHelp({
    userId: authHelpUser.id,
    action: "reset-password",
  });
  check(
    "sign-in help requires a signed-in platform admin",
    anonAuthHelpCall.status === 401,
    anonAuthHelpCall,
  );
  const shopAdminAuthHelpCall = await shopAuthHelp(users.adminA.token, {
    userId: authHelpUser.id,
    action: "reset-password",
  });
  check(
    "shop admin cannot use platform sign-in help",
    shopAdminAuthHelpCall.status === 403,
    shopAdminAuthHelpCall,
  );
  const artistAuthHelpCall = await shopAuthHelp(users.artistA.token, {
    userId: authHelpUser.id,
    action: "reset-password",
  });
  check(
    "artist cannot use platform sign-in help",
    artistAuthHelpCall.status === 403,
    artistAuthHelpCall,
  );
  const badTokenAuthHelp = await shopAuthHelp("not-a-real-token", {
    userId: authHelpUser.id,
    action: "reset-password",
  });
  check(
    "sign-in help rejects a bad bearer token",
    badTokenAuthHelp.status === 401,
    badTokenAuthHelp,
  );
  const deletedSuHelp = await createAuthUser("deleted-su-auth-help");
  await insertService("users", {
    id: deletedSuHelp.id,
    org_id: null,
    email: deletedSuHelp.email,
    username: `deleted-su-help-${runId}`,
    display_name: "Deleted SU Help",
    role: "su",
    hourly_rate: 0,
    is_deleted: true,
  });
  const deletedSuHelpToken = await signIn(deletedSuHelp.email, deletedSuHelp.password);
  const deletedSuHelpCall = await shopAuthHelp(deletedSuHelpToken, {
    userId: authHelpUser.id,
    action: "reset-password",
  });
  check(
    "deactivated platform admin cannot use sign-in help",
    deletedSuHelpCall.status === 403,
    deletedSuHelpCall,
  );
  await serviceRest("DELETE", `users?id=eq.${enc(deletedSuHelp.id)}`);
  await authAdmin("DELETE", `admin/users/${enc(deletedSuHelp.id)}`);
  createdAuthUserIds.delete(deletedSuHelp.id);
  const badActionCall = await shopAuthHelp(users.su.token, {
    userId: authHelpUser.id,
    action: "delete-account",
  });
  check(
    "sign-in help rejects unknown actions",
    badActionCall.status === 400,
    badActionCall,
  );
  const badUserCall = await shopAuthHelp(users.su.token, {
    userId: "not-a-user",
    action: "reset-password",
  });
  check(
    "sign-in help rejects invalid user ids",
    badUserCall.status === 400,
    badUserCall,
  );
  const missingUserCall = await shopAuthHelp(users.su.token, {
    userId: crypto.randomUUID(),
    action: "reset-password",
  });
  check(
    "sign-in help rejects unknown users",
    missingUserCall.status === 404,
    missingUserCall,
  );
  const suTargetCall = await shopAuthHelp(users.su.token, {
    userId: users.su.id,
    action: "sign-out-everywhere",
  });
  check(
    "sign-in help rejects platform admin profiles",
    suTargetCall.status === 403,
    suTargetCall,
  );
  const noOrgTargetCall = await shopAuthHelp(users.su.token, {
    userId: suHelper.id,
    action: "sign-out-everywhere",
  });
  check(
    "sign-in help rejects users outside a shop",
    noOrgTargetCall.status === 400,
    noOrgTargetCall,
  );

  const resetCall = await shopAuthHelp(users.su.token, {
    userId: authHelpUser.id,
    action: "reset-password",
  });
  check(
    "platform admin can send a password reset for a shop user",
    resetCall.status === 200 &&
      resetCall.data?.success === true &&
      resetCall.data?.action === "reset-password",
    resetCall,
  );

  const signOutCall = await shopAuthHelp(users.su.token, {
    userId: authHelpUser.id,
    action: "sign-out-everywhere",
  });
  check(
    "platform admin can sign a shop user out everywhere",
    signOutCall.status === 200 &&
      signOutCall.data?.success === true &&
      Number(signOutCall.data?.revoked) >= 1,
    signOutCall,
  );
  const refreshAfterSignOut = await httpJson(authUrl("token?grant_type=refresh_token"), {
    method: "POST",
    headers: keyHeaders(ANON_KEY),
    body: { refresh_token: authHelpSession.data.refresh_token },
  });
  check(
    "sign out everywhere revokes the user refresh token",
    refreshAfterSignOut.status >= 400,
    refreshAfterSignOut,
  );

  const banTarget = await authAdmin("PUT", `admin/users/${enc(authHelpUser.id)}`, {
    body: { ban_duration: "876000h" },
  });
  check("sign-in help target can be banned", banTarget.status === 200, banTarget);
  const bannedSignIn = await httpJson(authUrl("token?grant_type=password"), {
    method: "POST",
    headers: keyHeaders(ANON_KEY),
    body: { email: authHelpUser.email, password: authHelpUser.password },
  });
  check(
    "banned shop user cannot sign in",
    bannedSignIn.status >= 400,
    bannedSignIn,
  );
  const unlockCall = await shopAuthHelp(users.su.token, {
    userId: authHelpUser.id,
    action: "unlock-sign-in",
  });
  check(
    "platform admin can unlock sign-in for a shop user",
    unlockCall.status === 200 &&
      unlockCall.data?.success === true &&
      unlockCall.data?.action === "unlock-sign-in",
    unlockCall,
  );
  const unlockedSignIn = await httpJson(authUrl("token?grant_type=password"), {
    method: "POST",
    headers: keyHeaders(ANON_KEY),
    body: { email: authHelpUser.email, password: authHelpUser.password },
  });
  check(
    "unlocked shop user can sign in again",
    unlockedSignIn.status === 200 && Boolean(unlockedSignIn.data?.access_token),
    unlockedSignIn,
  );

  const anonRevokeSessions = await anonRest("POST", "rpc/revoke_user_sessions", {
    body: { p_user_id: authHelpUser.id },
  });
  check(
    "anon cannot run revoke_user_sessions",
    anonRevokeSessions.status >= 400,
    anonRevokeSessions,
  );
  const shopAdminRevokeSessions = await userRest(
    "POST",
    "rpc/revoke_user_sessions",
    users.adminA.token,
    { body: { p_user_id: authHelpUser.id } },
  );
  check(
    "shop admin cannot run revoke_user_sessions",
    shopAdminRevokeSessions.status >= 400,
    shopAdminRevokeSessions,
  );
  const serviceRevokeSessions = await serviceRest("POST", "rpc/revoke_user_sessions", {
    body: { p_user_id: authHelpUser.id },
  });
  check(
    "service role can run revoke_user_sessions",
    serviceRevokeSessions.status === 200 && Number(serviceRevokeSessions.data) >= 1,
    serviceRevokeSessions,
  );

  // Remove the sign-in help target now so later org A counts stay unchanged.
  await serviceRest("DELETE", `users?id=eq.${enc(authHelpUser.id)}`);
  await authAdmin("DELETE", `admin/users/${enc(authHelpUser.id)}`);
  createdUserProfileIds.delete(authHelpUser.id);
  createdAuthUserIds.delete(authHelpUser.id);

  const suOrgUpdate = await userRest(
    "PATCH",
    `organizations?id=eq.${enc(orgB)}`,
    users.su.token,
    { body: { name: `Org B ${runId} Platform Edit` }, prefer: "return=representation" },
  );
  check(
    "platform admin can update another shop organization",
    suOrgUpdate.status === 200 &&
      suOrgUpdate.data.length === 1 &&
      suOrgUpdate.data[0].name === `Org B ${runId} Platform Edit`,
    suOrgUpdate,
  );
  await userRest("PATCH", `organizations?id=eq.${enc(orgB)}`, users.su.token, {
    body: { name: `Org B ${runId}` },
    prefer: "return=representation",
  });

  const suSettingsRead = await userRest(
    "GET",
    "settings?select=org_id,shop_name",
    users.su.token,
  );
  check(
    "platform admin sees settings across shops",
    suSettingsRead.status === 200 &&
      suSettingsRead.data.some((row) => row.org_id === orgA) &&
      suSettingsRead.data.some((row) => row.org_id === orgB),
    suSettingsRead,
  );

  const suSettingsUpdate = await userRest(
    "PATCH",
    `settings?org_id=eq.${enc(orgB)}`,
    users.su.token,
    {
      body: { shop_name: "Platform Edited Shop", tattoo_per_hour: 175 },
      prefer: "return=representation",
    },
  );
  check(
    "platform admin can update another shop settings",
    suSettingsUpdate.status === 200 &&
      suSettingsUpdate.data.length === 1 &&
      suSettingsUpdate.data[0].shop_name === "Platform Edited Shop" &&
      Number(suSettingsUpdate.data[0].tattoo_per_hour) === 175,
    suSettingsUpdate,
  );
  await userRest("PATCH", `settings?org_id=eq.${enc(orgB)}`, users.su.token, {
    body: { shop_name: `Org B Shop ${runId}`, tattoo_per_hour: 150 },
    prefer: "return=representation",
  });

  const suSettingsInsert = await userRest("POST", "settings", users.su.token, {
    body: { org_id: orgC, shop_name: "Platform New Shop" },
    prefer: "return=representation",
  });
  check(
    "platform admin can create settings for a shop",
    suSettingsInsert.status === 201 &&
      suSettingsInsert.data.length === 1 &&
      suSettingsInsert.data[0].org_id === orgC,
    suSettingsInsert,
  );
  const shopAdminCrossSettings = await userRest(
    "PATCH",
    `settings?org_id=eq.${enc(orgC)}`,
    users.adminA.token,
    { body: { shop_name: "HACKED BY SHOP ADMIN" }, prefer: "return=representation" },
  );
  check(
    "shop admin cannot update another shop settings after platform edit policy",
    blocked(shopAdminCrossSettings),
    shopAdminCrossSettings,
  );

  const suUpdate = await userRest(
    "PATCH",
    `users?id=eq.${enc(suHelper.id)}`,
    users.su.token,
    { body: { display_name: "SU Helper Updated" }, prefer: "return=representation" },
  );
  check(
    "platform admin cannot edit another platform admin profile",
    blocked(suUpdate),
    suUpdate,
  );

  const suDemote = await userRest(
    "PATCH",
    `users?id=eq.${enc(suHelper.id)}`,
    users.su.token,
    { body: { role: "admin" }, prefer: "return=representation" },
  );
  check(
    "platform admin cannot change a platform admin role",
    blocked(suDemote),
    suDemote,
  );
  const suHelperAfter = await serviceRows(
    "users",
    `id=eq.${enc(suHelper.id)}&select=role,display_name`,
  );
  check(
    "platform admin profile unchanged by edit attempts",
    suHelperAfter[0]?.role === "su" &&
      suHelperAfter[0]?.display_name === "SU Helper",
    suHelperAfter,
  );

  const shopAdminTouchSu = await userRest(
    "PATCH",
    `users?id=eq.${enc(users.su.id)}`,
    users.adminA.token,
    { body: { display_name: "HACKED SU" }, prefer: "return=representation" },
  );
  check(
    "shop admin cannot update a platform admin in their org",
    blocked(shopAdminTouchSu),
    shopAdminTouchSu,
  );
  const shopAdminDemoteSu = await userRest(
    "PATCH",
    `users?id=eq.${enc(users.su.id)}`,
    users.adminA.token,
    { body: { role: "artist" }, prefer: "return=representation" },
  );
  check(
    "shop admin cannot demote a platform admin",
    blocked(shopAdminDemoteSu),
    shopAdminDemoteSu,
  );
  const suSeedAfter = await serviceRows(
    "users",
    `id=eq.${enc(users.su.id)}&select=role,display_name,is_deleted`,
  );
  check(
    "platform admin profile unchanged by shop admin",
    suSeedAfter[0]?.role === "su" &&
      suSeedAfter[0]?.display_name === users.su.displayName &&
      suSeedAfter[0]?.is_deleted === false,
    suSeedAfter,
  );

  const artistSuInsert = await userRest("POST", "users", users.artistA.token, {
    body: {
      id: extra.id,
      org_id: null,
      email: extra.email,
      username: `extra-su-artist-${runId}`,
      display_name: "Extra SU Artist",
      role: "su",
    },
    prefer: "return=representation",
  });
  check(
    "artist cannot add a platform admin",
    artistSuInsert.status >= 400,
    artistSuInsert,
  );

  const suPromote = await userRest(
    "PATCH",
    `users?id=eq.${enc(users.artistA.id)}`,
    users.su.token,
    { body: { role: "su" }, prefer: "return=representation" },
  );
  check(
    "platform admin cannot promote a shop user by profile edit",
    blocked(suPromote),
    suPromote,
  );
  const suPromoteWithOrgClear = await userRest(
    "PATCH",
    `users?id=eq.${enc(users.artistA.id)}`,
    users.su.token,
    { body: { role: "su", org_id: null }, prefer: "return=representation" },
  );
  check(
    "platform admin cannot promote a shop user by clearing their org",
    blocked(suPromoteWithOrgClear),
    suPromoteWithOrgClear,
  );
  const artistASuAttempt = await serviceRows(
    "users",
    `id=eq.${enc(users.artistA.id)}&select=role,org_id`,
  );
  check(
    "artist A role and org unchanged by promotion attempts",
    artistASuAttempt[0]?.role === "artist" &&
      artistASuAttempt[0]?.org_id === orgA,
    artistASuAttempt,
  );

  // Setup step: promote_platform_admin runs only for the service role.
  const setupEmail = `${tag}-setup-platform@example.com`;
  const setupBefore = await serviceRest("POST", "rpc/promote_platform_admin", {
    body: { p_email: setupEmail },
  });
  check(
    "platform admin setup is a safe no-op before the auth account exists",
    setupBefore.status === 200 && setupBefore.data === false,
    setupBefore,
  );
  const setupBeforeRows = await serviceRows(
    "users",
    `email=eq.${enc(setupEmail)}&select=id`,
  );
  check(
    "platform admin setup creates no profile before the auth account exists",
    setupBeforeRows.length === 0,
    setupBeforeRows,
  );

  const setupAnon = await httpJson(restUrl("rpc/promote_platform_admin"), {
    method: "POST",
    headers: { apikey: ANON_KEY, "Content-Type": "application/json" },
    body: { p_email: setupEmail },
  });
  check("anon cannot run platform admin setup", setupAnon.status >= 400, setupAnon);
  const setupShopAdmin = await userRest(
    "POST",
    "rpc/promote_platform_admin",
    users.adminA.token,
    { body: { p_email: setupEmail } },
  );
  check(
    "shop admin cannot run platform admin setup",
    setupShopAdmin.status >= 400,
    setupShopAdmin,
  );
  const setupArtist = await userRest(
    "POST",
    "rpc/promote_platform_admin",
    users.artistA.token,
    { body: { p_email: setupEmail } },
  );
  check("artist cannot run platform admin setup", setupArtist.status >= 400, setupArtist);

  const mainAdminPassword = `Platform!${runId}-Aa1`;
  const mainAdminCreated = await authAdmin("POST", "admin/users", {
    body: { email: setupEmail, password: mainAdminPassword, email_confirm: true },
  });
  check(
    "create platform admin setup auth account",
    [200, 201].includes(mainAdminCreated.status) && Boolean(mainAdminCreated.data?.id),
    mainAdminCreated,
  );
  const mainAdminId = mainAdminCreated.data.id;
  createdAuthUserIds.add(mainAdminId);

  const setupAfter = await serviceRest("POST", "rpc/promote_platform_admin", {
    body: { p_email: setupEmail },
  });
  check(
    "platform admin setup promotes the account once it exists",
    setupAfter.status === 200 && setupAfter.data === true,
    setupAfter,
  );
  const mainAdminRows = await serviceRows(
    "users",
    `id=eq.${enc(mainAdminId)}&select=email,role,org_id,is_deleted`,
  );
  check(
    "setup platform admin profile has role su and no shop org",
    mainAdminRows.length === 1 &&
      mainAdminRows[0].email === setupEmail &&
      mainAdminRows[0].role === "su" &&
      mainAdminRows[0].org_id === null &&
      mainAdminRows[0].is_deleted === false,
    mainAdminRows,
  );
  createdUserProfileIds.add(mainAdminId);
  const setupAgain = await serviceRest("POST", "rpc/promote_platform_admin", {
    body: { p_email: setupEmail },
  });
  check(
    "platform admin setup is idempotent",
    setupAgain.status === 200 && setupAgain.data === true,
    setupAgain,
  );
  const mainAdminToken = await signIn(setupEmail, mainAdminPassword);
  check("setup platform admin can sign in", mainAdminToken.length > 20);

  const promoteExisting = await createAuthUser("promote-existing");
  createdUserProfileIds.add(promoteExisting.id);
  await insertService("users", {
    id: promoteExisting.id,
    org_id: orgA,
    email: promoteExisting.email,
    username: `promote-${runId}`,
    display_name: "Promote Existing",
    role: "artist",
    hourly_rate: 120,
    is_deleted: false,
  });
  const promoteExistingCall = await serviceRest("POST", "rpc/promote_platform_admin", {
    body: { p_email: ` ${promoteExisting.email.toUpperCase()} ` },
  });
  check(
    "platform admin setup promotes an existing profile",
    promoteExistingCall.status === 200 && promoteExistingCall.data === true,
    promoteExistingCall,
  );
  const promotedRows = await serviceRows(
    "users",
    `id=eq.${enc(promoteExisting.id)}&select=role,org_id,display_name`,
  );
  check(
    "promoted existing profile keeps its org and display name",
    promotedRows[0]?.role === "su" &&
      promotedRows[0]?.org_id === orgA &&
      promotedRows[0]?.display_name === "Promote Existing",
    promotedRows,
  );
  await serviceRest("DELETE", `users?id=eq.${enc(promoteExisting.id)}`);

  // create-platform-admin: platform admins add other platform admins.
  const createAdminAnon = await httpJson(fnUrl("create-platform-admin"), {
    method: "POST",
    headers: { apikey: ANON_KEY },
    body: {
      email: `${tag}-anon-admin@example.com`,
      password: "AnonPass123!",
      displayName: "Anon Admin",
    },
  });
  check(
    "create-platform-admin requires a signed-in platform admin",
    createAdminAnon.status === 401,
    createAdminAnon,
  );

  const createAdminShopAdmin = await httpJson(fnUrl("create-platform-admin"), {
    method: "POST",
    headers: { apikey: ANON_KEY, Authorization: `Bearer ${users.adminA.token}` },
    body: {
      email: `${tag}-shop-admin-attempt@example.com`,
      password: "ShopPass123!",
      displayName: "Attempt",
    },
  });
  check(
    "shop admin cannot add a platform admin through the function",
    createAdminShopAdmin.status === 403,
    createAdminShopAdmin,
  );

  const createAdminArtist = await httpJson(fnUrl("create-platform-admin"), {
    method: "POST",
    headers: { apikey: ANON_KEY, Authorization: `Bearer ${users.artistA.token}` },
    body: {
      email: `${tag}-artist-attempt@example.com`,
      password: "ArtistPass123!",
      displayName: "Attempt",
    },
  });
  check(
    "artist cannot add a platform admin through the function",
    createAdminArtist.status === 403,
    createAdminArtist,
  );

  const deletedSu = await createAuthUser("deleted-su");
  createdUserProfileIds.add(deletedSu.id);
  await insertService("users", {
    id: deletedSu.id,
    org_id: null,
    email: deletedSu.email,
    username: `deleted-su-${runId}`,
    display_name: "Deleted SU",
    role: "su",
    hourly_rate: 0,
    is_deleted: true,
  });
  const deletedSuToken = await signIn(deletedSu.email, deletedSu.password);
  const createAdminDeletedSu = await httpJson(fnUrl("create-platform-admin"), {
    method: "POST",
    headers: { apikey: ANON_KEY, Authorization: `Bearer ${deletedSuToken}` },
    body: {
      email: `${tag}-deleted-su-attempt@example.com`,
      password: "DeletedPass123!",
      displayName: "Attempt",
    },
  });
  check(
    "deleted platform admin cannot add a platform admin through the function",
    createAdminDeletedSu.status === 403,
    createAdminDeletedSu,
  );

  const teamAdminEmail = `${tag}-team-admin@example.com`;
  const teamAdminPassword = `TeamPass!${runId}-Aa1`;
  const createAdminOk = await httpJson(fnUrl("create-platform-admin"), {
    method: "POST",
    headers: { apikey: ANON_KEY, Authorization: `Bearer ${users.su.token}` },
    body: {
      email: teamAdminEmail,
      password: teamAdminPassword,
      displayName: "Team Admin",
    },
  });
  check(
    "platform admin adds another platform admin through the function",
    createAdminOk.status === 200 &&
      createAdminOk.data?.success === true &&
      /^[0-9a-f-]{36}$/i.test(createAdminOk.data?.userId ?? ""),
    createAdminOk,
  );
  const teamAdminId = createAdminOk.data.userId;
  createdAuthUserIds.add(teamAdminId);
  createdUserProfileIds.add(teamAdminId);
  const teamAdminRows = await serviceRows(
    "users",
    `id=eq.${enc(teamAdminId)}&select=email,role,org_id,display_name,is_deleted`,
  );
  check(
    "new platform admin profile has role su and no shop org",
    teamAdminRows.length === 1 &&
      teamAdminRows[0].email === teamAdminEmail &&
      teamAdminRows[0].role === "su" &&
      teamAdminRows[0].org_id === null &&
      teamAdminRows[0].display_name === "Team Admin" &&
      teamAdminRows[0].is_deleted === false,
    teamAdminRows,
  );
  const teamAdminToken = await signIn(teamAdminEmail, teamAdminPassword);
  const teamAdminSecond = await httpJson(fnUrl("create-platform-admin"), {
    method: "POST",
    headers: { apikey: ANON_KEY, Authorization: `Bearer ${teamAdminToken}` },
    body: {
      email: `${tag}-team-admin-2@example.com`,
      password: `TeamPass!${runId}-Bb2`,
      displayName: "Team Admin 2",
    },
  });
  check(
    "new platform admin can add another platform admin",
    teamAdminSecond.status === 200 && teamAdminSecond.data?.success === true,
    teamAdminSecond,
  );
  if (teamAdminSecond.data?.userId) {
    createdAuthUserIds.add(teamAdminSecond.data.userId);
    createdUserProfileIds.add(teamAdminSecond.data.userId);
  }

  const createAdminDuplicate = await httpJson(fnUrl("create-platform-admin"), {
    method: "POST",
    headers: { apikey: ANON_KEY, Authorization: `Bearer ${users.su.token}` },
    body: {
      email: teamAdminEmail,
      password: "DuplicatePass123!",
      displayName: "Duplicate",
    },
  });
  check(
    "create-platform-admin rejects a duplicate email",
    createAdminDuplicate.status === 409,
    createAdminDuplicate,
  );
  const createAdminBadEmail = await httpJson(fnUrl("create-platform-admin"), {
    method: "POST",
    headers: { apikey: ANON_KEY, Authorization: `Bearer ${users.su.token}` },
    body: {
      email: "not-an-email",
      password: "ValidPass123!",
      displayName: "Bad Email",
    },
  });
  check(
    "create-platform-admin validates the email",
    createAdminBadEmail.status === 400,
    createAdminBadEmail,
  );
  // Derive invalid passwords from the run-specific platform admin password.
  const adminShortPass = users.su.password.slice(0, 7);
  const adminNoUpperPass = users.su.password.toLowerCase();
  const adminNoLowerPass = users.su.password.toUpperCase();
  const adminNoSpecialPass = users.su.password.replace(/[^A-Za-z0-9]/g, "");
  const createAdminShortPassword = await httpJson(fnUrl("create-platform-admin"), {
    method: "POST",
    headers: { apikey: ANON_KEY, Authorization: `Bearer ${users.su.token}` },
    body: {
      email: `${tag}-short-pass@example.com`,
      password: adminShortPass,
      displayName: "Short Pass",
    },
  });
  check(
    "create-platform-admin rejects a short password",
    createAdminShortPassword.status === 400 &&
      /at least 8/i.test(createAdminShortPassword.data?.error ?? ""),
    createAdminShortPassword,
  );
  const createAdminNoUpper = await httpJson(fnUrl("create-platform-admin"), {
    method: "POST",
    headers: { apikey: ANON_KEY, Authorization: `Bearer ${users.su.token}` },
    body: {
      email: `${tag}-no-upper@example.com`,
      password: adminNoUpperPass,
      displayName: "No Upper",
    },
  });
  check(
    "create-platform-admin rejects a password without an uppercase letter",
    createAdminNoUpper.status === 400 &&
      /uppercase/i.test(createAdminNoUpper.data?.error ?? ""),
    createAdminNoUpper,
  );
  const createAdminNoLower = await httpJson(fnUrl("create-platform-admin"), {
    method: "POST",
    headers: { apikey: ANON_KEY, Authorization: `Bearer ${users.su.token}` },
    body: {
      email: `${tag}-no-lower@example.com`,
      password: adminNoLowerPass,
      displayName: "No Lower",
    },
  });
  check(
    "create-platform-admin rejects a password without a lowercase letter",
    createAdminNoLower.status === 400 &&
      /lowercase/i.test(createAdminNoLower.data?.error ?? ""),
    createAdminNoLower,
  );
  const createAdminNoSpecial = await httpJson(fnUrl("create-platform-admin"), {
    method: "POST",
    headers: { apikey: ANON_KEY, Authorization: `Bearer ${users.su.token}` },
    body: {
      email: `${tag}-no-special@example.com`,
      password: adminNoSpecialPass,
      displayName: "No Special",
    },
  });
  check(
    "create-platform-admin rejects a password without a special character",
    createAdminNoSpecial.status === 400 &&
      /special/i.test(createAdminNoSpecial.data?.error ?? ""),
    createAdminNoSpecial,
  );

  // -------------------------------------------------------------------------
  // Platform admin email settings and sender (migration 31 + platform-email).
  // -------------------------------------------------------------------------
  const platformEmail = (token, body) =>
    httpJson(fnUrl("platform-email"), {
      method: "POST",
      headers: { apikey: ANON_KEY, Authorization: `Bearer ${token}` },
      body,
    });

  const anonPlatformEmail = await httpJson(fnUrl("platform-email"), {
    method: "POST",
    headers: { apikey: ANON_KEY },
    body: {
      action: "send",
      to: "owner@example.com",
      subject: "Invitation",
      text: "Claim your shop.",
    },
  });
  check(
    "platform email rejects anonymous callers",
    anonPlatformEmail.status === 401,
    anonPlatformEmail,
  );
  const shopAdminPlatformEmail = await platformEmail(users.adminA.token, {
    action: "send",
    to: "owner@example.com",
    subject: "Invitation",
    text: "Claim your shop.",
  });
  check(
    "shop admin cannot use platform email",
    shopAdminPlatformEmail.status === 403,
    shopAdminPlatformEmail,
  );
  const artistPlatformEmail = await platformEmail(users.artistA.token, {
    action: "send",
    to: "owner@example.com",
    subject: "Invitation",
    text: "Claim your shop.",
  });
  check(
    "artist cannot use platform email",
    artistPlatformEmail.status === 403,
    artistPlatformEmail,
  );

  const anonPlatformEmailSettings = await anonRest(
    "GET",
    "platform_email_settings?select=*",
  );
  check(
    "anon cannot read platform email settings",
    blocked(anonPlatformEmailSettings),
    anonPlatformEmailSettings,
  );
  const shopAdminPlatformEmailSettings = await userRest(
    "GET",
    "platform_email_settings?select=*",
    users.adminA.token,
  );
  check(
    "shop admin cannot read platform email settings",
    blocked(shopAdminPlatformEmailSettings),
    shopAdminPlatformEmailSettings,
  );
  const anonPlatformEmailSecrets = await anonRest(
    "GET",
    "platform_email_secrets?select=*",
  );
  check(
    "anon cannot read platform email secrets",
    blocked(anonPlatformEmailSecrets),
    anonPlatformEmailSecrets,
  );
  const shopAdminPlatformEmailSecrets = await userRest(
    "GET",
    "platform_email_secrets?select=*",
    users.adminA.token,
  );
  check(
    "shop admin cannot read platform email secrets",
    blocked(shopAdminPlatformEmailSecrets),
    shopAdminPlatformEmailSecrets,
  );

  // Reset any old test config before the fallback checks.
  const platformEmailReset = await platformEmail(users.su.token, {
    action: "disconnect",
  });
  check(
    "platform admin can reset platform email settings",
    platformEmailReset.status === 200 && platformEmailReset.data?.success === true,
    platformEmailReset,
  );

  const suPlatformSettings = await userRest(
    "GET",
    "platform_email_settings?select=type,smtp_connected,smtp_host,smtp_port,smtp_user,google_connected",
    users.su.token,
  );
  check(
    "platform admin sees platform email settings",
    suPlatformSettings.status === 200 &&
      suPlatformSettings.data.length === 1 &&
      suPlatformSettings.data[0].type === null &&
      suPlatformSettings.data[0].smtp_connected === false &&
      suPlatformSettings.data[0].google_connected === false,
    suPlatformSettings,
  );

  const fallbackSend = await platformEmail(users.su.token, {
    action: "send",
    to: "owner@example.com",
    subject: "Shop invitation",
    text: "Claim your shop.",
  });
  check(
    "platform email uses the system email app when no connection exists",
    fallbackSend.status === 200 &&
      fallbackSend.data?.sent === false &&
      fallbackSend.data?.fallback === "system",
    fallbackSend,
  );

  const badEmailSend = await platformEmail(users.su.token, {
    action: "send",
    to: "not-an-email",
    subject: "Shop invitation",
    text: "Claim your shop.",
  });
  check(
    "platform email rejects a bad recipient",
    badEmailSend.status === 400,
    badEmailSend,
  );

  const missingSmtp = await platformEmail(users.su.token, {
    action: "save-smtp",
    host: "127.0.0.1",
  });
  check(
    "platform email requires all SMTP fields",
    missingSmtp.status === 400,
    missingSmtp,
  );
  const badPort = await platformEmail(users.su.token, {
    action: "save-smtp",
    host: "127.0.0.1",
    port: 70000,
    user: "sender@example.test",
    password: platformSmtpPassword,
  });
  check(
    "platform email validates the SMTP port",
    badPort.status === 400,
    badPort,
  );
  const badTestSmtp = await platformEmail(users.su.token, {
    action: "test-smtp",
    host: "127.0.0.1",
    port: 587,
    user: "sender@example.test",
  });
  check(
    "platform SMTP test requires all fields",
    badTestSmtp.status === 400,
    badTestSmtp,
  );

  const blockedLoopbackSmtp = await platformEmail(users.su.token, {
    action: "save-smtp",
    host: "127.0.0.1",
    port: 587,
    user: "sender@example.test",
    password: platformSmtpPassword,
  });
  check(
    "A-06: platform email blocks loopback SMTP host",
    blockedLoopbackSmtp.status === 400,
    blockedLoopbackSmtp,
  );
  const blockedPortSmtp = await platformEmail(users.su.token, {
    action: "save-smtp",
    host: "93.184.216.34",
    port: 1,
    user: "sender@example.test",
    password: platformSmtpPassword,
  });
  check(
    "A-06: platform email blocks non-allowlisted SMTP port",
    blockedPortSmtp.status === 400,
    blockedPortSmtp,
  );

  const saveSmtp = await platformEmail(users.su.token, {
    action: "save-smtp",
    host: "93.184.216.34",
    port: 587,
    user: "sender@example.test",
    password: platformSmtpPassword,
  });
  check(
    "platform admin can save SMTP settings",
    saveSmtp.status === 200 && saveSmtp.data?.success === true,
    saveSmtp,
  );

  const savedSettings = await serviceRows(
    "platform_email_settings",
    "id=eq.1&select=type,smtp_connected,smtp_host,smtp_port,smtp_user,google_connected",
  );
  check(
    "saved platform SMTP settings are stored",
    savedSettings.length === 1 &&
      savedSettings[0].type === "smtp" &&
      savedSettings[0].smtp_connected === true &&
      savedSettings[0].smtp_host === "93.184.216.34" &&
      Number(savedSettings[0].smtp_port) === 587 &&
      savedSettings[0].smtp_user === "sender@example.test" &&
      savedSettings[0].google_connected === false,
    savedSettings,
  );
  const savedSecrets = await serviceRows(
    "platform_email_secrets",
    "id=eq.1&select=smtp_password",
  );
  check(
    "platform SMTP password is stored encrypted with AES-256-GCM",
    savedSecrets.length === 1 &&
      typeof savedSecrets[0].smtp_password === "string" &&
      savedSecrets[0].smtp_password.startsWith("gcm:v1:") &&
      savedSecrets[0].smtp_password !== platformSmtpPassword,
    savedSecrets,
  );

  const suSettingsAfterSave = await userRest(
    "GET",
    "platform_email_settings?select=type,smtp_connected,smtp_host,smtp_port,smtp_user,google_connected",
    users.su.token,
  );
  check(
    "platform admin sees the saved SMTP connection",
    suSettingsAfterSave.status === 200 &&
      suSettingsAfterSave.data.length === 1 &&
      suSettingsAfterSave.data[0].type === "smtp" &&
      suSettingsAfterSave.data[0].smtp_connected === true &&
      suSettingsAfterSave.data[0].smtp_host === "93.184.216.34",
    suSettingsAfterSave,
  );
  const secretReadBySu = await userRest(
    "GET",
    "platform_email_secrets?select=*",
    users.su.token,
  );
  check(
    "platform admin cannot read platform email secrets",
    blocked(secretReadBySu),
    secretReadBySu,
  );
  const suDirectSettingsWrite = await userRest(
    "PATCH",
    "platform_email_settings?id=eq.1",
    users.su.token,
    {
      body: { smtp_host: "evil.example.test" },
      prefer: "return=representation",
    },
  );
  check(
    "platform admin cannot edit email settings directly",
    blocked(suDirectSettingsWrite),
    suDirectSettingsWrite,
  );

  const smtpFallbackSend = await platformEmail(users.su.token, {
    action: "send",
    to: "owner@example.com",
    subject: "Shop invitation",
    text: "Claim your shop.",
  });
  check(
    "platform email falls back to the system email app when SMTP fails",
    smtpFallbackSend.status === 200 &&
      smtpFallbackSend.data?.sent === false &&
      smtpFallbackSend.data?.fallback === "system" &&
      typeof smtpFallbackSend.data?.error === "string" &&
      smtpFallbackSend.data.error.length > 0,
    smtpFallbackSend,
  );

  const disconnectSmtp = await platformEmail(users.su.token, {
    action: "disconnect",
  });
  check(
    "platform admin can disconnect SMTP",
    disconnectSmtp.status === 200 && disconnectSmtp.data?.success === true,
    disconnectSmtp,
  );
  const settingsAfterDisconnect = await serviceRows(
    "platform_email_settings",
    "id=eq.1&select=type,smtp_connected,smtp_host,smtp_port,smtp_user",
  );
  check(
    "disconnected platform email settings are cleared",
    settingsAfterDisconnect.length === 1 &&
      settingsAfterDisconnect[0].type === null &&
      settingsAfterDisconnect[0].smtp_connected === false &&
      settingsAfterDisconnect[0].smtp_host === null &&
      settingsAfterDisconnect[0].smtp_user === null &&
      Number(settingsAfterDisconnect[0].smtp_port) === 587,
    settingsAfterDisconnect,
  );
  const secretsAfterDisconnect = await serviceRows(
    "platform_email_secrets",
    "id=eq.1&select=smtp_password",
  );
  check(
    "disconnect removes the platform SMTP password",
    secretsAfterDisconnect.length === 0,
    secretsAfterDisconnect,
  );

  // -------------------------------------------------------------------------
  // Crash reports: stored through report-crash, read by platform admins only.
  // -------------------------------------------------------------------------
  for (const [label, token] of [
    ["org A admin", users.adminA.token],
    ["org B admin", users.adminB.token],
    ["org A artist", users.artistA.token],
  ]) {
    const response = await userRest("GET", "crash_reports?select=id", token);
    check(`${label} cannot read crash reports`, blocked(response), response);
  }
  const anonCrashList = await anonRest("GET", "crash_reports?select=id");
  check("anon cannot read crash reports", blocked(anonCrashList), anonCrashList);

  const directCrashBody = {
    error_message: "Direct crash write",
    app_version: "1.0.3",
    platform: "web",
  };
  const anonCrashInsert = await anonRest("POST", "crash_reports", {
    body: directCrashBody,
    prefer: "return=representation",
  });
  check(
    "anon cannot insert crash reports directly",
    anonCrashInsert.status >= 400,
    anonCrashInsert,
  );
  const shopCrashInsert = await userRest("POST", "crash_reports", users.adminA.token, {
    body: directCrashBody,
    prefer: "return=representation",
  });
  check(
    "shop admin cannot insert crash reports directly",
    shopCrashInsert.status >= 400,
    shopCrashInsert,
  );
  const suCrashInsert = await userRest("POST", "crash_reports", users.su.token, {
    body: directCrashBody,
    prefer: "return=representation",
  });
  check(
    "platform admin cannot insert crash reports directly",
    suCrashInsert.status >= 400,
    suCrashInsert,
  );

  const crashStoreRpcBody = {
    p_client_key: "test-client",
    p_dedupe_key: "test-dedupe",
    p_error_message: "Direct RPC crash",
    p_stack_trace: "",
    p_app_version: "1.0.3",
    p_platform: "web",
    p_route: "/",
    p_user_id: null,
    p_user_email: null,
  };
  const anonStoreCrashRpc = await anonRest("POST", "rpc/store_crash_report", {
    body: crashStoreRpcBody,
  });
  check(
    "anon cannot call store_crash_report",
    anonStoreCrashRpc.status >= 400,
    anonStoreCrashRpc,
  );
  const shopStoreCrashRpc = await userRest(
    "POST",
    "rpc/store_crash_report",
    users.adminA.token,
    { body: crashStoreRpcBody },
  );
  check(
    "shop admin cannot call store_crash_report",
    shopStoreCrashRpc.status >= 400,
    shopStoreCrashRpc,
  );
  const suStoreCrashRpc = await userRest(
    "POST",
    "rpc/store_crash_report",
    users.su.token,
    { body: crashStoreRpcBody },
  );
  check(
    "platform admin cannot call store_crash_report",
    suStoreCrashRpc.status >= 400,
    suStoreCrashRpc,
  );

  // Alert state: platform admins read it; only the service role writes it.
  const shopAlertState = await userRest(
    "GET",
    "crash_alert_state?select=*",
    users.adminA.token,
  );
  check(
    "shop admin cannot read crash alert state",
    blocked(shopAlertState),
    shopAlertState,
  );

  const crashAlertGroupKey = `${tag}-alert-group-${runId}`;
  createdAlertGroupKeys.add(crashAlertGroupKey);
  const crashAlertErrorMessage = `Alert test crash ${runId}`;
  const crashAlertRpcBody = {
    p_group_key: crashAlertGroupKey,
    p_cooldown_seconds: 3600,
    p_error_message: crashAlertErrorMessage,
  };
  const anonClaimCrashAlert = await anonRest("POST", "rpc/claim_crash_alert", {
    body: crashAlertRpcBody,
  });
  check(
    "anon cannot call claim_crash_alert",
    anonClaimCrashAlert.status >= 400,
    anonClaimCrashAlert,
  );
  const shopClaimCrashAlert = await userRest(
    "POST",
    "rpc/claim_crash_alert",
    users.adminA.token,
    { body: crashAlertRpcBody },
  );
  check(
    "shop admin cannot call claim_crash_alert",
    shopClaimCrashAlert.status >= 400,
    shopClaimCrashAlert,
  );
  const suClaimCrashAlert = await userRest(
    "POST",
    "rpc/claim_crash_alert",
    users.su.token,
    { body: crashAlertRpcBody },
  );
  check(
    "platform admin cannot call claim_crash_alert",
    suClaimCrashAlert.status >= 400,
    suClaimCrashAlert,
  );
  const firstCrashAlertClaim = await serviceRest(
    "POST",
    "rpc/claim_crash_alert",
    { body: crashAlertRpcBody },
  );
  check(
    "service role claims a new crash alert group",
    firstCrashAlertClaim.status === 200 && firstCrashAlertClaim.data === true,
    firstCrashAlertClaim,
  );
  const alertStateRows = await userRest(
    "GET",
    `crash_alert_state?group_key=eq.${enc(crashAlertGroupKey)}&select=group_key,error_message,last_alerted_at,last_status,last_error,last_attempt_at`,
    users.su.token,
  );
  check(
    "platform admin reads crash alert state",
    alertStateRows.status === 200 &&
      alertStateRows.data.length === 1 &&
      alertStateRows.data[0].error_message === crashAlertErrorMessage &&
      Boolean(alertStateRows.data[0].last_alerted_at),
    alertStateRows,
  );
  const suAlertStateUpdate = await userRest(
    "PATCH",
    `crash_alert_state?group_key=eq.${enc(crashAlertGroupKey)}`,
    users.su.token,
    { body: { last_status: "sent" }, prefer: "return=representation" },
  );
  check(
    "platform admin cannot update crash alert state",
    blocked(suAlertStateUpdate),
    suAlertStateUpdate,
  );
  const anonAlertStateInsert = await anonRest("POST", "crash_alert_state", {
    body: { group_key: `${tag}-anon-alert` },
  });
  check(
    "anon cannot insert crash alert state",
    anonAlertStateInsert.status >= 400,
    anonAlertStateInsert,
  );
  const quietCrashAlertClaim = await serviceRest(
    "POST",
    "rpc/claim_crash_alert",
    { body: crashAlertRpcBody },
  );
  check(
    "crash alert group stays quiet during cooldown",
    quietCrashAlertClaim.status === 200 && quietCrashAlertClaim.data === false,
    quietCrashAlertClaim,
  );
  const forcedCrashAlertClaim = await serviceRest(
    "POST",
    "rpc/claim_crash_alert",
    { body: { ...crashAlertRpcBody, p_force: true } },
  );
  check(
    "forced claim alerts during cooldown for a regression",
    forcedCrashAlertClaim.status === 200 && forcedCrashAlertClaim.data === true,
    forcedCrashAlertClaim,
  );
  const agedCrashAlertState = await serviceRest(
    "PATCH",
    `crash_alert_state?group_key=eq.${enc(crashAlertGroupKey)}`,
    {
      body: {
        last_alerted_at: new Date(Date.now() - 2 * 60 * 60 * 1000).toISOString(),
      },
    },
  );
  if (agedCrashAlertState.status >= 300) {
    throw new Error(
      `Could not age crash alert state: ${agedCrashAlertState.status} ${agedCrashAlertState.text}`,
    );
  }
  const laterCrashAlertClaim = await serviceRest(
    "POST",
    "rpc/claim_crash_alert",
    { body: crashAlertRpcBody },
  );
  check(
    "crash alert group alerts again after cooldown",
    laterCrashAlertClaim.status === 200 && laterCrashAlertClaim.data === true,
    laterCrashAlertClaim,
  );
  const emptyCrashAlertClaim = await serviceRest(
    "POST",
    "rpc/claim_crash_alert",
    { body: { p_group_key: "  ", p_cooldown_seconds: 3600 } },
  );
  check(
    "empty crash alert group key cannot claim an alert",
    emptyCrashAlertClaim.status === 200 && emptyCrashAlertClaim.data === false,
    emptyCrashAlertClaim,
  );

  const crashPreflight = await httpJson(fnUrl("report-crash"), {
    method: "OPTIONS",
    headers: { apikey: ANON_KEY },
  });
  check(
    "report-crash accepts anonymous preflight",
    crashPreflight.status === 200,
    crashPreflight,
  );

  const anonCrashMessage = `Anon crash ${runId}`;
  const anonCrash = await httpJson(fnUrl("report-crash"), {
    method: "POST",
    headers: { apikey: ANON_KEY },
    body: {
      errorMessage: anonCrashMessage,
      stackTrace: "Error: boom\n    at main (main.dart:1:1)",
      appVersion: "1.0.3",
      platform: "web",
      route: "/login",
    },
  });
  check(
    "anonymous crash report is stored",
    anonCrash.status === 200 &&
      anonCrash.data?.success === true &&
      /^[0-9a-f-]{36}$/i.test(anonCrash.data?.id ?? ""),
    anonCrash,
  );
  const anonCrashId = anonCrash.data?.id;
  if (anonCrashId) createdCrashReportIds.add(anonCrashId);
  const anonCrashRows = await serviceRows(
    "crash_reports",
    `id=eq.${enc(anonCrashId ?? "")}&select=created_at,error_message,stack_trace,app_version,platform,route,user_id,user_email,resolved,client_key,dedupe_key`,
  );
  check(
    "anonymous crash report saved the details",
    anonCrashRows.length === 1 &&
      anonCrashRows[0].error_message === anonCrashMessage &&
      anonCrashRows[0].stack_trace === "Error: boom\n    at main (main.dart:1:1)" &&
      anonCrashRows[0].app_version === "1.0.3" &&
      anonCrashRows[0].platform === "web" &&
      anonCrashRows[0].route === "/login" &&
      anonCrashRows[0].user_id === null &&
      anonCrashRows[0].user_email === null &&
      anonCrashRows[0].resolved === false,
    anonCrashRows,
  );
  check(
    "crash report stores hashed client and dedupe keys",
    /^[0-9a-f]{64}$/.test(anonCrashRows[0]?.client_key ?? "") &&
      /^[0-9a-f]{64}$/.test(anonCrashRows[0]?.dedupe_key ?? "") &&
      anonCrashRows[0].client_key !== anonCrashRows[0].dedupe_key,
    anonCrashRows,
  );

  // Duplicate protection: the same error from the same client reuses the row.
  const anonDuplicate = await httpJson(fnUrl("report-crash"), {
    method: "POST",
    headers: { apikey: ANON_KEY },
    body: {
      errorMessage: anonCrashMessage,
      stackTrace: "Error: boom\n    at main (main.dart:1:1)",
      appVersion: "1.0.3",
      platform: "web",
      route: "/login",
    },
  });
  check(
    "duplicate crash report returns the stored report",
    anonDuplicate.status === 200 &&
      anonDuplicate.data?.success === true &&
      anonDuplicate.data?.duplicate === true &&
      anonDuplicate.data?.id === anonCrashId,
    anonDuplicate,
  );
  const duplicateCrashRows = await serviceRows(
    "crash_reports",
    `error_message=eq.${enc(anonCrashMessage)}&select=id`,
  );
  check(
    "duplicate crash report was not stored twice",
    duplicateCrashRows.length === 1 && duplicateCrashRows[0].id === anonCrashId,
    duplicateCrashRows,
  );

  // Rate limit: 5 new reports per client in 5 minutes.
  for (let index = 1; index <= 4; index += 1) {
    const distinctCrash = await httpJson(fnUrl("report-crash"), {
      method: "POST",
      headers: { apikey: ANON_KEY },
      body: {
        errorMessage: `Rate test crash ${runId} ${index}`,
        stackTrace: `Error: rate ${index}`,
        appVersion: "1.0.3",
        platform: "web",
        route: "/home",
      },
    });
    check(
      `crash report ${index + 1} of 5 from one client is stored`,
      distinctCrash.status === 200 &&
        distinctCrash.data?.success === true &&
        distinctCrash.data?.duplicate !== true,
      distinctCrash,
    );
    if (distinctCrash.data?.id) createdCrashReportIds.add(distinctCrash.data.id);
  }

  const limitedCrashMessage = `Rate test crash ${runId} 6`;
  const rateLimitedCrash = await httpJson(fnUrl("report-crash"), {
    method: "POST",
    headers: { apikey: ANON_KEY },
    body: {
      errorMessage: limitedCrashMessage,
      stackTrace: "Error: rate limited",
      appVersion: "1.0.3",
      platform: "web",
      route: "/home",
    },
  });
  const retryAfterHeader = rateLimitedCrash.headers.get("retry-after");
  check(
    "crash report flood from one client is rate limited",
    rateLimitedCrash.status === 429 &&
      typeof rateLimitedCrash.data?.error === "string" &&
      Number(retryAfterHeader) > 0,
    rateLimitedCrash,
  );
  const limitedCrashRows = await serviceRows(
    "crash_reports",
    `error_message=eq.${enc(limitedCrashMessage)}&select=id`,
  );
  check(
    "rate-limited crash report was not stored",
    limitedCrashRows.length === 0,
    limitedCrashRows,
  );

  const userCrashMessage = `Signed in crash ${runId}`;
  const userCrash = await httpJson(fnUrl("report-crash"), {
    method: "POST",
    headers: { apikey: ANON_KEY, Authorization: `Bearer ${users.artistA.token}` },
    body: {
      errorMessage: userCrashMessage,
      stackTrace: "Error: signed in",
      appVersion: "1.0.3",
      platform: "web",
      route: "/home",
    },
  });
  check(
    "signed-in crash report is stored",
    userCrash.status === 200 && userCrash.data?.success === true,
    userCrash,
  );
  const userCrashId = userCrash.data?.id;
  if (userCrashId) createdCrashReportIds.add(userCrashId);
  const userCrashRows = await serviceRows(
    "crash_reports",
    `id=eq.${enc(userCrashId ?? "")}&select=user_id,user_email`,
  );
  check(
    "signed-in crash report records the reporter",
    userCrashRows.length === 1 &&
      userCrashRows[0].user_id === users.artistA.id &&
      userCrashRows[0].user_email === users.artistA.email,
    userCrashRows,
  );

  const missingCrashMessage = await httpJson(fnUrl("report-crash"), {
    method: "POST",
    headers: { apikey: ANON_KEY },
    body: { stackTrace: "no message" },
  });
  check(
    "report-crash rejects a missing message",
    missingCrashMessage.status === 400,
    missingCrashMessage,
  );
  const longCrashMessage = await httpJson(fnUrl("report-crash"), {
    method: "POST",
    headers: { apikey: ANON_KEY },
    body: { errorMessage: "x".repeat(4001) },
  });
  check(
    "report-crash rejects an oversized message",
    longCrashMessage.status === 413,
    longCrashMessage,
  );
  const longCrashStack = await httpJson(fnUrl("report-crash"), {
    method: "POST",
    headers: { apikey: ANON_KEY },
    body: { errorMessage: "ok", stackTrace: "s".repeat(20001) },
  });
  check(
    "report-crash rejects an oversized stack trace",
    longCrashStack.status === 413,
    longCrashStack,
  );

  for (const [label, request] of [
    ["anon", () => anonRest("GET", "crash_reports?select=id")],
    ["org A admin", () => userRest("GET", "crash_reports?select=id", users.adminA.token)],
    ["org A artist", () => userRest("GET", "crash_reports?select=id", users.artistA.token)],
  ]) {
    const response = await request();
    check(
      `${label} still cannot read crash reports after reporting`,
      blocked(response),
      response,
    );
  }

  const suCrashList = await userRest(
    "GET",
    "crash_reports?select=id,error_message,resolved&order=created_at.desc",
    users.su.token,
  );
  check(
    "platform admin reads received crash reports",
    suCrashList.status === 200 &&
      suCrashList.data.some((row) => row.id === anonCrashId) &&
      suCrashList.data.some((row) => row.id === userCrashId),
    suCrashList,
  );
  const teamAdminCrashList = await userRest(
    "GET",
    "crash_reports?select=id",
    teamAdminToken,
  );
  check(
    "new platform admin reads received crash reports",
    teamAdminCrashList.status === 200 &&
      teamAdminCrashList.data.some((row) => row.id === anonCrashId),
    teamAdminCrashList,
  );

  const resolveCrash = await userRest(
    "PATCH",
    `crash_reports?id=eq.${enc(anonCrashId ?? "")}`,
    users.su.token,
    {
      body: { resolved: true, resolved_at: new Date().toISOString() },
      prefer: "return=representation",
    },
  );
  check(
    "platform admin can resolve a crash report",
    resolveCrash.status === 200 &&
      resolveCrash.data.length === 1 &&
      resolveCrash.data[0].resolved === true &&
      Boolean(resolveCrash.data[0].resolved_at),
    resolveCrash,
  );
  const reopenCrash = await userRest(
    "PATCH",
    `crash_reports?id=eq.${enc(anonCrashId ?? "")}`,
    users.su.token,
    {
      body: { resolved: false, resolved_at: null },
      prefer: "return=representation",
    },
  );
  check(
    "platform admin can reopen a crash report",
    reopenCrash.status === 200 &&
      reopenCrash.data.length === 1 &&
      reopenCrash.data[0].resolved === false &&
      reopenCrash.data[0].resolved_at === null,
    reopenCrash,
  );
  const bulkResolve = await userRest(
    "PATCH",
    `crash_reports?id=in.(${enc(anonCrashId)},${enc(userCrashId)})`,
    users.su.token,
    {
      body: { resolved: true, resolved_at: new Date().toISOString() },
      prefer: "return=representation",
    },
  );
  check(
    "platform admin can resolve a group of crash reports",
    bulkResolve.status === 200 &&
      bulkResolve.data.length === 2 &&
      bulkResolve.data.every((row) => row.resolved === true),
    bulkResolve,
  );
  const bulkReopen = await userRest(
    "PATCH",
    `crash_reports?id=in.(${enc(anonCrashId)},${enc(userCrashId)})`,
    users.su.token,
    {
      body: { resolved: false, resolved_at: null },
      prefer: "return=representation",
    },
  );
  check(
    "platform admin can reopen a group of crash reports",
    bulkReopen.status === 200 &&
      bulkReopen.data.length === 2 &&
      bulkReopen.data.every((row) => row.resolved === false),
    bulkReopen,
  );
  const tamperCrash = await userRest(
    "PATCH",
    `crash_reports?id=eq.${enc(anonCrashId ?? "")}`,
    users.su.token,
    {
      body: {
        error_message: "TAMPERED",
        user_email: "fake@example.test",
        created_at: "2000-01-01T00:00:00Z",
      },
      prefer: "return=representation",
    },
  );
  check(
    "platform admin cannot edit crash report contents",
    tamperCrash.status >= 400,
    tamperCrash,
  );
  const tamperCrashRows = await serviceRows(
    "crash_reports",
    `id=eq.${enc(anonCrashId ?? "")}&select=created_at,error_message,user_email,stack_trace`,
  );
  check(
    "crash report contents unchanged by edit attempt",
    tamperCrashRows.length === 1 &&
      tamperCrashRows[0].error_message === anonCrashMessage &&
      tamperCrashRows[0].user_email === null &&
      tamperCrashRows[0].stack_trace === "Error: boom\n    at main (main.dart:1:1)" &&
      tamperCrashRows[0].created_at === anonCrashRows[0]?.created_at,
    tamperCrashRows,
  );

  const shopCrashDelete = await userRest(
    "DELETE",
    `crash_reports?id=eq.${enc(anonCrashId ?? "")}`,
    users.adminA.token,
    { prefer: "return=representation" },
  );
  check(
    "shop admin cannot delete crash reports",
    blocked(shopCrashDelete),
    shopCrashDelete,
  );
  const artistCrashDelete = await userRest(
    "DELETE",
    `crash_reports?id=eq.${enc(anonCrashId ?? "")}`,
    users.artistA.token,
    { prefer: "return=representation" },
  );
  check(
    "artist cannot delete crash reports",
    blocked(artistCrashDelete),
    artistCrashDelete,
  );
  const anonCrashDelete = await anonRest(
    "DELETE",
    `crash_reports?id=eq.${enc(anonCrashId ?? "")}`,
  );
  check(
    "anon cannot delete crash reports",
    blocked(anonCrashDelete),
    anonCrashDelete,
  );
  const deleteCrashRows = await serviceRows(
    "crash_reports",
    `id=eq.${enc(anonCrashId ?? "")}&select=id`,
  );
  check(
    "crash report still exists after blocked delete attempts",
    deleteCrashRows.length === 1,
    deleteCrashRows,
  );

  const shopCrashUpdate = await userRest(
    "PATCH",
    `crash_reports?id=eq.${enc(anonCrashId ?? "")}`,
    users.adminA.token,
    { body: { resolved: true }, prefer: "return=representation" },
  );
  check(
    "shop admin cannot update crash reports",
    blocked(shopCrashUpdate),
    shopCrashUpdate,
  );
  const artistCrashUpdate = await userRest(
    "PATCH",
    `crash_reports?id=eq.${enc(anonCrashId ?? "")}`,
    users.artistA.token,
    { body: { resolved: true }, prefer: "return=representation" },
  );
  check(
    "artist cannot update crash reports",
    blocked(artistCrashUpdate),
    artistCrashUpdate,
  );

  const suCrashDelete = await userRest(
    "DELETE",
    `crash_reports?id=eq.${enc(userCrashId ?? "")}`,
    users.su.token,
    { prefer: "return=representation" },
  );
  check(
    "platform admin can delete a crash report",
    suCrashDelete.status === 200 &&
      suCrashDelete.data.length === 1 &&
      suCrashDelete.data[0].id === userCrashId,
    suCrashDelete,
  );
  const deletedUserCrashRows = await serviceRows(
    "crash_reports",
    `id=eq.${enc(userCrashId ?? "")}&select=id`,
  );
  check(
    "deleted crash report is gone",
    deletedUserCrashRows.length === 0,
    deletedUserCrashRows,
  );
  const teamAdminCrashDelete = await userRest(
    "DELETE",
    `crash_reports?id=eq.${enc(anonCrashId ?? "")}`,
    teamAdminToken,
    { prefer: "return=representation" },
  );
  check(
    "new platform admin can delete a crash report",
    teamAdminCrashDelete.status === 200 &&
      teamAdminCrashDelete.data.length === 1 &&
      teamAdminCrashDelete.data[0].id === anonCrashId,
    teamAdminCrashDelete,
  );
  const deletedTeamCrashRows = await serviceRows(
    "crash_reports",
    `id=eq.${enc(anonCrashId ?? "")}&select=id`,
  );
  check(
    "crash report deleted by new platform admin is gone",
    deletedTeamCrashRows.length === 0,
    deletedTeamCrashRows,
  );

  // Old resolved reports can be cleaned up with existing delete rights.
  const oldResolvedCrash = await insertService("crash_reports", {
    error_message: `Old resolved crash ${runId}`,
    resolved: true,
    resolved_at: new Date(Date.now() - 40 * 24 * 60 * 60 * 1000).toISOString(),
    created_at: new Date(Date.now() - 45 * 24 * 60 * 60 * 1000).toISOString(),
  });
  const oldResolvedRow = Array.isArray(oldResolvedCrash)
    ? oldResolvedCrash[0]
    : oldResolvedCrash;
  const oldResolvedCrashId = oldResolvedRow?.id;
  if (oldResolvedCrashId) createdCrashReportIds.add(oldResolvedCrashId);
  const recentResolvedCrash = await insertService("crash_reports", {
    error_message: `Recent resolved crash ${runId}`,
    resolved: true,
    resolved_at: new Date().toISOString(),
  });
  const recentResolvedRow = Array.isArray(recentResolvedCrash)
    ? recentResolvedCrash[0]
    : recentResolvedCrash;
  const recentResolvedCrashId = recentResolvedRow?.id;
  if (recentResolvedCrashId) createdCrashReportIds.add(recentResolvedCrashId);
  const pruneCutoff = new Date(Date.now() - 30 * 24 * 60 * 60 * 1000)
    .toISOString();
  const pruneFilter = `crash_reports?resolved=eq.true&resolved_at=lt.${enc(pruneCutoff)}`;
  const shopPrune = await userRest(
    "DELETE",
    pruneFilter,
    users.adminA.token,
    { prefer: "return=representation" },
  );
  check(
    "shop admin cannot clean up old resolved crash reports",
    blocked(shopPrune),
    shopPrune,
  );
  const suPrune = await userRest(
    "DELETE",
    pruneFilter,
    users.su.token,
    { prefer: "return=representation" },
  );
  check(
    "platform admin can clean up old resolved crash reports",
    suPrune.status === 200 &&
      suPrune.data.some((row) => row.id === oldResolvedCrashId) &&
      !suPrune.data.some((row) => row.id === recentResolvedCrashId),
    suPrune,
  );
  const remainingRecentResolved = await serviceRows(
    "crash_reports",
    `id=eq.${enc(recentResolvedCrashId ?? "")}&select=id`,
  );
  check(
    "recent resolved crash report is kept by cleanup",
    remainingRecentResolved.length === 1,
    remainingRecentResolved,
  );

  // -------------------------------------------------------------------------
  // Requests client policies.
  // -------------------------------------------------------------------------
  for (const [label, token] of [
    ["org A admin", users.adminA.token],
    ["org B admin", users.adminB.token],
  ]) {
    const response = await userRest("GET", "requests?select=id", token);
    check(
      `${label} sees no platform requests`,
      response.status === 200 && response.data.length === 0,
      response,
    );
  }
  const suRequests = await userRest("GET", "requests?select=id", users.su.token);
  check(
    "platform su sees requests",
    suRequests.status === 200 &&
      suRequests.data.some((row) => row.id === seedRequestId),
    suRequests,
  );
  const clientRequestInsert = await userRest(
    "POST",
    "requests",
    users.adminA.token,
    {
      body: {
        id: crypto.randomUUID(),
        email: `${tag}-direct@example.com`,
        shop_name: "Direct",
        shop_id: `${tag}-direct`,
        display_name: "Direct",
      },
      prefer: "return=representation",
    },
  );
  check(
    "org A admin cannot insert requests directly",
    clientRequestInsert.status >= 400,
    clientRequestInsert,
  );

  // -------------------------------------------------------------------------
  // submit-shop-request: anonymous calls and open duplicate rejection.
  // -------------------------------------------------------------------------
  const preflight = await httpJson(fnUrl("submit-shop-request"), {
    method: "OPTIONS",
    headers: { apikey: ANON_KEY },
  });
  check("submit accepts anonymous preflight", preflight.status === 200, preflight);

  const owner1Email = `${tag}-owner1@example.com`;
  const owner1Pass = `OwnerPass!${runId}-One1`;
  const passwordWithoutUpper = owner1Pass.toLowerCase();
  const passwordWithoutLower = owner1Pass.toUpperCase();
  const passwordWithoutSpecial = owner1Pass.replace(/[^A-Za-z0-9]/g, "");
  const owner2Email = `${tag}-owner2@example.com`;
  const owner2Pass = `OwnerPass!${runId}-Two2`;

  const submitOne = await callFunction("submit-shop-request", {
    email: owner1Email,
    shopName: shopOneName,
    shopId: shopOne,
    displayName: "Owner One",
  });
  check(
    "submit request 1 succeeds without user session",
    submitOne.status === 200 &&
      submitOne.data?.success === true &&
      /^[0-9a-f-]{36}$/i.test(submitOne.data?.requestId ?? ""),
    submitOne,
  );
  const request1 = submitOne.data.requestId;
  createdRequestIds.add(request1);

  const duplicatePending = await callFunction("submit-shop-request", {
    email: owner1Email,
    shopName: shopOneName,
    shopId: shopOne,
    displayName: "Owner One",
  });
  check(
    "submit rejects duplicate pending shop code",
    duplicatePending.status === 409 &&
      /open request/i.test(duplicatePending.data?.error ?? ""),
    duplicatePending,
  );
  const shopOnePendingRows = await serviceRows(
    "requests",
    `shop_id=eq.${enc(shopOne)}&select=id,status`,
  );
  check(
    "duplicate pending submit wrote no extra request",
    openRequests(shopOnePendingRows).length === 1 &&
      shopOnePendingRows.length === 1,
    shopOnePendingRows,
  );

  const submitTwo = await callFunction("submit-shop-request", {
    email: owner2Email,
    shopName: shopTwoName,
    shopId: shopTwo,
    displayName: "Owner Two",
  });
  check(
    "submit request 2 succeeds without user session",
    submitTwo.status === 200 &&
      submitTwo.data?.success === true &&
      /^[0-9a-f-]{36}$/i.test(submitTwo.data?.requestId ?? ""),
    submitTwo,
  );
  const request2 = submitTwo.data.requestId;
  createdRequestIds.add(request2);

  const duplicateOrg = await callFunction("submit-shop-request", {
    email: `${tag}-dup-org@example.com`,
    shopName: "Duplicate Org",
    shopId: orgA,
    displayName: "Duplicate",
  });
  check("submit rejects existing organization shop code", duplicateOrg.status === 409, duplicateOrg);

  const badEmail = await callFunction("submit-shop-request", {
    email: "not-an-email",
    shopName: "Bad",
    shopId: `${tag}-bad-shop`,
    displayName: "Bad",
  });
  check("submit validates email", badEmail.status === 400, badEmail);

  const token1 = crypto.randomUUID();
  const token2 = crypto.randomUUID();
  const approve1 = await userRest(
    "PATCH",
    `requests?id=eq.${enc(request1)}`,
    users.su.token,
    {
      body: {
        status: "approved",
        invite_token: token1,
        approved_at: new Date().toISOString(),
      },
      prefer: "return=representation",
    },
  );
  check(
    "platform su approves request 1",
    approve1.status === 200 &&
      approve1.data.length === 1 &&
      approve1.data[0].status === "approved" &&
      approve1.data[0].invite_token === token1,
    approve1,
  );

  const duplicateApproved = await callFunction("submit-shop-request", {
    email: owner1Email,
    shopName: shopOneName,
    shopId: shopOne,
    displayName: "Owner One",
  });
  check(
    "submit rejects duplicate approved shop code",
    duplicateApproved.status === 409 &&
      /open request/i.test(duplicateApproved.data?.error ?? ""),
    duplicateApproved,
  );
  const shopOneOpenRows = await serviceRows(
    "requests",
    `shop_id=eq.${enc(shopOne)}&select=id,status`,
  );
  check(
    "duplicate approved submit wrote no extra request",
    openRequests(shopOneOpenRows).length === 1 && shopOneOpenRows.length === 1,
    shopOneOpenRows,
  );

  // Two simultaneous submissions for one shop code must create one request.
  const raceShop = `${tag}-race`;
  const raceBody = {
    email: `${tag}-race-a@example.com`,
    shopName: `Race Shop ${runId}`,
    shopId: raceShop,
    displayName: "Race A",
  };
  const raceResponses = await Promise.all([
    callFunction("submit-shop-request", raceBody),
    callFunction("submit-shop-request", {
      ...raceBody,
      email: `${tag}-race-b@example.com`,
      displayName: "Race B",
    }),
  ]);
  for (const response of raceResponses) {
    if (response.data?.requestId) createdRequestIds.add(response.data.requestId);
  }
  const raceStatuses = raceResponses.map((response) => response.status).sort();
  check(
    "two simultaneous submits create only one open request",
    raceStatuses.length === 2 &&
      raceStatuses[0] === 200 &&
      raceStatuses[1] === 409,
    raceResponses,
  );
  const raceConflict = raceResponses.find((response) => response.status === 409);
  check(
    "race conflict returns the open-request message",
    /open request/i.test(raceConflict?.data?.error ?? ""),
    raceConflict,
  );
  const raceRows = await serviceRows(
    "requests",
    `shop_id=eq.${enc(raceShop)}&select=id,status`,
  );
  check(
    "race shop has exactly one open request",
    raceRows.length === 1 && raceRows[0].status === "pending",
    raceRows,
  );

  const raceDirectId = crypto.randomUUID();
  createdRequestIds.add(raceDirectId);
  const raceDirect = await serviceRest("POST", "requests", {
    body: {
      id: raceDirectId,
      email: `${tag}-race-direct@example.com`,
      shop_name: `Race Direct ${runId}`,
      shop_id: raceShop,
      display_name: "Race Direct",
      status: "pending",
    },
    prefer: "return=representation",
  });
  check(
    "database rejects a second open request for the same shop code",
    raceDirect.status === 409,
    raceDirect,
  );

  // A claimed request keeps the shop code reserved even before the
  // organization row exists.
  const claimedOnlyShop = `${tag}-claimed-only`;
  const claimedOnlyId = crypto.randomUUID();
  createdRequestIds.add(claimedOnlyId);
  await insertService("requests", {
    id: claimedOnlyId,
    email: `${tag}-claimed-only@example.com`,
    shop_name: `Claimed Only ${runId}`,
    shop_id: claimedOnlyShop,
    display_name: "Claimed Only",
    status: "claimed",
    claimed_at: new Date().toISOString(),
  });
  const submitClaimedOnly = await callFunction("submit-shop-request", {
    email: `${tag}-claimed-only-submit@example.com`,
    shopName: "Claimed Only Duplicate",
    shopId: claimedOnlyShop,
    displayName: "Claimed Only Duplicate",
  });
  check(
    "submit rejects shop code with a claimed request",
    submitClaimedOnly.status === 409,
    submitClaimedOnly,
  );

  const shopThreeName = `Test Shop Three ${runId}`;
  const submitThree = await callFunction("submit-shop-request", {
    email: `${tag}-owner3@example.com`,
    shopName: shopThreeName,
    shopId: shopThree,
    displayName: "Owner Three",
  });
  check(
    "submit request 3 succeeds",
    submitThree.status === 200 && submitThree.data?.success === true,
    submitThree,
  );
  const request3 = submitThree.data.requestId;
  createdRequestIds.add(request3);
  const rejectThree = await userRest(
    "PATCH",
    `requests?id=eq.${enc(request3)}`,
    users.su.token,
    {
      body: { status: "rejected", rejected_at: new Date().toISOString() },
      prefer: "return=representation",
    },
  );
  check(
    "platform su rejects request 3",
    rejectThree.status === 200 &&
      rejectThree.data.length === 1 &&
      rejectThree.data[0].status === "rejected",
    rejectThree,
  );
  const submitThreeAgain = await callFunction("submit-shop-request", {
    email: `${tag}-owner3b@example.com`,
    shopName: shopThreeName,
    shopId: shopThree,
    displayName: "Owner Three B",
  });
  check(
    "submit allows a new request after the old request is rejected",
    submitThreeAgain.status === 200 &&
      submitThreeAgain.data?.success === true &&
      submitThreeAgain.data.requestId !== request3,
    submitThreeAgain,
  );
  const request4 = submitThreeAgain.data.requestId;
  createdRequestIds.add(request4);
  const shopThreeRows = await serviceRows(
    "requests",
    `shop_id=eq.${enc(shopThree)}&select=id,status`,
  );
  check(
    "rejected request stays closed and only the new request is open",
    openRequests(shopThreeRows).length === 1 &&
      shopThreeRows.length === 2 &&
      shopThreeRows.some((row) => row.id === request3 && row.status === "rejected") &&
      shopThreeRows.some((row) => row.id === request4 && row.status === "pending"),
    shopThreeRows,
  );

  // -------------------------------------------------------------------------
  // claim-shop-request: anonymous lookup, claim, sign-in and isolation.
  // -------------------------------------------------------------------------
  const stamp2 = await userRest(
    "PATCH",
    `requests?id=eq.${enc(request2)}`,
    users.su.token,
    { body: { invite_token: token2 }, prefer: "return=representation" },
  );
  check(
    "platform su sets invite token on pending request 2",
    stamp2.status === 200 &&
      stamp2.data.length === 1 &&
      stamp2.data[0].status === "pending" &&
      stamp2.data[0].invite_token === token2,
    stamp2,
  );

  const lookup1 = await callFunction("claim-shop-request", {
    action: "lookup",
    requestId: request1,
    inviteToken: token1,
  });
  check(
    "lookup succeeds anonymously with valid invite token",
    lookup1.status === 200 &&
      lookup1.data.email === owner1Email &&
      lookup1.data.shopName === shopOneName &&
      lookup1.data.shopId === shopOne &&
      lookup1.data.displayName === "Owner One" &&
      lookup1.data.status === "approved",
    lookup1,
  );
  check(
    "lookup does not return the invite token",
    !("invite_token" in lookup1.data) && !("inviteToken" in lookup1.data),
    lookup1,
  );

  // Expired invite links must stop working and need a refreshed link.
  const oldApprovedAt = new Date(
    Date.now() - 8 * 24 * 60 * 60 * 1000,
  ).toISOString();
  const expire1 = await serviceRest("PATCH", `requests?id=eq.${enc(request1)}`, {
    body: { approved_at: oldApprovedAt },
    prefer: "return=representation",
  });
  check(
    "test setup moves request 1 approval past the invite window",
    expire1.status === 200,
    expire1,
  );
  const expiredLookup = await callFunction("claim-shop-request", {
    action: "lookup",
    requestId: request1,
    inviteToken: token1,
  });
  check(
    "lookup reports an expired invite link",
    expiredLookup.status === 200 &&
      expiredLookup.data?.status === "expired" &&
      expiredLookup.data?.expired === true,
    expiredLookup,
  );
  const expiredClaim = await callFunction("claim-shop-request", {
    action: "claim",
    requestId: request1,
    inviteToken: token1,
    password: owner1Pass,
  });
  check(
    "claim rejects an expired invite link",
    expiredClaim.status === 410 &&
      /expired/i.test(expiredClaim.data?.error ?? ""),
    expiredClaim,
  );
  const refreshedToken1 = crypto.randomUUID();
  const adminSubmittedToken = crypto.randomUUID();
  const adminRefreshAttempt = await userRest(
    "PATCH",
    `requests?id=eq.${enc(request1)}`,
    users.adminA.token,
    {
      body: {
        invite_token: adminSubmittedToken,
        approved_at: new Date().toISOString(),
      },
      prefer: "return=representation",
    },
  );
  check(
    "shop admin cannot refresh an invite link",
    blocked(adminRefreshAttempt),
    adminRefreshAttempt,
  );
  const request1AfterAdminRefresh = await serviceRows(
    "requests",
    `id=eq.${enc(request1)}&select=invite_token,approved_at`,
  );
  check(
    "shop admin refresh attempt left the invite unchanged",
    request1AfterAdminRefresh[0]?.invite_token === token1 &&
      adminRefreshAttempt.data?.some?.(
        (row) => row.invite_token === adminSubmittedToken,
      ) !== true,
    request1AfterAdminRefresh,
  );
  const refresh1 = await userRest(
    "PATCH",
    `requests?id=eq.${enc(request1)}`,
    users.su.token,
    {
      body: {
        invite_token: refreshedToken1,
        approved_at: new Date().toISOString(),
      },
      prefer: "return=representation",
    },
  );
  check(
    "platform su refreshes an expired invite link",
    refresh1.status === 200 &&
      refresh1.data.length === 1 &&
      refresh1.data[0].invite_token === refreshedToken1 &&
      refresh1.data[0].status === "approved",
    refresh1,
  );
  const oldTokenLookup = await callFunction("claim-shop-request", {
    action: "lookup",
    requestId: request1,
    inviteToken: token1,
  });
  check(
    "old invite token stops working after refresh",
    oldTokenLookup.status === 404,
    oldTokenLookup,
  );
  const refreshedLookup = await callFunction("claim-shop-request", {
    action: "lookup",
    requestId: request1,
    inviteToken: refreshedToken1,
  });
  check(
    "refreshed invite link is approved and valid",
    refreshedLookup.status === 200 &&
      refreshedLookup.data?.status === "approved" &&
      Boolean(refreshedLookup.data?.expiresAt),
    refreshedLookup,
  );

  const badLookup = await callFunction("claim-shop-request", {
    action: "lookup",
    requestId: request1,
    inviteToken: "wrong-token",
  });
  check("lookup rejects wrong invite token", badLookup.status === 404, badLookup);

  const missingInvite = await callFunction("claim-shop-request", {
    action: "lookup",
    requestId: request1,
  });
  check("lookup rejects missing invite token", missingInvite.status === 400, missingInvite);

  const wrongClaim = await callFunction("claim-shop-request", {
    action: "claim",
    requestId: request1,
    inviteToken: "wrong-token",
    password: owner1Pass,
  });
  check("claim rejects wrong invite token", wrongClaim.status === 404, wrongClaim);

  const shortPassword = await callFunction("claim-shop-request", {
    action: "claim",
    requestId: request1,
    inviteToken: refreshedToken1,
    password: "123",
  });
  check("claim rejects short password", shortPassword.status === 400, shortPassword);

  const noUpperPassword = await callFunction("claim-shop-request", {
    action: "claim",
    requestId: request1,
    inviteToken: refreshedToken1,
    password: passwordWithoutUpper,
  });
  check(
    "claim rejects password without an uppercase letter",
    noUpperPassword.status === 400 &&
      /uppercase/i.test(noUpperPassword.data?.error ?? ""),
    noUpperPassword,
  );

  const noLowerPassword = await callFunction("claim-shop-request", {
    action: "claim",
    requestId: request1,
    inviteToken: refreshedToken1,
    password: passwordWithoutLower,
  });
  check(
    "claim rejects password without a lowercase letter",
    noLowerPassword.status === 400 &&
      /lowercase/i.test(noLowerPassword.data?.error ?? ""),
    noLowerPassword,
  );

  const noSpecialPassword = await callFunction("claim-shop-request", {
    action: "claim",
    requestId: request1,
    inviteToken: refreshedToken1,
    password: passwordWithoutSpecial,
  });
  check(
    "claim rejects password without a special character",
    noSpecialPassword.status === 400 &&
      /special/i.test(noSpecialPassword.data?.error ?? ""),
    noSpecialPassword,
  );

  const pendingClaim = await callFunction("claim-shop-request", {
    action: "claim",
    requestId: request2,
    inviteToken: token2,
    password: owner2Pass,
  });
  check(
    "claim rejects request that is not approved",
    pendingClaim.status === 400 && /approved/i.test(pendingClaim.data?.error ?? ""),
    pendingClaim,
  );
  const request2Pending = await serviceRows(
    "requests",
    `id=eq.${enc(request2)}&select=status`,
  );
  check(
    "pending request stays pending after rejected claim",
    request2Pending[0]?.status === "pending",
    request2Pending,
  );

  createdOrgIds.add(shopOne);
  const claim1 = await callFunction("claim-shop-request", {
    action: "claim",
    requestId: request1,
    inviteToken: refreshedToken1,
    password: owner1Pass,
  });
  check(
    "claim request 1 succeeds without user session",
    claim1.status === 200 &&
      claim1.data?.success === true &&
      claim1.data.email === owner1Email &&
      /^[0-9a-f-]{36}$/i.test(claim1.data?.userId ?? ""),
    claim1,
  );
  const owner1AuthId = claim1.data.userId;
  createdAuthUserIds.add(owner1AuthId);

  const request1After = await serviceRows(
    "requests",
    `id=eq.${enc(request1)}&select=status,claimed_at,invite_token`,
  );
  check(
    "request 1 is marked claimed with timestamp",
    request1After[0]?.status === "claimed" &&
      Boolean(request1After[0]?.claimed_at) &&
      request1After[0]?.invite_token === refreshedToken1,
    request1After,
  );

  // Database guard: a direct platform admin REST update cannot reopen a
  // claimed request, even when it clears claimed_at as the rollback path does.
  const reopenClaimed = await userRest(
    "PATCH",
    `requests?id=eq.${enc(request1)}`,
    users.su.token,
    {
      body: {
        status: "approved",
        invite_token: crypto.randomUUID(),
        approved_at: new Date().toISOString(),
        claimed_at: null,
      },
      prefer: "return=representation",
    },
  );
  check(
    "platform admin cannot reopen a claimed shop request",
    reopenClaimed.status >= 400 &&
      /Claimed shop requests cannot be changed/i.test(reopenClaimed.text),
    reopenClaimed,
  );
  const claimedAfterReopen = await serviceRows(
    "requests",
    `id=eq.${enc(request1)}&select=status,invite_token,claimed_at`,
  );
  check(
    "claimed shop request stays claimed after reopen attempt",
    claimedAfterReopen[0]?.status === "claimed" &&
      claimedAfterReopen[0]?.invite_token === refreshedToken1 &&
      Boolean(claimedAfterReopen[0]?.claimed_at),
    claimedAfterReopen,
  );
  const cancelClaimed = await userRest(
    "PATCH",
    `requests?id=eq.${enc(request1)}`,
    users.su.token,
    {
      body: { status: "cancelled", invite_token: null },
      prefer: "return=representation",
    },
  );
  check(
    "platform admin cannot cancel a claimed shop request",
    cancelClaimed.status >= 400 &&
      /Claimed shop requests cannot be changed/i.test(cancelClaimed.text),
    cancelClaimed,
  );
  const orgOneRows = await serviceRows(
    "organizations",
    `id=eq.${enc(shopOne)}&select=id,name`,
  );
  check(
    "claim created the organization",
    orgOneRows.length === 1 && orgOneRows[0].name === shopOneName,
    orgOneRows,
  );
  const settingsOneRows = await serviceRows(
    "settings",
    `org_id=eq.${enc(shopOne)}&select=*`,
  );
  check(
    "claim created default settings",
    settingsOneRows.length === 1 &&
      settingsOneRows[0].shop_name === shopOneName &&
      settingsOneRows[0].accent_color === "#FF0000" &&
      Number(settingsOneRows[0].deposit_amount) === 20 &&
      Number(settingsOneRows[0].tattoo_per_hour) === 150 &&
      Number(settingsOneRows[0].piercing_single) === 50 &&
      Number(settingsOneRows[0].piercing_multi) === 80 &&
      Number(settingsOneRows[0].shop_minimum_rate) === 80 &&
      Number(settingsOneRows[0].tax_rate) === 0.08,
    settingsOneRows,
  );
  const profileOneRows = await serviceRows(
    "users",
    `id=eq.${enc(owner1AuthId)}&select=*`,
  );
  check(
    "claim created owner profile with admin role",
    profileOneRows.length === 1 &&
      profileOneRows[0].org_id === shopOne &&
      profileOneRows[0].email === owner1Email &&
      profileOneRows[0].display_name === "Owner One" &&
      profileOneRows[0].role === "admin" &&
      profileOneRows[0].is_deleted === false,
    profileOneRows,
  );

  const owner1Token = await signIn(owner1Email, owner1Pass);
  check("claimed owner can sign in with password", owner1Token.length > 20);

  const claimAgain = await callFunction("claim-shop-request", {
    action: "claim",
    requestId: request1,
    inviteToken: refreshedToken1,
    password: owner1Pass,
  });
  check("claim rejects already-claimed request", claimAgain.status === 409, claimAgain);

  const owner1Orgs = await userRest(
    "GET",
    "organizations?select=id",
    owner1Token,
  );
  check(
    "claimed owner sees only own organization",
    owner1Orgs.status === 200 &&
      owner1Orgs.data.length === 1 &&
      owner1Orgs.data[0].id === shopOne,
    owner1Orgs,
  );
  const owner1Settings = await userRest(
    "GET",
    "settings?select=org_id,shop_name",
    owner1Token,
  );
  check(
    "claimed owner sees only own settings",
    owner1Settings.status === 200 &&
      owner1Settings.data.length === 1 &&
      owner1Settings.data[0].org_id === shopOne,
    owner1Settings,
  );
  const owner1Users = await userRest(
    "GET",
    "users?select=id,org_id,role",
    owner1Token,
  );
  check(
    "claimed owner sees only own users",
    owner1Users.status === 200 &&
      owner1Users.data.length === 1 &&
      owner1Users.data[0].org_id === shopOne &&
      owner1Users.data[0].role === "admin",
    owner1Users,
  );
  const owner1Cross = await userRest(
    "PATCH",
    `settings?org_id=eq.${enc(orgA)}`,
    owner1Token,
    { body: { shop_name: "HACKED" }, prefer: "return=representation" },
  );
  check(
    "claimed owner cannot update seed org settings",
    blocked(owner1Cross),
    owner1Cross,
  );
  const orgASettingsAfter = await serviceRows(
    "settings",
    `org_id=eq.${enc(orgA)}&select=shop_name`,
  );
  check(
    "seed org A settings unchanged",
    orgASettingsAfter[0]?.shop_name === `Org A Shop ${runId}`,
    orgASettingsAfter,
  );
  const owner1Requests = await userRest(
    "GET",
    "requests?select=id",
    owner1Token,
  );
  check(
    "claimed owner cannot list platform requests",
    owner1Requests.status === 200 && owner1Requests.data.length === 0,
    owner1Requests,
  );

  const seedAOrgs = await userRest(
    "GET",
    "organizations?select=id",
    users.adminA.token,
  );
  check(
    "seed org A cannot see claimed org",
    seedAOrgs.status === 200 &&
      seedAOrgs.data.length === 1 &&
      seedAOrgs.data[0].id === orgA,
    seedAOrgs,
  );
  const seedAUsers = await userRest(
    "GET",
    "users?select=id,org_id",
    users.adminA.token,
  );
  check(
    "seed org A cannot see claimed owner",
    seedAUsers.status === 200 &&
      seedAUsers.data.length === 3 &&
      seedAUsers.data.every((user) => user.org_id === orgA),
    seedAUsers,
  );

  // Claim the second org and check isolation between both claimed orgs.
  const approve2 = await userRest(
    "PATCH",
    `requests?id=eq.${enc(request2)}`,
    users.su.token,
    {
      body: { status: "approved", approved_at: new Date().toISOString() },
      prefer: "return=representation",
    },
  );
  check(
    "platform su approves request 2",
    approve2.status === 200 &&
      approve2.data.length === 1 &&
      approve2.data[0].status === "approved",
    approve2,
  );
  createdOrgIds.add(shopTwo);
  const claim2 = await callFunction("claim-shop-request", {
    action: "claim",
    requestId: request2,
    inviteToken: token2,
    password: owner2Pass,
  });
  check(
    "claim request 2 succeeds without user session",
    claim2.status === 200 &&
      claim2.data?.success === true &&
      claim2.data.email === owner2Email,
    claim2,
  );
  createdAuthUserIds.add(claim2.data.userId);
  const owner2Token = await signIn(owner2Email, owner2Pass);

  const owner2Orgs = await userRest(
    "GET",
    "organizations?select=id",
    owner2Token,
  );
  check(
    "claimed owner 2 sees only own organization",
    owner2Orgs.status === 200 &&
      owner2Orgs.data.length === 1 &&
      owner2Orgs.data[0].id === shopTwo,
    owner2Orgs,
  );
  const owner2Settings = await userRest(
    "GET",
    "settings?select=org_id",
    owner2Token,
  );
  check(
    "claimed owner 2 sees only own settings",
    owner2Settings.status === 200 &&
      owner2Settings.data.length === 1 &&
      owner2Settings.data[0].org_id === shopTwo,
    owner2Settings,
  );
  const owner2Users = await userRest(
    "GET",
    "users?select=id,org_id",
    owner2Token,
  );
  check(
    "claimed owner 2 sees only own users",
    owner2Users.status === 200 &&
      owner2Users.data.length === 1 &&
      owner2Users.data[0].org_id === shopTwo,
    owner2Users,
  );
  const owner1After2 = await userRest(
    "GET",
    "organizations?select=id",
    owner1Token,
  );
  check(
    "claimed owner 1 still sees only own organization",
    owner1After2.status === 200 &&
      owner1After2.data.length === 1 &&
      owner1After2.data[0].id === shopOne,
    owner1After2,
  );
  const owner2Cross = await userRest(
    "PATCH",
    `settings?org_id=eq.${enc(shopOne)}`,
    owner2Token,
    { body: { shop_name: "HACKED BY 2" }, prefer: "return=representation" },
  );
  check(
    "claimed owner 2 cannot update owner 1 settings",
    blocked(owner2Cross),
    owner2Cross,
  );
  const shopOneSettingsAfter = await serviceRows(
    "settings",
    `org_id=eq.${enc(shopOne)}&select=shop_name`,
  );
  check(
    "owner 1 settings unchanged",
    shopOneSettingsAfter[0]?.shop_name === shopOneName,
    shopOneSettingsAfter,
  );

  // -------------------------------------------------------------------------
  // Failed claim rollback: duplicate email must not leave an org or settings.
  // -------------------------------------------------------------------------
  const rollbackRequestId = crypto.randomUUID();
  createdRequestIds.add(rollbackRequestId);
  const rollbackToken = crypto.randomUUID();
  const rollbackPass = `RollbackPass!${runId}`;
  const createRollback = await userRest(
    "POST",
    "requests",
    users.su.token,
    {
      body: {
        id: rollbackRequestId,
        email: users.adminA.email,
        shop_name: "Rollback Shop",
        shop_id: rollbackShop,
        display_name: "Rollback",
        status: "approved",
        invite_token: rollbackToken,
        approved_at: new Date().toISOString(),
      },
      prefer: "return=representation",
    },
  );
  check(
    "platform su creates approved request for rollback test",
    createRollback.status === 201 &&
      createRollback.data.length === 1 &&
      createRollback.data[0].id === rollbackRequestId,
    createRollback,
  );
  createdOrgIds.add(rollbackShop);
  const rollbackClaim = await callFunction("claim-shop-request", {
    action: "claim",
    requestId: rollbackRequestId,
    inviteToken: rollbackToken,
    password: rollbackPass,
  });
  check("claim with duplicate email fails", rollbackClaim.status >= 400, rollbackClaim);
  const rollbackAfter = await serviceRows(
    "requests",
    `id=eq.${enc(rollbackRequestId)}&select=status,claimed_at`,
  );
  check(
    "failed claim released request back to approved",
    rollbackAfter[0]?.status === "approved" && rollbackAfter[0]?.claimed_at === null,
    rollbackAfter,
  );
  const rollbackOrgRows = await serviceRows(
    "organizations",
    `id=eq.${enc(rollbackShop)}&select=id`,
  );
  check(
    "failed claim created no organization",
    rollbackOrgRows.length === 0,
    rollbackOrgRows,
  );

  // -------------------------------------------------------------------------
  // Cancelling an approved invite closes the link and frees the shop code.
  // -------------------------------------------------------------------------
  const adminCancel = await userRest(
    "PATCH",
    `requests?id=eq.${enc(rollbackRequestId)}`,
    users.adminA.token,
    {
      body: { status: "cancelled", invite_token: null },
      prefer: "return=representation",
    },
  );
  check("shop admin cannot cancel a shop invite", blocked(adminCancel), adminCancel);
  const cancelInvite = await userRest(
    "PATCH",
    `requests?id=eq.${enc(rollbackRequestId)}`,
    users.su.token,
    {
      body: { status: "cancelled", invite_token: null },
      prefer: "return=representation",
    },
  );
  check(
    "platform su cancels an approved shop invite",
    cancelInvite.status === 200 &&
      cancelInvite.data.length === 1 &&
      cancelInvite.data[0].status === "cancelled" &&
      cancelInvite.data[0].invite_token === null,
    cancelInvite,
  );
  const cancelledLookup = await callFunction("claim-shop-request", {
    action: "lookup",
    requestId: rollbackRequestId,
    inviteToken: rollbackToken,
  });
  check(
    "cancelled invite link stops working",
    cancelledLookup.status === 404,
    cancelledLookup,
  );
  const cancelledClaim = await callFunction("claim-shop-request", {
    action: "claim",
    requestId: rollbackRequestId,
    inviteToken: rollbackToken,
    password: rollbackPass,
  });
  check(
    "cancelled invite cannot be claimed",
    cancelledClaim.status === 404,
    cancelledClaim,
  );
  const resubmitCancelled = await callFunction("submit-shop-request", {
    email: `${tag}-cancelled-reopen@example.com`,
    shopName: "Reopened Rollback Shop",
    shopId: rollbackShop,
    displayName: "Reopened",
  });
  check(
    "submit allows a new request after an invite is cancelled",
    resubmitCancelled.status === 200 && resubmitCancelled.data?.success === true,
    resubmitCancelled,
  );
  if (resubmitCancelled.data?.requestId) {
    createdRequestIds.add(resubmitCancelled.data.requestId);
  }

  // -------------------------------------------------------------------------
  // Media storage: RLS, provider isolation, quota enforcement, reservations,
  // deletion, uploads toggle, reconciliation and the active shop limit.
  // -------------------------------------------------------------------------
  const providersA = await serviceRows(
    "storage_providers",
    `organization_id=eq.${enc(orgA)}&is_active=eq.true&allow_new_uploads=eq.true&select=id,provider_type,storage_class,bucket_key`,
  );
  const providersB = await serviceRows(
    "storage_providers",
    `organization_id=eq.${enc(orgB)}&is_active=eq.true&allow_new_uploads=eq.true&select=id,provider_type,storage_class,bucket_key`,
  );
  const expectedClasses = "id_scan,private_document,private_media";
  const classesA = providersA.map((p) => p.storage_class).sort().join(",");
  const classesB = providersB.map((p) => p.storage_class).sort().join(",");
  check(
    "new shop gets 3 active Cloudflare R2 storage-class routes (no portfolio R2 route)",
    providersA.length === 3 &&
      classesA === expectedClasses &&
      providersA.every((p) => p.provider_type === "cloudflare_r2") &&
      providersB.length === 3 &&
      classesB === expectedClasses &&
      providersB.every((p) => p.provider_type === "cloudflare_r2"),
    { providersA, providersB },
  );
  const portfolioR2Insert = await serviceRest("POST", "storage_providers", {
    body: {
      organization_id: orgA,
      provider_type: "cloudflare_r2",
      storage_class: "portfolio",
      bucket_key: "private_media",
      is_active: true,
      allow_new_uploads: true,
      configuration: {},
    },
  });
  check(
    "storage_providers rejects active Cloudflare R2 portfolio uploads",
    portfolioR2Insert.status >= 400,
    portfolioR2Insert,
  );
  const providerA = providersA.find((p) => p.storage_class === "private_media").id;
  const providerB = providersB.find((p) => p.storage_class === "private_media").id;

  const usageAInitial = await serviceRows(
    "organization_storage_usage",
    `organization_id=eq.${enc(orgA)}&select=*`,
  );
  const usageBInitial = await serviceRows(
    "organization_storage_usage",
    `organization_id=eq.${enc(orgB)}&select=*`,
  );
  check(
    "new shop gets a 5 GiB storage quota row",
    usageAInitial.length === 1 &&
      Number(usageAInitial[0].storage_quota_bytes) === 5368709120 &&
      usageBInitial.length === 1 &&
      Number(usageBInitial[0].storage_quota_bytes) === 5368709120,
    { usageAInitial, usageBInitial },
  );

  const adminAToken = users.adminA.token;
  const adminBToken = users.adminB.token;
  const suToken = users.su.token;

  // Platform admin RPCs reject ordinary shop admins.
  const quotaByShopAdmin = await userRest(
    "POST",
    "rpc/platform_set_storage_quota",
    adminAToken,
    { body: { p_org_id: orgA, p_quota_bytes: 10000 } },
  );
  check(
    "shop admin cannot change a storage quota through the admin RPC",
    quotaByShopAdmin.status >= 400,
    quotaByShopAdmin,
  );
  const quotaBySu = await userRest(
    "POST",
    "rpc/platform_set_storage_quota",
    suToken,
    { body: { p_org_id: orgA, p_quota_bytes: 10000 } },
  );
  check(
    "platform admin can set a shop storage quota",
    quotaBySu.status === 200 &&
      Number(quotaBySu.data?.storage_quota_bytes) === 10000,
    quotaBySu,
  );

  // Seed one stored media row in each org through the service role.
  const mediaIdA = crypto.randomUUID();
  const mediaIdB = crypto.randomUUID();
  const mediaRowA = await insertService("media_objects", {
    id: mediaIdA,
    organization_id: orgA,
    uploaded_by: users.adminA.id,
    provider_id: providerA,
    provider_type: "cloudflare_r2",
    storage_class: "private_media",
    bucket_key: "private_media",
    object_key: `shops/${orgA}/clients/client-1/${mediaIdA}.webp`,
    original_filename: "tattoo.webp",
    content_type: "image/webp",
    file_size_bytes: 800,
    media_category: "client_photo",
    thumbnail_object_key: `shops/${orgA}/clients/client-1/${mediaIdA}_thumb.webp`,
    thumbnail_size_bytes: 200,
  });
  const mediaRowB = await insertService("media_objects", {
    id: mediaIdB,
    organization_id: orgB,
    uploaded_by: users.adminB.id,
    provider_id: providerB,
    provider_type: "cloudflare_r2",
    storage_class: "private_media",
    bucket_key: "private_media",
    object_key: `shops/${orgB}/clients/client-2/${mediaIdB}.webp`,
    original_filename: "org-b.webp",
    content_type: "image/webp",
    file_size_bytes: 500,
    media_category: "client_photo",
    thumbnail_object_key: null,
    thumbnail_size_bytes: 0,
  });
  check(
    "media_objects computes total size from original and thumbnail",
    Number(mediaRowA[0].total_size_bytes) === 1000 &&
      Number(mediaRowB[0].total_size_bytes) === 500,
    { mediaRowA, mediaRowB },
  );
  await serviceRest(
    "PATCH",
    `organization_storage_usage?organization_id=eq.${enc(orgA)}`,
    { body: { storage_used_bytes: 1000 }, prefer: "return=minimal" },
  );
  await serviceRest(
    "PATCH",
    `organization_storage_usage?organization_id=eq.${enc(orgB)}`,
    { body: { storage_used_bytes: 500 }, prefer: "return=minimal" },
  );

  // RLS: each org sees only its own media metadata and usage.
  const ownMediaA = await userRest(
    "GET",
    `media_objects?organization_id=eq.${enc(orgA)}&select=id,organization_id`,
    adminAToken,
  );
  check(
    "org A admin reads its own media metadata",
    ownMediaA.status === 200 &&
      ownMediaA.data.length === 1 &&
      ownMediaA.data[0].id === mediaIdA,
    ownMediaA,
  );
  const ownMediaB = await userRest(
    "GET",
    `media_objects?organization_id=eq.${enc(orgB)}&select=id,organization_id`,
    adminBToken,
  );
  check(
    "org B admin reads its own media metadata",
    ownMediaB.status === 200 &&
      ownMediaB.data.length === 1 &&
      ownMediaB.data[0].id === mediaIdB,
    ownMediaB,
  );
  const crossMediaAB = await userRest(
    "GET",
    `media_objects?organization_id=eq.${enc(orgB)}&select=*`,
    adminAToken,
  );
  const crossMediaBA = await userRest(
    "GET",
    `media_objects?organization_id=eq.${enc(orgA)}&select=*`,
    adminBToken,
  );
  check(
    "org A admin cannot read org B media metadata",
    blocked(crossMediaAB),
    crossMediaAB,
  );
  check(
    "org B admin cannot read org A media metadata",
    blocked(crossMediaBA),
    crossMediaBA,
  );
  // V-06: platform su gets 0 rows from direct media_objects SELECT (even with org_id=orgA).
  const suMedia = await userRest(
    "GET",
    `media_objects?id=eq.${enc(mediaIdB)}&select=id,organization_id`,
    suToken,
  );
  const suOwnOrgMedia = await userRest(
    "GET",
    `media_objects?organization_id=eq.${enc(orgA)}&select=id,organization_id`,
    suToken,
  );
  check(
    "V-06: platform admin cannot read shop media_objects rows directly (even with org_id)",
    blocked(suMedia) && blocked(suOwnOrgMedia),
    { suMedia, suOwnOrgMedia },
  );

  // D3: is_shop_admin excludes platform su even when su carries org_id=orgA.
  const isShopAdminAdminA = await userRest("POST", "rpc/is_shop_admin", adminAToken, { body: { p_org_id: orgA } });
  const isShopAdminArtistA = await userRest("POST", "rpc/is_shop_admin", users.artistA.token, { body: { p_org_id: orgA } });
  const isShopAdminAdminB = await userRest("POST", "rpc/is_shop_admin", adminBToken, { body: { p_org_id: orgA } });
  const isShopAdminSu = await userRest("POST", "rpc/is_shop_admin", suToken, { body: { p_org_id: orgA } });
  check(
    "D3: is_shop_admin allows only active shop admin (denies artist, cross-org admin, and su with org_id)",
    isShopAdminAdminA.data === true &&
      isShopAdminArtistA.data === false &&
      isShopAdminAdminB.data === false &&
      isShopAdminSu.data === false,
    { isShopAdminAdminA, isShopAdminArtistA, isShopAdminAdminB, isShopAdminSu },
  );

  // D11: Zero direct client SELECT on private document & ID-scan tables for admin, artist, and su.
  for (const tbl of [
    "client_documents",
    "document_upload_sessions",
    "document_audit_logs",
    "client_id_scans",
    "id_scan_upload_sessions",
    "id_scan_audit_logs",
  ]) {
    const rAdmin = await userRest("GET", `${tbl}?select=*`, adminAToken);
    const rArtist = await userRest("GET", `${tbl}?select=*`, users.artistA.token);
    const rSu = await userRest("GET", `${tbl}?select=*`, suToken);
    check(
      `D11: admin, artist, and su denied direct SELECT on ${tbl}`,
      rAdmin.status >= 400 && rArtist.status >= 400 && rSu.status >= 400,
      { rAdmin, rArtist, rSu },
    );
  }

  // Provider identity immutability trigger rejects service-role mutation.
  const mutateProvider = await serviceRest(
    "PATCH",
    `storage_providers?id=eq.${enc(providerA)}`,
    { body: { bucket_key: "r2_media_mutated" }, prefer: "return=representation" },
  );
  check(
    "storage_providers identity fields are immutable even via service_role",
    mutateProvider.status >= 400,
    mutateProvider,
  );

  // Edge Function authorization checks when Functions runtime is active.
  for (const fnName of ["private-documents", "id-scans"]) {
    const unauth = await httpJson(fnUrl(fnName), {
      method: "POST",
      headers: { apikey: ANON_KEY },
      body: { action: fnName === "id-scans" ? "list-id-scans" : "list-documents" },
    });
    const artistCall = await httpJson(fnUrl(fnName), {
      method: "POST",
      headers: { apikey: ANON_KEY, Authorization: `Bearer ${users.artistA.token}` },
      body: { action: fnName === "id-scans" ? "list-id-scans" : "list-documents" },
    });
    const suCall = await httpJson(fnUrl(fnName), {
      method: "POST",
      headers: { apikey: ANON_KEY, Authorization: `Bearer ${suToken}` },
      body: { action: fnName === "id-scans" ? "list-id-scans" : "list-documents" },
    });
    check(
      `Edge ${fnName} denies unauthenticated (401), artist (403), and platform su (403)`,
      unauth.status === 401 && artistCall.status === 403 && suCall.status === 403,
      { unauth, artistCall, suCall },
    );
  }
  const suMediaList = await httpJson(fnUrl("media-storage"), {
    method: "POST",
    headers: { apikey: ANON_KEY, Authorization: `Bearer ${suToken}` },
    body: { action: "list-media" },
  });
  check(
    "V-06: Edge media-storage list-media denies platform su (403)",
    suMediaList.status === 403,
    suMediaList,
  );
  const crossUsage = await userRest(
    "GET",
    `organization_storage_usage?organization_id=eq.${enc(orgB)}&select=*`,
    adminAToken,
  );
  check(
    "org A admin cannot read org B storage usage",
    blocked(crossUsage),
    crossUsage,
  );
  const crossProviders = await userRest(
    "GET",
    `storage_providers?organization_id=eq.${enc(orgB)}&select=*`,
    adminAToken,
  );
  check(
    "org A admin cannot read org B storage provider config",
    blocked(crossProviders),
    crossProviders,
  );
  const shopAuditLogs = await userRest(
    "GET",
    `storage_audit_logs?organization_id=eq.${enc(orgA)}&select=*`,
    adminAToken,
  );
  check(
    "shop admin cannot read storage audit logs",
    blocked(shopAuditLogs),
    shopAuditLogs,
  );
  const suAuditLogs = await userRest(
    "GET",
    `storage_audit_logs?organization_id=eq.${enc(orgA)}&select=action&action=eq.quota_updated`,
    suToken,
  );
  check(
    "platform admin can read storage audit logs",
    suAuditLogs.status === 200 && suAuditLogs.data.length >= 1,
    suAuditLogs,
  );

  // Shop users cannot write media tables directly; all writes go through the
  // server-side RPCs and Edge Functions.
  const directUsageUpdate = await userRest(
    "PATCH",
    `organization_storage_usage?organization_id=eq.${enc(orgA)}`,
    adminAToken,
    { body: { storage_used_bytes: 0 }, prefer: "return=representation" },
  );
  check(
    "shop admin cannot reset storage usage directly",
    blocked(directUsageUpdate),
    directUsageUpdate,
  );
  const directMediaInsert = await userRest("POST", "media_objects", adminAToken, {
    body: {
      organization_id: orgA,
      provider_id: providerA,
      object_key: `shops/${orgA}/clients/client-1/${crypto.randomUUID()}.webp`,
      original_filename: "direct.webp",
      content_type: "image/webp",
      file_size_bytes: 10,
      media_category: "client_photo",
    },
    prefer: "return=representation",
  });
  check(
    "shop admin cannot insert media_objects directly",
    directMediaInsert.status >= 400,
    directMediaInsert,
  );
  const directDelete = await userRest(
    "DELETE",
    `media_objects?id=eq.${enc(mediaIdA)}`,
    adminAToken,
  );
  check(
    "shop admin cannot delete media_objects directly",
    directDelete.status >= 400 ||
      (Array.isArray(directDelete.data) && directDelete.data.length === 0),
    directDelete,
  );
  const directSessionInsert = await userRest(
    "POST",
    "media_upload_sessions",
    adminAToken,
    {
      body: {
        organization_id: orgA,
        user_id: users.adminA.id,
        provider_id: providerA,
        media_id: crypto.randomUUID(),
        object_key: `shops/${orgA}/clients/client-1/${crypto.randomUUID()}.webp`,
        content_type: "image/webp",
        expected_size_bytes: 100,
        idempotency_key: `direct-${runId}`,
      },
      prefer: "return=representation",
    },
  );
  check(
    "shop admin cannot insert upload sessions directly",
    directSessionInsert.status >= 400,
    directSessionInsert,
  );
  const directProviderReadAfter = await serviceRows(
    "storage_providers",
    `organization_id=eq.${enc(orgA)}&select=configuration`,
  );
  check(
    "provider config row never stores secret values",
    !JSON.stringify(directProviderReadAfter).toLowerCase().includes("secret"),
    directProviderReadAfter,
  );

  // Service-role RPC workflow: reserve -> idempotent retry -> finalize.
  const reserveSql = (overrides = {}) =>
    serviceRest("POST", "rpc/media_reserve_upload", {
      body: {
        p_organization_id: orgA,
        p_user_id: users.adminA.id,
        p_provider_id: providerA,
        p_media_id: crypto.randomUUID(),
        p_object_key: null,
        p_thumbnail_object_key: null,
        p_original_filename: "upload.webp",
        p_media_category: "client_photo",
        p_entity_id: "client-1",
        p_content_type: "image/webp",
        p_thumbnail_content_type: "image/webp",
        p_expected_size_bytes: 1000,
        p_expected_thumbnail_size_bytes: 200,
        p_width: 2560,
        p_height: 1440,
        p_idempotency_key: `idem-${crypto.randomUUID()}`,
        p_expires_at: new Date(Date.now() + 15 * 60 * 1000).toISOString(),
        p_replaces_media_id: null,
        p_request_fingerprint: null,
        ...overrides,
      },
    });
  const newReserveArgs = (orgId = orgA) => {
    const id = crypto.randomUUID();
    const key = `idem-${id}`;
    return {
      p_media_id: id,
      p_object_key: `shops/${orgId}/clients/client-1/${id}.webp`,
      p_thumbnail_object_key: `shops/${orgId}/clients/client-1/${id}_thumb.webp`,
      p_idempotency_key: key,
    };
  };
  const reserveArgs1 = newReserveArgs();
  const reserve1 = await reserveSql(reserveArgs1);
  check(
    "media_reserve_upload reserves original + thumbnail bytes",
    reserve1.status === 200 && reserve1.data?.status === "ok",
    reserve1,
  );
  const ownSessionsA = await userRest(
    "GET",
    `media_upload_sessions?organization_id=eq.${enc(orgA)}&select=id,organization_id`,
    adminAToken,
  );
  check(
    "org A admin reads its own upload sessions",
    ownSessionsA.status === 200 &&
      ownSessionsA.data.length === 1 &&
      ownSessionsA.data[0].organization_id === orgA,
    ownSessionsA,
  );
  const crossSessionsAB = await userRest(
    "GET",
    `media_upload_sessions?organization_id=eq.${enc(orgA)}&select=id,organization_id`,
    adminBToken,
  );
  check(
    "org B admin cannot read org A upload sessions",
    blocked(crossSessionsAB),
    crossSessionsAB,
  );
  // V-06: platform su gets 0 rows from direct media_upload_sessions SELECT,
  // but can read aggregate-only RPC summaries.
  const suSessions = await userRest(
    "GET",
    `media_upload_sessions?organization_id=eq.${enc(orgA)}&select=id,organization_id`,
    suToken,
  );
  check(
    "V-06: platform admin cannot read media_upload_sessions rows directly",
    blocked(suSessions),
    suSessions,
  );
  const suSessionSummary = await userRest(
    "POST",
    "rpc/platform_storage_session_summary",
    suToken,
    { body: { p_organization_id: orgA } },
  );
  const adminSessionSummary = await userRest(
    "POST",
    "rpc/platform_storage_session_summary",
    adminAToken,
    { body: { p_organization_id: orgA } },
  );
  const suFailedSummary = await userRest(
    "POST",
    "rpc/platform_storage_failed_summary",
    suToken,
    { body: { p_limit: 10 } },
  );
  check(
    "V-06: platform_storage_session_summary and failed_summary allow su and deny shop admin",
    suSessionSummary.status === 200 &&
      Array.isArray(suSessionSummary.data) &&
      suSessionSummary.data.length >= 1 &&
      adminSessionSummary.status >= 400 &&
      suFailedSummary.status === 200,
    { suSessionSummary, adminSessionSummary, suFailedSummary },
  );
  // Private document & ID-scan RPCs must never be executable by authenticated callers.
  for (const rpcName of [
    "document_reserve_upload",
    "id_scan_reserve_upload",
    "id_scan_begin_delete",
    "document_begin_delete",
  ]) {
    const denied = await userRest("POST", `rpc/${rpcName}`, adminAToken, { body: {} });
    check(`D11: authenticated cannot call service RPC ${rpcName}`, denied.status >= 400, denied);
  }
  const usageAfterReserve = await serviceRows(
    "organization_storage_usage",
    `organization_id=eq.${enc(orgA)}&select=*`,
  );
  check(
    "reservation adds expected original and thumbnail bytes",
    Number(usageAfterReserve[0].storage_reserved_bytes) === 1200 &&
      Number(usageAfterReserve[0].storage_used_bytes) === 1000,
    usageAfterReserve,
  );
  const reserve1Duplicate = await reserveSql(reserveArgs1);
  const usageAfterDuplicate = await serviceRows(
    "organization_storage_usage",
    `organization_id=eq.${enc(orgA)}&select=*`,
  );
  check(
    "duplicate reserve with the same idempotency key is idempotent",
    reserve1Duplicate.status === 200 &&
      reserve1Duplicate.data?.status === "idempotent" &&
      reserve1Duplicate.data?.session_id === reserve1.data?.session_id &&
      Number(usageAfterDuplicate[0].storage_reserved_bytes) === 1200,
    { reserve1Duplicate, usageAfterDuplicate },
  );
  const finalizeClaim1 = await serviceRest("POST", "rpc/media_begin_finalize", {
    body: { p_session_id: reserve1.data.session_id, p_actor_id: users.adminA.id },
  });
  check(
    "V-03: media_begin_finalize claims finalizing lock",
    finalizeClaim1.status === 200 && finalizeClaim1.data?.status === "claimed" && Boolean(finalizeClaim1.data?.finalizing_token),
    finalizeClaim1,
  );
  const abortLocked = await serviceRest("POST", "rpc/media_fail_upload", {
    body: {
      p_session_id: reserve1.data.session_id,
      p_reason: "race test",
      p_status: "cancelled",
      p_finalizing_token: null,
      p_actor_id: users.adminA.id,
      p_actor_role: "admin",
    },
  });
  check(
    "V-03: abort is blocked while finalizing lock is held",
    abortLocked.status === 200 && abortLocked.data?.status === "finalizing",
    abortLocked,
  );
  const nullTokenFin = await serviceRest("POST", "rpc/media_finalize_upload", {
    body: {
      p_session_id: reserve1.data.session_id,
      p_actual_size_bytes: 900,
      p_actual_thumbnail_size_bytes: 180,
      p_finalizing_token: null,
      p_actor_id: users.adminA.id,
      p_actor_role: "admin",
    },
  });
  check(
    "M2: media_finalize_upload rejects NULL finalizing_token while finalizing",
    nullTokenFin.status === 200 && nullTokenFin.data?.status === "finalizing_token_mismatch",
    nullTokenFin,
  );
  const finalize1 = await serviceRest("POST", "rpc/media_finalize_upload", {
    body: {
      p_session_id: reserve1.data.session_id,
      p_actual_size_bytes: 900,
      p_actual_thumbnail_size_bytes: 180,
      p_finalizing_token: finalizeClaim1.data?.finalizing_token ?? null,
      p_actor_id: users.adminA.id,
      p_actor_role: "admin",
    },
  });
  const usageAfterFinalize = await serviceRows(
    "organization_storage_usage",
    `organization_id=eq.${enc(orgA)}&select=*`,
  );
  check(
    "finalize stores actual sizes, releases the reservation and updates usage",
    finalize1.status === 200 &&
      finalize1.data?.status === "ok" &&
      Number(usageAfterFinalize[0].storage_reserved_bytes) === 0 &&
      Number(usageAfterFinalize[0].storage_used_bytes) === 1000 + 1080,
    { finalize1, usageAfterFinalize },
  );
  const aggregatesShop = await userRest(
    "POST",
    "rpc/platform_storage_aggregates",
    suToken,
    { body: { p_organization_id: orgA } },
  );
  const aggregateA = Array.isArray(aggregatesShop.data)
    ? aggregatesShop.data.filter((row) => row.organization_id === orgA)
    : [];
  const aggregateTotals = aggregateA.reduce(
    (sum, row) => ({
      items: sum.items + Number(row.media_item_count ?? 0),
      original: sum.original + Number(row.original_bytes ?? 0),
      thumb: sum.thumb + Number(row.thumbnail_bytes ?? 0),
      thumbObjects: sum.thumbObjects + Number(row.thumbnail_object_count ?? 0),
    }),
    { items: 0, original: 0, thumb: 0, thumbObjects: 0 },
  );
  check(
    "platform admin aggregates finalized media per category without double counting",
    aggregatesShop.status === 200 &&
      aggregateA.length >= 1 &&
      aggregateTotals.items === 2 &&
      aggregateTotals.original === 1700 &&
      aggregateTotals.thumb === 380 &&
      aggregateTotals.thumbObjects === 2,
    { aggregatesShop, aggregateTotals },
  );
  const aggregatesAll = await userRest(
    "POST",
    "rpc/platform_storage_aggregates",
    suToken,
    { body: {} },
  );
  const aggregateBRows = Array.isArray(aggregatesAll.data)
    ? aggregatesAll.data.filter((row) => row.organization_id === orgB)
    : [];
  check(
    "platform admin aggregates all shops when no org filter is given",
    aggregatesAll.status === 200 &&
      aggregateBRows.length >= 1 &&
      aggregateBRows.reduce((n, row) => n + Number(row.original_bytes ?? 0), 0) === 500 &&
      aggregateBRows.reduce((n, row) => n + Number(row.thumbnail_bytes ?? 0), 0) === 0,
    aggregatesAll,
  );
  const aggregatesDenied = await userRest(
    "POST",
    "rpc/platform_storage_aggregates",
    adminAToken,
    { body: { p_organization_id: orgA } },
  );
  check(
    "shop admin cannot call platform_storage_aggregates",
    aggregatesDenied.status >= 400,
    aggregatesDenied,
  );

  // Exact quota boundary: fill the remaining 7920 bytes exactly, then reject
  // one more byte.
  const reserveExact = await reserveSql({
    ...newReserveArgs(),
    p_expected_size_bytes: 7000,
    p_expected_thumbnail_size_bytes: 920,
  });
  const exactNullToken = await serviceRest("POST", "rpc/media_finalize_upload", {
    body: {
      p_session_id: reserveExact.data.session_id,
      p_actual_size_bytes: 7000,
      p_actual_thumbnail_size_bytes: 920,
      p_finalizing_token: null,
      p_actor_id: users.adminA.id,
      p_actor_role: "admin",
    },
  });
  check(
    "M2: media_finalize_upload rejects NULL token on pending session",
    exactNullToken.status === 200 && exactNullToken.data?.status === "invalid_state",
    exactNullToken,
  );
  const exactClaim = await serviceRest("POST", "rpc/media_begin_finalize", {
    body: { p_session_id: reserveExact.data.session_id, p_actor_id: users.adminA.id },
  });
  const finalizeExact = await serviceRest("POST", "rpc/media_finalize_upload", {
    body: {
      p_session_id: reserveExact.data.session_id,
      p_actual_size_bytes: 7000,
      p_actual_thumbnail_size_bytes: 920,
      p_finalizing_token: exactClaim.data?.finalizing_token ?? null,
      p_actor_id: users.adminA.id,
      p_actor_role: "admin",
    },
  });
  const usageAtExactQuota = await serviceRows(
    "organization_storage_usage",
    `organization_id=eq.${enc(orgA)}&select=*`,
  );
  check(
    "upload that exactly fills the 10000 byte quota is accepted",
    reserveExact.data?.status === "ok" &&
      finalizeExact.data?.status === "ok" &&
      Number(usageAtExactQuota[0].storage_used_bytes) === 10000 &&
      Number(usageAtExactQuota[0].storage_reserved_bytes) === 0,
    { reserveExact, finalizeExact, usageAtExactQuota },
  );
  const overQuota = await reserveSql({
    ...newReserveArgs(),
    p_expected_size_bytes: 1,
    p_expected_thumbnail_size_bytes: 0,
  });
  check(
    "upload one byte over the quota is rejected",
    overQuota.status === 200 && overQuota.data?.status === "quota_exceeded",
    overQuota,
  );

  // Free the exact-boundary media row and check quota release + cross-org delete.
  const exactMediaId = reserveExact.data.media_id;
  const crossOrgDelete = await serviceRest("POST", "rpc/media_delete_record", {
    body: {
      p_media_id: exactMediaId,
      p_organization_id: orgB,
      p_actor_id: users.adminB.id,
      p_actor_role: "admin",
    },
  });
  check(
    "media_delete_record refuses to delete another org's media",
    crossOrgDelete.status === 200 && crossOrgDelete.data?.status === "not_found",
    crossOrgDelete,
  );
  const deleteExact = await serviceRest("POST", "rpc/media_delete_record", {
    body: {
      p_media_id: exactMediaId,
      p_organization_id: orgA,
      p_actor_id: users.adminA.id,
      p_actor_role: "admin",
    },
  });
  const usageAfterDelete = await serviceRows(
    "organization_storage_usage",
    `organization_id=eq.${enc(orgA)}&select=*`,
  );
  check(
    "permanent delete releases the media's storage bytes",
    deleteExact.status === 200 &&
      deleteExact.data?.status === "ok" &&
      Number(usageAfterDelete[0].storage_used_bytes) === 2080,
    { deleteExact, usageAfterDelete },
  );

  // Concurrent reservations cannot exceed the quota: 2080 used, 7920 free.
  const reserveA = await reserveSql({
    ...newReserveArgs(),
    p_expected_size_bytes: 4000,
    p_expected_thumbnail_size_bytes: 1000,
  });
  const reserveB = await reserveSql({
    ...newReserveArgs(),
    p_expected_size_bytes: 3000,
    p_expected_thumbnail_size_bytes: 1000,
  });
  check(
    "second concurrent reservation cannot exceed the remaining quota",
    reserveA.data?.status === "ok" &&
      reserveA.data?.media_id !== reserveB.data?.media_id &&
      reserveB.data?.status === "quota_exceeded",
    { reserveA, reserveB },
  );
  const failReserveA = await serviceRest("POST", "rpc/media_fail_upload", {
    body: {
      p_session_id: reserveA.data.session_id,
      p_reason: "security test cancel",
      p_status: "cancelled",
      p_finalizing_token: null,
      p_actor_id: users.adminA.id,
      p_actor_role: "admin",
    },
  });
  const usageAfterFail = await serviceRows(
    "organization_storage_usage",
    `organization_id=eq.${enc(orgA)}&select=*`,
  );
  check(
    "failed upload releases the full reservation (original + thumbnail)",
    failReserveA.status === 200 &&
      failReserveA.data?.status === "ok" &&
      Number(usageAfterFail[0].storage_reserved_bytes) === 0 &&
      Number(usageAfterFail[0].storage_used_bytes) === 2080,
    { failReserveA, usageAfterFail },
  );

  // Uploads can be disabled per shop by a platform admin.
  const disableB = await userRest(
    "POST",
    "rpc/platform_set_organization_uploads_disabled",
    suToken,
    { body: { p_org_id: orgB, p_disabled: true } },
  );
  check(
    "platform admin can disable uploads for a shop",
    disableB.status === 200 && disableB.data?.uploads_disabled === true,
    disableB,
  );
  const reserveDisabled = await reserveSql({
    ...newReserveArgs(orgB),
    p_organization_id: orgB,
    p_user_id: users.adminB.id,
    p_provider_id: providerB,
  });
  check(
    "uploads are rejected while uploads are disabled",
    reserveDisabled.status === 200 &&
      reserveDisabled.data?.status === "uploads_disabled",
    reserveDisabled,
  );
  const enableB = await userRest(
    "POST",
    "rpc/platform_set_organization_uploads_disabled",
    suToken,
    { body: { p_org_id: orgB, p_disabled: false } },
  );
  check(
    "platform admin can re-enable uploads for a shop",
    enableB.status === 200 && enableB.data?.uploads_disabled === false,
    enableB,
  );

  // Reconciliation repairs drifted usage from the media_objects table.
  await serviceRest(
    "PATCH",
    `organization_storage_usage?organization_id=eq.${enc(orgB)}`,
    {
      body: { storage_used_bytes: 999999, storage_reserved_bytes: 555 },
      prefer: "return=minimal",
    },
  );
  const reconcileB = await serviceRest("POST", "rpc/media_reconcile_usage", {
    body: { p_organization_id: orgB },
  });
  const usageBAfter = await serviceRows(
    "organization_storage_usage",
    `organization_id=eq.${enc(orgB)}&select=*`,
  );
  check(
    "media_reconcile_usage rebuilds used bytes from stored objects",
    reconcileB.status === 200 &&
      reconcileB.data?.status === "ok" &&
      Number(usageBAfter[0].storage_used_bytes) === 500 &&
      Number(usageBAfter[0].storage_reserved_bytes) === 0 &&
      usageBAfter[0].last_reconciled_at !== null,
    { reconcileB, usageBAfter },
  );

  // The active shop limit is enforced by the database trigger.
  await serviceRest("PATCH", "platform_settings?id=eq.1", {
    body: { max_active_shops: 1 },
    prefer: "return=minimal",
  });
  const overLimitOrg = await serviceRest("POST", "organizations", {
    body: { id: `${tag}-over-limit`, name: "Over Limit" },
    prefer: "return=representation",
  });
  check(
    "organizations trigger blocks a new shop when the active shop limit is reached",
    overLimitOrg.status >= 400,
    overLimitOrg,
  );
  await serviceRest("PATCH", "platform_settings?id=eq.1", {
    body: { max_active_shops: 50 },
    prefer: "return=minimal",
  });

  // -------------------------------------------------------------------------
  // Migrations 41 & 42: core table RLS, composite FKs, trigger privileges,
  // integration_settings admin-only SELECT, and disconnect-integration check.
  // -------------------------------------------------------------------------
  const m41ClientAId = crypto.randomUUID();
  const m41ClientBId = crypto.randomUUID();
  const m41ApptAId = crypto.randomUUID();
  const m41CommAId = crypto.randomUUID();

  const insClientA = await userRest("POST", "clients", users.artistA.token, {
    body: { id: m41ClientAId, org_id: orgA, first_name: "Ada", last_name: "Test" },
    prefer: "return=representation",
  });
  check(
    "M41: artistA can INSERT client into own org (trigger executes with revoked EXECUTE)",
    [200, 201].includes(insClientA.status),
    insClientA,
  );
  const insClientB = await insertService("clients", {
    id: m41ClientBId,
    org_id: orgB,
    first_name: "Bea",
    last_name: "Other",
  });
  check("M41: service seeds orgB client", Boolean(insClientB));

  const crossOrgApptFk = await userRest("POST", "appointments", users.adminA.token, {
    body: { org_id: orgA, client_id: m41ClientBId, title: "Cross-org FK attempt" },
    prefer: "return=representation",
  });
  check("M41: composite FK blocks orgA appointment referencing orgB client", crossOrgApptFk.status >= 400, crossOrgApptFk);

  const insApptA = await userRest("POST", "appointments", users.artistA.token, {
    body: { id: m41ApptAId, org_id: orgA, client_id: m41ClientAId, title: "Own-org Appt" },
    prefer: "return=representation",
  });
  check(
    "M41: artistA can INSERT own-org appointment (trigger executes with revoked EXECUTE)",
    [200, 201].includes(insApptA.status),
    insApptA,
  );

  const insCommA = await userRest("POST", "communications", users.artistA.token, {
    body: {
      id: m41CommAId,
      org_id: orgA,
      client_id: m41ClientAId,
      type: "Email",
      direction: "OUTBOUND",
      content: "Test confirmation",
      status: "PENDING",
    },
    prefer: "return=representation",
  });
  check(
    "M41: artistA can INSERT pending outbound email communication (trigger executes)",
    [200, 201].includes(insCommA.status),
    insCommA,
  );

  // Cross-org isolation and su denial across clients, appointments, communications.
  for (const [tbl, ownId, otherOrg] of [
    ["clients", m41ClientAId, orgB],
    ["appointments", m41ApptAId, orgB],
    ["communications", m41CommAId, orgB],
  ]) {
    const adminBOther = await userRest("GET", `${tbl}?id=eq.${enc(ownId)}&select=id`, users.adminB.token);
    const suRead = await userRest("GET", `${tbl}?id=eq.${enc(ownId)}&select=id`, users.su.token);
    const softDel = await userRest("PATCH", `${tbl}?id=eq.${enc(ownId)}`, users.adminA.token, {
      body: { is_deleted: true },
      prefer: "return=representation",
    });
    const hardDel = await userRest("DELETE", `${tbl}?id=eq.${enc(ownId)}`, users.adminA.token);
    const crossIns = await userRest("POST", tbl, users.adminA.token, {
      body: { org_id: otherOrg },
      prefer: "return=representation",
    });
    check(`M41: adminB sees 0 rows for orgA ${tbl}`, adminBOther.status === 200 && adminBOther.data.length === 0, adminBOther);
    check(`M41: platform su sees 0 rows for orgA ${tbl}`, suRead.status === 200 && suRead.data.length === 0, suRead);
    check(`M41: adminA can soft-delete own-org ${tbl}`, softDel.status === 200 && softDel.data?.[0]?.is_deleted === true, softDel);
    check(`M41: adminA hard DELETE denied on ${tbl}`, hardDel.status >= 400, hardDel);
    check(`M41: adminA cross-org INSERT denied on ${tbl}`, crossIns.status >= 400, crossIns);
  }

  // Migration 42: integration_settings + disconnect-integration Edge Function.
  await insertService("integration_settings", {
    org_id: orgA,
    type: "smtp",
    smtp_connected: true,
    smtp_host: "smtp.example.com",
    smtp_port: 587,
    smtp_user: "shop-a@example.com",
  });
  await insertService("integration_settings", {
    org_id: orgB,
    type: "smtp",
    smtp_connected: true,
    smtp_host: "smtp.example.com",
    smtp_port: 587,
    smtp_user: "shop-b@example.com",
  });
  const intAdminA = await userRest("GET", "integration_settings?select=org_id,type,smtp_connected", users.adminA.token);
  const intArtistA = await userRest("GET", "integration_settings?select=org_id", users.artistA.token);
  const intSu = await userRest("GET", "integration_settings?select=org_id", users.su.token);
  const intAdminAWrite = await userRest("PATCH", `integration_settings?org_id=eq.${enc(orgA)}`, users.adminA.token, {
    body: { type: null },
  });
  check(
    "M42: adminA reads only own org integration_settings",
    intAdminA.status === 200 && intAdminA.data.length === 1 && intAdminA.data[0].org_id === orgA,
    intAdminA,
  );
  check("M42: artistA sees 0 integration_settings rows", intArtistA.status === 200 && intArtistA.data.length === 0, intArtistA);
  check("M42: platform su sees 0 integration_settings rows", intSu.status === 200 && intSu.data.length === 0, intSu);
  check("M42: adminA cannot PATCH integration_settings directly", intAdminAWrite.status >= 400, intAdminAWrite);

  const discRes = await httpJson(fnUrl("disconnect-integration"), {
    method: "POST",
    headers: { apikey: ANON_KEY, Authorization: `Bearer ${users.adminA.token}` },
    body: { orgId: orgA },
  });
  const intAfterDisc = await serviceRows("integration_settings", `org_id=eq.${enc(orgA)}&select=type,smtp_connected,google_connected`);
  check(
    "M42: disconnect-integration succeeds without smtp_password column",
    discRes.status === 200 && discRes.data?.success === true && intAfterDisc[0]?.type === null && intAfterDisc[0]?.smtp_connected === false,
    { discRes, intAfterDisc },
  );

  // Anonymous access stays blocked after the functions ran.
  for (const table of [
    "organizations",
    "settings",
    "clients",
    "appointments",
    "communications",
    "integration_settings",
    "integration_secrets",
    "users",
    "requests",
    "crash_reports",
    "crash_alert_state",
    "platform_settings",
    "storage_providers",
    "organization_storage_usage",
    "media_objects",
    "media_upload_sessions",
    "storage_audit_logs",
    "client_documents",
    "document_upload_sessions",
    "document_audit_logs",
    "client_id_scans",
    "id_scan_upload_sessions",
    "id_scan_audit_logs",
  ]) {
    const response = await anonRest("GET", `${table}?select=*`);
    check(
      `anon still gets no ${table} rows after functions ran`,
      blocked(response),
      response,
    );
  }
  const anonOrg2 = `${tag}-anon-org-2`;
  createdOrgIds.add(anonOrg2);
  const anonInsertAfter = await anonRest("POST", "organizations", {
    body: { id: anonOrg2, name: "Anon 2" },
    prefer: "return=representation",
  });
  check(
    "anon insert still blocked after functions ran",
    anonInsertAfter.status >= 400,
    anonInsertAfter,
  );

  console.log(`\nAll ${passed} Supabase security checks passed.`);
}

main()
  .catch((error) => {
    console.error(`\n${error.message || error}`);
    process.exitCode = 1;
  })
  .finally(async () => {
    await cleanup();
  });
