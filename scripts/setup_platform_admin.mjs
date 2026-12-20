#!/usr/bin/env node

// Safe setup step for the main platform admin.
//
//   SUPABASE_URL=... SUPABASE_SERVICE_ROLE_KEY=... npm run setup:platform-admin
//
// The account admin.ink.steel@gmail.com must exist in Supabase Auth first.
// When it does not exist, this step changes nothing and exits with a message.
// When it exists, its profile gets role su (no shop organization for a new
// profile). Running the step again is safe and keeps the same result.

const PLATFORM_ADMIN_EMAIL = "admin.ink.steel@gmail.com";
const SUPABASE_URL = (
  process.env.SUPABASE_URL ||
  process.env.SUPABASE_TEST_URL ||
  ""
).replace(/\/+$/, "");
const SERVICE_KEY =
  process.env.SUPABASE_SERVICE_ROLE_KEY ||
  process.env.SUPABASE_TEST_SERVICE_ROLE_KEY ||
  "";

function fail(message) {
  console.error(message);
  process.exit(1);
}

if (!SUPABASE_URL || !SERVICE_KEY) {
  fail("Config error: set SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY.");
}

const headers = { apikey: SERVICE_KEY, "Content-Type": "application/json" };
if (SERVICE_KEY.split(".").length === 3) {
  headers.Authorization = `Bearer ${SERVICE_KEY}`;
}

let response;
let text;
try {
  response = await fetch(`${SUPABASE_URL}/rest/v1/rpc/promote_platform_admin`, {
    method: "POST",
    headers,
    body: JSON.stringify({ p_email: PLATFORM_ADMIN_EMAIL }),
  });
  text = await response.text();
} catch (error) {
  fail(`Network error: ${error.message}`);
}

let data = null;
if (text) {
  try {
    data = JSON.parse(text);
  } catch {
    data = text;
  }
}

if (!response.ok) {
  const detail = typeof data === "string" ? data : JSON.stringify(data);
  fail(`Setup failed: ${response.status} ${detail}`);
}

if (data === true) {
  console.log(`${PLATFORM_ADMIN_EMAIL} has platform admin access (role su).`);
} else {
  fail(
    `No auth account exists for ${PLATFORM_ADMIN_EMAIL}. ` +
      "Create it in Supabase Auth first, then run this step again.",
  );
}
