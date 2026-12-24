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
const LOOPBACK_TARGETS = [
  "localhost",
  "127.0.0.1",
  "[::1]",
  "[0:0:0:0:0:0:0:1]",
  "[::ffff:7f00:1]",
];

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

function extractQuotedStrings(text) {
  const values = [];
  let quote = null;
  let current = "";
  for (let i = 0; i < text.length; i += 1) {
    const char = text[i];
    if (quote) {
      if (char === "\\" && quote === '"' && i + 1 < text.length) {
        current += text[i + 1];
        i += 1;
      } else if (char === quote) {
        values.push(current);
        quote = null;
        current = "";
      } else {
        current += char;
      }
    } else if (char === '"' || char === "'") {
      quote = char;
      current = "";
    }
  }
  return values;
}

function readRedirectPatterns(source) {
  const lines = source
    .split("\n")
    .map((line) => (line.endsWith("\r") ? line.slice(0, -1) : line))
    .map(stripTomlComment);
  const start = lines.findIndex((line) => {
    const trimmed = line.trim();
    if (!trimmed.startsWith("additional_redirect_urls")) return false;
    const equals = trimmed.indexOf("=");
    if (equals === -1) return false;
    return trimmed.slice(equals + 1).trimStart().startsWith("[");
  });
  if (start === -1) {
    throw new Error("Could not find auth.additional_redirect_urls in config.");
  }
  let body = "";
  let started = false;
  let closed = false;
  let quote = null;
  for (let i = start; i < lines.length && !closed; i += 1) {
    const line = lines[i];
    const offset = started ? 0 : line.indexOf("[") + 1;
    started = true;
    for (let j = offset; j < line.length; j += 1) {
      const char = line[j];
      if (quote) {
        body += char;
        if (char === "\\" && quote === '"' && j + 1 < line.length) {
          body += line[j + 1];
          j += 1;
        } else if (char === quote) {
          quote = null;
        }
      } else if (char === '"' || char === "'") {
        quote = char;
        body += char;
      } else if (char === "]") {
        closed = true;
        break;
      } else {
        body += char;
      }
    }
    if (!closed) body += "\n";
  }
  if (!closed) {
    throw new Error("auth.additional_redirect_urls is not closed with ].");
  }
  return extractQuotedStrings(body);
}

function escapeRegExp(text) {
  let result = "";
  for (const char of text) {
    if (".+?^${}()|[]\\".includes(char)) result += "\\";
    result += char;
  }
  return result;
}

function wildcardPatternMatches(pattern, candidate) {
  if (!pattern.includes("*")) return pattern === candidate;
  const body = pattern.split("*").map(escapeRegExp).join(".*");
  return new RegExp(`^${body}$`).test(candidate);
}

function normalizeIPv6Host(host) {
  if (!host.startsWith("[") || !host.endsWith("]") || host.includes("*")) {
    return host;
  }
  try {
    return new URL(`http://${host}/`).hostname;
  } catch {
    return host;
  }
}

function isWildcardLoopbackRedirect(pattern) {
  const value = pattern.trim().toLowerCase();
  const schemeEnd = value.indexOf("://");
  if (schemeEnd === -1) return false;
  const rest = value.slice(schemeEnd + 3);
  let authorityEnd = rest.length;
  for (const separator of ["/", "?", "#"]) {
    const index = rest.indexOf(separator);
    if (index !== -1 && index < authorityEnd) authorityEnd = index;
  }
  const authority = rest.slice(0, authorityEnd);
  const hostPort = authority.split("@").pop();
  let host;
  if (hostPort.startsWith("[")) {
    const bracket = hostPort.indexOf("]");
    host = bracket === -1 ? hostPort : hostPort.slice(0, bracket + 1);
  } else {
    host = hostPort.split(":")[0];
  }
  const normalizedHost = normalizeIPv6Host(host);
  const wildcardBracketIPv6 = host.startsWith("[") && host.includes("*");
  const hostCanMatchLoopback =
    wildcardBracketIPv6 ||
    normalizedHost.endsWith(".localhost") ||
    LOOPBACK_TARGETS.some((target) =>
      wildcardPatternMatches(normalizedHost, target),
    );
  return hostCanMatchLoopback && hostPort.includes("*");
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
    `Wildcard localhost or loopback redirect entries are not allowed: ${wildcardEntries.join(", ")}`,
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
