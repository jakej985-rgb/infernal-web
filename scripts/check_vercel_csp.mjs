import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const ROOT_DIR = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const configPath = process.argv[2] || path.join(ROOT_DIR, "vercel.json");

const PROD_BROKER_HOST = "infernal-r2-signing-broker-prod.jakej985.workers.dev";
const STAGING_BROKER_HOST = "infernal-r2-signing-broker-staging.jakej985.workers.dev";
const PREVIEW_ONLY_HOSTS = [
  "infernal-web-git-nightly-m3tal-creates.vercel.app",
  "infernal-web-git-rc-m3tal-creates.vercel.app",
];
const PRODUCTION_AND_UNTRUSTED_HOSTS = [
  "www.inkandsteel.xyz",
  "inkandsteel.xyz",
  "infernal-web.vercel.app",
  "infernal-web-m3tal-creates.vercel.app",
  "infernal-web-git-main-m3tal-creates.vercel.app",
  "infernal-6b5xdpigz-m3tal-creates.vercel.app",
  "evil.example.com",
  "infernal-web-git-rc-m3tal-creates.vercel.app.evil.com",
  "evil-infernal-web-git-rc-m3tal-creates.vercel.app",
  "infernal-web-git-nightly-m3tal-creates.vercel.app.evil.com",
];
const REQUIRED_NON_CSP_HEADERS = [
  "X-Frame-Options",
  "X-Content-Type-Options",
  "Referrer-Policy",
  "Permissions-Policy",
];
const REQUIRED_DIRECTIVES = {
  "default-src": "'self'",
  "object-src": "'none'",
  "base-uri": "'self'",
  "form-action": "'self'",
  "frame-ancestors": "'none'",
};

function matchesConditions(rule, host) {
  for (const cond of rule.has || []) {
    if (cond.type !== "host") return false;
    if (cond.value === undefined) continue;
    const re = new RegExp(cond.value);
    if (!re.test(host)) return false;
  }
  for (const cond of rule.missing || []) {
    if (cond.type !== "host") continue;
    if (cond.value === undefined) return false;
    const re = new RegExp(cond.value);
    if (re.test(host)) return false;
  }
  return true;
}

function parseDirectives(csp) {
  const map = new Map();
  for (const raw of csp.split(";")) {
    const part = raw.trim();
    if (!part) continue;
    const [name, ...values] = part.split(/\s+/);
    map.set(name, values.join(" "));
  }
  return map;
}

function checkDirectives(errors, label, csp, expectStagingBroker) {
  if (!csp) {
    errors.push(`${label}: empty Content-Security-Policy`);
    return;
  }
  const directives = parseDirectives(csp);
  for (const [name, expected] of Object.entries(REQUIRED_DIRECTIVES)) {
    if (directives.get(name) !== expected) {
      errors.push(`${label}: directive ${name} must be "${expected}", got "${directives.get(name) ?? ""}"`);
    }
  }
  for (const [name, value] of directives.entries()) {
    for (const token of value.split(/\s+/).filter(Boolean)) {
      if (token === "*" || token === "https:" || token === "http:" || token === "data:*" || token === "wss:") {
        errors.push(`${label}: wildcard source "${token}" is not allowed in ${name}`);
      }
      if (/^https?:\/\/\*$/.test(token)) {
        errors.push(`${label}: wildcard host "${token}" is not allowed in ${name}`);
      }
    }
  }
  const connectSrc = (directives.get("connect-src") || "").split(/\s+/);
  if (!connectSrc.includes("blob:")) {
    errors.push(`${label}: connect-src must include blob: for Flutter Web media uploads`);
  }
  if (!expectStagingBroker) {
    if (csp.toLowerCase().includes("staging") || csp.includes(STAGING_BROKER_HOST)) {
      errors.push(`${label}: production/default CSP must not reference the staging broker`);
    }
    for (const dir of ["img-src", "connect-src"]) {
      const value = directives.get(dir) || "";
      if (!value.includes(`https://${PROD_BROKER_HOST}`)) {
        errors.push(`${label}: production/default CSP missing https://${PROD_BROKER_HOST} in ${dir}`);
      }
    }
  }
  if (expectStagingBroker) {
    if (csp.includes(PROD_BROKER_HOST)) {
      errors.push(`${label}: preview CSP must not reference the production broker`);
    }
    for (const dir of ["img-src", "connect-src"]) {
      const value = directives.get(dir) || "";
      if (!value.includes(`https://${STAGING_BROKER_HOST}`)) {
        errors.push(`${label}: preview CSP missing https://${STAGING_BROKER_HOST} in ${dir}`);
      }
    }
  }
}

const config = JSON.parse(fs.readFileSync(configPath, "utf8"));
const errors = [];
const rules = Array.isArray(config.headers) ? config.headers : [];

if (rules.length === 0) {
  errors.push("vercel.json has no headers rules");
}

for (const rule of rules) {
  for (const cond of [...(rule.has || []), ...(rule.missing || [])]) {
    if (cond.type === "host" && typeof cond.value === "string") {
      if (!cond.value.startsWith("^") || !cond.value.endsWith("$")) {
        errors.push(`host condition regex must be anchored with ^ and $: ${cond.value}`);
      }
      try {
        new RegExp(cond.value);
      } catch (err) {
        errors.push(`invalid host regex "${cond.value}": ${err.message}`);
      }
    }
  }
}

const cspByHost = new Map();
for (const host of [...PRODUCTION_AND_UNTRUSTED_HOSTS, ...PREVIEW_ONLY_HOSTS]) {
  const matchedHeaders = new Map();
  const matchedCsp = [];
  for (const rule of rules) {
    if (rule.source !== "/(.*)") continue;
    if (!matchesConditions(rule, host)) continue;
    for (const header of rule.headers || []) {
      matchedHeaders.set(header.key, header.value);
      if (header.key.toLowerCase() === "content-security-policy") {
        matchedCsp.push(header.value);
      }
    }
  }
  for (const key of REQUIRED_NON_CSP_HEADERS) {
    if (!matchedHeaders.has(key)) {
      errors.push(`${host}: missing required header ${key}`);
    }
  }
  if (matchedCsp.length !== 1) {
    errors.push(`${host}: expected exactly 1 matching CSP rule, got ${matchedCsp.length}`);
    continue;
  }
  const isPreview = PREVIEW_ONLY_HOSTS.includes(host);
  checkDirectives(errors, host, matchedCsp[0], isPreview);
  cspByHost.set(host, matchedCsp[0]);
}

// Verify preview and production CSP differ ONLY by staging vs production broker origin in img-src and connect-src.
const prodCsp = cspByHost.get("www.inkandsteel.xyz");
const previewCsp = cspByHost.get(PREVIEW_ONLY_HOSTS[0]);
if (prodCsp && previewCsp) {
  const prodDirs = parseDirectives(prodCsp);
  const prevDirs = parseDirectives(previewCsp);
  const allNames = new Set([...prodDirs.keys(), ...prevDirs.keys()]);
  for (const name of allNames) {
    const pVal = prodDirs.get(name) || "";
    const rVal = prevDirs.get(name) || "";
    if (name === "img-src" || name === "connect-src") {
      const pNorm = pVal.replace(`https://${PROD_BROKER_HOST}`, "").replace(/\s+/g, " ").trim();
      const rNorm = rVal.replace(`https://${STAGING_BROKER_HOST}`, "").replace(/\s+/g, " ").trim();
      if (rNorm !== pNorm) {
        errors.push(`directive ${name} differs between preview and production beyond the broker origin`);
      }
    } else if (pVal !== rVal) {
      errors.push(`directive ${name} differs between preview and production`);
    }
  }
}

if (errors.length > 0) {
  console.error("FAIL vercel.json CSP check:\n- " + errors.join("\n- "));
  process.exit(1);
}

console.log(`PASS vercel.json CSP check (${PRODUCTION_AND_UNTRUSTED_HOSTS.length} prod/default hosts clean; ${PREVIEW_ONLY_HOSTS.length} preview hosts scoped)`);
