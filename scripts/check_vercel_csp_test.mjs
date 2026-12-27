import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const ROOT_DIR = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const CHECKER = path.join(ROOT_DIR, "scripts/check_vercel_csp.mjs");
const STAGING_BROKER = "https://infernal-r2-signing-broker-staging.jakej985.workers.dev";
const PREVIEW_HOST_REGEX = "^(infernal-web-git-nightly-m3tal-creates\\.vercel\\.app|infernal-web-git-rc-m3tal-creates\\.vercel\\.app)$";
const BASE_CSP =
  "default-src 'self'; script-src 'self' 'wasm-unsafe-eval' https://www.gstatic.com https://vercel.live; style-src 'self' 'unsafe-inline' https://fonts.googleapis.com https://vercel.live; font-src 'self' data: https://fonts.gstatic.com https://vercel.live; img-src 'self' data: blob: https://*.supabase.co https://*.r2.cloudflarestorage.com https://vercel.live; connect-src 'self' https://*.supabase.co wss://*.supabase.co https://*.r2.cloudflarestorage.com https://www.gstatic.com https://fonts.googleapis.com https://fonts.gstatic.com https://vercel.live; worker-src 'self' blob:; frame-src 'self' https://vercel.live; object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'none'";
const PREVIEW_CSP = BASE_CSP
  .replace("img-src 'self' data: blob: https://*.supabase.co https://*.r2.cloudflarestorage.com", `img-src 'self' data: blob: https://*.supabase.co https://*.r2.cloudflarestorage.com ${STAGING_BROKER}`)
  .replace("connect-src 'self' https://*.supabase.co wss://*.supabase.co https://*.r2.cloudflarestorage.com", `connect-src 'self' https://*.supabase.co wss://*.supabase.co https://*.r2.cloudflarestorage.com ${STAGING_BROKER}`);

function runChecker(configPath) {
  return spawnSync(process.execPath, [CHECKER, configPath], { encoding: "utf8" });
}

function writeTempConfig(obj) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "infernal-csp-test-"));
  const file = path.join(dir, "vercel.json");
  fs.writeFileSync(file, JSON.stringify(obj, null, 2));
  return { dir, file };
}

function nonCspHeaders() {
  return [
    { key: "X-Frame-Options", value: "DENY" },
    { key: "X-Content-Type-Options", value: "nosniff" },
    { key: "Referrer-Policy", value: "strict-origin-when-cross-origin" },
    { key: "Permissions-Policy", value: "camera=(), microphone=(), geolocation=()" },
  ];
}

test("current vercel.json passes CSP check", () => {
  const result = runChecker(path.join(ROOT_DIR, "vercel.json"));
  assert.equal(result.status, 0, result.stderr);
  assert.ok(result.stdout.includes("PASS vercel.json CSP check"));
});

test("rejects staging broker origin in unconditional production CSP", () => {
  const { dir, file } = writeTempConfig({
    headers: [{ source: "/(.*)", headers: [...nonCspHeaders(), { key: "Content-Security-Policy", value: PREVIEW_CSP }] }],
  });
  try {
    const result = runChecker(file);
    assert.notEqual(result.status, 0);
    assert.ok(result.stderr.includes("must not reference the staging broker"));
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("rejects unanchored host regex that allows lookalike domains", () => {
  const unanchored = "infernal-web-git-rc-m3tal-creates\\.vercel\\.app";
  const { dir, file } = writeTempConfig({
    headers: [
      { source: "/(.*)", headers: nonCspHeaders() },
      { source: "/(.*)", missing: [{ type: "host", value: unanchored }], headers: [{ key: "Content-Security-Policy", value: BASE_CSP }] },
      { source: "/(.*)", has: [{ type: "host", value: unanchored }], headers: [{ key: "Content-Security-Policy", value: PREVIEW_CSP }] },
    ],
  });
  try {
    const result = runChecker(file);
    assert.notEqual(result.status, 0);
    assert.ok(result.stderr.includes("anchored with ^ and $"));
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("rejects wildcard origin and weakened object-src in production CSP", () => {
  const weakened = BASE_CSP.replace("object-src 'none'", "object-src 'self'").replace("https://www.gstatic.com", "*");
  const { dir, file } = writeTempConfig({
    headers: [
      { source: "/(.*)", headers: nonCspHeaders() },
      { source: "/(.*)", missing: [{ type: "host", value: PREVIEW_HOST_REGEX }], headers: [{ key: "Content-Security-Policy", value: weakened }] },
      { source: "/(.*)", has: [{ type: "host", value: PREVIEW_HOST_REGEX }], headers: [{ key: "Content-Security-Policy", value: PREVIEW_CSP }] },
    ],
  });
  try {
    const result = runChecker(file);
    assert.notEqual(result.status, 0);
    assert.ok(result.stderr.includes("object-src"));
    assert.ok(result.stderr.includes("wildcard source"));
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("rejects connect-src missing blob: for Flutter Web media uploads", () => {
  const { dir, file } = writeTempConfig({
    headers: [{ source: "/(.*)", headers: [...nonCspHeaders(), { key: "Content-Security-Policy", value: BASE_CSP }] }],
  });
  try {
    const result = runChecker(file);
    assert.notEqual(result.status, 0);
    assert.ok(result.stderr.includes("connect-src must include blob:"));
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("rejects duplicate matching CSP headers when missing guard is omitted", () => {
  const { dir, file } = writeTempConfig({
    headers: [
      { source: "/(.*)", headers: [...nonCspHeaders(), { key: "Content-Security-Policy", value: BASE_CSP }] },
      { source: "/(.*)", has: [{ type: "host", value: PREVIEW_HOST_REGEX }], headers: [{ key: "Content-Security-Policy", value: PREVIEW_CSP }] },
    ],
  });
  try {
    const result = runChecker(file);
    assert.notEqual(result.status, 0);
    assert.ok(result.stderr.includes("expected exactly 1 matching CSP rule, got 2"));
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
