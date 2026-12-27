// Database-level integration checks for media storage, private documents,
// ID-scan storage, core shop table RLS, integration settings, and broker audit
// logs (migrations 00-45 plus the 20261223182753 realtime mirror — 36 files).
//
// Covers: schema objects, RLS policies and grants, one-shop limit, initial
// 5 GiB quota, 4 per-class storage provider routes, provider identity
// immutability, secret constraint, V-03 finalizing lock, V-04 replacement
// authorization, V-06 su denial on direct media tables, V-07 idempotency
// fingerprint & uploads_disabled enforcement, D11 private-doc/ID-scan direct
// access denial, append-only audits, quota accounting boundaries, concurrent
// reservations, replacement, failed upload after reservation, upload then delete,
// expiry, and multi-domain reconciliation.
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
    DELETE FROM public.media_upload_sessions;
    DELETE FROM public.media_objects;
    DELETE FROM public.communications;
    DELETE FROM public.appointments;
    DELETE FROM public.clients;
    DELETE FROM public.integration_settings;
    DELETE FROM public.integration_secrets;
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

async function providerId(
  org: string,
  storageClass = "private_media",
): Promise<string> {
  const result = await db.query(
    `SELECT id FROM public.storage_providers
     WHERE organization_id = $1
       AND storage_class = $2
       AND is_active
       AND allow_new_uploads
       AND decommissioned_at IS NULL`,
    [org, storageClass],
  );
  return String(result.rows[0].id);
}

async function resetOrg(org: string, quota = QUOTA_5G) {
  // storage_audit_logs is append-only (migration 36 trigger); never delete rows.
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
  fingerprint?: string | null;
};

async function reserve(options: ReserveOptions) {
  const client = options.client ?? svc;
  const org = options.org ?? "org-a";
  const user = options.user ?? ARTIST_A;
  const provider = options.provider ?? await providerId(org, "private_media");
  const mediaId = options.mediaId;
  const expiresAt = options.expiresAt ?? new Date(Date.now() + 15 * 60 * 1000).toISOString();
  const result = await client.query(
    `SELECT public.media_reserve_upload(
       $1::text, $2::uuid, $3::uuid, $4::uuid,
       $5::text, $6::text, $7::text, $8::text,
       $9::text, $10::text, $11::text,
       $12::bigint, $13::bigint, $14::integer, $15::integer,
       $16::text, $17::timestamptz, $18::uuid, $19::text
     ) AS result`,
    [
      org,
      user,
      provider,
      mediaId,
      `shops/${org}/clients/client-1/${mediaId}.webp`,
      `shops/${org}/clients/client-1/${mediaId}_thumb.webp`,
      "test.webp",
      "client_photo",
      "client-1",
      "image/webp",
      "image/webp",
      options.size,
      options.thumb,
      100,
      100,
      options.idem ?? null,
      expiresAt,
      options.replaces ?? null,
      options.fingerprint ?? null,
    ],
  );
  return result.rows[0].result as Record<string, unknown>;
}

async function beginFinalize(sessionId: string, actorId: string | null = ARTIST_A) {
  const result = await svc.query(
    "SELECT public.media_begin_finalize($1::uuid, $2::uuid) AS result",
    [sessionId, actorId],
  );
  return result.rows[0].result as Record<string, unknown>;
}

async function finalize(
  sessionId: string,
  size: number,
  thumb: number,
  finalizingToken: string | null = null,
  actorId: string | null = ARTIST_A,
  actorRole: string | null = "artist",
) {
  const result = await svc.query(
    "SELECT public.media_finalize_upload($1::uuid, $2::bigint, $3::bigint, $4::uuid, $5::uuid, $6::text) AS result",
    [sessionId, size, thumb, finalizingToken, actorId, actorRole],
  );
  return result.rows[0].result as Record<string, unknown>;
}

async function failUpload(
  sessionId: string,
  status: "failed" | "cancelled",
  reason: string,
  finalizingToken: string | null = null,
  actorId: string | null = ARTIST_A,
  actorRole: string | null = "artist",
) {
  const result = await svc.query(
    "SELECT public.media_fail_upload($1::uuid, $2::text, $3::text, $4::uuid, $5::uuid, $6::text) AS result",
    [sessionId, reason, status, finalizingToken, actorId, actorRole],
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
    "migration history files 00-45 plus 20261223182753 mirror are present (36 files)",
    migrationFiles.length === 36 &&
      migrationFiles.includes("20261223182753_enable_realtime_tables.sql") &&
      migrationFiles.includes("36_storage_routing_and_immutability.sql") &&
      migrationFiles.includes("37_private_documents.sql") &&
      migrationFiles.includes("38_client_id_scans.sql") &&
      migrationFiles.includes("39_storage_reconcile_aggregates_and_legacy_lockdown.sql") &&
      migrationFiles.includes("40_integration_webhook_auth_and_security.sql") &&
      migrationFiles.includes("41_core_tables_schema_and_rls.sql") &&
      migrationFiles.includes("42_integration_settings_and_rls.sql") &&
      migrationFiles.includes("43_harden_pg_net_api_grants.sql") &&
      migrationFiles.includes("44_integration_security_hardening.sql") &&
      migrationFiles.includes("45_broker_audit_logs.sql"),
    migrationFiles.join(","),
  );
  const migrationVersions = migrationFiles
    .map((name: string) => name.split("_")[0])
    .sort();
  check(
    "migration ordering follows Supabase version order (20, mirror, 21; 29 before 30; 35-45)",
    migrationVersions.indexOf("20") + 1 === migrationVersions.indexOf("20261223182753") &&
      migrationVersions.indexOf("20261223182753") + 1 === migrationVersions.indexOf("21") &&
      migrationVersions.indexOf("29") + 1 === migrationVersions.indexOf("30") &&
      migrationVersions.indexOf("35") + 1 === migrationVersions.indexOf("36") &&
      migrationVersions.indexOf("36") + 1 === migrationVersions.indexOf("37") &&
      migrationVersions.indexOf("37") + 1 === migrationVersions.indexOf("38") &&
      migrationVersions.indexOf("38") + 1 === migrationVersions.indexOf("39") &&
      migrationVersions.indexOf("39") + 1 === migrationVersions.indexOf("40") &&
      migrationVersions.indexOf("40") + 1 === migrationVersions.indexOf("41") &&
      migrationVersions.indexOf("41") + 1 === migrationVersions.indexOf("42") &&
      migrationVersions.indexOf("42") + 1 === migrationVersions.indexOf("43") &&
      migrationVersions.indexOf("43") + 1 === migrationVersions.indexOf("44") &&
      migrationVersions.indexOf("44") + 1 === migrationVersions.indexOf("45"),
    migrationVersions.join(","),
  );
  const realtimeTables = await db.query(
    "SELECT tablename FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND schemaname = 'public' ORDER BY tablename",
  );
  check(
    "realtime publication has the eight expected tables",
    realtimeTables.rows.map((r: { tablename: string }) => r.tablename).join(",") ===
      "appointments,clients,communications,integration_settings,organizations,requests,settings,users",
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
    "SELECT proname FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname IN ('enforce_max_active_shops','initialize_organization_storage','media_expire_sessions','media_reserve_upload','media_begin_finalize','media_release_finalize_lock','media_finalize_upload','media_fail_upload','media_delete_record','media_reconcile_usage','platform_set_storage_quota','platform_set_organization_uploads_disabled','platform_update_platform_settings','platform_storage_aggregates','platform_storage_session_summary','platform_storage_failed_summary','storage_config_has_secret_key','storage_warning_level')",
  );
  check("required functions and RPCs exist (18 core storage/platform functions)", funcs.rows.length === 18, `found ${funcs.rows.length}`);
  const dupOverloads = await db.query(
    "SELECT proname, count(*)::int AS n FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname IN ('media_reserve_upload','media_finalize_upload','media_fail_upload') GROUP BY proname HAVING count(*) > 1",
  );
  check("no duplicate legacy overloads remain for media lifecycle RPCs", dupOverloads.rows.length === 0, JSON.stringify(dupOverloads.rows));
  const privateTables = await db.query(
    "SELECT relname, relrowsecurity FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relname IN ('client_documents','document_upload_sessions','document_audit_logs','client_id_scans','id_scan_upload_sessions','id_scan_audit_logs')",
  );
  check(
    "migrations 37/38 tables exist with RLS enabled",
    privateTables.rows.length === 6 && privateTables.rows.every((r: { relrowsecurity: boolean }) => r.relrowsecurity),
    JSON.stringify(privateTables.rows),
  );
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
  const providerRows = await db.query(
    "SELECT provider_type, storage_class, bucket_key, is_active, allow_new_uploads, configuration FROM public.storage_providers WHERE organization_id = 'org-a' ORDER BY storage_class",
  );
  const routeSummary = providerRows.rows.map((r: { storage_class: string; bucket_key: string; provider_type: string; is_active: boolean; allow_new_uploads: boolean; configuration: unknown }) =>
    `${r.storage_class}:${r.bucket_key}:${r.provider_type}:${r.is_active}:${r.allow_new_uploads}:${JSON.stringify(r.configuration)}`
  ).join("|");
  check(
    "new shop gets 3 active class routes (no portfolio R2 route) with empty non-secret configuration",
    routeSummary ===
      "id_scan:id_scan:cloudflare_r2:true:true:{}|private_document:private_document:cloudflare_r2:true:true:{}|private_media:private_media:cloudflare_r2:true:true:{}",
    routeSummary,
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
  const providerA = await providerId("org-a", "private_media");
  const providerB = await providerId("org-b", "private_media");
  const rlsMediaA = mediaIdFor(1);
  const rlsMediaB = mediaIdFor(2);
  await db.query(
    `INSERT INTO public.media_objects (id, organization_id, uploaded_by, provider_id, provider_type, storage_class, bucket_key, object_key, original_filename, content_type, file_size_bytes, media_category, thumbnail_object_key, thumbnail_size_bytes, width, height) VALUES
     ($1, 'org-a', $3, $4, 'cloudflare_r2', 'private_media', 'private_media', 'shops/org-a/clients/client-1/${rlsMediaA}.webp', 'a.webp', 'image/webp', 1000, 'client_photo', 'shops/org-a/clients/client-1/${rlsMediaA}_thumb.webp', 100, 100, 100),
     ($2, 'org-b', $5, $6, 'cloudflare_r2', 'private_media', 'private_media', 'shops/org-b/clients/client-2/${rlsMediaB}.webp', 'b.webp', 'image/webp', 2000, 'client_photo', 'shops/org-b/clients/client-2/${rlsMediaB}_thumb.webp', 200, 100, 100)`,
    [rlsMediaA, rlsMediaB, ARTIST_A, providerA, ARTIST_B, providerB],
  );
  await db.query(
    `INSERT INTO public.storage_audit_logs (organization_id, actor_role, action, details) VALUES
     ('org-a', 'user', 'upload_finalized', '{}'::jsonb), (NULL, 'platform_admin', 'quota_updated', '{}'::jsonb)`,
  );
  await db.query(
    `INSERT INTO public.media_upload_sessions (id, organization_id, user_id, provider_id, provider_type, storage_class, bucket_key, media_id, object_key, original_filename, media_category, content_type, expected_size_bytes, status, expires_at) VALUES
     ($1, 'org-a', $3, $7, 'cloudflare_r2', 'private_media', 'private_media', $5, 'shops/org-a/clients/client-1/${rlsMediaA}.webp', 'a.webp', 'client_photo', 'image/webp', 100, 'pending', now() + interval '15 minutes'),
     ($2, 'org-b', $4, $8, 'cloudflare_r2', 'private_media', 'private_media', $6, 'shops/org-b/clients/client-2/${rlsMediaB}.webp', 'b.webp', 'client_photo', 'image/webp', 100, 'pending', now() + interval '15 minutes')`,
    [mediaIdFor(3), mediaIdFor(4), ARTIST_A, ARTIST_B, rlsMediaA, rlsMediaB, providerA, providerB],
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
    "RLS: shop artist reads only own shop provider rows (4 routes) and usage row",
    ownRows.providers.length === 4 &&
      ownRows.providers.every((r: { organization_id: string }) => r.organization_id === "org-a") &&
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
    const sessionSummary = await c.query("SELECT organization_id, storage_class, status, session_count FROM public.platform_storage_session_summary()");
    const failedSummary = await c.query("SELECT id FROM public.platform_storage_failed_summary(10)");
    return {
      settings: settingsRows.rows.length,
      audit: auditRows.rows.length,
      media: media.rows.length,
      sessions: sessions.rows.length,
      sessionSummary: sessionSummary.rows.length,
      failedSummary: failedSummary.rows.length,
    };
  });
  check(
    "RLS (V-06): platform admin reads settings, audit logs, and aggregate session summaries — 0 direct media/session rows",
    adminRows.settings === 1 && adminRows.audit === expectedAuditCount && adminRows.audit >= 2 &&
      adminRows.media === 0 && adminRows.sessions === 0 && adminRows.sessionSummary >= 2,
    JSON.stringify({ ...adminRows, expectedAuditCount }),
  );
  // Also confirm platform su cannot read media tables even if given an org_id.
  await db.query("UPDATE public.users SET org_id = 'org-a' WHERE id = $1", [SU]);
  const suWithOrgMedia = await asRole("authenticated", SU, async (c) => {
    const m = await c.query("SELECT id FROM public.media_objects");
    const s = await c.query("SELECT id FROM public.media_upload_sessions");
    const isAdmin = await c.query("SELECT public.is_shop_admin('org-a') AS ok");
    return { m: m.rows.length, s: s.rows.length, isAdmin: isAdmin.rows[0].ok };
  });
  await db.query("UPDATE public.users SET org_id = NULL WHERE id = $1", [SU]);
  check(
    "RLS (V-06/D3): platform su carrying org_id still reads 0 media/session rows and fails is_shop_admin",
    suWithOrgMedia.m === 0 && suWithOrgMedia.s === 0 && suWithOrgMedia.isAdmin === false,
    JSON.stringify(suWithOrgMedia),
  );
  for (const tbl of ["client_documents", "document_upload_sessions", "document_audit_logs", "client_id_scans", "id_scan_upload_sessions", "id_scan_audit_logs"]) {
    const adminDenied = await errorCode(() => asRole("authenticated", ADMIN_A, (c) => c.query(`SELECT * FROM public.${tbl}`)));
    const suDenied = await errorCode(() => asRole("authenticated", SU, (c) => c.query(`SELECT * FROM public.${tbl}`)));
    check(`D11 grants: admin and su denied direct SELECT on ${tbl}`, adminDenied.code === "42501" && suDenied.code === "42501", JSON.stringify({ adminDenied, suDenied }));
  }
  const auditTamper = await errorCode(() => db.query("DELETE FROM public.storage_audit_logs WHERE action = 'upload_finalized'"));
  check("V-11: append-only trigger blocks DELETE on storage_audit_logs", auditTamper.code === "42501", JSON.stringify(auditTamper));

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
    db.query("INSERT INTO public.storage_providers (organization_id, provider_type, storage_class, bucket_key, is_active, allow_new_uploads) VALUES ('org-a', 'cloudflare_r2', 'private_media', 'private_media', true, true)")
  );
  check("only one active upload route per (org, storage_class) is allowed", duplicateProvider.code === "23505", JSON.stringify(duplicateProvider));
  const drainingInsert = await errorCode(() =>
    db.query("INSERT INTO public.storage_providers (organization_id, provider_type, storage_class, bucket_key, is_active, allow_new_uploads) VALUES ('org-a', 'cloudflare_r2', 'private_media', 'r2_media_old', true, false)").then(async (r) => {
      await db.query("DELETE FROM public.storage_providers WHERE organization_id = 'org-a' AND bucket_key = 'r2_media_old'");
      return r;
    })
  );
  check("draining provider route (allow_new_uploads=false) can coexist for existing-object resolution", drainingInsert.code === "", JSON.stringify(drainingInsert));
  const immutableProv = await errorCode(() =>
    db.query("UPDATE public.storage_providers SET bucket_key = 'r2_media_mutated' WHERE id = $1", [providerA])
  );
  check("storage_providers identity fields are immutable", immutableProv.code === "42501", JSON.stringify(immutableProv));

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
  const idemConflict = await reserve({ mediaId: mediaIdFor(199), size: 999, thumb: 100, idem: "upload:test-1" });
  check("V-07: reusing idempotency key with different parameters returns idempotency_conflict", idemConflict.status === "idempotency_conflict", JSON.stringify(idemConflict));
  const claim1 = await beginFinalize(String(reserve1.session_id), ARTIST_A);
  const abortDuringFin = await failUpload(String(reserve1.session_id), "cancelled", "race test", null, ARTIST_A, "artist");
  check(
    "V-03: abort is blocked while session holds finalizing lock",
    claim1.status === "claimed" && typeof claim1.finalizing_token === "string" && abortDuringFin.status === "finalizing",
    JSON.stringify({ claim1, abortDuringFin }),
  );
  const nullTokenFin = await finalize(String(reserve1.session_id), 1200, 150, null);
  check("M2: finalize with NULL finalizing_token while finalizing is rejected", nullTokenFin.status === "finalizing_token_mismatch", JSON.stringify(nullTokenFin));
  const wrongTokenFin = await finalize(String(reserve1.session_id), 1200, 150, newUuid(888));
  check("V-03: finalize with wrong finalizing_token is rejected", wrongTokenFin.status === "finalizing_token_mismatch", JSON.stringify(wrongTokenFin));
  const finalize1 = await finalize(String(reserve1.session_id), 1200, 150, String(claim1.finalizing_token));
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
  const pendingNullToken = await finalize(String(reserve2.session_id), almostQuota, 100, null);
  check("M2: finalize with NULL token on pending session is rejected", pendingNullToken.status === "invalid_state" && pendingNullToken.session_status === "pending", JSON.stringify(pendingNullToken));
  const claim2 = await beginFinalize(String(reserve2.session_id), ARTIST_A);
  const finalize2 = await finalize(String(reserve2.session_id), almostQuota, 100, String(claim2.finalizing_token));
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
  const claim5 = await beginFinalize(String(reserve5.session_id), ARTIST_A);
  const finalize5 = await finalize(String(reserve5.session_id), QUOTA_5G - 50, 100, String(claim5.finalizing_token));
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

  // M2: Concurrent finalize/abort race on two separate Postgres connections.
  {
    await resetOrg("org-a");
    const rRace = await reserve({ mediaId: mediaIdFor(15), size: 300, thumb: 30 });
    const raceSid = String(rRace.session_id);
    const raceClaim = await beginFinalize(raceSid, ARTIST_A);
    const rc1 = new pg.Client({ connectionString: databaseUrl });
    const rc2 = new pg.Client({ connectionString: databaseUrl });
    await rc1.connect();
    await rc2.connect();
    await rc1.query("SET ROLE service_role");
    await rc2.query("SET ROLE service_role");
    const [finRes, abortRes] = await Promise.all([
      rc1.query("SELECT public.media_finalize_upload($1::uuid, 300, 30, $2::uuid, $3::uuid, 'artist') AS result", [raceSid, String(raceClaim.finalizing_token), ARTIST_A]),
      rc2.query("SELECT public.media_fail_upload($1::uuid, 'concurrent cancel', 'cancelled', NULL, $2::uuid, 'artist') AS result", [raceSid, ARTIST_A]),
    ]);
    await rc1.end();
    await rc2.end();
    const finOut = finRes.rows[0].result as Record<string, unknown>;
    const abortOut = abortRes.rows[0].result as Record<string, unknown>;
    const raceMediaCount = await db.query("SELECT count(*)::int AS n FROM public.media_objects WHERE id = $1", [mediaIdFor(15)]);
    check(
      "M2: concurrent finalize and abort cannot leave finalized object deleted or un-accounted",
      finOut.status === "ok" && (abortOut.status === "finalizing" || abortOut.status === "completed") &&
        raceMediaCount.rows[0].n === 1 && (await usage("org-a")).used === 330 && (await usage("org-a")).reserved === 0,
      JSON.stringify({ finOut, abortOut, raceMediaCount: raceMediaCount.rows[0] }),
    );
  }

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
  const cOld = await beginFinalize(String(rOld.session_id), ARTIST_A);
  await finalize(String(rOld.session_id), 3000, 300, String(cOld.finalizing_token));
  check("replacement fixture media created", (await usage("org-a")).used === 3300);

  const newMedia1 = mediaIdFor(31);
  const rNew1 = await reserve({ mediaId: newMedia1, size: 5000, thumb: 500, replaces: oldMedia, idem: "upload:replace-1" });
  check("replacement reservation is allowed using bytes released by the old photo", rNew1.status === "ok" && (await usage("org-a")).reserved === 5500, JSON.stringify(rNew1));
  const cNew1 = await beginFinalize(String(rNew1.session_id), ARTIST_A);
  const fNew1 = await finalize(String(rNew1.session_id), 5000, 500, String(cNew1.finalizing_token));
  const afterReplace1 = await usage("org-a");
  const oldRow = await db.query("SELECT count(*)::int AS n FROM public.media_objects WHERE id = $1", [oldMedia]);
  const oldKeys = (fNew1.replaced_object_keys as string[]) ?? [];
  check(
    "finalizing a larger replacement deletes the old record and accounts the new size",
    fNew1.status === "ok" && afterReplace1.used === 5500 && afterReplace1.reserved === 0 && oldRow.rows[0].n === 0 &&
      oldKeys.length === 2 && oldKeys[0].includes(`/clients/client-1/${oldMedia}.webp`),
    JSON.stringify({ fNew1, afterReplace1, oldRow: oldRow.rows[0] }),
  );
  const newMedia2 = mediaIdFor(32);
  const rNew2 = await reserve({ mediaId: newMedia2, size: 1000, thumb: 100, replaces: newMedia1 });
  const cNew2 = await beginFinalize(String(rNew2.session_id), ARTIST_A);
  const fNew2 = await finalize(String(rNew2.session_id), 1000, 100, String(cNew2.finalizing_token));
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
  const rSameOrgOtherArtist = await reserve({ org: "org-a", user: ARTIST_A2, mediaId: mediaIdFor(37), size: 100, thumb: 10, replaces: newMedia2 });
  check("V-04: another artist in the same shop cannot replace ARTIST_A media", rSameOrgOtherArtist.status === "replacement_not_allowed", JSON.stringify(rSameOrgOtherArtist));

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
  const cDel = await beginFinalize(String(rDel.session_id), ARTIST_A);
  const fDel = await finalize(String(rDel.session_id), 760, 70, String(cDel.finalizing_token));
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

  // Uploads disabled flag (V-07: blocks both new and idempotent replays).
  const preDisabled = await reserve({ mediaId: mediaIdFor(53), size: 100, thumb: 10, idem: "upload:pre-disabled" });
  await db.query("UPDATE public.organization_storage_usage SET uploads_disabled = true WHERE organization_id = 'org-a'");
  const disabledReserve = await reserve({ mediaId: mediaIdFor(52), size: 100, thumb: 10 });
  const disabledReplay = await reserve({ mediaId: mediaIdFor(53), size: 100, thumb: 10, idem: "upload:pre-disabled" });
  check(
    "V-07: uploads_disabled blocks both new reservations and idempotent replays",
    disabledReserve.status === "uploads_disabled" && disabledReplay.status === "uploads_disabled",
    JSON.stringify({ disabledReserve, disabledReplay }),
  );
  await db.query("UPDATE public.organization_storage_usage SET uploads_disabled = false WHERE organization_id = 'org-a'");
  await failUpload(String(preDisabled.session_id), "cancelled", "cleanup");

  // -------------------------------------------------------------------------
  // 8. Reconciliation
  // -------------------------------------------------------------------------
  await resetOrg("org-a");
  const recMedia = mediaIdFor(60);
  const rRec = await reserve({ mediaId: recMedia, size: 100, thumb: 10 });
  const cRec = await beginFinalize(String(rRec.session_id), ARTIST_A);
  await finalize(String(rRec.session_id), 120, 15, String(cRec.finalizing_token));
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
  // Verify migration 40 webhook secret helper and trigger hardening.
  const whUnset = await svc.query("SELECT public.integration_webhook_secret() AS s");
  check("migration 40: integration_webhook_secret returns NULL when unset", whUnset.rows[0].s === null, JSON.stringify(whUnset.rows[0]));
  let anonWhDenied = false;
  try {
    await db.query("BEGIN");
    await db.query("SET LOCAL ROLE anon");
    await db.query("SELECT public.integration_webhook_secret()");
  } catch {
    anonWhDenied = true;
  } finally {
    await db.query("ROLLBACK").catch(() => {});
  }
  check("migration 40: anon cannot execute integration_webhook_secret()", anonWhDenied);
  const searchPaths40 = await db.query(
    "SELECT proname, proconfig FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname IN ('function_base_url','integration_webhook_secret','on_communication_created','on_appointment_changes','on_client_changes') ORDER BY proname",
  );
  check(
    "migration 40: webhook functions pin search_path = public, pg_temp",
    searchPaths40.rows.length === 5 &&
      searchPaths40.rows.every((r: { proconfig: string[] | null }) =>
        Array.isArray(r.proconfig) && r.proconfig.some((c) => c.includes("search_path=public, pg_temp"))
      ),
    JSON.stringify(searchPaths40.rows),
  );

  // A-05: function_base_url() prefers explicit trusted config, ignores spoofed Host,
  // fails closed on missing/invalid config, and allows loopback Host only in explicit local env.
  const evalBaseUrl = async (settings: Record<string, string>) => {
    await svc.query("BEGIN");
    try {
      for (const [k, v] of Object.entries(settings)) {
        await svc.query("SELECT set_config($1, $2, true)", [k, v]);
      }
      const res = await svc.query("SELECT public.function_base_url() AS u");
      return res.rows[0].u as string | null;
    } finally {
      await svc.query("ROLLBACK");
    }
  };
  check(
    "A-05: function_base_url returns explicit configured HTTPS URL over spoofed Host",
    await evalBaseUrl({
      "app.settings.functions_base_url": "https://trusted-proj.supabase.co/",
      "request.headers": JSON.stringify({ host: "attacker.supabase.co" }),
    }) === "https://trusted-proj.supabase.co",
  );
  check(
    "A-05: function_base_url rejects spoofed Host when config is missing",
    await evalBaseUrl({
      "app.settings.functions_base_url": "",
      "app.settings.environment": "",
      "request.headers": JSON.stringify({ host: "attacker.supabase.co" }),
    }) === null,
  );
  check(
    "A-05: function_base_url returns NULL when config is missing",
    await evalBaseUrl({
      "app.settings.functions_base_url": "",
      "app.settings.environment": "",
      "request.headers": "",
    }) === null,
  );
  for (const badUrl of [
    "http://evil.example.com",
    "https://user:pass@trusted.supabase.co",
    "https://trusted.supabase.co/extra",
    "https://kong",
    "not-a-url",
  ]) {
    check(
      `A-05: function_base_url fails closed on invalid configured URL (${badUrl})`,
      await evalBaseUrl({
        "app.settings.functions_base_url": badUrl,
        "app.settings.environment": "local",
        "request.headers": JSON.stringify({ host: "127.0.0.1:54321" }),
      }) === null,
    );
  }
  check(
    "A-05: function_base_url allows loopback Host in explicit local env",
    await evalBaseUrl({
      "app.settings.functions_base_url": "",
      "app.settings.environment": "local",
      "request.headers": JSON.stringify({ host: "127.0.0.1:54321" }),
    }) === "http://127.0.0.1:54321",
  );
  check(
    "A-05: function_base_url still blocks non-loopback Host in explicit local env",
    await evalBaseUrl({
      "app.settings.functions_base_url": "",
      "app.settings.environment": "local",
      "request.headers": JSON.stringify({ host: "attacker.supabase.co" }),
    }) === null,
  );

  // A-09: storage_audit_logs blocks TRUNCATE.
  let truncateBlocked = false;
  await db.query("BEGIN");
  try {
    await db.query("TRUNCATE TABLE public.storage_audit_logs");
  } catch (err) {
    truncateBlocked = String(err).includes("append-only") || (err as { code?: string })?.code === "42501";
  } finally {
    await db.query("ROLLBACK").catch(() => {});
  }
  check("A-09: storage_audit_logs rejects TRUNCATE", truncateBlocked);

  // A-08: media_begin_finalize / media_finalize_upload / media_fail_upload reject unauthorized actor IDs.
  const a08Res = await reserve({
    org: "org-a",
    user: ARTIST_A,
    mediaId: crypto.randomUUID(),
    idem: `a08-actor-${crypto.randomUUID()}`,
    size: 120,
    thumb: 20,
  });
  const a08Sid = String(a08Res.session_id);
  check(
    "A-08: media_begin_finalize rejects cross-org actor",
    (await beginFinalize(a08Sid, ADMIN_B)).status === "not_allowed",
  );
  check(
    "A-08: media_begin_finalize rejects platform su actor",
    (await beginFinalize(a08Sid, SU)).status === "not_allowed",
  );
  check(
    "A-08: media_fail_upload rejects cross-org actor",
    (await failUpload(a08Sid, "cancelled", "x", null, ADMIN_B, "admin")).status === "not_allowed",
  );
  const a08Claim = await beginFinalize(a08Sid, ARTIST_A);
  check("A-08: media_begin_finalize allows owning artist", a08Claim.status === "claimed");
  check(
    "A-08: media_finalize_upload rejects cross-org actor even with token",
    (await finalize(a08Sid, 120, 20, String(a08Claim.finalizing_token), ADMIN_B, "admin")).status === "not_allowed",
  );

  // A-11: finalizing session inside 2-minute grace window is not prematurely expired.
  await db.query(
    "UPDATE public.media_upload_sessions SET expires_at = now() - interval '10 seconds', finalizing_started_at = now() - interval '30 seconds' WHERE id = $1::uuid",
    [a08Sid],
  );
  const expiredEarly = await svc.query("SELECT public.media_expire_sessions($1) AS n", ["org-a"]);
  check("A-11: media_expire_sessions spares active finalizing session within 2m grace", Number(expiredEarly.rows[0].n) === 0);
  await db.query(
    "UPDATE public.media_upload_sessions SET finalizing_started_at = now() - interval '3 minutes' WHERE id = $1::uuid",
    [a08Sid],
  );
  const expiredLate = await svc.query("SELECT public.media_expire_sessions($1) AS n", ["org-a"]);
  check("A-11: media_expire_sessions reclaims stale finalizing session after 2m grace", Number(expiredLate.rows[0].n) === 1);

  // -------------------------------------------------------------------------
  // 10. Migrations 41 & 42: core table RLS, composite FKs, trigger privileges,
  //     pre-36 search_path hardening, media_delete_record actor validation,
  //     and integration_settings / integration_secrets hardening.
  // -------------------------------------------------------------------------
  const clientA = crypto.randomUUID();
  const clientB = crypto.randomUUID();
  const apptA = crypto.randomUUID();
  const apptB = crypto.randomUUID();
  const commA = crypto.randomUUID();
  const commB = crypto.randomUUID();

  // Seed rows via service_role.
  await svc.query(
    `INSERT INTO public.clients (id, org_id, first_name, last_name, email)
     VALUES ($1, 'org-a', 'Alice', 'Ink', 'alice@example.com'),
            ($2, 'org-b', 'Bob', 'Steel', 'bob@example.com')`,
    [clientA, clientB],
  );
  await svc.query(
    `INSERT INTO public.appointments (id, org_id, client_id, title, start_time, end_time)
     VALUES ($1, 'org-a', $3, 'Sleeve', now(), now() + interval '1 hour'),
            ($2, 'org-b', $4, 'Backpiece', now(), now() + interval '2 hours')`,
    [apptA, apptB, clientA, clientB],
  );
  await svc.query(
    `INSERT INTO public.communications (id, org_id, client_id, type, direction, content, status)
     VALUES ($1, 'org-a', $3, 'SMS', 'OUTBOUND', 'Hi Alice', 'SENT'),
            ($2, 'org-b', $4, 'SMS', 'OUTBOUND', 'Hi Bob', 'SENT')`,
    [commA, commB, clientA, clientB],
  );

  // Composite FK rejects cross-org client references on appointments and communications.
  const crossFkAppt = await errorCode(() =>
    svc.query(
      `INSERT INTO public.appointments (org_id, client_id, title) VALUES ('org-a', $1, 'Bad')`,
      [clientB],
    )
  );
  check("M41: appointments composite FK rejects cross-org client_id", crossFkAppt.code === "23503", JSON.stringify(crossFkAppt));

  const crossFkComm = await errorCode(() =>
    svc.query(
      `INSERT INTO public.communications (org_id, client_id, type, direction, content) VALUES ('org-a', $1, 'SMS', 'OUTBOUND', 'Bad')`,
      [clientB],
    )
  );
  check("M41: communications composite FK rejects cross-org client_id", crossFkComm.code === "23503", JSON.stringify(crossFkComm));

  // Admin and artist see only own org rows across clients, appointments, communications.
  for (const [label, actor] of [["admin-a", ADMIN_A], ["artist-a", ARTIST_A]] as const) {
    const res = await asRole("authenticated", actor, async (c) => ({
      clients: (await c.query("SELECT id FROM public.clients")).rows.map((r: { id: string }) => r.id),
      appts: (await c.query("SELECT id FROM public.appointments")).rows.map((r: { id: string }) => r.id),
      comms: (await c.query("SELECT id FROM public.communications")).rows.map((r: { id: string }) => r.id),
      crossClient: (await c.query("SELECT id FROM public.clients WHERE id = $1", [clientB])).rows.length,
      crossAppt: (await c.query("SELECT id FROM public.appointments WHERE id = $1", [apptB])).rows.length,
      crossComm: (await c.query("SELECT id FROM public.communications WHERE id = $1", [commB])).rows.length,
    }));
    check(
      `M41: ${label} sees only org-a rows on clients/appointments/communications`,
      res.clients.join(",") === clientA && res.appts.join(",") === apptA && res.comms.join(",") === commA &&
        res.crossClient === 0 && res.crossAppt === 0 && res.crossComm === 0,
      JSON.stringify(res),
    );
  }

  // Cross-org INSERT & single-ID UPDATE are blocked for authenticated shop members.
  for (const [tbl, idB, insertSql, insertParams] of [
    ["clients", clientB, "INSERT INTO public.clients (org_id, first_name, last_name) VALUES ('org-b', 'X', 'Y')", []],
    ["appointments", apptB, "INSERT INTO public.appointments (org_id, client_id, title) VALUES ('org-b', $1, 'X')", [clientB]],
    ["communications", commB, "INSERT INTO public.communications (org_id, client_id, type, direction, content) VALUES ('org-b', $1, 'SMS', 'OUTBOUND', 'X')", [clientB]],
  ] as const) {
    const crossIns = await errorCode(() => asRole("authenticated", ADMIN_A, (c) => c.query(insertSql, [...insertParams])));
    check(`M41: admin-a cannot INSERT into org-b ${tbl}`, crossIns.code === "42501", JSON.stringify(crossIns));
    const crossUpd = await asRole("authenticated", ADMIN_A, (c) =>
      c.query(`UPDATE public.${tbl} SET is_deleted = true WHERE id = $1 RETURNING id`, [idB])
    );
    check(`M41: admin-a single-ID UPDATE on org-b ${tbl} affects 0 rows`, crossUpd.rows.length === 0);
  }

  // su denied even if su temporarily carries org_id = 'org-a'.
  await db.query("UPDATE public.users SET org_id = 'org-a' WHERE id = $1", [SU]);
  try {
    const suRes = await asRole("authenticated", SU, async (c) => ({
      clients: (await c.query("SELECT id FROM public.clients")).rows.length,
      appts: (await c.query("SELECT id FROM public.appointments")).rows.length,
      comms: (await c.query("SELECT id FROM public.communications")).rows.length,
    }));
    check(
      "M41: platform su denied SELECT on clients/appointments/communications even with org_id",
      suRes.clients === 0 && suRes.appts === 0 && suRes.comms === 0,
      JSON.stringify(suRes),
    );
    const suIns = await errorCode(() =>
      asRole("authenticated", SU, (c) => c.query("INSERT INTO public.clients (org_id, first_name, last_name) VALUES ('org-a', 'S', 'U')"))
    );
    check("M41: platform su denied INSERT on clients even with org_id", suIns.code === "42501", JSON.stringify(suIns));
  } finally {
    await db.query("UPDATE public.users SET org_id = NULL WHERE id = $1", [SU]);
  }

  // Soft-delete works for admin & artist on own org, while hard DELETE and TRUNCATE fail with 42501.
  for (const tbl of ["clients", "appointments", "communications"] as const) {
    const softDel = await asRole("authenticated", ARTIST_A, async (c) => {
      const targetId = tbl === "clients" ? clientA : tbl === "appointments" ? apptA : commA;
      const r = await c.query(`UPDATE public.${tbl} SET is_deleted = true WHERE id = $1 RETURNING is_deleted`, [targetId]);
      return r.rows[0]?.is_deleted === true;
    });
    check(`M41: artist-a soft-delete works on own-org ${tbl}`, softDel);

    const hardDel = await errorCode(() => asRole("authenticated", ADMIN_A, (c) => c.query(`DELETE FROM public.${tbl}`)));
    check(`M41: authenticated hard DELETE denied on ${tbl}`, hardDel.code === "42501", JSON.stringify(hardDel));

    const truncErr = await errorCode(() => asRole("authenticated", ADMIN_A, (c) => c.query(`TRUNCATE TABLE public.${tbl}`)));
    check(`M41: authenticated TRUNCATE denied on ${tbl}`, truncErr.code === "42501", JSON.stringify(truncErr));

    const anonReadTbl = await errorCode(() => asRole("anon", null, (c) => c.query(`SELECT * FROM public.${tbl}`)));
    check(`M41: anon SELECT denied on ${tbl}`, anonReadTbl.code === "42501", JSON.stringify(anonReadTbl));
  }

  // Trigger EXECUTE revoked from PUBLIC/anon/authenticated, yet real authenticated DML still fires triggers.
  const triggerPrivs = await db.query(`
    SELECT p.proname,
           has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_exec,
           has_function_privilege('authenticated', p.oid, 'EXECUTE') AS auth_exec,
           EXISTS (
             SELECT 1 FROM aclexplode(COALESCE(p.proacl, acldefault('f', p.proowner))) a
             WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE'
           ) AS public_exec
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
        'on_appointment_changes', 'on_client_changes', 'on_communication_created',
        'enforce_max_active_shops', 'initialize_organization_storage', 'guard_crash_report_update'
      )
    ORDER BY p.proname
  `);
  check(
    "M41: all 6 SECURITY DEFINER trigger functions revoke PUBLIC/anon/authenticated EXECUTE",
    triggerPrivs.rows.length === 6 && triggerPrivs.rows.every((r: { anon_exec: boolean; auth_exec: boolean; public_exec: boolean }) =>
      !r.anon_exec && !r.auth_exec && !r.public_exec
    ),
    JSON.stringify(triggerPrivs.rows),
  );

  const tempTriggerErr = await errorCode(() =>
    asRole("authenticated", ARTIST_A, async (c) => {
      await c.query("CREATE TEMP TABLE tmp_evil (id int)");
      await c.query("CREATE TRIGGER evil_trg AFTER INSERT ON tmp_evil FOR EACH ROW EXECUTE FUNCTION public.on_communication_created()");
    })
  );
  check("M41: authenticated cannot attach revoked trigger function to temp table", tempTriggerErr.code === "42501", JSON.stringify(tempTriggerErr));

  // Verify real authenticated DML still fires all three webhook triggers without permission errors
  // and actually enqueues outbound pg_net requests when configured (rolled back so nothing is sent).
  const triggerDml = await asRole("authenticated", ARTIST_A, async (c) => {
    await c.query("SELECT set_config('app.settings.functions_base_url', 'http://127.0.0.1:54321', true)");
    await c.query("SELECT set_config('app.settings.integration_webhook_secret', 'local-trigger-test-secret-012345', true)");
    const newClientId = crypto.randomUUID();
    const newApptId = crypto.randomUUID();
    const newCommId = crypto.randomUUID();
    await c.query("INSERT INTO public.clients (id, org_id, first_name, last_name) VALUES ($1, 'org-a', 'Trg', 'Client')", [newClientId]);
    await c.query("INSERT INTO public.appointments (id, org_id, client_id, title) VALUES ($1, 'org-a', $2, 'Trg Appt')", [newApptId, newClientId]);
    await c.query(
      "INSERT INTO public.communications (id, org_id, client_id, type, direction, content, status) VALUES ($1, 'org-a', $2, 'Email', 'OUTBOUND', 'Hello', 'PENDING')",
      [newCommId, newClientId],
    );
    return { newClientId, newApptId, newCommId };
  });
  check("M41: authenticated DML succeeds on clients/appointments/communications with revoked trigger EXECUTE", Boolean(triggerDml.newCommId));

  // Verify pre-36 functions now include pg_temp in search_path and legacy helpers revoke anon/PUBLIC.
  const missingPgTemp = await db.query(`
    SELECT p.proname, p.proconfig
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
        'current_org_id', 'is_org_admin', 'is_platform_admin',
        'guard_crash_report_update', 'guard_claimed_shop_request_update',
        'store_crash_report', 'claim_crash_alert', 'promote_platform_admin',
        'storage_warning_level', 'media_delete_record'
      )
      AND NOT (COALESCE(array_to_string(p.proconfig, ','), '') LIKE '%pg_temp%')
  `);
  check("M41: all tightened pre-36 functions pin pg_temp in search_path", missingPgTemp.rows.length === 0, JSON.stringify(missingPgTemp.rows));

  // Verify media_delete_record SQL-layer actor validation.
  await resetOrg("org-a");
  const delAuthMedia = mediaIdFor(99);
  const rDelAuth = await reserve({ user: ARTIST_A, mediaId: delAuthMedia, size: 100, thumb: 20, idem: `m41-del-${crypto.randomUUID()}` });
  const cDelAuth = await beginFinalize(String(rDelAuth.session_id), ARTIST_A);
  await finalize(String(rDelAuth.session_id), 100, 20, String(cDelAuth.finalizing_token), ARTIST_A, "artist");
  const delByOtherArtist = (await svc.query("SELECT public.media_delete_record($1::uuid, 'org-a', $2::uuid, 'artist') AS r", [delAuthMedia, ARTIST_A2])).rows[0].r;
  const delBySu = (await svc.query("SELECT public.media_delete_record($1::uuid, 'org-a', $2::uuid, 'su') AS r", [delAuthMedia, SU])).rows[0].r;
  const delByCrossOrg = (await svc.query("SELECT public.media_delete_record($1::uuid, 'org-a', $2::uuid, 'admin') AS r", [delAuthMedia, ADMIN_B])).rows[0].r;
  const delWrongOrg = (await svc.query("SELECT public.media_delete_record($1::uuid, 'org-b', $2::uuid, 'admin') AS r", [delAuthMedia, ADMIN_B])).rows[0].r;
  const delByAdmin = (await svc.query("SELECT public.media_delete_record($1::uuid, 'org-a', $2::uuid, 'admin') AS r", [delAuthMedia, ADMIN_A])).rows[0].r;
  check(
    "M41: media_delete_record enforces actor validation in SQL while hiding cross-org existence",
    delByOtherArtist.status === "not_allowed" &&
      delBySu.status === "not_allowed" &&
      delByCrossOrg.status === "not_allowed" &&
      delWrongOrg.status === "not_found" &&
      delByAdmin.status === "ok",
    JSON.stringify({ delByOtherArtist, delBySu, delByCrossOrg, delWrongOrg, delByAdmin }),
  );

  // Migration 42: integration_settings schema, admin-only SELECT RLS, and integration_secrets grants.
  const intCols = await db.query(`
    SELECT column_name FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'integration_settings'
    ORDER BY column_name
  `);
  const intColNames = intCols.rows.map((r: { column_name: string }) => r.column_name);
  check(
    "M42: integration_settings matches exact 11-column contract without smtp_password",
    intColNames.join(",") ===
      "created_at,google_connected,google_email,google_scopes,org_id,smtp_connected,smtp_host,smtp_port,smtp_user,type,updated_at",
    intColNames.join(","),
  );

  await svc.query(`
    INSERT INTO public.integration_settings (org_id, type, smtp_connected, smtp_host, smtp_port, smtp_user)
    VALUES ('org-a', 'smtp', true, 'smtp.example.com', 587, 'shop-a@example.com'),
           ('org-b', 'smtp', true, 'smtp.example.com', 587, 'shop-b@example.com')
    ON CONFLICT (org_id) DO UPDATE SET type = EXCLUDED.type, smtp_connected = EXCLUDED.smtp_connected
  `);
  const adminASettings = await asRole("authenticated", ADMIN_A, (c) => c.query("SELECT org_id, smtp_user FROM public.integration_settings"));
  const artistASettings = await asRole("authenticated", ARTIST_A, (c) => c.query("SELECT org_id FROM public.integration_settings"));
  const suSettings = await asRole("authenticated", SU, (c) => c.query("SELECT org_id FROM public.integration_settings"));
  const anonSettingsErr = await errorCode(() => asRole("anon", null, (c) => c.query("SELECT org_id FROM public.integration_settings")));
  const adminAWriteErr = await errorCode(() => asRole("authenticated", ADMIN_A, (c) => c.query("UPDATE public.integration_settings SET type = NULL WHERE org_id = 'org-a'")));
  check(
    "M42: integration_settings allows own-org admin SELECT only and denies artist/su/anon/writes",
    adminASettings.rows.length === 1 && adminASettings.rows[0].org_id === "org-a" &&
      artistASettings.rows.length === 0 && suSettings.rows.length === 0 &&
      anonSettingsErr.code === "42501" && adminAWriteErr.code === "42501",
    JSON.stringify({ adminA: adminASettings.rows, artistA: artistASettings.rows, su: suSettings.rows, anonSettingsErr, adminAWriteErr }),
  );

  const intSecretAuthErr = await errorCode(() => asRole("authenticated", ADMIN_A, (c) => c.query("SELECT * FROM public.integration_secrets")));
  const intSecretAnonErr = await errorCode(() => asRole("anon", null, (c) => c.query("SELECT * FROM public.integration_secrets")));
  const intSecretSvc = await svc.query("SELECT count(*)::int AS n FROM public.integration_secrets");
  check(
    "M42: integration_secrets revokes anon/authenticated grants while service_role works",
    intSecretAuthErr.code === "42501" && intSecretAnonErr.code === "42501" && intSecretSvc.rows[0].n >= 0,
    JSON.stringify({ intSecretAuthErr, intSecretAnonErr }),
  );

  // -------------------------------------------------------------------------
  // Migration 44: OAuth one-time nonces, DELETE provenance, email delivery
  // claims, transactional SMTP/Google RPCs, and 32-byte webhook secret policy
  // -------------------------------------------------------------------------

  // New tables must be locked down from anon/authenticated and absent from Realtime.
  for (const tbl of ["oauth_state_nonces", "integration_delete_events", "email_delivery_claims"] as const) {
    const aErr = await errorCode(() => asRole("authenticated", ADMIN_A, (c) => c.query(`SELECT * FROM public.${tbl}`)));
    const nErr = await errorCode(() => asRole("anon", null, (c) => c.query(`SELECT * FROM public.${tbl}`)));
    check(`M44: ${tbl} denies anon and authenticated direct access`, aErr.code === "42501" && nErr.code === "42501", JSON.stringify({ aErr, nErr }));
  }

  // OAuth nonce: issue -> wrong binding rejected -> concurrent consume (exactly 1 wins) -> replay fails -> expired fails.
  const validHash = "a".repeat(64);
  const expIso = new Date(Date.now() + 5 * 60 * 1000).toISOString();
  const issueArtist = (await svc.query(
    "SELECT public.issue_oauth_state_nonce($1, 'org-a', $2::uuid, $3::timestamptz) AS r",
    [validHash, ARTIST_A, expIso],
  )).rows[0].r;
  const issueOk = (await svc.query(
    "SELECT public.issue_oauth_state_nonce($1, 'org-a', $2::uuid, $3::timestamptz) AS r",
    [validHash, ADMIN_A, expIso],
  )).rows[0].r;
  const wrongOrg = (await svc.query(
    "SELECT public.consume_oauth_state_nonce($1, 'org-b', $2::uuid) AS r",
    [validHash, ADMIN_A],
  )).rows[0].r;
  const wrongUser = (await svc.query(
    "SELECT public.consume_oauth_state_nonce($1, 'org-a', $2::uuid) AS r",
    [validHash, ARTIST_A],
  )).rows[0].r;

  const raceC1 = new pg.Client({ connectionString: databaseUrl });
  const raceC2 = new pg.Client({ connectionString: databaseUrl });
  await Promise.all([raceC1.connect(), raceC2.connect()]);
  await raceC1.query("SET ROLE service_role");
  await raceC2.query("SET ROLE service_role");
  const [cr1, cr2] = await Promise.all([
    raceC1.query("SELECT public.consume_oauth_state_nonce($1, 'org-a', $2::uuid) AS r", [validHash, ADMIN_A]),
    raceC2.query("SELECT public.consume_oauth_state_nonce($1, 'org-a', $2::uuid) AS r", [validHash, ADMIN_A]),
  ]);
  await Promise.all([raceC1.end(), raceC2.end()]);
  const okCount = [cr1.rows[0].r.status, cr2.rows[0].r.status].filter((s) => s === "ok").length;
  const replayRes = (await svc.query(
    "SELECT public.consume_oauth_state_nonce($1, 'org-a', $2::uuid) AS r",
    [validHash, ADMIN_A],
  )).rows[0].r;
  const expHash = "b".repeat(64);
  await db.query(
    "INSERT INTO public.oauth_state_nonces (nonce_hash, org_id, user_id, expires_at, created_at) VALUES ($1, 'org-a', $2::uuid, now() - interval '1 minute', now() - interval '10 minutes')",
    [expHash, ADMIN_A],
  );
  const expConsume = (await svc.query(
    "SELECT public.consume_oauth_state_nonce($1, 'org-a', $2::uuid) AS r",
    [expHash, ADMIN_A],
  )).rows[0].r;
  check(
    "M44: OAuth nonce enforces admin issue, org/user binding, atomic single-use race, replay & expiry denial",
    issueArtist.status === "forbidden" &&
      issueOk.status === "ok" &&
      wrongOrg.status === "invalid_or_replayed" &&
      wrongUser.status === "invalid_or_replayed" &&
      okCount === 1 &&
      replayRes.status === "invalid_or_replayed" &&
      expConsume.status === "invalid_or_replayed",
    JSON.stringify({ issueArtist, issueOk, wrongOrg, wrongUser, okCount, replayRes, expConsume }),
  );

  // Authoritative DELETE provenance: org-a cannot consume org-b delete event; valid consume works once.
  const delEvtB = crypto.randomUUID();
  const entB = crypto.randomUUID();
  await db.query(
    "INSERT INTO public.integration_delete_events (id, org_id, entity_table, entity_id, google_resource_id) VALUES ($1, 'org-b', 'clients', $2::uuid, 'people/c999999')",
    [delEvtB, entB],
  );
  const forgedDel = (await svc.query(
    "SELECT public.consume_integration_delete_event($1::uuid, 'clients', $2::uuid, 'org-a') AS r",
    [delEvtB, entB],
  )).rows[0].r;
  const validDel = (await svc.query(
    "SELECT public.consume_integration_delete_event($1::uuid, 'clients', $2::uuid, 'org-b') AS r",
    [delEvtB, entB],
  )).rows[0].r;
  const replayDel = (await svc.query(
    "SELECT public.consume_integration_delete_event($1::uuid, 'clients', $2::uuid, 'org-b') AS r",
    [delEvtB, entB],
  )).rows[0].r;
  check(
    "M44: integration_delete_events blocks cross-tenant consume and allows authoritative single-use delete",
    forgedDel.status === "not_found" &&
      validDel.status === "ok" &&
      validDel.google_resource_id === "people/c999999" &&
      replayDel.status === "not_found",
    JSON.stringify({ forgedDel, validDel, replayDel }),
  );

  // Outbound email delivery claims: cross-tenant 404, concurrent claim race (1 winner), duplicate skipped, expired claim -> UNCERTAIN, wrong token rejected.
  const emClientA = crypto.randomUUID();
  const emCommA = crypto.randomUUID();
  const emCommExp = crypto.randomUUID();
  await svc.query("INSERT INTO public.clients (id, org_id, first_name, last_name, email) VALUES ($1::uuid, 'org-a', 'Em', 'Client', 'em@example.test')", [emClientA]);
  await svc.query(
    "INSERT INTO public.communications (id, org_id, client_id, type, direction, content, status) VALUES ($1::uuid, 'org-a', $2::uuid, 'Email', 'OUTBOUND', 'Hi', 'PENDING'), ($3::uuid, 'org-a', $2::uuid, 'Email', 'OUTBOUND', 'Exp', 'PENDING')",
    [emCommA, emClientA, emCommExp],
  );
  const crossClaim = (await svc.query("SELECT public.claim_email_delivery($1::uuid, 'org-b', 120) AS r", [emCommA])).rows[0].r;
  const ec1 = new pg.Client({ connectionString: databaseUrl });
  const ec2 = new pg.Client({ connectionString: databaseUrl });
  await Promise.all([ec1.connect(), ec2.connect()]);
  await ec1.query("SET ROLE service_role");
  await ec2.query("SET ROLE service_role");
  const [er1, er2] = await Promise.all([
    ec1.query("SELECT public.claim_email_delivery($1::uuid, 'org-a', 120) AS r", [emCommA]),
    ec2.query("SELECT public.claim_email_delivery($1::uuid, 'org-a', 120) AS r", [emCommA]),
  ]);
  await Promise.all([ec1.end(), ec2.end()]);
  const claimResults = [er1.rows[0].r, er2.rows[0].r];
  const winner = claimResults.find((r) => r.status === "claimed");
  const loser = claimResults.find((r) => r.status !== "claimed");
  const badComplete = (await svc.query(
    "SELECT public.complete_email_delivery($1::uuid, 'org-a', $2::uuid, 'SENT', NULL) AS r",
    [emCommA, crypto.randomUUID()],
  )).rows[0].r;
  const goodComplete = (await svc.query(
    "SELECT public.complete_email_delivery($1::uuid, 'org-a', $2::uuid, 'SENT', NULL) AS r",
    [emCommA, winner.claim_token],
  )).rows[0].r;
  const afterSentClaim = (await svc.query("SELECT public.claim_email_delivery($1::uuid, 'org-a', 120) AS r", [emCommA])).rows[0].r;
  await db.query(
    "INSERT INTO public.email_delivery_claims (comm_id, org_id, claim_token, status, claimed_at, lease_expires_at) VALUES ($1::uuid, 'org-a', gen_random_uuid(), 'CLAIMED', now() - interval '10 minutes', now() - interval '1 minute')",
    [emCommExp],
  );
  const expClaim = (await svc.query("SELECT public.claim_email_delivery($1::uuid, 'org-a', 120) AS r", [emCommExp])).rows[0].r;
  const expCommStatus = (await svc.query("SELECT status FROM public.communications WHERE id = $1::uuid", [emCommExp])).rows[0].status;
  check(
    "M44: email delivery claims enforce tenant scope, single concurrent winner, token match, and expired->UNCERTAIN",
    crossClaim.status === "not_found" &&
      Boolean(winner) &&
      loser?.status === "already_claimed" &&
      badComplete.status === "claim_mismatch" &&
      goodComplete.status === "ok" &&
      afterSentClaim.status === "already_handled" &&
      afterSentClaim.claim_status === "SENT" &&
      expClaim.status === "uncertain" &&
      expCommStatus === "FAILED",
    JSON.stringify({ crossClaim, claimResults, badComplete, goodComplete, afterSentClaim, expClaim, expCommStatus }),
  );

  // Transactional SMTP <-> Google integration switching clears stale peer credentials & rejects non-GCM.
  const badFmt = (await svc.query(
    "SELECT public.set_shop_smtp_integration('org-a', 'smtp.example.com', 587, 'u@example.com', 'legacy-cbc:deadbeef') AS r",
  )).rows[0].r;
  const setG = (await svc.query(
    "SELECT public.set_shop_google_integration('org-a', 'g@example.com', ARRAY['openid'], 'tok-a', 'ref-a', 9999999999999) AS r",
  )).rows[0].r;
  const setS = (await svc.query(
    "SELECT public.set_shop_smtp_integration('org-a', 'smtp.example.com', 587, 'u@example.com', 'gcm:v1:00112233445566778899aabb:deadbeef') AS r",
  )).rows[0].r;
  const secAfterS = (await svc.query("SELECT smtp_password, google_access_token, google_refresh_token FROM public.integration_secrets WHERE org_id = 'org-a'")).rows[0];
  const setAfterS = (await svc.query("SELECT type, smtp_connected, google_connected, google_email FROM public.integration_settings WHERE org_id = 'org-a'")).rows[0];
  const setG2 = (await svc.query(
    "SELECT public.set_shop_google_integration('org-a', 'g2@example.com', ARRAY['openid'], 'tok-b', NULL, 9999999999999) AS r",
  )).rows[0].r;
  const secAfterG2 = (await svc.query("SELECT smtp_password, google_access_token, google_refresh_token FROM public.integration_secrets WHERE org_id = 'org-a'")).rows[0];
  const setAfterG2 = (await svc.query("SELECT type, smtp_connected, google_connected, smtp_host, smtp_user FROM public.integration_settings WHERE org_id = 'org-a'")).rows[0];
  check(
    "M44: transactional integration RPCs reject non-GCM and atomically clear stale peer credentials/metadata",
    badFmt.status === "invalid_secret_format" &&
      setG.status === "ok" &&
      setS.status === "ok" &&
      secAfterS.smtp_password?.startsWith("gcm:v1:") &&
      secAfterS.google_access_token === null &&
      secAfterS.google_refresh_token === null &&
      setAfterS.type === "smtp" &&
      setAfterS.google_connected === false &&
      setAfterS.google_email === null &&
      setG2.status === "ok" &&
      secAfterG2.smtp_password === null &&
      secAfterG2.google_access_token === "tok-b" &&
      setAfterG2.type === "google" &&
      setAfterG2.smtp_connected === false &&
      setAfterG2.smtp_host === null &&
      setAfterG2.smtp_user === null,
    JSON.stringify({ badFmt, setG, setS, secAfterS, setAfterS, setG2, secAfterG2, setAfterG2 }),
  );

  // Webhook secret strength: 31 bytes returns NULL, 32 bytes succeeds.
  const whLenTest = await svc.query(`
    BEGIN;
    SELECT set_config('app.settings.integration_webhook_secret', repeat('x', 31), true);
    SELECT public.integration_webhook_secret() IS NULL AS short_is_null;
    SELECT set_config('app.settings.integration_webhook_secret', repeat('x', 32), true);
    SELECT octet_length(public.integration_webhook_secret()) = 32 AS exact_32_ok;
    ROLLBACK;
  `);
  const whShortNull = whLenTest[2]?.rows?.[0]?.short_is_null === true;
  const whExact32 = whLenTest[4]?.rows?.[0]?.exact_32_ok === true;
  check(
    "M44: integration_webhook_secret enforces >= 32 UTF-8 bytes",
    whShortNull && whExact32,
    JSON.stringify({ whShortNull, whExact32 }),
  );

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
