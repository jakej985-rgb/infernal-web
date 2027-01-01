#!/usr/bin/env node
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

// Functions explicitly documented as verify_jwt = false in supabase/config.toml.
// Each must enforce its own authentication (internal secret, HMAC state, or public validation).
export const ALLOWED_VERIFY_JWT_FALSE = new Set([
  "submit-shop-request",
  "claim-shop-request",
  "report-crash",
  "broker-audit-writer",
  "send-email",
  "sync-appointment",
  "sync-contact",
  "auth-google",
  "portfolio-oauth",
  "purge-deleted-shops",
  "submit-spot-inquiry",
  "calendar-ics-feed",
]);

export function parseFunctionConfigs(tomlText) {
  const configs = new Map();
  let current = null;
  for (const rawLine of tomlText.split(/\r?\n/)) {
    const line = rawLine.replace(/#.*$/, "").trim();
    if (!line) continue;
    const sectionMatch = line.match(/^\[functions\.([A-Za-z0-9_-]+)\]$/);
    if (sectionMatch) {
      current = sectionMatch[1];
      if (!configs.has(current)) configs.set(current, {});
      continue;
    }
    if (line.startsWith("[")) {
      current = null;
      continue;
    }
    if (current) {
      const kv = line.match(/^verify_jwt\s*=\s*(true|false)$/);
      if (kv) {
        configs.get(current).verify_jwt = kv[1] === "true";
      }
    }
  }
  return configs;
}

export function validateEdgeFunctionConfig({
  functionDirs,
  tomlText,
  allowedVerifyJwtFalse = ALLOWED_VERIFY_JWT_FALSE,
}) {
  const errors = [];
  const configs = parseFunctionConfigs(tomlText);
  const deployable = functionDirs
    .filter((name) => name !== "shared" && !name.startsWith("."))
    .sort();

  for (const name of deployable) {
    if (!configs.has(name)) {
      errors.push(`Missing [functions.${name}] entry in supabase/config.toml.`);
      continue;
    }
    const cfg = configs.get(name);
    if (typeof cfg.verify_jwt !== "boolean") {
      errors.push(`Missing explicit boolean verify_jwt in [functions.${name}].`);
      continue;
    }
    if (cfg.verify_jwt === false && !allowedVerifyJwtFalse.has(name)) {
      errors.push(
        `[functions.${name}] sets verify_jwt = false without being in ALLOWED_VERIFY_JWT_FALSE.`,
      );
    }
    if (cfg.verify_jwt === true && allowedVerifyJwtFalse.has(name)) {
      errors.push(
        `[functions.${name}] sets verify_jwt = true but is listed in ALLOWED_VERIFY_JWT_FALSE.`,
      );
    }
  }

  for (const name of configs.keys()) {
    if (!deployable.includes(name)) {
      errors.push(
        `[functions.${name}] in supabase/config.toml has no matching directory under supabase/functions/.`,
      );
    }
  }

  return { ok: errors.length === 0, errors, count: deployable.length };
}

function main() {
  const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
  const functionsRoot = path.join(root, "supabase", "functions");
  const configPath = path.join(root, "supabase", "config.toml");

  const functionDirs = fs
    .readdirSync(functionsRoot, { withFileTypes: true })
    .filter((entry) => entry.isDirectory())
    .map((entry) => entry.name);
  const tomlText = fs.readFileSync(configPath, "utf8");

  const result = validateEdgeFunctionConfig({ functionDirs, tomlText });
  if (!result.ok) {
    for (const err of result.errors) {
      console.error(`FAIL ${err}`);
    }
    process.exit(1);
  }
  console.log(
    `PASS Edge Function config check (${result.count} functions registered, verify_jwt rules verified).`,
  );
}

if (import.meta.url === `file://${process.argv[1]}`) {
  main();
}
