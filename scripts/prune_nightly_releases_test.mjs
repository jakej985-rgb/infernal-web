import test from "node:test";
import assert from "node:assert/strict";
import {
  parseNightlyTag,
  parseSemver,
  selectNightlyTagsToPrune,
} from "./prune_nightly_releases.mjs";

test("parseSemver and parseNightlyTag match only strict expected tag formats", () => {
  assert.deepEqual(parseSemver("v1.0.33"), { major: 1, minor: 0, patch: 33, tag: "v1.0.33" });
  assert.equal(parseSemver("v1.0.33-rc.1"), null);
  assert.equal(parseSemver("v1.0.33-nightly.1"), null);
  assert.equal(parseSemver("release-1.0.33"), null);

  assert.deepEqual(parseNightlyTag("v1.0.29-nightly.2"), {
    major: 1,
    minor: 0,
    patch: 29,
    build: 2,
    baseTag: "v1.0.29",
    tag: "v1.0.29-nightly.2",
  });
  assert.equal(parseNightlyTag("v1.0.29"), null);
  assert.equal(parseNightlyTag("v1.0.29-rc.1"), null);
  assert.equal(parseNightlyTag("v1.0.29-nightly.abc"), null);
});

test("selectNightlyTagsToPrune keeps v1.0.29+ when latest stable is v1.0.33 (keepStableCount=5)", () => {
  const tags = [
    "v1.0.33",
    "v1.0.32",
    "v1.0.31",
    "v1.0.30",
    "v1.0.29",
    "v1.0.28",
    "v1.0.27",
    "v1.0.33-rc.2",
    "v1.0.27-rc.1",
    "v1.0.33-nightly.2",
    "v1.0.33-nightly.1",
    "v1.0.32-nightly.1",
    "v1.0.31-nightly.1",
    "v1.0.30-nightly.1",
    "v1.0.29-nightly.1",
    "v1.0.28-nightly.2",
    "v1.0.28-nightly.1",
    "v1.0.2-nightly.1",
    "misc-tag",
  ];

  const plan = selectNightlyTagsToPrune(tags, 5);
  assert.equal(plan.latestStable, "v1.0.33");
  assert.equal(plan.cutoff, "v1.0.29");
  assert.deepEqual(plan.keep, [
    "v1.0.33-nightly.2",
    "v1.0.33-nightly.1",
    "v1.0.32-nightly.1",
    "v1.0.31-nightly.1",
    "v1.0.30-nightly.1",
    "v1.0.29-nightly.1",
  ]);
  // Sorted oldest first; stable, RC, and non-matching tags are never pruned
  assert.deepEqual(plan.prune, [
    "v1.0.2-nightly.1",
    "v1.0.28-nightly.1",
    "v1.0.28-nightly.2",
  ]);
});

test("selectNightlyTagsToPrune handles minor/major ordering and fewer than K stable releases", () => {
  const few = selectNightlyTagsToPrune(["v1.0.2", "v1.0.1", "v1.0.0-nightly.1"], 5);
  assert.equal(few.cutoff, null);
  assert.deepEqual(few.prune, []);
  assert.deepEqual(few.keep, ["v1.0.0-nightly.1"]);

  const crossMinor = selectNightlyTagsToPrune([
    "v1.1.0",
    "v1.0.10",
    "v1.0.9",
    "v1.0.8",
    "v1.0.2",
    "v1.0.10-nightly.1",
    "v1.0.2-nightly.1",
    "v1.0.1-nightly.1",
    "v1.0.0-nightly.1",
  ], 5);
  assert.equal(crossMinor.cutoff, "v1.0.2");
  assert.deepEqual(crossMinor.prune, ["v1.0.0-nightly.1", "v1.0.1-nightly.1"]);
});

test("selectNightlyTagsToPrune rejects invalid keepStableCount", () => {
  assert.throws(() => selectNightlyTagsToPrune(["v1.0.0"], 0));
  assert.throws(() => selectNightlyTagsToPrune(["v1.0.0"], -1));
  assert.throws(() => selectNightlyTagsToPrune(["v1.0.0"], 1.5));
});
