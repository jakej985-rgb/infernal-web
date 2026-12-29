import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import {
  ALLOWED_VERIFY_JWT_FALSE,
  validateEdgeFunctionConfig,
} from "./check_edge_function_config.mjs";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");

test("current supabase/config.toml registers every deployable Edge Function", () => {
  const functionsRoot = path.join(root, "supabase", "functions");
  const functionDirs = fs
    .readdirSync(functionsRoot, { withFileTypes: true })
    .filter((e) => e.isDirectory())
    .map((e) => e.name);
  const tomlText = fs.readFileSync(path.join(root, "supabase", "config.toml"), "utf8");

  const res = validateEdgeFunctionConfig({ functionDirs, tomlText });
  assert.equal(res.ok, true, res.errors.join("\n"));
  assert.equal(res.errors.length, 0);
  assert.ok(functionDirs.includes("manage-shop-lifecycle"));
  assert.ok(functionDirs.includes("purge-deleted-shops"));
});

test("rejects missing function entry", () => {
  const res = validateEdgeFunctionConfig({
    functionDirs: ["shared", "alpha", "beta"],
    tomlText: "[functions.alpha]\nverify_jwt = true\n",
  });
  assert.equal(res.ok, false);
  assert.match(res.errors.join("\n"), /Missing \[functions\.beta\]/);
});

test("rejects missing verify_jwt flag", () => {
  const res = validateEdgeFunctionConfig({
    functionDirs: ["alpha"],
    tomlText: "[functions.alpha]\n",
  });
  assert.equal(res.ok, false);
  assert.match(res.errors.join("\n"), /Missing explicit boolean verify_jwt/);
});

test("rejects undocumented verify_jwt = false", () => {
  const res = validateEdgeFunctionConfig({
    functionDirs: ["alpha"],
    tomlText: "[functions.alpha]\nverify_jwt = false\n",
  });
  assert.equal(res.ok, false);
  assert.match(res.errors.join("\n"), /ALLOWED_VERIFY_JWT_FALSE/);
});

test("allows documented verify_jwt = false and rejects orphan config section", () => {
  assert.equal(ALLOWED_VERIFY_JWT_FALSE.has("purge-deleted-shops"), true);
  assert.equal(ALLOWED_VERIFY_JWT_FALSE.has("manage-shop-lifecycle"), false);

  const res = validateEdgeFunctionConfig({
    functionDirs: ["purge-deleted-shops"],
    tomlText:
      "[functions.purge-deleted-shops]\nverify_jwt = false\n[functions.ghost-fn]\nverify_jwt = true\n",
  });
  assert.equal(res.ok, false);
  assert.match(res.errors.join("\n"), /\[functions\.ghost-fn\]/);
});
