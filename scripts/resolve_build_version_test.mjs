import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const ROOT_DIR = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const RESOLVER = path.join(ROOT_DIR, "scripts/resolve_build_version.sh");

function runGit(cwd, args) {
  const res = spawnSync("git", args, { cwd, encoding: "utf8" });
  assert.equal(res.status, 0, `git ${args.join(" ")} failed: ${res.stderr}`);
  return res.stdout.trim();
}

function makeRepo(pubspecVersion, tags = [], { tagHead = false } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "infernal-ver-test-"));
  runGit(dir, ["init", "-q", "-b", "main"]);
  runGit(dir, ["config", "user.email", "test@example.invalid"]);
  runGit(dir, ["config", "user.name", "Test"]);
  fs.mkdirSync(path.join(dir, "app"), { recursive: true });
  fs.writeFileSync(path.join(dir, "app/pubspec.yaml"), `name: infernal_ink_steel\nversion: ${pubspecVersion}+18\n`);
  runGit(dir, ["add", "."]);
  runGit(dir, ["commit", "-q", "-m", "initial"]);

  for (const tag of tags) {
    runGit(dir, ["tag", tag]);
  }
  if (!tagHead && tags.length > 0) {
    fs.writeFileSync(path.join(dir, "README.md"), "next commit\n");
    runGit(dir, ["add", "README.md"]);
    runGit(dir, ["commit", "-q", "-m", "after tag"]);
  }
  return dir;
}

function resolve(repoDir, env = {}) {
  const res = spawnSync("bash", [RESOLVER], {
    encoding: "utf8",
    env: {
      ...process.env,
      APP_ROOT_DIR: repoDir,
      RESOLVE_VERSION_FETCH_TAGS: "0",
      VERCEL_ENV: "",
      VERCEL_GIT_COMMIT_REF: "",
      ...env,
    },
  });
  assert.equal(res.status, 0, res.stderr);
  return res.stdout.trim();
}

test("preview nightly and rc continue from latest stable tag", () => {
  const dir = makeRepo("1.0.18", ["v1.0.18", "v1.0.19", "v1.0.19-rc.3"]);
  try {
    assert.equal(resolve(dir, { VERCEL_ENV: "preview", VERCEL_GIT_COMMIT_REF: "nightly" }), "1.0.19");
    assert.equal(resolve(dir, { VERCEL_ENV: "preview", VERCEL_GIT_COMMIT_REF: "rc" }), "1.0.19");
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("untagged production main commit auto-increments patch past latest stable tag", () => {
  const dir = makeRepo("1.0.18", ["v1.0.18", "v1.0.19"]);
  try {
    assert.equal(resolve(dir, { VERCEL_ENV: "production", VERCEL_GIT_COMMIT_REF: "main" }), "1.0.20");
    assert.equal(resolve(dir, { VERCEL_ENV: "production" }), "1.0.20");
    assert.equal(resolve(dir, { VERCEL_GIT_COMMIT_REF: "main" }), "1.0.20");
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("already-tagged production HEAD reuses exact tag without double bumping", () => {
  const dir = makeRepo("1.0.18", ["v1.0.18", "v1.0.19"], { tagHead: true });
  try {
    assert.equal(resolve(dir, { VERCEL_ENV: "production", VERCEL_GIT_COMMIT_REF: "main" }), "1.0.19");
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("explicit minor/major bump in pubspec wins over older stable tag", () => {
  const dir = makeRepo("1.1.0", ["v1.0.18", "v1.0.19"]);
  try {
    assert.equal(resolve(dir, { VERCEL_ENV: "production", VERCEL_GIT_COMMIT_REF: "main" }), "1.1.0");
    assert.equal(resolve(dir, { VERCEL_ENV: "preview", VERCEL_GIT_COMMIT_REF: "nightly" }), "1.1.0");
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("falls back to pubspec when no stable tags exist and ignores prereleases", () => {
  const dir = makeRepo("1.0.18", ["v1.0.19-nightly.1", "v1.0.19-rc.1"]);
  try {
    assert.equal(resolve(dir, { VERCEL_ENV: "production", VERCEL_GIT_COMMIT_REF: "main" }), "1.0.18");
    assert.equal(resolve(dir, { VERCEL_ENV: "preview", VERCEL_GIT_COMMIT_REF: "nightly" }), "1.0.18");
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test("fetches tags from remote even in a shallow clone", () => {
  const origin = makeRepo("1.0.18", ["v1.0.19"]);
  const shallowParent = fs.mkdtempSync(path.join(os.tmpdir(), "infernal-ver-shallow-"));
  const clone = path.join(shallowParent, "repo");
  try {
    runGit(shallowParent, ["clone", "--depth", "1", "--no-tags", `file://${origin}`, clone]);
    assert.equal(
      resolve(clone, {
        RESOLVE_VERSION_FETCH_TAGS: "1",
        VERCEL_ENV: "production",
        VERCEL_GIT_COMMIT_REF: "main",
      }),
      "1.0.20",
    );
  } finally {
    fs.rmSync(origin, { recursive: true, force: true });
    fs.rmSync(shallowParent, { recursive: true, force: true });
  }
});

test("resolves tags via ls-remote when .git is absent (Vercel build)", () => {
  const origin = makeRepo("1.0.18", ["v1.0.19"], { tagHead: true });
  const taggedSha = runGit(origin, ["rev-parse", "HEAD"]);
  const gitlessDir = fs.mkdtempSync(path.join(os.tmpdir(), "infernal-ver-gitless-"));
  try {
    fs.mkdirSync(path.join(gitlessDir, "app"), { recursive: true });
    fs.writeFileSync(path.join(gitlessDir, "app/pubspec.yaml"), "name: infernal_ink_steel\nversion: 1.0.18+18\n");
    const remoteEnv = {
      RESOLVE_VERSION_FETCH_TAGS: "1",
      RESOLVE_VERSION_REMOTE_URL: `file://${origin}`,
    };
    assert.equal(resolve(gitlessDir, { ...remoteEnv, VERCEL_ENV: "preview", VERCEL_GIT_COMMIT_REF: "nightly" }), "1.0.19");
    assert.equal(
      resolve(gitlessDir, { ...remoteEnv, VERCEL_ENV: "production", VERCEL_GIT_COMMIT_REF: "main", VERCEL_GIT_COMMIT_SHA: "0".repeat(40) }),
      "1.0.20",
    );
    assert.equal(
      resolve(gitlessDir, { ...remoteEnv, VERCEL_ENV: "production", VERCEL_GIT_COMMIT_REF: "main", VERCEL_GIT_COMMIT_SHA: taggedSha }),
      "1.0.19",
    );
  } finally {
    fs.rmSync(origin, { recursive: true, force: true });
    fs.rmSync(gitlessDir, { recursive: true, force: true });
  }
});

test("build-vercel.sh uses resolve_build_version.sh and updates version.json", () => {
  const script = fs.readFileSync(path.join(ROOT_DIR, "build-vercel.sh"), "utf8");
  assert.ok(script.includes("resolve_build_version.sh"));
  assert.ok(script.includes("build/web/version.json"));
  assert.ok(script.includes("--dart-define=APP_VERSION="));
});
