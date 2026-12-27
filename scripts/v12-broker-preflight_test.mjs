import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { runV12Preflight } from "./v12-broker-preflight.mjs";

const VALID_STAGING_TOML = `
name = "infernal-r2-signing-broker-staging"
main = "src/index.ts"
compatibility_date = "2026-12-01"
workers_dev = false

[vars]
ENVIRONMENT = "staging"
CORP_POLICY = "same-site"
ALLOW_PRIVATE_DOC_PDF = "false"

[[r2_buckets]]
binding = "BUCKET_MEDIA"
bucket_name = "infernal-media-staging"

[[r2_buckets]]
binding = "BUCKET_DOCS"
bucket_name = "infernal-docs-staging"

[[r2_buckets]]
binding = "BUCKET_ID_SCANS"
bucket_name = "infernal-id-scans-staging"

[[durable_objects.bindings]]
name = "NONCE_GUARD"
class_name = "NonceGuardDurableObject"

[[migrations]]
tag = "v1"
new_sqlite_classes = ["NonceGuardDurableObject"]

[[queues.producers]]
binding = "AUDIT_QUEUE"
queue = "infernal-broker-audit-staging"
`;

const VALID_HMAC_JSON = JSON.stringify([
  {
    service: "id-scans",
    keyId: "key-id-staging-1",
    secret: "dummy-non-secret-test-key-minimum-32-chars",
    allowedStorageClasses: ["id_scan"],
    allowedOperations: ["presign_put", "presign_get", "head", "read_range", "copy", "delete", "list_prefix"],
  },
]);

const VALID_ENV = {
  V12_ENV: "staging",
  CF_ACCOUNT_ID: "0123456789abcdef0123456789abcdef",
  BROKER_HMAC_KEYS_JSON: VALID_HMAC_JSON,
  CAPABILITY_SIGNING_SECRET: "x".repeat(32),
  ALLOWED_ORIGINS: "https://staging.example.invalid",
  AUDIT_WRITER_URL: "https://audit.staging.example.invalid/functions/v1/broker-audit-writer",
  AUDIT_WRITER_AUTH_TOKEN: "w".repeat(32),
};

const TEMPLATE_PATH = path.resolve("workers/r2-signing-broker/wrangler.staging.example.toml");

function withTempFiles(toml, entrySrc, fn) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "v12-preflight-"));
  const cfg = path.join(dir, "wrangler.toml");
  const entry = path.join(dir, "index.ts");
  fs.writeFileSync(cfg, toml);
  fs.writeFileSync(entry, entrySrc);
  try {
    return fn(cfg, entry);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

test("refuses staging example template in deploy-ready mode and recognizes wired entrypoint", () => {
  const res = runV12Preflight({
    configPath: TEMPLATE_PATH,
    entrypointPath: path.resolve("workers/r2-signing-broker/src/index.ts"),
    env: {},
    mode: "deploy-ready",
  });
  assert.equal(res.ok, false);
  const failed = new Set(res.checks.filter((c) => !c.ok).map((c) => c.name));
  assert.equal(failed.has("explicit_staging_env"), true);
  assert.equal(failed.has("cloudflare_account_identity"), true);
  assert.equal(failed.has("r2_bucket_names_resolved_staging"), true);
  assert.equal(failed.has("durable_audit_sink"), true);
  assert.equal(failed.has("required_secrets_present"), true);
  assert.equal(res.checks.find((c) => c.name === "entrypoint_wired")?.ok, true);

  withTempFiles(VALID_STAGING_TOML, "export default { /* prototype_not_deployable */ }", (cfg, entry) => {
    const stubRes = runV12Preflight({
      configPath: cfg,
      entrypointPath: entry,
      templatePath: TEMPLATE_PATH,
      env: VALID_ENV,
      mode: "deploy-ready",
    });
    assert.equal(stubRes.ok, false);
    assert.equal(stubRes.checks.find((c) => c.name === "entrypoint_wired")?.ok, false);
  });
});

test("rejects production identifiers, missing/shared/duplicate bindings, static R2 keys, and workers_dev=true without printing secrets", () => {
  const prodToml = VALID_STAGING_TOML.replace("infernal-media-staging", "nmrnbwnyivxktbjukspu-media");
  const secretSentinel = "SUPER_SECRET_SENTINEL_VALUE_NEVER_LOG_123456";
  withTempFiles(prodToml, "export default {}", (cfg, entry) => {
    const res = runV12Preflight({
      configPath: cfg,
      entrypointPath: entry,
      templatePath: TEMPLATE_PATH,
      env: { ...VALID_ENV, CAPABILITY_SIGNING_SECRET: secretSentinel, R2_SECRET_ACCESS_KEY: "static-r2-secret" },
    });
    assert.equal(res.ok, false);
    assert.equal(JSON.stringify(res).includes(secretSentinel), false);
    assert.equal(res.checks.find((c) => c.name === "no_production_identifiers")?.ok, false);
    assert.equal(res.checks.find((c) => c.name === "no_static_r2_keys")?.ok, false);
  });

  const sharedBucket = VALID_STAGING_TOML.replace("infernal-docs-staging", "infernal-media-staging");
  withTempFiles(sharedBucket, "export default {}", (cfg, entry) => {
    const res = runV12Preflight({ configPath: cfg, entrypointPath: entry, templatePath: TEMPLATE_PATH, env: VALID_ENV });
    assert.equal(res.ok, false);
    assert.equal(res.checks.find((c) => c.name === "r2_bucket_names_resolved_staging")?.ok, false);
  });

  const missingBucket = VALID_STAGING_TOML.replace(
    '[[r2_buckets]]\nbinding = "BUCKET_ID_SCANS"\nbucket_name = "infernal-id-scans-staging"',
    "",
  ).replace("workers_dev = false", "workers_dev = true");
  withTempFiles(missingBucket, "export default {}", (cfg, entry) => {
    const res = runV12Preflight({ configPath: cfg, entrypointPath: entry, templatePath: TEMPLATE_PATH, env: VALID_ENV });
    assert.equal(res.ok, false);
    assert.equal(res.checks.find((c) => c.name === "r2_bindings_exact")?.ok, false);
    assert.equal(res.checks.find((c) => c.name === "workers_dev_disabled")?.ok, false);
    assert.equal(res.checks.find((c) => c.name === "template_drift_check")?.ok, false);
  });
});

test("detects ambiguous Wrangler config, template drift, invalid secrets/origins, and HTTPS audit writer rules", () => {
  const ambigToml = VALID_STAGING_TOML + '\n[vars]\nEXTRA = "1"\n[[migrations]]\ntag = "v1"\n';
  withTempFiles(ambigToml, "export default {}", (cfg, entry) => {
    const res = runV12Preflight({
      configPath: cfg,
      entrypointPath: entry,
      templatePath: TEMPLATE_PATH,
      env: {
        ...VALID_ENV,
        BROKER_HMAC_KEYS_JSON: "not-json",
        ALLOWED_ORIGINS: "http://staging.example.invalid",
        AUDIT_WRITER_URL: "http://audit.example.invalid/events",
        AUDIT_WRITER_AUTH_TOKEN: "short",
      },
    });
    assert.equal(res.ok, false);
    assert.equal(res.checks.find((c) => c.name === "config_unambiguous")?.ok, false);
    assert.equal(res.checks.find((c) => c.name === "required_secrets_present")?.ok, false);
    assert.equal(res.checks.find((c) => c.name === "durable_audit_sink")?.ok, false);
  });

  const driftToml = VALID_STAGING_TOML
    .replace('compatibility_date = "2026-12-01"', 'compatibility_date = "2025-01-01"')
    .replace('CORP_POLICY = "same-site"', 'CORP_POLICY = "cross-origin"');
  withTempFiles(driftToml, "export default {}", (cfg, entry) => {
    const res = runV12Preflight({ configPath: cfg, entrypointPath: entry, templatePath: TEMPLATE_PATH, env: VALID_ENV });
    assert.equal(res.ok, false);
    assert.equal(res.checks.find((c) => c.name === "template_drift_check")?.ok, false);
  });

  const queueOnlyToml = VALID_STAGING_TOML.replace(
    'ALLOW_PRIVATE_DOC_PDF = "false"',
    'ALLOW_PRIVATE_DOC_PDF = "false"\nALLOW_QUEUE_AUDIT_ONLY = "true"',
  );
  withTempFiles(queueOnlyToml, "export default {}", (cfg, entry) => {
    const res = runV12Preflight({ configPath: cfg, entrypointPath: entry, templatePath: TEMPLATE_PATH, env: VALID_ENV });
    assert.equal(res.ok, false);
    assert.equal(res.checks.find((c) => c.name === "durable_audit_sink")?.ok, false);
  });

  // Queue-only binding without HTTPS writer MUST fail deploy-ready mode.
  withTempFiles(VALID_STAGING_TOML, "export default { fetch() { return new Response('ok'); } }", (cfg, entry) => {
    const envNoWriter = { ...VALID_ENV };
    delete envNoWriter.AUDIT_WRITER_URL;
    delete envNoWriter.AUDIT_WRITER_AUTH_TOKEN;
    const res = runV12Preflight({ configPath: cfg, entrypointPath: entry, templatePath: TEMPLATE_PATH, env: envNoWriter, mode: "deploy-ready" });
    assert.equal(res.ok, false);
    assert.equal(res.checks.find((c) => c.name === "durable_audit_sink")?.ok, false);
  });

  // Reusing CAPABILITY_SIGNING_SECRET as AUDIT_WRITER_AUTH_TOKEN MUST fail.
  withTempFiles(VALID_STAGING_TOML, "export default { fetch() { return new Response('ok'); } }", (cfg, entry) => {
    const res = runV12Preflight({
      configPath: cfg,
      entrypointPath: entry,
      templatePath: TEMPLATE_PATH,
      env: { ...VALID_ENV, AUDIT_WRITER_AUTH_TOKEN: VALID_ENV.CAPABILITY_SIGNING_SECRET },
      mode: "deploy-ready",
    });
    assert.equal(res.ok, false);
    assert.equal(res.checks.find((c) => c.name === "durable_audit_sink")?.ok, false);
  });

  // Public bucket / r2.dev config MUST fail.
  const publicToml = VALID_STAGING_TOML.replace("infernal-id-scans-staging", "infernal-public-staging");
  withTempFiles(publicToml, "export default { fetch() { return new Response('ok'); } }", (cfg, entry) => {
    const res = runV12Preflight({ configPath: cfg, entrypointPath: entry, templatePath: TEMPLATE_PATH, env: VALID_ENV, mode: "deploy-ready" });
    assert.equal(res.ok, false);
    assert.equal(res.checks.find((c) => c.name === "no_public_buckets")?.ok, false);
  });
});

test("package-check verifies prototype_not_deployable has not been removed prematurely", () => {
  withTempFiles(VALID_STAGING_TOML, "export default { fetch() { return new Response('ok'); } }", (cfg, entry) => {
    const res = runV12Preflight({
      configPath: cfg,
      entrypointPath: entry,
      templatePath: TEMPLATE_PATH,
      env: VALID_ENV,
      mode: "package-check",
    });
    assert.equal(res.ok, false);
    assert.equal(res.checks.find((c) => c.name === "prototype_guard_retained")?.ok, false);
  });

  withTempFiles(VALID_STAGING_TOML, "export default { /* prototype_not_deployable */ }", (cfg, entry) => {
    const res = runV12Preflight({
      configPath: cfg,
      entrypointPath: entry,
      templatePath: TEMPLATE_PATH,
      env: VALID_ENV,
      mode: "package-check",
    });
    assert.equal(res.ok, true);
    assert.equal(res.checks.find((c) => c.name === "prototype_guard_retained")?.ok, true);
  });
});

test("passes only when all staging preconditions are explicitly satisfied (HTTPS writer too) and never prints secrets", () => {
  const secretSentinel = "ANOTHER_SECRET_SENTINEL_VALUE_NEVER_LOG_7890";
  const writerTokenSentinel = "WRITER_AUDIT_TOKEN_SENTINEL_NEVER_LOG_99999";
  withTempFiles(VALID_STAGING_TOML, "export default { fetch() { return new Response('ok'); } }", (cfg, entry) => {
    const res = runV12Preflight({
      configPath: cfg,
      entrypointPath: entry,
      templatePath: TEMPLATE_PATH,
      env: {
        ...VALID_ENV,
        CAPABILITY_SIGNING_SECRET: secretSentinel,
        AUDIT_WRITER_URL: "https://audit.staging.example.invalid/v1/events",
        AUDIT_WRITER_AUTH_TOKEN: writerTokenSentinel,
      },
      mode: "deploy-ready",
    });
    assert.equal(res.ok, true);
    assert.equal(res.errors.length, 0);
    assert.equal(JSON.stringify(res).includes(secretSentinel), false);
    assert.equal(JSON.stringify(res).includes(writerTokenSentinel), false);
  });
});
