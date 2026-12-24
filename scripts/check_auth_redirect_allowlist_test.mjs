import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const ROOT_DIR = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const CHECKER = path.join(ROOT_DIR, "scripts/check_auth_redirect_allowlist.mjs");
const FIXED_LOCAL = "http://localhost:3000/**";

function runChecker(configPath) {
  return spawnSync(process.execPath, [CHECKER, configPath], {
    encoding: "utf8",
  });
}

function writeConfig(dir, entries) {
  const file = path.join(dir, "config.toml");
  const lines = entries.map((entry) => `  "${entry}",`).join("\n");
  fs.writeFileSync(
    file,
    `project_id = "infernal-web"\n\n[auth]\nadditional_redirect_urls = [\n${lines}\n]\n`,
  );
  return file;
}

test("current config passes", () => {
  const result = runChecker(path.join(ROOT_DIR, "supabase/config.toml"));
  assert.equal(result.status, 0, result.stderr);
  assert.ok(result.stdout.includes("PASS Auth redirect allowlist"));
});

const wildcardCases = [
  ["wildcard localhost port", "http://localhost:*/**"],
  ["wildcard 127.0.0.1 port", "http://127.0.0.1:*/**"],
  ["wildcard IPv4 loopback host", "http://127.0.0.*:3000/**"],
  ["wildcard localhost subdomain", "http://*.localhost:3000/**"],
  ["wildcard compressed IPv6 port", "http://[::1]:*/**"],
  ["wildcard compressed IPv6 host", "http://[::*]:3000/**"],
  ["expanded IPv6 loopback wildcard port", "http://[0:0:0:0:0:0:0:1]:*/**"],
  [
    "zero-padded IPv6 loopback wildcard port",
    "http://[0000:0000:0000:0000:0000:0000:0000:0001]:*/**",
  ],
  ["expanded IPv6 loopback wildcard host", "http://[0:0:0:0:0:0:0:*]:3000/**"],
  [
    "zero-padded IPv6 loopback wildcard host",
    "http://[0000:0000:0000:0000:0000:0000:0000:*]:3000/**",
  ],
  ["compressed IPv6 loopback wildcard host", "http://[0::*]:3000/**"],
  ["IPv4-mapped loopback wildcard port", "http://[::ffff:127.0.0.1]:*/**"],
];

test("rejects wildcard localhost and loopback redirect entries", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "redirect-check-"));
  try {
    for (const [label, pattern] of wildcardCases) {
      const file = writeConfig(dir, [pattern, FIXED_LOCAL]);
      const result = runChecker(file);
      assert.equal(result.status, 1, `${label}: expected failure`);
      assert.ok(
        result.stderr.includes(
          "Wildcard localhost or loopback redirect entries are not allowed",
        ),
        `${label}: unexpected output ${result.stderr}`,
      );
    }
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("requires the fixed localhost:3000 redirect entry", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "redirect-check-"));
  try {
    const file = writeConfig(dir, ["https://www.inkandsteel.xyz/**"]);
    const result = runChecker(file);
    assert.equal(result.status, 1);
    assert.ok(result.stderr.includes("Missing fixed local redirect entry"));
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("allows fixed loopback redirect entries", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "redirect-check-"));
  try {
    const file = writeConfig(dir, [
      FIXED_LOCAL,
      "http://127.0.0.1:3000/**",
      "http://[::1]:3000/**",
    ]);
    const result = runChecker(file);
    assert.equal(result.status, 0, result.stderr);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
