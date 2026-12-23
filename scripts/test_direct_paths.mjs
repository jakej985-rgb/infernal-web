// Regression test for direct app paths in the Vercel web output.
//
// Vercel rewrites direct paths such as /register and /register/claim to the
// Flutter app shell. This test checks that:
// 1. vercel.json does not combine cleanUrls with an .html rewrite destination.
// 2. The generated Build Output API routes serve index.html for direct app
//    paths, serve real files as files, and keep missing assets as 404.

import fs from "node:fs";
import http from "node:http";
import path from "node:path";
import { fileURLToPath } from "node:url";

const ROOT_DIR = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const OUTPUT_DIR = path.resolve(
  process.env.VERCEL_OUTPUT_DIR || path.join(ROOT_DIR, ".vercel", "output"),
);
const STATIC_DIR = path.join(OUTPUT_DIR, "static");
const INDEX_FILE = path.join(STATIC_DIR, "index.html");
const CONFIG_FILE = path.join(OUTPUT_DIR, "config.json");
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

function readJson(file) {
  if (!fs.existsSync(file)) {
    throw new Error(`Missing build file: ${file}`);
  }
  return JSON.parse(fs.readFileSync(file, "utf8"));
}

function sourceMatches(source, pathname) {
  // vercel.json rewrites use path-to-regexp syntax. The fallback pattern is
  // also a valid regular expression once anchored to the full path.
  return new RegExp(`^${source}$`).test(pathname);
}

function checkVercelJson() {
  const config = readJson(VERCEL_JSON);
  const rewrites = Array.isArray(config.rewrites) ? config.rewrites : [];
  const htmlRewrite = rewrites.find(
    (route) =>
      typeof route.destination === "string" &&
      route.destination.split("?")[0].endsWith(".html"),
  );
  check(
    "vercel.json does not combine cleanUrls with an .html rewrite destination",
    !(config.cleanUrls === true && htmlRewrite),
    config,
  );

  const directPaths = [
    "/register",
    "/register/claim",
    "/login",
    "/admin/requests",
  ];
  for (const pathname of directPaths) {
    const route = rewrites.find(
      (candidate) =>
        typeof candidate.source === "string" &&
        sourceMatches(candidate.source, pathname) &&
        typeof candidate.destination === "string" &&
        (candidate.destination.split("?")[0] === "/index.html" ||
          candidate.destination.split("?")[0] === "/" ||
          (config.cleanUrls === true &&
            candidate.destination.split("?")[0] === "/index")),
    );
    check(
      `vercel.json rewrites direct path ${pathname} to the app shell`,
      Boolean(route),
      rewrites,
    );
  }

  for (const pathname of [
    "/assets/does-not-exist.js",
    "/does-not-exist.js",
    "/register.html",
  ]) {
    const route = rewrites.find(
      (candidate) =>
        typeof candidate.source === "string" &&
        sourceMatches(candidate.source, pathname),
    );
    check(
      `vercel.json does not rewrite missing file ${pathname} to the app shell`,
      !route,
      rewrites,
    );
  }
}

function loadBuildOutput() {
  if (!fs.existsSync(INDEX_FILE)) {
    throw new Error(`Missing built app shell: ${INDEX_FILE}`);
  }
  const config = readJson(CONFIG_FILE);
  const routes = Array.isArray(config.routes) ? config.routes : [];
  check("build output config uses version 3", config.version === 3, config);
  check(
    "build output config has no cleanUrls setting",
    !Object.prototype.hasOwnProperty.call(config, "cleanUrls"),
    config,
  );

  const filesystemIndex = routes.findIndex(
    (route) => route.handle === "filesystem",
  );
  const fallbackIndex = routes.findIndex(
    (route) =>
      typeof route.src === "string" &&
      (route.dest === "/index.html" || route.dest === "/") &&
      !route.status,
  );
  check(
    "build output config checks files before the app shell fallback",
    filesystemIndex >= 0 && fallbackIndex > filesystemIndex,
    routes,
  );
  check(
    "build output config has an explicit 404 rule for missing assets",
    routes.some(
      (route) =>
        route.status === 404 &&
        typeof route.src === "string" &&
        route.src.includes("assets"),
    ),
    routes,
  );

  const compiled = routes.map((route) =>
    route.src
      ? // Match Vercel's route normalization: src is anchored to the path.
        { ...route, regex: new RegExp(`^(?:${route.src})$`) }
      : route,
  );
  const indexBody = fs.readFileSync(INDEX_FILE, "utf8");

  function normalizePath(pathname) {
    try {
      return decodeURIComponent(pathname);
    } catch {
      return null;
    }
  }

  function staticFileFor(pathname) {
    const decoded = normalizePath(pathname);
    if (decoded === null) return null;
    const relative = decoded.replace(/^\/+/, "");
    const filePath = path.join(STATIC_DIR, relative);
    if (
      !filePath.startsWith(`${STATIC_DIR}${path.sep}`) &&
      filePath !== STATIC_DIR
    ) {
      return null;
    }
    if (!relative) return INDEX_FILE;
    if (!fs.existsSync(filePath)) return null;
    if (fs.statSync(filePath).isDirectory()) return null;
    return filePath;
  }

  function resolveRequest(rawPathname) {
    const pathname = normalizePath(rawPathname);
    if (pathname === null) return { status: 400 };
    for (const route of compiled) {
      if (route.handle === "filesystem") {
        const file = staticFileFor(pathname);
        if (file) return { status: 200, file };
        continue;
      }
      if (!route.regex || !route.regex.test(pathname)) continue;
      if (route.status) return { status: route.status };
      if (route.dest) {
        const target = route.dest.split("?")[0];
        const file =
          target === "/" || target === "/index.html"
            ? INDEX_FILE
            : staticFileFor(target);
        return file ? { status: 200, file } : { status: 404 };
      }
    }
    return { status: 404 };
  }

  return { resolveRequest, staticFileFor, indexBody };
}

function startServer(resolveRequest) {
  return new Promise((resolve, reject) => {
    const mimeTypes = {
      ".html": "text/html; charset=utf-8",
      ".js": "text/javascript; charset=utf-8",
      ".json": "application/json; charset=utf-8",
      ".css": "text/css; charset=utf-8",
      ".wasm": "application/wasm",
    };
    const server = http.createServer((req, res) => {
      const url = new URL(req.url, "http://127.0.0.1");
      const result = resolveRequest(url.pathname);
      if (result.status !== 200 || !result.file) {
        res.writeHead(result.status, { "Content-Type": "text/plain" }).end();
        return;
      }
      res.writeHead(200, {
        "Content-Type":
          mimeTypes[path.extname(result.file).toLowerCase()] ||
          "application/octet-stream",
      });
      res.end(fs.readFileSync(result.file));
    });
    server.once("error", reject);
    server.listen(0, "127.0.0.1", () => resolve(server));
  });
}

async function main() {
  checkVercelJson();
  const { resolveRequest, staticFileFor, indexBody } = loadBuildOutput();
  const server = await startServer(resolveRequest);
  const address = server.address();
  const base = `http://127.0.0.1:${address.port}`;
  try {
    const directPaths = [
      "/",
      "/register",
      "/register/",
      "/register/claim",
      "/register/claim?id=req-1&token=token-1",
      "/login",
      "/admin/requests",
    ];
    for (const pathname of directPaths) {
      const response = await fetch(`${base}${pathname}`);
      const body = await response.text();
      check(
        `direct path ${pathname} returns the app shell`,
        response.status === 200 &&
          (response.headers.get("content-type") || "").includes("text/html") &&
          body === indexBody,
        { status: response.status, body: body.slice(0, 80) },
      );
    }

    const assetPath = [
      "/flutter_bootstrap.js",
      "/main.dart.js",
      "/manifest.json",
    ].find((candidate) => staticFileFor(candidate));
    check("built output contains a static asset to test", Boolean(assetPath));
    const assetResponse = await fetch(`${base}${assetPath}`);
    const assetBody = await assetResponse.text();
    check(
      `existing asset ${assetPath} is served as a file`,
      assetResponse.status === 200 &&
        assetBody !== indexBody &&
        !(assetResponse.headers.get("content-type") || "").includes("text/html"),
      {
        status: assetResponse.status,
        contentType: assetResponse.headers.get("content-type"),
      },
    );

    for (const pathname of [
      "/assets/does-not-exist.js",
      "/assets/",
      "/does-not-exist.js",
      "/register.html",
    ]) {
      const response = await fetch(`${base}${pathname}`);
      check(
        `missing asset or file ${pathname} returns 404`,
        response.status === 404,
        response.status,
      );
    }
  } finally {
    await new Promise((resolve) => server.close(resolve));
  }
  console.log(`All ${passed} direct path checks passed.`);
}

main().catch((error) => {
  console.error(error?.stack || String(error));
  process.exit(1);
});
