#!/usr/bin/env node
// Read-only, non-deploying preflight validator for the V-12 R2 signing broker
// staging deployment package. Never prints secret values, never calls Wrangler
// deploy, and never touches the network or Cloudflare/Supabase APIs.

import fs from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const REQUIRED_R2_BINDINGS = ["BUCKET_MEDIA", "BUCKET_DOCS", "BUCKET_ID_SCANS"];
const REQUIRED_SECRETS = [
  "BROKER_HMAC_KEYS_JSON",
  "CAPABILITY_SIGNING_SECRET",
  "ALLOWED_ORIGINS",
];
const VALID_STORAGE_CLASSES = new Set(["portfolio", "private_media", "private_document", "id_scan"]);
const VALID_BROKER_OPS = new Set([
  "presign_put",
  "presign_get",
  "head",
  "read_range",
  "copy",
  "delete",
  "list_prefix",
]);
const FORBIDDEN_PROD_PATTERNS = [
  /nmrnbwnyivxktbjukspu/i,
  /\binkandsteel\.xyz\b/i,
  /\bprod(?:uction)?\b/i,
];
const FORBIDDEN_STATIC_R2_KEY_PATTERN =
  /\b(?:R2_ACCESS_KEY_ID|R2_SECRET_ACCESS_KEY|R2_DOCS_ACCESS_KEY_ID|R2_DOCS_SECRET_ACCESS_KEY|R2_ID_SCANS_ACCESS_KEY_ID|R2_ID_SCANS_SECRET_ACCESS_KEY|R2_[A-Z0-9_]*SIGNING_[A-Z0-9_]*)\b/;
const FORBIDDEN_PUBLIC_BUCKET_PATTERN =
  /(?:r2\.dev|\br2_dev\b|\bpublic_access\b|\bpublic_bucket\b|\bcustom_domain\b|^\s*public\s*=\s*true\s*$)/im;

function extractTomlStringValues(text, key) {
  const re = new RegExp(`^\\s*${key}\\s*=\\s*"([^"]*)"`, "gm");
  const out = [];
  let m;
  while ((m = re.exec(text)) !== null) out.push(m[1]);
  return out;
}

function extractBlocks(text, headerRegex) {
  const parts = text.split(headerRegex);
  return parts.slice(1).map((raw) => raw.split(/\n\[/)[0]);
}

function extractBucketEntries(text) {
  return extractBlocks(text, /^\s*\[\[r2_buckets\]\]\s*$/m).map((block) => ({
    binding: extractTomlStringValues(block, "binding")[0] ?? "",
    bucketName: extractTomlStringValues(block, "bucket_name")[0] ?? "",
  }));
}

function extractDoBindings(text) {
  return extractBlocks(text, /^\s*\[\[durable_objects\.bindings\]\]\s*$/m).map((block) => ({
    name: extractTomlStringValues(block, "name")[0] ?? "",
    className: extractTomlStringValues(block, "class_name")[0] ?? "",
  }));
}

function extractQueueProducers(text) {
  return extractBlocks(text, /^\s*\[\[queues\.producers\]\]\s*$/m).map((block) => ({
    binding: extractTomlStringValues(block, "binding")[0] ?? "",
    queue: extractTomlStringValues(block, "queue")[0] ?? "",
  }));
}

function extractMigrationTags(text) {
  return extractBlocks(text, /^\s*\[\[migrations\]\]\s*$/m).map((block) => ({
    tag: extractTomlStringValues(block, "tag")[0] ?? "",
    hasSqliteClass: /^\s*new_sqlite_classes\s*=\s*\[\s*"NonceGuardDurableObject"\s*\]\s*$/m.test(block),
  }));
}

function stripComments(toml) {
  return toml
    .split(/\r?\n/)
    .filter((line) => !line.trimStart().startsWith("#"))
    .join("\n");
}

function validateHmacKeysJson(raw) {
  if (!raw || !raw.trim()) return { ok: false, detail: "missing" };
  let parsed;
  try {
    parsed = JSON.parse(raw);
  } catch {
    return { ok: false, detail: "not valid JSON" };
  }
  if (!Array.isArray(parsed) || parsed.length === 0) {
    return { ok: false, detail: "must be a non-empty array" };
  }
  const seenKeyIds = new Set();
  for (const item of parsed) {
    if (!item || typeof item !== "object" || Array.isArray(item)) {
      return { ok: false, detail: "invalid entry object" };
    }
    if (typeof item.service !== "string" || !item.service.trim()) {
      return { ok: false, detail: "entry missing service" };
    }
    if (typeof item.keyId !== "string" || !/^[A-Za-z0-9._-]{4,64}$/.test(item.keyId)) {
      return { ok: false, detail: "entry has invalid keyId format" };
    }
    if (seenKeyIds.has(item.keyId)) {
      return { ok: false, detail: "duplicate keyId detected" };
    }
    seenKeyIds.add(item.keyId);
    if (typeof item.secret !== "string" || item.secret.length < 32) {
      return { ok: false, detail: "entry secret shorter than 32 chars" };
    }
    if (
      !Array.isArray(item.allowedStorageClasses) || item.allowedStorageClasses.length === 0 ||
      item.allowedStorageClasses.some((c) => !VALID_STORAGE_CLASSES.has(c))
    ) {
      return { ok: false, detail: "entry has invalid allowedStorageClasses" };
    }
    if (
      !Array.isArray(item.allowedOperations) || item.allowedOperations.length === 0 ||
      item.allowedOperations.some((o) => !VALID_BROKER_OPS.has(o))
    ) {
      return { ok: false, detail: "entry has invalid allowedOperations" };
    }
  }
  return { ok: true, detail: `${parsed.length} valid service key config(s) (values redacted)` };
}

function validateAllowedOrigins(raw) {
  if (!raw || !raw.trim()) return { ok: false, detail: "missing" };
  const parts = raw.split(",").map((p) => p.trim()).filter(Boolean);
  if (parts.length === 0) return { ok: false, detail: "empty" };
  for (const entry of parts) {
    if (entry.includes("*")) return { ok: false, detail: "wildcard origin forbidden" };
    if (FORBIDDEN_PROD_PATTERNS.some((p) => p.test(entry))) {
      return { ok: false, detail: "production origin forbidden in staging" };
    }
    let u;
    try {
      u = new URL(entry);
    } catch {
      return { ok: false, detail: "invalid origin URL" };
    }
    if (u.protocol !== "https:") return { ok: false, detail: "staging origins must use https://" };
    if (u.username || u.password || u.search || u.hash || (u.pathname !== "/" && u.pathname !== "")) {
      return { ok: false, detail: "origin must not contain credentials, path, query, or fragment" };
    }
  }
  return { ok: true, detail: `${parts.length} explicit HTTPS staging origin(s)` };
}

function checkAuditSink(activeToml, env, mode) {
  const queueProducers = extractQueueProducers(activeToml);
  const auditQueues = queueProducers.filter((q) => q.binding === "AUDIT_QUEUE");
  const writerUrl = (env.AUDIT_WRITER_URL ?? "").trim();
  const writerToken = (env.AUDIT_WRITER_AUTH_TOKEN ?? "").trim();
  const allowQueueOnly = extractTomlStringValues(activeToml, "ALLOW_QUEUE_AUDIT_ONLY")[0] ??
    (env.ALLOW_QUEUE_AUDIT_ONLY ?? "").trim();

  if (allowQueueOnly.toLowerCase() === "true") {
    return { ok: false, detail: "ALLOW_QUEUE_AUDIT_ONLY=true is forbidden for durable id_scan auditing" };
  }

  // Require HTTPS durable audit writer (QueueAuditSink alone is durable:false).
  if (writerUrl || writerToken) {
    if (!writerUrl || !writerToken) {
      return { ok: false, detail: "AUDIT_WRITER_URL and AUDIT_WRITER_AUTH_TOKEN must both be set" };
    }
    let parsed;
    try {
      parsed = new URL(writerUrl);
    } catch {
      return { ok: false, detail: "AUDIT_WRITER_URL is not a valid URL" };
    }
    if (parsed.protocol !== "https:") {
      return { ok: false, detail: "AUDIT_WRITER_URL must use https://" };
    }
    if (parsed.username || parsed.password) {
      return { ok: false, detail: "AUDIT_WRITER_URL must not contain credentials" };
    }
    if (FORBIDDEN_PROD_PATTERNS.some((p) => p.test(writerUrl))) {
      return { ok: false, detail: "AUDIT_WRITER_URL contains forbidden production pattern" };
    }
    if (writerToken.length < 32) {
      return { ok: false, detail: "AUDIT_WRITER_AUTH_TOKEN shorter than 32 chars" };
    }
    // Enforce writer token independence from broker HMAC keys & capability secret.
    if (writerToken === (env.CAPABILITY_SIGNING_SECRET ?? "").trim()) {
      return { ok: false, detail: "AUDIT_WRITER_AUTH_TOKEN must not reuse CAPABILITY_SIGNING_SECRET" };
    }
    try {
      const hmacList = JSON.parse(env.BROKER_HMAC_KEYS_JSON ?? "[]");
      if (Array.isArray(hmacList) && hmacList.some((k) => k && k.secret === writerToken)) {
        return { ok: false, detail: "AUDIT_WRITER_AUTH_TOKEN must not reuse a BROKER_HMAC_KEYS_JSON secret" };
      }
    } catch {
      // Malformed HMAC JSON is reported separately by required_secrets_present.
    }
    return { ok: true, detail: "HTTPS durable audit writer URL + independent token validated (values redacted)" };
  }

  if (auditQueues.length > 0) {
    if (mode === "deploy-ready") {
      return { ok: false, detail: "AUDIT_QUEUE alone is durable:false; configure HTTPS AUDIT_WRITER_URL + AUDIT_WRITER_AUTH_TOKEN" };
    }
    const qName = auditQueues[0].queue;
    if (auditQueues.length > 1) return { ok: false, detail: `duplicate AUDIT_QUEUE bindings (${auditQueues.length})` };
    if (!qName || /REPLACE_ME/i.test(qName)) return { ok: false, detail: "AUDIT_QUEUE uses placeholder queue name" };
    return { ok: null, detail: "durable_audit_sink: AUDIT_QUEUE alone is insufficient for deploy-ready; configure HTTPS writer" };
  }

  if (mode === "deploy-ready") {
    return { ok: false, detail: "no durable audit sink configured (HTTPS AUDIT_WRITER_URL + AUDIT_WRITER_AUTH_TOKEN required)" };
  }
  return { ok: null, detail: "durable_audit_sink: not wired yet (acceptable for package-check only)" };
}

export function runV12Preflight({
  configPath,
  entrypointPath,
  templatePath,
  env = process.env,
  mode = "deploy-ready",
}) {
  const errors = [];
  const warnings = [];
  const checks = [];

  const record = (name, ok, detail) => {
    checks.push({ name, ok, detail });
    if (!ok) errors.push(`${name}: ${detail}`);
  };

  // 1. Explicit staging environment check.
  const targetEnv = (env.V12_ENV ?? "").trim().toLowerCase();
  record(
    "explicit_staging_env",
    targetEnv === "staging",
    targetEnv ? `V12_ENV=${targetEnv} (must be exactly 'staging')` : "V12_ENV is unset",
  );

  // 2. Explicit Cloudflare account identity (never print full ID).
  const accountId = (env.CF_ACCOUNT_ID ?? "").trim();
  const validAccount = /^[a-f0-9]{32}$/i.test(accountId) && !accountId.includes("REPLACE_ME");
  record(
    "cloudflare_account_identity",
    validAccount,
    validAccount ? "CF_ACCOUNT_ID present (32-hex format)" : "CF_ACCOUNT_ID missing, malformed, or placeholder",
  );

  // 3. Config file presence.
  if (!configPath || !fs.existsSync(configPath)) {
    record("config_exists", false, `Missing config file: ${configPath}`);
    return { ok: false, checks, errors, warnings };
  }
  const rawToml = fs.readFileSync(configPath, "utf8");
  const activeToml = stripComments(rawToml);
  record("config_exists", true, path.basename(configPath));

  // 4. Reject production identifiers anywhere in active config or env.
  const prodHits = [];
  for (const pat of FORBIDDEN_PROD_PATTERNS) {
    if (pat.test(activeToml)) prodHits.push(`config:${pat.source}`);
    if (pat.test(env.V12_WORKER_NAME ?? "")) prodHits.push(`V12_WORKER_NAME:${pat.source}`);
  }
  record(
    "no_production_identifiers",
    prodHits.length === 0,
    prodHits.length === 0 ? "none detected in active config" : `forbidden match: ${prodHits.join(", ")}`,
  );

  // 5. Reject static R2 S3 API keys in active config or check env.
  const staticR2ConfigHit = FORBIDDEN_STATIC_R2_KEY_PATTERN.test(activeToml);
  const staticR2EnvKeys = Object.keys(env).filter((k) => FORBIDDEN_STATIC_R2_KEY_PATTERN.test(k) && (env[k] ?? "").trim().length > 0);
  record(
    "no_static_r2_keys",
    !staticR2ConfigHit && staticR2EnvKeys.length === 0,
    !staticR2ConfigHit && staticR2EnvKeys.length === 0
      ? "zero static R2 S3 API keys in active config or env"
      : `static R2 credential reference detected (${staticR2ConfigHit ? "config" : ""}${staticR2EnvKeys.length ? ` env:${staticR2EnvKeys.join(",")}` : ""})`,
  );

  // 6. Ambiguous Wrangler config detection (duplicate tables/keys/tags).
  const topLevelToml = activeToml.split(/^\s*\[/m)[0];
  const ambigIssues = [];
  const varsCount = (activeToml.match(/^\s*\[vars\]\s*$/gm) ?? []).length;
  if (varsCount > 1) ambigIssues.push(`duplicate [vars] sections (${varsCount})`);
  for (const key of ["name", "main", "compatibility_date"]) {
    const vals = extractTomlStringValues(topLevelToml, key);
    if (vals.length !== 1) ambigIssues.push(`expected 1 top-level ${key}, found ${vals.length}`);
  }
  const mainVal = extractTomlStringValues(topLevelToml, "main")[0] ?? "";
  if (mainVal && mainVal !== "src/index.ts") ambigIssues.push(`unexpected main=${mainVal}`);
  const compatDate = extractTomlStringValues(topLevelToml, "compatibility_date")[0] ?? "";
  if (compatDate && !/^\d{4}-\d{2}-\d{2}$/.test(compatDate)) ambigIssues.push(`invalid compatibility_date=${compatDate}`);
  const workersDevCount = (topLevelToml.match(/^\s*workers_dev\s*=/gm) ?? []).length;
  if (workersDevCount !== 1) ambigIssues.push(`expected 1 top-level workers_dev, found ${workersDevCount}`);
  const migTags = extractMigrationTags(activeToml).map((m) => m.tag);
  if (new Set(migTags).size !== migTags.length) ambigIssues.push("duplicate [[migrations]] tags");
  const queueBindings = extractQueueProducers(activeToml).map((q) => q.binding);
  if (new Set(queueBindings).size !== queueBindings.length) ambigIssues.push("duplicate [[queues.producers]] bindings");
  record(
    "config_unambiguous",
    ambigIssues.length === 0,
    ambigIssues.length === 0 ? "single unambiguous top-level & table structure" : ambigIssues.join("; "),
  );

  // 7. Top-level Worker name denotes staging & workers_dev=false.
  const names = extractTomlStringValues(topLevelToml, "name");
  const workerName = names.length === 1 ? names[0] : "";
  record(
    "worker_name_staging",
    names.length === 1 && /staging/i.test(workerName) && !/REPLACE_ME/i.test(workerName),
    names.length !== 1 ? `Expected 1 Worker name, found ${names.length}` : `name=${workerName}`,
  );
  const workersDevFalse = /^\s*workers_dev\s*=\s*false\s*$/m.test(topLevelToml);
  record("workers_dev_disabled", workersDevFalse, workersDevFalse ? "workers_dev=false" : "must set workers_dev = false");

  // 8. ENVIRONMENT var inside config must equal "staging".
  const cfgEnvs = extractTomlStringValues(activeToml, "ENVIRONMENT");
  record(
    "config_environment_staging",
    cfgEnvs.length === 1 && cfgEnvs[0] === "staging",
    `ENVIRONMENT=${cfgEnvs.join(",") || "<missing>"}`,
  );

  // 9. Exactly three required R2 bindings with non-placeholder staging bucket names.
  const buckets = extractBucketEntries(activeToml);
  const seenBindings = new Set();
  const duplicateBindings = [];
  for (const b of buckets) {
    if (seenBindings.has(b.binding)) duplicateBindings.push(b.binding);
    seenBindings.add(b.binding);
  }
  const missingBindings = REQUIRED_R2_BINDINGS.filter((b) => !seenBindings.has(b));
  const extraBindings = [...seenBindings].filter((b) => !REQUIRED_R2_BINDINGS.includes(b));
  const placeholderBuckets = buckets.filter((b) => !b.bucketName || /REPLACE_ME/i.test(b.bucketName));
  const nonStagingBuckets = buckets.filter((b) => b.bucketName && !/staging/i.test(b.bucketName));
  const uniqueBucketNames = new Set(buckets.map((b) => b.bucketName).filter(Boolean));
  const sharedBuckets = uniqueBucketNames.size !== buckets.filter((b) => b.bucketName).length;
  const publicBucketHit = FORBIDDEN_PUBLIC_BUCKET_PATTERN.test(activeToml) ||
    buckets.some((b) => /\bpublic\b/i.test(b.bucketName));

  record(
    "no_public_buckets",
    !publicBucketHit,
    publicBucketHit
      ? "public bucket / r2.dev / custom_domain configuration is forbidden"
      : "no public bucket or r2.dev indicators in active config",
  );

  record(
    "r2_bindings_exact",
    missingBindings.length === 0 && extraBindings.length === 0 && duplicateBindings.length === 0,
    `missing=[${missingBindings}] extra=[${extraBindings}] dup=[${duplicateBindings}]`,
  );
  record(
    "r2_bucket_names_resolved_staging",
    placeholderBuckets.length === 0 && nonStagingBuckets.length === 0 && !sharedBuckets,
    placeholderBuckets.length > 0
      ? `placeholder buckets present: ${placeholderBuckets.map((b) => b.binding).join(",")}`
      : nonStagingBuckets.length > 0
      ? `non-staging bucket names: ${nonStagingBuckets.map((b) => b.binding).join(",")}`
      : sharedBuckets
      ? "R2 bindings must reference 3 distinct isolated bucket names"
      : "3 distinct non-placeholder staging bucket names present",
  );

  // 10. Durable Object binding (exact, no dupes) & SQLite migration.
  const doBindings = extractDoBindings(activeToml);
  const exactDoOk = doBindings.length === 1 &&
    doBindings[0].name === "NONCE_GUARD" &&
    doBindings[0].className === "NonceGuardDurableObject";
  const hasSqliteMigration = extractMigrationTags(activeToml).some((m) => m.hasSqliteClass && m.tag);
  record(
    "durable_object_binding",
    exactDoOk,
    exactDoOk ? "NONCE_GUARD -> NonceGuardDurableObject" : `expected 1 NONCE_GUARD binding, found ${doBindings.length}`,
  );
  record(
    "durable_object_sqlite_migration",
    hasSqliteMigration,
    hasSqliteMigration ? "new_sqlite_classes=[NonceGuardDurableObject]" : "missing SQLite DO migration",
  );

  // 11. Durable audit sink validation.
  const auditCheck = checkAuditSink(activeToml, env, mode);
  if (auditCheck.ok === null) {
    warnings.push(auditCheck.detail);
  } else {
    record("durable_audit_sink", auditCheck.ok, auditCheck.detail);
  }

  // 12. Required secrets validation (NEVER print secret values).
  const hmacCheck = validateHmacKeysJson(env.BROKER_HMAC_KEYS_JSON ?? "");
  const capSecret = (env.CAPABILITY_SIGNING_SECRET ?? "").trim();
  const originsCheck = validateAllowedOrigins(env.ALLOWED_ORIGINS ?? "");
  const secretIssues = [];
  if (!hmacCheck.ok) secretIssues.push(`BROKER_HMAC_KEYS_JSON(${hmacCheck.detail})`);
  if (capSecret.length < 32) secretIssues.push("CAPABILITY_SIGNING_SECRET(missing or <32 chars)");
  if (!originsCheck.ok) secretIssues.push(`ALLOWED_ORIGINS(${originsCheck.detail})`);
  record(
    "required_secrets_present",
    secretIssues.length === 0,
    secretIssues.length === 0
      ? "all 3 secret specs valid (values redacted)"
      : `invalid or missing: ${secretIssues.join(", ")}`,
  );

  // 13. Template drift detection against wrangler.staging.example.toml.
  const resolvedTemplate = templatePath ?? path.resolve(path.dirname(configPath), "wrangler.staging.example.toml");
  if (fs.existsSync(resolvedTemplate) && path.resolve(resolvedTemplate) !== path.resolve(configPath)) {
    const tplActive = stripComments(fs.readFileSync(resolvedTemplate, "utf8"));
    const tplTop = tplActive.split(/^\s*\[/m)[0];
    const tplCompat = extractTomlStringValues(tplTop, "compatibility_date")[0] ?? "";
    const tplBuckets = extractBucketEntries(tplActive).map((b) => b.binding).sort().join(",");
    const curBuckets = buckets.map((b) => b.binding).sort().join(",");
    const drift = [];
    if (tplCompat && compatDate && tplCompat !== compatDate) {
      drift.push(`compatibility_date ${compatDate} != template ${tplCompat}`);
    }
    if (tplBuckets !== curBuckets) {
      drift.push(`r2 bindings [${curBuckets}] != template [${tplBuckets}]`);
    }
    const tplCorp = extractTomlStringValues(tplActive, "CORP_POLICY")[0] ?? "";
    const curCorp = extractTomlStringValues(activeToml, "CORP_POLICY")[0] ?? "";
    if (tplCorp && curCorp && tplCorp !== curCorp) {
      drift.push(`CORP_POLICY ${curCorp} != template ${tplCorp}`);
    }
    record(
      "template_drift_check",
      drift.length === 0,
      drift.length === 0 ? "matches staging example template contract" : drift.join("; "),
    );
  }

  // 14. Prototype fail-closed guard check on entrypoint.
  if (!entrypointPath || !fs.existsSync(entrypointPath)) {
    record("entrypoint_exists", false, `Missing entrypoint: ${entrypointPath}`);
  } else {
    const entrySrc = fs.readFileSync(entrypointPath, "utf8");
    const isPrototype = entrySrc.includes("prototype_not_deployable");
    if (mode === "package-check") {
      record(
        "prototype_guard_retained",
        isPrototype,
        isPrototype
          ? "fail-closed prototype_not_deployable guard retained"
          : "prototype_not_deployable guard removed prematurely during package-check",
      );
    } else {
      record(
        "entrypoint_wired",
        !isPrototype,
        isPrototype
          ? "src/index.ts still contains fail-closed prototype_not_deployable 503 guard"
          : "prototype guard removed (ready for review)",
      );
    }
  }

  return { ok: errors.length === 0, checks, errors, warnings };
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) {
  const args = process.argv.slice(2);
  const mode = args.includes("--package-check") ? "package-check" : "deploy-ready";
  const cfgArg = args.find((a) => !a.startsWith("--"));
  const root = process.cwd();
  const configPath = cfgArg
    ? path.resolve(root, cfgArg)
    : path.resolve(root, "workers/r2-signing-broker/wrangler.staging.example.toml");
  const entrypointPath = path.resolve(root, "workers/r2-signing-broker/src/index.ts");

  const result = runV12Preflight({ configPath, entrypointPath, env: process.env, mode });
  console.log(JSON.stringify({ mode, ok: result.ok, checks: result.checks, errors: result.errors, warnings: result.warnings }, null, 2));
  process.exit(result.ok ? 0 : 1);
}
