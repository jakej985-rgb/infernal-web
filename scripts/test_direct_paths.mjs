// Regression test for direct app paths in the built Flutter web output.
// vercel.json owns the SPA rewrite; Vercel serves app/build/web as static files.

import fs from "node:fs";
import http from "node:http";
import path from "node:path";
import { fileURLToPath } from "node:url";

const ROOT_DIR = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const STATIC_DIR = path.resolve(
  process.env.DIRECT_PATHS_WEB_DIR || path.join(ROOT_DIR, "app", "build", "web"),
);
const VERCEL_JSON = path.join(ROOT_DIR, "vercel.json");

let passed = 0;
function check(name, condition, detail) {
  if (!condition) {
    const suffix =
      detail === undefined ? "" : `\n  Got: ${JSON.stringify(detail)}`;
    throw new Error(`FAIL: ${name}${suffix}`);
  }
  passed += 1;
  console.log(`PASS ${name}`);
}

const config = JSON.parse(fs.readFileSync(VERCEL_JSON, "utf8"));
const rewrites = Array.isArray(config.rewrites) ? config.rewrites : [];
const htmlRewrite = rewrites.find(
  (route) =>
    typeof route.destination === "string" &&
    route.destination.split("?")[0].endsWith(".html"),
);
check(
  "vercel.json does not combine cleanUrls with an .html rewrite destination",
  !(config.cleanUrls && htmlRewrite),
  config,
);

const fallback = rewrites.find(
  (route) =>
    route.destination === "/index.html" ||
    (config.cleanUrls && route.destination === "/index"),
);
check("vercel.json has an app shell fallback rewrite", Boolean(fallback), rewrites);
check(
  "vercel.json fallback source is the expected asset-aware pattern",
  fallback.source === "/((?!assets/|.*\\..*$).*)",
  fallback,
);

// The source is path-to-regexp syntax. This fixed pattern is also a valid
// regular expression, so anchor it to test full-path matching.
const matchesFallback = (pathname) =>
  new RegExp(`^${fallback.source}$`).test(pathname);
for (const pathname of [
  "/register",
  "/register/",
  "/register/claim",
  "/login",
  "/admin/requests",
]) {
  check(
    `fallback rewrites direct path ${pathname}`,
    matchesFallback(pathname),
    fallback,
  );
}
for (const pathname of [
  "/assets/does-not-exist.js",
  "/does-not-exist.js",
  "/register.html",
]) {
  check(
    `fallback leaves missing file ${pathname} unmatched`,
    !matchesFallback(pathname),
    fallback,
  );
}

const indexFile = path.join(STATIC_DIR, "index.html");
const bootstrapFile = path.join(STATIC_DIR, "flutter_bootstrap.js");
check("built app shell exists", fs.existsSync(indexFile), indexFile);
check("built Flutter bootstrap exists", fs.existsSync(bootstrapFile), bootstrapFile);
const indexBody = fs.readFileSync(indexFile, "utf8");
const bootstrapBody = fs.readFileSync(bootstrapFile);
check(
  "built app shell loads Flutter",
  indexBody.includes("flutter_bootstrap.js"),
  indexBody.slice(0, 200),
);

// Serve the two built files with the same order as Vercel: existing files
// first, then the app shell rewrite for non-file paths.
const server = http.createServer((req, res) => {
  let pathname;
  try {
    pathname = decodeURIComponent(new URL(req.url, "http://127.0.0.1").pathname);
  } catch {
    res.writeHead(400, { "Content-Type": "text/plain" }).end();
    return;
  }
  if (pathname === "/flutter_bootstrap.js") {
    res.writeHead(200, { "Content-Type": "text/javascript; charset=utf-8" });
    res.end(bootstrapBody);
    return;
  }
  if (pathname === "/" || pathname === "/index.html" || matchesFallback(pathname)) {
    res.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
    res.end(indexBody);
    return;
  }
  res.writeHead(404, { "Content-Type": "text/plain" }).end();
});

await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
const base = `http://127.0.0.1:${server.address().port}`;
try {
  for (const pathname of [
    "/",
    "/register",
    "/register/claim",
    "/register/claim?id=req-1&token=token-1",
    "/login",
    "/admin/requests",
  ]) {
    const response = await fetch(`${base}${pathname}`);
    const body = await response.text();
    check(
      `direct path ${pathname} returns the app shell`,
      response.status === 200 &&
        (response.headers.get("content-type") || "").includes("text/html") &&
        body === indexBody,
      response.status,
    );
  }

  const assetResponse = await fetch(`${base}/flutter_bootstrap.js`);
  const assetBody = await assetResponse.text();
  check(
    "existing static asset is served as a file",
    assetResponse.status === 200 &&
      assetBody !== indexBody &&
      assetBody === bootstrapBody.toString("utf8"),
    assetResponse.status,
  );
  for (const pathname of [
    "/assets/does-not-exist.js",
    "/does-not-exist.js",
    "/register.html",
  ]) {
    const response = await fetch(`${base}${pathname}`);
    check(`missing file ${pathname} returns 404`, response.status === 404, response.status);
  }
} finally {
  await new Promise((resolve) => server.close(resolve));
}
console.log(`All ${passed} direct path checks passed.`);
