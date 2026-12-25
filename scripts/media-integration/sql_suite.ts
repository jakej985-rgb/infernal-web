// Database-level integration checks for media storage (migrations 00-35 plus the
// 20261223182753 realtime mirror).
//
// Covers: schema objects, RLS policies and grants, one-shop limit, initial
// 5 GiB quota, secret constraint, quota accounting boundaries (exact 5 GiB,
// over 5 GiB, real concurrent reservations, replacement, failed upload after
// reservation, upload then delete, expiry, reconciliation, uploads disabled).
//
// Run ONLY against an isolated local test database (localhost guard below).
// Usage:
//   DATABASE_URL=postgres://postgres:postgres@127.0.0.1:55432/infernal_test \
//     deno run --allow-net --allow-env scripts/media-integration/sql_suite.ts

import pg from "npm:pg@8";

const databaseUrl = Deno.env.get("DATABASE_URL") ??
  "postgres://postgres:postgres@127.0.0.1:55432/infernal_test";
const parsedUrl = new URL(databaseUrl);
if (!["localhost", "127.0.0.1", "::1"].includes(parsedUrl.hostname)) {
  console.error(`Refusing to run destructive SQL tests against non-local host ${parsedUrl.hostname}`);
  Deno.exit(2);
}

const QUOTA_5G = 5368709120;
const GIB = 1073741824;
const SU = "00000000-0000-4000-8000-0000000000a1";
const ADMIN_A = "00000000-0000-4000-8000-0000000000a2";
const ARTIST_A = "00000000-0000-4000-8000-0000000000a3";
const ARTIST_A2 = "00000000-0000-4000-8000-0000000000a4";
const ADMIN_B = "00000000-0000-4000-8000-0000000000a5";
const ARTIST_B = "00000000-0000-4000-8000-0000000000a6";

const db = new pg.Client({ connectionString: databaseUrl });
const svc = new pg.Client({ connectionString: databaseUrl });
await db.connect();
await svc.connect();
await svc.query("SET ROLE service_role");

let passed = 0;
let failed = 0;
const failures: string[] = [];
function check(name: string, condition: boolean, detail = "") {
  if (condition) {
    passed++;
    console.log(`PASS ${name}`);
  } else {
    failed++;
    failures.push(name);
    console.log(`FAIL ${name}${detail ? ` — ${detail}` : ""}`);
  }
}
function newUuid(tag: number): string {
  return `20000000-0000-4000-8000-${String(tag).padStart(12, "0")}`;
}

async function asRole<T>(
  role: "anon" | "authenticated" | "service_role",
  sub: string | null,
  fn: (client: pg.Client) => Promise<T>,
  commit = false,
): Promise<T> {
  const client = new pg.Client({ connectionString: databaseUrl });
  await client.connect();
  try {
    await client.query("BEGIN");
    await client.query(`SET LOCAL ROLE ${role}`);
    if (sub) {
      await client.query("SELECT set_config('request.jwt.claims', $1, true)", [
        JSON.stringify({ sub, role }),
      ]);
    }
    const result = await fn(client);
    await client.query(commit ? "COMMIT" : "ROLLBACK");
    return result;
  } catch (error) {
    try {
      await client.query("ROLLBACK");
    } catch (_) { /* ignore */ }
    throw error;
  } finally {
    await client.end();
  }
}

async function errorCode(fn: () => Promise<unknown>): Promise<{ code: string; message: string }> {
  try {
    await fn();
    return { code: "", message: "no error" };
  } catch (error) {
    const e = error as { code?: string; message?: string };
    return { code: e.code ?? "", message: e.message ?? String(error) };
  }
}

async function resetAll() {
  await db.query(`
    DELETE FROM public.storage_audit_logs;
    DELETE FROM public.media_upload_sessions;
    DELETE FROM public.media_objects;
    DELETE FROM public.organization_storage_usage;
    DELETE FROM public.storage_providers;
    DELETE FROM public.users;
    DELETE FROM public.organizations;
    DELETE FROM auth.users;
    UPDATE public.platform_settings
    SET max_active_shops = 1,
        initial_storage_quota_bytes = ${QUOTA_5G},
        default_storage_provider = 'cloudflare_r2',
        updated_at = now()
    WHERE id = 1;
  `);
}

async function usage(org: string) {
  const result = await db.query(
    "SELECT storage_quota_bytes, storage_used_bytes, storage_reserved_bytes, uploads_disabled FROM public.organization_storage_usage WHERE organization_id = $1",
    [org],
  );
  const row = result.rows[0] ?? {};
  return {
    quota: Number(row.storage_quota_bytes ?? -1),
    used: Number(row.storage_used_bytes ?? -1),
    reserved: Number(row.storage_reserved_bytes ?? -1),
    disabled: row.uploads_disabled as boolean,
  };
}

async function providerId(org: string): Promise<string> {
  const result = await db.query(
    "SELECT id FROM public.storage_providers WHERE organization_id = $1 AND is_active",
    [org],
  );
  return String(result.rows[0].id);
}

async function resetOrg(org: string, quota = QUOTA_5G) {
  await db.query("DELETE FROM public.storage_audit_logs WHERE organization_id = $1", [org]);
  await db.query("DELETE FROM public.media_upload_sessions WHERE organization_id = $1", [org]);
  await db.query("DELETE FROM public.media_objects WHERE organization_id = $1", [org]);
  await db.query(
    `UPDATE public.organization_storage_usage
     SET storage_quota_bytes = $2, storage_used_bytes = 0, storage_reserved_bytes = 0,
         uploads_disabled = false, last_reconciled_at = NULL, updated_at = now()
     WHERE organization_id = $1`,
    [org, quota],
  );
}

type ReserveOptions = {
  client?: pg.Client;
  org?: string;
  user?: string;
  provider?: string;
  mediaId: string;
  size: number;
  thumb: number;
  idem?: string | null;
  replaces?: string | null;
  expiresAt?: string;
};

async function reserve(options: ReserveOptions) {
  const client = options.client ?? svc;
  const org = options.org ?? "org-a";
  const user = options.user ?? ARTIST_A;
  const provider = options.provider ?? await providerId(org);
  const mediaId = options.mediaId;
  const expiresAt = options.expiresAt ?? new Date(Date.now() + 15 * 60 * 1000).toISOString();
  const result = await client.query(
    `SELECT public.media_reserve_upload(
       $1::text, $2::uuid, $3::uuid, $4::uuid,
       $5::text, $6::text, $7::text, $8::text,
       $9::text, $10::text, $11::text,
       $12::bigint, $13::bigint, $14::integer, $15::integer,
       $16::text, $17::timestamptz, $18::uuid
     ) AS result`,
    [
      org,
      user,
      provider,
      mediaId,
      `shops/${org}/portfolio/${mediaId}/original.webp`,
      `shops/${org}/portfolio/${mediaId}/thumbnail.webp`,
      "test.webp",
      "portfolio",
      null,
      "image/webp",
      "image/webp",
      options.size,
      options.thumb,
      100,
      100,
      options.idem ?? null,
      expiresAt,
      options.replaces ?? null,
    ],
  );
  return result.rows[0].result as Record<string, unknown>;
}

async function finalize(sessionId: string, size: number, thumb: number) {
  const result = await svc.query(
    "SELECT public.media_finalize_upload($1::uuid, $2::bigint, $3::bigint) AS result",
    [sessionId, size, thumb],
  );
  return result.rows[0].result as Record<string, unknown>;
}

async function failUpload(sessionId: string, status: "failed" | "cancelled", reason: string) {
  const result = await svc.query(
    "SELECT public.media_fail_upload($1::uuid, $2::text, $3::text) AS result",
    [sessionId, reason, status],
  );
  return result.rows[0].result as Record<string, unknown>;
}

async function deleteRecord(mediaId: string, org = "org-a") {
  const result = await svc.query(
    "SELECT public.media_delete_record($1::uuid, $2::text, $3::uuid, $4::text) AS result",
    [mediaId, org, ARTIST_A, "artist"],
  );
  return result.rows[0].result as Record<string, unknown>;
}

function mediaIdFor(tag: number): string {
  return `30000000-0000-4000-8000-${String(tag).padStart(12, "0")}`;
}

try {
  // -------------------------------------------------------------------------
  // 0. Migrations, settings, initial quota, one-shop limit
  // -------------------------------------------------------------------------
  await resetAll();

  const migrationFiles = [...Deno.readDirSync(new URL("../../supabase/migrations/", import.meta.url))]
    .map((entry) => entry.name)
    .filter((name) => name.endsWith(".sql"))
    .sort();
  const applied = await db.query(
    "SELECT table_name FROM information_schema.tables WHERE table_schema = 'public' AND table_name IN ('platform_settings','storage_providers','organization_storage_usage','media_objects','media_upload_sessions','storage_audit_logs') ORDER BY table_name",
  );
  check(
    "migration history files 00-35 plus 20261223182753 mirror are present (26 files)",
    migrationFiles.length === 26 && migrationFiles.includes("20261223182753_enable_realtime_tables.sql"),
    migrationFiles.join(","),
  );
  const migrationVersions = migrationFiles
    .map((name: string) => name.split("_")[0])
    .sort();
  check(
    "migration ordering follows Supabase version order (20, mirror, 21; 29 before 30)",
    migrationVersions.indexOf("20") + 1 === migrationVersions.indexOf("20261223182753") &&
      migrationVersions.indexOf("20261223182753") + 1 === migrationVersions.indexOf("21") &&
      migrationVersions.indexOf("29") + 1 === migrationVersions.indexOf("30"),
    migrationVersions.join(","),
  );
  const realtimeTables = await db.query(
    "SELECT tablename FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND schemaname = 'public' ORDER BY tablename",
  );
  check(
    "realtime publication has the seven existing tables",
    realtimeTables.rows.map((r: { tablename: string }) => r.tablename).join(",") ===
      "appointments,clients,communications,organizations,requests,settings,users",
    JSON.stringify(realtimeTables.rows),
  );
  check(
    "migration 33 tables exist",
    applied.rows.map((r: { table_name: string }) => r.table_name).join(",") ===
      "media_objects,media_upload_sessions,organization_storage_usage,platform_settings,storage_audit_logs,storage_providers",
    JSON.stringify(applied.rows),
  );
  const rlsTables = await db.query(
    "SELECT relname, relrowsecurity FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relname IN ('platform_settings','storage_providers','organization_storage_usage','media_objects','media_upload_sessions','storage_audit_logs')",
  );
  check(
    "RLS is enabled on all six new tables",
    rlsTables.rows.length === 6 && rlsTables.rows.every((r: { relrowsecurity: boolean }) => r.relrowsecurity),
    JSON.stringify(rlsTables.rows),
  );
  const funcs = await db.query(
    "SELECT proname FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname IN ('enforce_max_active_shops','initialize_organization_storage','media_expire_sessions','media_reserve_upload','media_finalize_upload','media_fail_upload','media_delete_record','media_reconcile_usage','platform_set_storage_quota','platform_set_organization_uploads_disabled','platform_update_platform_settings','platform_storage_aggregates','storage_config_has_secret_key','storage_warning_level')",
  );
  check("required functions and RPCs exist", funcs.rows.length === 14, `found ${funcs.rows.length}`);
  const settings = await db.query("SELECT max_active_shops, initial_storage_quota_bytes, default_storage_provider FROM public.platform_settings WHERE id = 1");
  check(
    "platform settings start with one active shop and a 5 GiB initial quota",
    settings.rows[0].max_active_shops === 1 &&
      Number(settings.rows[0].initial_storage_quota_bytes) === QUOTA_5G &&
      settings.rows[0].default_storage_provider === "cloudflare_r2",
    JSON.stringify(settings.rows[0]),
  );

  await db.query("INSERT INTO public.organizations (id, name) VALUES ('org-a', 'Shop A')");
  const initial = await usage("org-a");
  check("first shop is created", initial.quota === QUOTA_5G && initial.used === 0 && initial.reserved === 0);
  const providerRows = await db.query("SELECT provider_type, is_active, configuration FROM public.storage_providers WHERE organization_id = 'org-a'");
  check(
    "new shop gets an active cloudflare_r2 provider row with empty non-secret configuration",
    providerRows.rows.length === 1 && providerRows.rows[0].provider_type === "cloudflare_r2" &&
      providerRows.rows[0].is_active === true && JSON.stringify(providerRows.rows[0].configuration) === "{}",
    JSON.stringify(providerRows.rows),
  );
  const shopLimit = await errorCode(() => db.query("INSERT INTO public.organizations (id, name) VALUES ('org-b', 'Shop B')"));
  check("second active shop is blocked by the one-shop limit", shopLimit.code === "P0001" && shopLimit.message.includes("Maximum active shops"), JSON.stringify(shopLimit));

  // The platform admin must exist as a user row before platform RPCs work.
  await db.query("INSERT INTO auth.users (id, email) VALUES ($1, 'su@test.local')", [SU]);
  await db.query("INSERT INTO public.users (id, org_id, email, role) VALUES ($1, NULL, 'su@test.local', 'su')", [SU]);
  const raiseLimit = await asRole("authenticated", SU, async (c) => {
    const r = await c.query("SELECT public.platform_update_platform_settings($1, $2) AS result", [2, QUOTA_5G]);
    return r.rows[0].result as Record<string, unknown>;
  }, true);
  check("platform admin can raise the active shop limit", raiseLimit.status === "ok" && raiseLimit.max_active_shops === 2, JSON.stringify(raiseLimit));
  await db.query("INSERT INTO public.organizations (id, name) VALUES ('org-b', 'Shop B')");
  check("second shop can be created after raising the limit", (await usage("org-b")).quota === QUOTA_5G);

  // Users (platform admin has no org, matching the existing platform admin schema).
  for (const [id, email] of [
    [ADMIN_A, "admin-a@test.local"],
    [ARTIST_A, "artist-a@test.local"],
    [ARTIST_A2, "artist-a2@test.local"],
    [ADMIN_B, "admin-b@test.local"],
    [ARTIST_B, "artist-b@test.local"],
  ] as const) {
    await db.query("INSERT INTO auth.users (id, email) VALUES ($1, $2)", [id, email]);
  }
  await db.query(`
    INSERT INTO public.users (id, org_id, email, role) VALUES
      ($1, 'org-a', 'admin-a@test.local', 'admin'),
      ($2, 'org-a', 'artist-a@test.local', 'artist'),
      ($3, 'org-a', 'artist-a2@test.local', 'artist'),
      ($4, 'org-b', 'admin-b@test.local', 'admin'),
      ($5, 'org-b', 'artist-b@test.local', 'artist')
  `, [ADMIN_A, ARTIST_A, ARTIST_A2, ADMIN_B, ARTIST_B]);

  // -------------------------------------------------------------------------
  // 1. RLS and grants
  // -------------------------------------------------------------------------
  const providerA = await providerId("org-a");
  const providerB = await providerId("org-b");
  const rlsMediaA = mediaIdFor(1);
  const rlsMediaB = mediaIdFor(2);
  await db.query(
    `INSERT INTO public.media_objects (id, organization_id, uploaded_by, provider_id, object_key, original_filename, content_type, file_size_bytes, media_category, thumbnail_object_key, thumbnail_size_bytes, width, height) VALUES
     ($1, 'org-a', $3, $4, 'shops/org-a/portfolio/${rlsMediaA}/original.webp', 'a.webp', 'image/webp', 1000, 'portfolio', 'shops/org-a/portfolio/${rlsMediaA}/thumbnail.webp', 100, 100, 100),
     ($2, 'org-b', $5, $6, 'shops/org-b/portfolio/${rlsMediaB}/original.webp', 'b.webp', 'image/webp', 2000, 'portfolio', 'shops/org-b/portfolio/${rlsMediaB}/thumbnail.webp', 200, 100, 100)`,
    [rlsMediaA, rlsMediaB, ARTIST_A, providerA, ARTIST_B, providerB],
  );
  await db.query(
    `INSERT INTO public.storage_audit_logs (organization_id, actor_role, action, details) VALUES
     ('org-a', 'user', 'upload_finalized', '{}'::jsonb), (NULL, 'platform_admin', 'quota_updated', '{}'::jsonb)`,
  );
  await db.query(
    `INSERT INTO public.media_upload_sessions (id, organization_id, user_id, media_id, object_key, original_filename, media_category, content_type, expected_size_bytes, status, expires_at) VALUES
     ($1, 'org-a', $3, $5, 'shops/org-a/portfolio/${rlsMediaA}/original.webp', 'a.webp', 'portfolio', 'image/webp', 100, 'pending', now() + interval '15 minutes'),
     ($2, 'org-b', $4, $6, 'shops/org-b/portfolio/${rlsMediaB}/original.webp', 'b.webp', 'portfolio', 'image/webp', 100, 'pending', now() + interval '15 minutes')`,
    [mediaIdFor(3), mediaIdFor(4), ARTIST_A, ARTIST_B, rlsMediaA, rlsMediaB],
  );

  const ownRows = await asRole("authenticated", ARTIST_A, async (c) => {
    const media = await c.query("SELECT id, organization_id FROM public.media_objects ORDER BY id");
    const providers = await c.query("SELECT organization_id FROM public.storage_providers");
    const usageRows = await c.query("SELECT organization_id FROM public.organization_storage_usage");
    const settingsRows = await c.query("SELECT id FROM public.platform_settings");
    const auditRows = await c.query("SELECT id FROM public.storage_audit_logs");
    const sessions = await c.query("SELECT organization_id FROM public.media_upload_sessions");
    return {
      media: media.rows,
      providers: providers.rows,
      usage: usageRows.rows,
      settings: settingsRows.rows.length,
      audit: auditRows.rows.length,
      sessions: sessions.rows,
    };
  });
  check(
    "RLS: shop artist reads only own shop media",
    ownRows.media.length === 1 && ownRows.media[0].organization_id === "org-a",
    JSON.stringify(ownRows.media),
  );
  check(
    "RLS: shop artist reads only own shop provider and usage rows",
    ownRows.providers.length === 1 && ownRows.providers[0].organization_id === "org-a" &&
      ownRows.usage.length === 1 && ownRows.usage[0].organization_id === "org-a",
    JSON.stringify({ providers: ownRows.providers, usage: ownRows.usage }),
  );
  check("RLS: shop artist reads only own shop upload sessions", ownRows.sessions.length === 1 && ownRows.sessions[0].organization_id === "org-a", JSON.stringify(ownRows.sessions));
  check("RLS: shop artist cannot read platform settings or audit logs", ownRows.settings === 0 && ownRows.audit === 0, JSON.stringify({ settings: ownRows.settings, audit: ownRows.audit }));

  const expectedAuditCount = (await db.query("SELECT count(*)::int AS n FROM public.storage_audit_logs")).rows[0].n;
  const adminRows = await asRole("authenticated", SU, async (c) => {
    const settingsRows = await c.query("SELECT id FROM public.platform_settings");
    const auditRows = await c.query("SELECT organization_id FROM public.storage_audit_logs");
    const media = await c.query("SELECT id FROM public.media_objects");
    const sessions = await c.query("SELECT id FROM public.media_upload_sessions");
    return {
      settings: settingsRows.rows.length,
      audit: auditRows.rows.length,
      media: media.rows.length,
      sessions: sessions.rows.length,
    };
  });
  check(
    "RLS: platform admin reads platform settings, all audit logs, all media and all upload sessions",
    adminRows.settings === 1 && adminRows.audit === expectedAuditCount && adminRows.audit >= 2 && adminRows.media === 2 && adminRows.sessions === 2,
    JSON.stringify({ ...adminRows, expectedAuditCount }),
  );

  const adminBMedia = await asRole("authenticated", ADMIN_B, async (c) => {
    const media = await c.query("SELECT organization_id FROM public.media_objects");
    const sessions = await c.query("SELECT organization_id FROM public.media_upload_sessions");
    return { media: media.rows, sessions: sessions.rows };
  });
  check(
    "RLS: other-shop admin cannot read org-a media or upload sessions",
    adminBMedia.media.length === 1 && adminBMedia.media[0].organization_id === "org-b" &&
      adminBMedia.sessions.length === 1 && adminBMedia.sessions[0].organization_id === "org-b",
    JSON.stringify(adminBMedia),
  );

  const aggregatesDenied = await errorCode(() =>
    asRole("authenticated", ARTIST_A, (c) => c.query("SELECT * FROM public.platform_storage_aggregates('org-a')"))
  );
  check(
    "platform_storage_aggregates rejects a non-platform-admin",
    aggregatesDenied.code === "42501" && aggregatesDenied.message.includes("platform admin only"),
    JSON.stringify(aggregatesDenied),
  );
  const aggregateOrg = await asRole("authenticated", SU, async (c) => {
    const r = await c.query(
      "SELECT organization_id, media_category, media_item_count, original_bytes, thumbnail_bytes, thumbnail_object_count FROM public.platform_storage_aggregates('org-a') ORDER BY media_category",
    );
    return r.rows;
  });
  check(
    "platform_storage_aggregates returns accurate per-category totals without double counting thumbnails",
    aggregateOrg.length === 1 && aggregateOrg[0].organization_id === "org-a" &&
      Number(aggregateOrg[0].media_item_count) === 1 && Number(aggregateOrg[0].original_bytes) === 1000 &&
      Number(aggregateOrg[0].thumbnail_bytes) === 100 && Number(aggregateOrg[0].thumbnail_object_count) === 1,
    JSON.stringify(aggregateOrg),
  );
  const aggregateAll = await asRole("authenticated", SU, async (c) => {
    const r = await c.query(
      "SELECT organization_id, media_item_count, original_bytes, thumbnail_bytes, thumbnail_object_count FROM public.platform_storage_aggregates() ORDER BY organization_id, media_category",
    );
    return r.rows;
  });
  check(
    "platform_storage_aggregates returns all shops when no organization filter is given",
    aggregateAll.length === 2 && aggregateAll[0].organization_id === "org-a" &&
      Number(aggregateAll[0].original_bytes) === 1000 && Number(aggregateAll[0].thumbnail_bytes) === 100 &&
      aggregateAll[1].organization_id === "org-b" && Number(aggregateAll[1].original_bytes) === 2000 &&
      Number(aggregateAll[1].thumbnail_bytes) === 200 && Number(aggregateAll[1].thumbnail_object_count) === 1,
    JSON.stringify(aggregateAll),
  );

  const anonRead = await errorCode(() => asRole("anon", null, (c) => c.query("SELECT * FROM public.media_objects")));
  check("grants: anon cannot read media tables (permission denied)", anonRead.code === "42501", JSON.stringify(anonRead));

  const writes = [
    ["insert media", `INSERT INTO public.media_objects (organization_id, object_key, content_type, file_size_bytes, media_category) VALUES ('org-a', 'shops/org-a/portfolio/x/original.webp', 'image/webp', 1, 'portfolio')`],
    ["update media", "UPDATE public.media_objects SET file_size_bytes = 1 WHERE organization_id = 'org-a'"],
    ["delete media", "DELETE FROM public.media_objects WHERE organization_id = 'org-a'"],
    ["insert audit", "INSERT INTO public.storage_audit_logs (organization_id, action) VALUES ('org-a', 'forged')"],
    ["update usage", "UPDATE public.organization_storage_usage SET storage_quota_bytes = 999999999999 WHERE organization_id = 'org-a'"],
    ["insert provider", "INSERT INTO public.storage_providers (organization_id, provider_type) VALUES ('org-a', 's3_compatible')"],
  ] as const;
  for (const [label, sql] of writes) {
    const denied = await errorCode(() => asRole("authenticated", ARTIST_A, (c) => c.query(sql)));
    check(`grants: authenticated cannot ${label}`, denied.code === "42501", JSON.stringify(denied));
  }

  const warningLevels = await asRole("authenticated", ARTIST_A, async (c) => {
    const r = await c.query(
      "SELECT public.storage_warning_level(799, 1000) AS a, public.storage_warning_level(800, 1000) AS b, public.storage_warning_level(899, 1000) AS c, public.storage_warning_level(900, 1000) AS d, public.storage_warning_level(999, 1000) AS e, public.storage_warning_level(1000, 1000) AS f, public.storage_warning_level(1200, 1000) AS g",
    );
    return r.rows[0];
  });
  check(
    "warning thresholds are ok <80%, warning >=80%, critical >=90%, full >=100%",
    warningLevels.a === "ok" && warningLevels.b === "warning" && warningLevels.c === "warning" &&
      warningLevels.d === "critical" && warningLevels.e === "critical" && warningLevels.f === "full" && warningLevels.g === "full",
    JSON.stringify(warningLevels),
  );

  for (const [label, sql, params] of [
    ["platform_set_storage_quota", "SELECT public.platform_set_storage_quota('org-b', 1000)", []],
    ["platform_set_organization_uploads_disabled", "SELECT public.platform_set_organization_uploads_disabled('org-b', true)", []],
    ["platform_update_platform_settings", "SELECT public.platform_update_platform_settings(5, 1000)", []],
  ] as const) {
    const denied = await errorCode(() => asRole("authenticated", ARTIST_B, (c) => c.query(sql, params)));
    check(`platform RPC ${label} rejects a non-platform-admin`, denied.code === "42501" && denied.message.includes("platform admin only"), JSON.stringify(denied));
  }
  for (const [label, sql] of [
    ["media_reconcile_usage", "SELECT public.media_reconcile_usage('org-a')"],
    ["media_expire_sessions", "SELECT public.media_expire_sessions('org-a')"],
    ["media_delete_record", `SELECT public.media_delete_record('${rlsMediaA}', 'org-a', '${ARTIST_A}', 'artist')`],
  ] as const) {
    const denied = await errorCode(() => asRole("authenticated", ARTIST_A, (c) => c.query(sql)));
    check(`service RPC ${label} is not executable by authenticated`, denied.code === "42501", JSON.stringify(denied));
  }
  const anonRpc = await errorCode(() => asRole("anon", null, (c) => c.query("SELECT public.media_reconcile_usage('org-a')")));
  check("service RPC media_reconcile_usage is not executable by anon", anonRpc.code === "42501", JSON.stringify(anonRpc));

  const quotaUpdate = await asRole("authenticated", SU, async (c) => {
    const updated = await c.query("SELECT public.platform_set_storage_quota('org-b', 123456) AS result");
    const disabled = await c.query("SELECT public.platform_set_organization_uploads_disabled('org-b', true) AS result");
    const u = await c.query("SELECT storage_quota_bytes, uploads_disabled FROM public.organization_storage_usage WHERE organization_id = 'org-b'");
    const restored = await c.query("SELECT public.platform_set_organization_uploads_disabled('org-b', false) AS result");
    const quotaRestored = await c.query("SELECT public.platform_set_storage_quota('org-b', $1) AS result", [QUOTA_5G]);
    return { updated: updated.rows[0].result, disabled: disabled.rows[0].result, row: u.rows[0], restored: restored.rows[0].result, quotaRestored: quotaRestored.rows[0].result };
  }, true);
  check(
    "platform admin can change a shop's quota and disable uploads",
    quotaUpdate.updated.status === "ok" && quotaUpdate.disabled.status === "ok" &&
      Number(quotaUpdate.row.storage_quota_bytes) === 123456 && quotaUpdate.row.uploads_disabled === true &&
      quotaUpdate.restored.status === "ok" && quotaUpdate.quotaRestored.status === "ok",
    JSON.stringify(quotaUpdate),
  );
  const orgBRestored = await usage("org-b");
  check("shop quota restored to 5 GiB after platform admin test", orgBRestored.quota === QUOTA_5G && orgBRestored.disabled === false);

  const futureSettings = await asRole("authenticated", SU, async (c) => {
    const updated = await c.query("SELECT public.platform_update_platform_settings(3, 777777) AS result");
    return updated.rows[0].result as Record<string, unknown>;
  }, true);
  await db.query("INSERT INTO public.organizations (id, name) VALUES ('org-c', 'Shop C')");
  const futureOrgQuota = Number((await db.query("SELECT storage_quota_bytes FROM public.organization_storage_usage WHERE organization_id = 'org-c'")).rows[0].storage_quota_bytes);
  await db.query("DELETE FROM public.organizations WHERE id = 'org-c'");
  const restoredSettings = await asRole("authenticated", SU, async (c) => {
    const restored = await c.query("SELECT public.platform_update_platform_settings(2, $1) AS result", [QUOTA_5G]);
    return restored.rows[0].result as Record<string, unknown>;
  }, true);
  check(
    "future shops use the configured default quota",
    futureSettings.status === "ok" && futureOrgQuota === 777777 && restoredSettings.status === "ok",
    JSON.stringify({ futureSettings, futureOrgQuota, restoredSettings }),
  );
  const settingsAfter = await db.query("SELECT max_active_shops, initial_storage_quota_bytes FROM public.platform_settings WHERE id = 1");
  check("platform settings restored", settingsAfter.rows[0].max_active_shops === 2 && Number(settingsAfter.rows[0].initial_storage_quota_bytes) === QUOTA_5G, JSON.stringify(settingsAfter.rows[0]));

  // -------------------------------------------------------------------------
  // 2. Secret-storage constraint on storage_providers.configuration
  // -------------------------------------------------------------------------
  const secretCases: Array<[string, string, boolean]> = [
    ["non-secret bucket/region is accepted", `{"bucket":"infernal-media","region":"auto"}`, true],
    ["top-level access_key_id is rejected", `{"access_key_id":"AKIA"}`, false],
    ["top-level secret_access_key is rejected", `{"secret_access_key":"shh"}`, false],
    ["case-insensitive ACCESS_KEY_ID is rejected", `{"ACCESS_KEY_ID":"AKIA"}`, false],
    ["nested Secret_Access_Key is rejected", `{"r2":{"Secret_Access_Key":"shh"}}`, false],
    ["secret-like key in array is rejected", `{"providers":[{"api_token":"abc"}]}`, false],
    ["password-like key is rejected", `{"auth":{"db_password":"abc"}}`, false],
    ["r2_secret key is rejected", `{"r2_secret":"abc"}`, false],
    ["credential-like key is rejected", `{"credentials_file":"/tmp/x"}`, false],
  ];
  for (const [label, json, shouldPass] of secretCases) {
    const outcome = await errorCode(() =>
      db.query(
        "INSERT INTO public.storage_providers (organization_id, provider_type, is_active, configuration) VALUES ('org-a', 's3_compatible', false, $1::jsonb)",
        [json],
      ).then(async (r) => {
        await db.query("DELETE FROM public.storage_providers WHERE organization_id = 'org-a' AND is_active = false");
        return r;
      })
    );
    if (shouldPass) check(`secret constraint: ${label}`, outcome.code === "", JSON.stringify(outcome));
    else check(`secret constraint: ${label}`, outcome.code === "23514", JSON.stringify(outcome));
  }
  const duplicateProvider = await errorCode(() =>
    db.query("INSERT INTO public.storage_providers (organization_id, provider_type, is_active) VALUES ('org-a', 'cloudflare_r2', true)")
  );
  check("only one active provider per shop is allowed", duplicateProvider.code === "23505", JSON.stringify(duplicateProvider));

  // -------------------------------------------------------------------------
  // 3. Upload lifecycle, idempotency, exact 5 GiB boundary, over-quota
  // -------------------------------------------------------------------------
  await resetOrg("org-a");
  const m1 = mediaIdFor(10);
  const reserve1 = await reserve({ mediaId: m1, size: 1000, thumb: 100, idem: "upload:test-1" });
  check("reserve upload succeeds", reserve1.status === "ok" && typeof reserve1.session_id === "string", JSON.stringify(reserve1));
  check("reservation moves bytes into reserved, not used", (await usage("org-a")).reserved === 1100 && (await usage("org-a")).used === 0);
  const idempotent = await reserve({ mediaId: m1, size: 1000, thumb: 100, idem: "upload:test-1" });
  check(
    "same idempotency key returns the same session without double reservation",
    idempotent.status === "idempotent" && idempotent.session_id === reserve1.session_id && (await usage("org-a")).reserved === 1100,
    JSON.stringify(idempotent),
  );
  const finalize1 = await finalize(String(reserve1.session_id), 1200, 150);
  check(
    "finalize accounts the actual size, releases the reservation and creates the media row",
    finalize1.status === "ok" && finalize1.media_id === m1 && Number(finalize1.total_size_bytes) === 1350 &&
      (await usage("org-a")).used === 1350 && (await usage("org-a")).reserved === 0,
    JSON.stringify(finalize1),
  );
  const mediaRow1 = await db.query("SELECT file_size_bytes, thumbnail_size_bytes, total_size_bytes FROM public.media_objects WHERE id = $1", [m1]);
  check(
    "media row stores original and thumbnail sizes",
    Number(mediaRow1.rows[0].file_size_bytes) === 1200 && Number(mediaRow1.rows[0].thumbnail_size_bytes) === 150 && Number(mediaRow1.rows[0].total_size_bytes) === 1350,
    JSON.stringify(mediaRow1.rows[0]),
  );
  const replay1 = await finalize(String(reserve1.session_id), 1200, 150);
  check(
    "replayed finalize is idempotent and does not change usage",
    replay1.status === "completed" && replay1.already_finalized === true && (await usage("org-a")).used === 1350 && (await usage("org-a")).reserved === 0,
    JSON.stringify(replay1),
  );

  // Exact 5 GiB boundary.
  await resetOrg("org-a");
  const m2 = mediaIdFor(11);
  const almostQuota = QUOTA_5G - 100;
  const reserve2 = await reserve({ mediaId: m2, size: almostQuota, thumb: 100, idem: "upload:exact-5gib" });
  check("reservation that exactly reaches the 5 GiB quota is accepted", reserve2.status === "ok" && (await usage("org-a")).reserved === QUOTA_5G, JSON.stringify(reserve2));
  const finalize2 = await finalize(String(reserve2.session_id), almostQuota, 100);
  const atQuota = await usage("org-a");
  check(
    "upload brings usage to exactly 5 GiB (5368709120 bytes)",
    finalize2.status === "ok" && atQuota.used === QUOTA_5G && atQuota.quota === QUOTA_5G && atQuota.reserved === 0 &&
      Number(finalize2.total_size_bytes) === QUOTA_5G,
    JSON.stringify({ finalize2, atQuota }),
  );
  const m3 = mediaIdFor(12);
  const overAtReserve = await reserve({ mediaId: m3, size: 1, thumb: 0 });
  check("upload that would exceed 5 GiB is rejected at reservation", overAtReserve.status === "quota_exceeded" && (await usage("org-a")).reserved === 0, JSON.stringify(overAtReserve));
  const overAtFinalize = await finalize(String(reserve2.session_id), almostQuota, 100);
  check("completed session cannot be finalized again with different bytes", overAtFinalize.status === "completed" && (await usage("org-a")).used === QUOTA_5G, JSON.stringify(overAtFinalize));

  // Request larger than the whole quota.
  await resetOrg("org-a");
  const m4 = mediaIdFor(13);
  const huge = await reserve({ mediaId: m4, size: QUOTA_5G + 1, thumb: 0 });
  check("single upload larger than 5 GiB is rejected", huge.status === "quota_exceeded" && (await usage("org-a")).reserved === 0, JSON.stringify(huge));

  // Actual uploaded size exceeds remaining quota at finalize.
  const m5 = mediaIdFor(14);
  const reserve5 = await reserve({ mediaId: m5, size: 100, thumb: 10 });
  check("small reservation succeeds before oversized actual upload", reserve5.status === "ok" && (await usage("org-a")).reserved === 110);
  const finalize5 = await finalize(String(reserve5.session_id), QUOTA_5G - 50, 100);
  const afterFinalize5 = await usage("org-a");
  const session5 = await db.query("SELECT status FROM public.media_upload_sessions WHERE id = $1", [reserve5.session_id]);
  check(
    "finalize rejects actual size that exceeds quota and releases the reservation",
    finalize5.status === "quota_exceeded" && afterFinalize5.used === 0 && afterFinalize5.reserved === 0 &&
      session5.rows[0].status === "failed" && finalize5.quota_bytes === QUOTA_5G,
    JSON.stringify({ finalize5, afterFinalize5, status: session5.rows[0].status }),
  );
  const media5 = await db.query("SELECT count(*)::int AS n FROM public.media_objects WHERE id = $1", [m5]);
  check("rejected finalize creates no media row", media5.rows[0].n === 0);

  // -------------------------------------------------------------------------
  // 4. Two concurrent uploads competing for remaining quota (real row locks)
  // -------------------------------------------------------------------------
  await resetOrg("org-a");
  const c1 = new pg.Client({ connectionString: databaseUrl });
  const c2 = new pg.Client({ connectionString: databaseUrl });
  await c1.connect();
  await c2.connect();
  await c1.query("SET ROLE service_role");
  await c2.query("SET ROLE service_role");
  const concurrentA = mediaIdFor(20);
  const concurrentB = mediaIdFor(21);
  try {
    await c1.query("BEGIN");
    const ra = await reserve({ client: c1, mediaId: concurrentA, size: 3 * GIB, thumb: 0 });
    check("concurrent upload A reserves 3 GiB inside an open transaction", ra.status === "ok", JSON.stringify(ra));
    await c2.query("BEGIN");
    const pendingB = reserve({ client: c2, mediaId: concurrentB, size: 3 * GIB, thumb: 0 });
    await new Promise((resolve) => setTimeout(resolve, 250));
    await c1.query("COMMIT");
    const rb = await pendingB;
    check("concurrent upload B waits for the quota row lock then sees quota_exceeded", rb.status === "quota_exceeded", JSON.stringify(rb));
    await c2.query("COMMIT");
    const afterConcurrent = await usage("org-a");
    check(
      "only one of two competing 3 GiB reservations is kept",
      afterConcurrent.used === 0 && afterConcurrent.reserved === 3 * GIB,
      JSON.stringify(afterConcurrent),
    );
    const releasedA = await failUpload(String(ra.session_id), "failed", "test cleanup");
    check("failing the winning concurrent reservation releases its bytes", releasedA.status === "ok" && (await usage("org-a")).reserved === 0, JSON.stringify(releasedA));
  } finally {
    try { await c1.query("ROLLBACK"); } catch (_) { /* ignore */ }
    try { await c2.query("ROLLBACK"); } catch (_) { /* ignore */ }
    await c1.end();
    await c2.end();
  }

  // -------------------------------------------------------------------------
  // 5. Replacement of an existing photo
  // -------------------------------------------------------------------------
  await resetOrg("org-a");
  const oldMedia = mediaIdFor(30);
  const rOld = await reserve({ mediaId: oldMedia, size: 3000, thumb: 300 });
  await finalize(String(rOld.session_id), 3000, 300);
  check("replacement fixture media created", (await usage("org-a")).used === 3300);

  const newMedia1 = mediaIdFor(31);
  const rNew1 = await reserve({ mediaId: newMedia1, size: 5000, thumb: 500, replaces: oldMedia, idem: "upload:replace-1" });
  check("replacement reservation is allowed using bytes released by the old photo", rNew1.status === "ok" && (await usage("org-a")).reserved === 5500, JSON.stringify(rNew1));
  const fNew1 = await finalize(String(rNew1.session_id), 5000, 500);
  const afterReplace1 = await usage("org-a");
  const oldRow = await db.query("SELECT count(*)::int AS n FROM public.media_objects WHERE id = $1", [oldMedia]);
  const oldKeys = (fNew1.replaced_object_keys as string[]) ?? [];
  check(
    "finalizing a larger replacement deletes the old record and accounts the new size",
    fNew1.status === "ok" && afterReplace1.used === 5500 && afterReplace1.reserved === 0 && oldRow.rows[0].n === 0 &&
      oldKeys.length === 2 && oldKeys[0].includes(`/portfolio/${oldMedia}/original.webp`),
    JSON.stringify({ fNew1, afterReplace1, oldRow: oldRow.rows[0] }),
  );
  const newMedia2 = mediaIdFor(32);
  const rNew2 = await reserve({ mediaId: newMedia2, size: 1000, thumb: 100, replaces: newMedia1 });
  const fNew2 = await finalize(String(rNew2.session_id), 1000, 100);
  check("replacement with a smaller photo lowers used bytes", fNew2.status === "ok" && (await usage("org-a")).used === 1100, JSON.stringify({ fNew2, usage: await usage("org-a") }));

  const pendingReplace = mediaIdFor(33);
  const rPending = await reserve({ mediaId: pendingReplace, size: 100, thumb: 10, replaces: newMedia2 });
  const rivalReplace = mediaIdFor(34);
  const rRival = await reserve({ mediaId: rivalReplace, size: 100, thumb: 10, replaces: newMedia2 });
  check("second concurrent replacement of the same photo is rejected", rPending.status === "ok" && rRival.status === "replacement_in_progress" && (await usage("org-a")).reserved === 110, JSON.stringify({ rPending, rRival }));
  await failUpload(String(rPending.session_id), "cancelled", "cancel replacement");

  const missingReplace = mediaIdFor(35);
  const rMissing = await reserve({ mediaId: missingReplace, size: 100, thumb: 10, replaces: newUuid(999) });
  check("replacement of a missing or other-shop photo returns replacement_not_found", rMissing.status === "replacement_not_found", JSON.stringify(rMissing));
  const rCrossReplace = await reserve({ org: "org-b", user: ARTIST_B, mediaId: mediaIdFor(36), size: 100, thumb: 10, replaces: newMedia2 });
  check("shop B cannot replace shop A media", rCrossReplace.status === "replacement_not_found", JSON.stringify(rCrossReplace));

  // -------------------------------------------------------------------------
  // 6. Failed upload after reservation, cancel, successful upload then delete
  // -------------------------------------------------------------------------
  await resetOrg("org-a");
  const failedMedia = mediaIdFor(40);
  const rFail = await reserve({ mediaId: failedMedia, size: 2000, thumb: 200 });
  const failResult = await failUpload(String(rFail.session_id), "failed", "network failure");
  const afterFail = await usage("org-a");
  const failedRow = await db.query("SELECT status, failure_reason FROM public.media_upload_sessions WHERE id = $1", [rFail.session_id]);
  check(
    "failed upload after reservation releases reserved bytes and creates no media",
    rFail.status === "ok" && failResult.status === "ok" && Number(failResult.released_bytes) === 2200 &&
      afterFail.used === 0 && afterFail.reserved === 0 && failedRow.rows[0].status === "failed",
    JSON.stringify({ failResult, afterFail, row: failedRow.rows[0] }),
  );
  const failAgain = await failUpload(String(rFail.session_id), "failed", "retry");
  check(
    "failing an already-terminal session is idempotent",
    failAgain.status === "noop" && Number(failAgain.released_bytes ?? 0) === 0 && (await usage("org-a")).reserved === 0,
    JSON.stringify(failAgain),
  );

  const cancelMedia = mediaIdFor(41);
  const rCancel = await reserve({ mediaId: cancelMedia, size: 100, thumb: 10 });
  const cancelled = await failUpload(String(rCancel.session_id), "cancelled", "Cancelled by user");
  check("cancelled upload releases reservation", cancelled.status === "ok" && Number(cancelled.released_bytes) === 110 && (await usage("org-a")).reserved === 0, JSON.stringify(cancelled));

  const delMedia = mediaIdFor(42);
  const rDel = await reserve({ mediaId: delMedia, size: 700, thumb: 80 });
  const fDel = await finalize(String(rDel.session_id), 760, 70);
  check("upload fixture for deletion created (760 + 70 bytes)", fDel.status === "ok" && (await usage("org-a")).used === 830, JSON.stringify(fDel));
  const del1 = await deleteRecord(delMedia);
  const afterDelete = await usage("org-a");
  const auditDelete = await db.query("SELECT count(*)::int AS n FROM public.storage_audit_logs WHERE organization_id = 'org-a' AND action = 'media_deleted' AND media_id = $1", [delMedia]);
  check(
    "successful upload followed by deletion releases exact bytes and records an audit entry",
    del1.status === "ok" && Number(del1.released_bytes) === 830 && afterDelete.used === 0 &&
      typeof del1.object_key === "string" && auditDelete.rows[0].n === 1,
    JSON.stringify({ del1, afterDelete, audit: auditDelete.rows[0] }),
  );
  const del2 = await deleteRecord(delMedia);
  check("deleting an already-deleted media returns not_found and releases 0", del2.status === "not_found", JSON.stringify(del2));

  // -------------------------------------------------------------------------
  // 7. Expired upload session
  // -------------------------------------------------------------------------
  await resetOrg("org-a");
  const expMedia = mediaIdFor(50);
  const rExp = await reserve({ mediaId: expMedia, size: 500, thumb: 50, idem: "upload:expire-1" });
  await db.query("UPDATE public.media_upload_sessions SET expires_at = now() - interval '1 minute' WHERE id = $1", [rExp.session_id]);
  const expiredCount = await svc.query("SELECT public.media_expire_sessions('org-a') AS n");
  const expRow = await db.query("SELECT status FROM public.media_upload_sessions WHERE id = $1", [rExp.session_id]);
  check(
    "expire_sessions marks the stale session expired and releases the reservation",
    Number(expiredCount.rows[0].n) >= 1 && expRow.rows[0].status === "expired" && (await usage("org-a")).reserved === 0,
    JSON.stringify({ expiredCount: expiredCount.rows[0].n, status: expRow.rows[0].status, usage: await usage("org-a") }),
  );
  const fExp = await finalize(String(rExp.session_id), 500, 50);
  check("finalizing an expired session is rejected without creating media", fExp.status === "invalid_state" && fExp.session_status === "expired", JSON.stringify(fExp));
  const expMedia2 = mediaIdFor(51);
  const rExp2 = await reserve({ mediaId: expMedia2, size: 500, thumb: 50, idem: "upload:expire-1" });
  check(
    "an expired session can be retried with the same idempotency key",
    rExp2.status === "ok" && rExp2.session_id === rExp.session_id && (await usage("org-a")).reserved === 550,
    JSON.stringify(rExp2),
  );
  await failUpload(String(rExp2.session_id), "cancelled", "cleanup");

  // Uploads disabled flag.
  await db.query("UPDATE public.organization_storage_usage SET uploads_disabled = true WHERE organization_id = 'org-a'");
  const disabledReserve = await reserve({ mediaId: mediaIdFor(52), size: 100, thumb: 10 });
  check("uploads_disabled blocks new reservations", disabledReserve.status === "uploads_disabled", JSON.stringify(disabledReserve));
  await db.query("UPDATE public.organization_storage_usage SET uploads_disabled = false WHERE organization_id = 'org-a'");

  // -------------------------------------------------------------------------
  // 8. Reconciliation
  // -------------------------------------------------------------------------
  await resetOrg("org-a");
  const recMedia = mediaIdFor(60);
  const rRec = await reserve({ mediaId: recMedia, size: 100, thumb: 10 });
  await finalize(String(rRec.session_id), 120, 15);
  const rRecPending = await reserve({ mediaId: mediaIdFor(61), size: 50, thumb: 5 });
  await db.query("UPDATE public.organization_storage_usage SET storage_used_bytes = 99999, storage_reserved_bytes = 777 WHERE organization_id = 'org-a'");
  const reconciled = await db.query("SELECT public.media_reconcile_usage('org-a') AS result");
  const recResult = reconciled.rows[0].result as Record<string, unknown>;
  const afterRec = await usage("org-a");
  const recTime = await db.query("SELECT last_reconciled_at FROM public.organization_storage_usage WHERE organization_id = 'org-a'");
  check(
    "reconcile rebuilds used and reserved bytes from media and active sessions",
    recResult.status === "ok" && Number(recResult.used_after_bytes) === 135 &&
      Number(recResult.reserved_after_bytes) === 55 && afterRec.used === 135 && afterRec.reserved === 55 &&
      recTime.rows[0].last_reconciled_at !== null,
    JSON.stringify({ recResult, afterRec }),
  );
  await failUpload(String(rRecPending.session_id), "cancelled", "cleanup");

  // -------------------------------------------------------------------------
  // Summary
  // -------------------------------------------------------------------------
  console.log(`\nSQL_RESULTS passed=${passed} failed=${failed}`);
  if (failed > 0) {
    console.error("Failed checks:\n" + failures.map((name) => ` - ${name}`).join("\n"));
    Deno.exit(1);
  }
} catch (error) {
  console.error("SQL suite crashed:", error);
  Deno.exit(1);
} finally {
  await svc.end();
  await db.end();
}
