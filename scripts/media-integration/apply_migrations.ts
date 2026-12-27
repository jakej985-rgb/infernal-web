// Recreates an ISOLATED local test database and applies all migrations in
// supabase/migrations in version order (00-35 plus the 20261223182753 realtime
// mirror) on top of the local Supabase-compatible auth shim.
//
// Usage:
//   DATABASE_URL=postgres://postgres:postgres@127.0.0.1:55432/infernal_test \
//     deno run --allow-net --allow-env --allow-read scripts/media-integration/apply_migrations.ts
//
// Safety: the script refuses any database host other than localhost/127.0.0.1
// and drops only the database named in DATABASE_URL.

import pg from "npm:pg@8";

const databaseUrl = Deno.env.get("DATABASE_URL") ??
  "postgres://postgres:postgres@127.0.0.1:55432/infernal_test";
const parsed = new URL(databaseUrl);
if (!["localhost", "127.0.0.1", "::1"].includes(parsed.hostname)) {
  console.error(`Refusing to reset non-local database host: ${parsed.hostname}`);
  Deno.exit(2);
}
const databaseName = parsed.pathname.replace(/^\//, "");
if (!/^[a-zA-Z0-9_]+$/.test(databaseName)) {
  console.error(`Unsafe database name: ${databaseName}`);
  Deno.exit(2);
}
const adminUrl = new URL(databaseUrl);
adminUrl.pathname = "/postgres";

const admin = new pg.Client({ connectionString: adminUrl.toString() });
await admin.connect();
await admin.query(`DROP DATABASE IF EXISTS "${databaseName}" WITH (FORCE)`);
await admin.query(`CREATE DATABASE "${databaseName}"`);
await admin.end();

const client = new pg.Client({ connectionString: databaseUrl });
await client.connect();
try {
  await client.query(await Deno.readTextFile(new URL("./shim.sql", import.meta.url)));
  const dir = new URL("../../supabase/migrations/", import.meta.url);
  const versionOf = (name: string) => name.split("_")[0];
  const files = [...Deno.readDirSync(dir)]
    .map((entry) => entry.name)
    .filter((name) => name.endsWith(".sql"))
    .sort((a, b) => {
      const va = versionOf(a);
      const vb = versionOf(b);
      if (va !== vb) return va < vb ? -1 : 1;
      return a < b ? -1 : a > b ? 1 : 0;
    });
  for (const file of files) {
    const sql = await Deno.readTextFile(new URL(file, dir));
    try {
      await client.query(sql);
    } catch (error) {
      console.error(`FAILED migration ${file}: ${(error as Error).message}`);
      Deno.exit(1);
    }
  }
  console.log(`MIGRATIONS_OK ${files.length}`);
} finally {
  await client.end();
}
