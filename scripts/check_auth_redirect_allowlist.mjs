// Block wildcard localhost redirect entries in supabase/config.toml.
//
// The local password-reset E2E test uses http://localhost:3000. Wildcard
// localhost ports would widen the hosted Auth redirect allowlist, so keep the
// fixed port entry and reject any wildcard loopback authority.

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const ROOT_DIR = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const configPath = process.argv[2]
  ? path.resolve(process.argv[2])
  : path.join(ROOT_DIR, "supabase/config.toml");
const REQUIRED_LOCAL_REDIRECT = "http://localhost:3000/**";

function stripTomlComment(line) {
  let quote = null;
  for (let i = 0; i < line.length; i += 1) {
    const char = line[i];
    if (quote) {
      if (char === "\\" && quote === '"') {
        i += 1;
      } else if (char === quote) {
        quote = null;
      }
    } else if (char === '"' || char === "'") {
      quote = char;
    } else if (char === "#") {
      return line.slice(0, i);
    }
  }
  return line;
}

function readRedirectPatterns(source) {
  const lines = source.split(/\r?\n/).map(stripTomlComment);
  const start = lines.findIndex((line) =>
    /^\s*additional_redirect_urls\s*=\s*\[/.test(line),
  );
  if (start === -1) {
    throw new Error("Could not find auth.additional_redirect_urls in config.");
  }
  const body = [];
  let started = false;
  let closed = false;
  for (let i = start; i < lines.length; i += 1) {
    const line = lines[i];
    let segment = line;
    if (!started) {
      segment = line.slice(line.indexOf("[") + 1);
      started = true;
    }
    const end = segment.indexOf("]");
    if (end !== -1) {
      body.push(segment.slice(0, end));
      closed = true;
      break;
    }
    body.push(segment);
  }
  if (!closed) {
    throw new Error("auth.additional_redirect_urls is not closed with ].");
  }
  return [...body.join("\n").matchAll(/["']([^"']+)["']/g)].map(
    (match) => match[1],
  );
}

function isWildcardLoopbackRedirect(pattern) {
  const value = pattern.trim().toLowerCase();
  const schemeEnd = value.indexOf("://");
  if (schemeEnd === -1) return false;
  const authority = value.slice(schemeEnd + 3).split(/[/?#]/, 1)[0];
  const hostPort = authority.split("@").pop();
  const host = hostPort.startsWith("[")
    ? hostPort.slice(0, hostPort.indexOf("]") + 1)
    : hostPort.split(":")[0];
  const isLoopbackHost =
    host === "localhost" ||
    host === "127.0.0.1" ||
    host === "[::1]" ||
    host.endsWith(".localhost");
  return isLoopbackHost && hostPort.includes("*");
}

let patterns;
try {
  patterns = readRedirectPatterns(fs.readFileSync(configPath, "utf8"));
} catch (error) {
  console.error(`FAIL: ${error.message} (${configPath})`);
  process.exit(1);
}

const wildcardEntries = patterns.filter(isWildcardLoopbackRedirect);
const errors = [];
if (wildcardEntries.length > 0) {
  errors.push(
    `Wildcard localhost redirect entries are not allowed: ${wildcardEntries.join(", ")}`,
  );
}
if (!patterns.includes(REQUIRED_LOCAL_REDIRECT)) {
  errors.push(`Missing fixed local redirect entry: ${REQUIRED_LOCAL_REDIRECT}`);
}

if (errors.length > 0) {
  for (const error of errors) console.error(`FAIL: ${error}`);
  process.exit(1);
}

console.log(
  `PASS Auth redirect allowlist has no wildcard localhost entries and includes ${REQUIRED_LOCAL_REDIRECT}.`,
);
