#!/usr/bin/env node
// Prunes superseded `vX.Y.Z-nightly.N` GitHub prereleases and git tags once
// they fall below the retention cutoff of the latest K stable `vX.Y.Z` releases.
//
// Default retention: keepStableCount = 5 (current main + 4 prior stable lines).
// Example: when latest stable is v1.0.33 (33, 32, 31, 30, 29), cutoff is v1.0.29,
// so all `v1.0.28-nightly.*` and lower are pruned while `v1.0.29-nightly.*`+ are kept.
// Stable `vX.Y.Z` and RC `vX.Y.Z-rc.N` tags/releases are NEVER touched.
//
// Defaults to --dry-run unless --apply is explicitly passed.

import { execFileSync } from "node:child_process";
import { pathToFileURL } from "node:url";

const STABLE_TAG_RE = /^v(\d+)\.(\d+)\.(\d+)$/;
const NIGHTLY_TAG_RE = /^v(\d+)\.(\d+)\.(\d+)-nightly\.(\d+)$/;

export function parseSemver(tag) {
  const m = STABLE_TAG_RE.exec(String(tag ?? "").trim());
  if (!m) return null;
  return {
    major: Number(m[1]),
    minor: Number(m[2]),
    patch: Number(m[3]),
    tag: `v${m[1]}.${m[2]}.${m[3]}`,
  };
}

export function parseNightlyTag(tag) {
  const m = NIGHTLY_TAG_RE.exec(String(tag ?? "").trim());
  if (!m) return null;
  return {
    major: Number(m[1]),
    minor: Number(m[2]),
    patch: Number(m[3]),
    build: Number(m[4]),
    baseTag: `v${m[1]}.${m[2]}.${m[3]}`,
    tag: `v${m[1]}.${m[2]}.${m[3]}-nightly.${m[4]}`,
  };
}

export function compareSemver(a, b) {
  if (a.major !== b.major) return a.major - b.major;
  if (a.minor !== b.minor) return a.minor - b.minor;
  return a.patch - b.patch;
}

export function selectNightlyTagsToPrune(allTags, keepStableCount = 5) {
  if (!Number.isInteger(keepStableCount) || keepStableCount < 1) {
    throw new Error(`Invalid keepStableCount: ${keepStableCount}`);
  }

  const stableMap = new Map();
  const nightlyTags = [];
  for (const raw of allTags) {
    const t = String(raw ?? "").trim();
    if (!t) continue;
    const stable = parseSemver(t);
    if (stable) {
      stableMap.set(stable.tag, stable);
      continue;
    }
    const nightly = parseNightlyTag(t);
    if (nightly) {
      nightlyTags.push(nightly);
    }
  }

  const stables = Array.from(stableMap.values()).sort((a, b) => compareSemver(b, a));
  nightlyTags.sort((a, b) => compareSemver(b, a) || b.build - a.build);

  if (stables.length < keepStableCount) {
    return {
      cutoff: null,
      latestStable: stables[0]?.tag ?? null,
      keptStableLines: stables.map((s) => s.tag),
      keep: nightlyTags.map((n) => n.tag),
      prune: [],
    };
  }

  const cutoff = stables[keepStableCount - 1];
  const keep = [];
  const prune = [];
  for (const n of nightlyTags) {
    if (compareSemver(n, cutoff) < 0) {
      prune.push(n.tag);
    } else {
      keep.push(n.tag);
    }
  }
  prune.reverse(); // oldest first

  return {
    cutoff: cutoff.tag,
    latestStable: stables[0].tag,
    keptStableLines: stables.slice(0, keepStableCount).map((s) => s.tag),
    keep,
    prune,
  };
}

function parseArgs(argv) {
  let apply = false;
  let keepStable = Number(process.env.KEEP_STABLE_VERSIONS || "5");
  for (const arg of argv) {
    if (arg === "--apply") {
      apply = true;
    } else if (arg === "--dry-run") {
      apply = false;
    } else if (arg.startsWith("--keep-stable=")) {
      keepStable = Number(arg.slice("--keep-stable=".length));
    } else {
      throw new Error(`Unknown argument: ${arg}`);
    }
  }
  if (!Number.isInteger(keepStable) || keepStable < 1) {
    throw new Error(`--keep-stable must be a positive integer (got ${keepStable}).`);
  }
  return { apply, keepStable };
}

function listTags() {
  const out = execFileSync("git", ["tag", "-l", "v*"], { encoding: "utf8" });
  return out.split(/\r?\n/).map((line) => line.trim()).filter(Boolean);
}

function deleteNightlyReleaseAndTag(tag) {
  if (!parseNightlyTag(tag)) {
    throw new Error(`Refusing to delete non-nightly tag: ${tag}`);
  }
  let hasRelease = false;
  try {
    execFileSync("gh", ["release", "view", tag], { stdio: "ignore" });
    hasRelease = true;
  } catch {
    hasRelease = false;
  }
  if (hasRelease) {
    execFileSync("gh", ["release", "delete", tag, "--yes"], { stdio: "inherit" });
  }
  execFileSync("git", ["push", "origin", `:refs/tags/${tag}`], { stdio: "inherit" });
}

function main() {
  const { apply, keepStable } = parseArgs(process.argv.slice(2));
  const tags = listTags();
  const plan = selectNightlyTagsToPrune(tags, keepStable);

  console.log(`Latest stable: ${plan.latestStable ?? "none"}`);
  console.log(`Keep stable lines (${keepStable}): ${plan.keptStableLines.join(", ") || "none"}`);
  console.log(`Cutoff (keep >= cutoff): ${plan.cutoff ?? "none (insufficient stable releases)"}`);
  console.log(`Nightly tags to KEEP: ${plan.keep.length}`);
  console.log(`Nightly tags to PRUNE: ${plan.prune.length}`);

  if (plan.prune.length === 0) {
    console.log("Nothing to prune.");
    return;
  }
  if (!apply) {
    console.log("DRY RUN — pass --apply to delete the following nightly releases/tags:");
    for (const tag of plan.prune) console.log(`  would prune ${tag}`);
    return;
  }

  for (const tag of plan.prune) {
    console.log(`Pruning ${tag}...`);
    deleteNightlyReleaseAndTag(tag);
  }
  console.log(`Pruned ${plan.prune.length} superseded nightly release(s)/tag(s).`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main();
}
