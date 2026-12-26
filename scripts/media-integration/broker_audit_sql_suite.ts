// Real PostgreSQL integration & security tests for Migration 45
// (`public.broker_audit_logs` + `public.record_broker_audit_event`) wired end-to-end
// through `broker-audit-writer/handler.ts` and `HttpDurableAuditSink`.
//
// Localhost-guarded: refuses any non-local host.
// Usage:
//   DATABASE_URL=postgres://postgres:postgres@127.0.0.1:55432/infernal_test \
//     deno run --allow-net --allow-env --allow-read scripts/media-integration/broker_audit_sql_suite.ts

import pg from "npm:pg@8";
import { HttpDurableAuditSink } from "../../workers/r2-signing-broker/src/audit.ts";
import {
  canonicalAuditJson,
  createBrokerAuditWriterHandler,
} from "../../supabase/functions/broker-audit-writer/handler.ts";
import type { AuditStoreResult, ValidatedAuditRecord } from "../../supabase/functions/broker-audit-writer/handler.ts";
import { sha256Hex } from "../../supabase/functions/shared/integration_security.ts";

const databaseUrl = Deno.env.get("DATABASE_URL") ??
  "postgres://postgres:postgres@127.0.0.1:55432/infernal_test";
const parsedUrl = new URL(databaseUrl);
if (!["localhost", "127.0.0.1", "::1"].includes(parsedUrl.hostname)) {
  console.error(`Refusing non-local database host: ${parsedUrl.hostname}`);
  Deno.exit(2);
}

let passed = 0;
let failed = 0;
function check(name: string, cond: boolean, detail = "") {
  if (cond) {
    passed++;
    console.log(`PASS ${name}`);
  } else {
    failed++;
    console.log(`FAIL ${name}${detail ? ` — ${detail}` : ""}`);
  }
}

async function expectError(client: pg.Client, sql: string, params: unknown[] = [], code?: string): Promise<boolean> {
  try {
    await client.query(sql, params);
    return false;
  } catch (err) {
    const pgErr = err as { code?: string };
    return code ? pgErr.code === code : true;
  }
}

const pool = new pg.Pool({ connectionString: databaseUrl, max: 12 });
const admin = await pool.connect();

try {
  // 1. Schema, RLS, FORCE RLS, and Realtime exclusion.
  const tbl = await admin.query(`
    SELECT c.relrowsecurity, c.relforcerowsecurity
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'broker_audit_logs'
  `);
  check("table exists with RLS enabled and forced", tbl.rows.length === 1 && tbl.rows[0].relrowsecurity === true && tbl.rows[0].relforcerowsecurity === true);

  const rt = await admin.query(`
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'broker_audit_logs'
  `);
  check("broker_audit_logs excluded from supabase_realtime", rt.rows.length === 0);

  const fnMeta = await admin.query(`
    SELECT p.prosecdef, p.proconfig
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'record_broker_audit_event'
  `);
  check(
    "record_broker_audit_event is SECURITY DEFINER with fixed search_path",
    fnMeta.rows.length === 1 && fnMeta.rows[0].prosecdef === true &&
      Array.isArray(fnMeta.rows[0].proconfig) &&
      fnMeta.rows[0].proconfig.some((c: string) => c === "search_path=public, pg_temp"),
  );

  // 2. Privilege checks for PUBLIC / anon / authenticated / service_role.
  const priv = await admin.query(`
    SELECT
      has_table_privilege('anon', 'public.broker_audit_logs', 'SELECT') AS anon_sel,
      has_table_privilege('anon', 'public.broker_audit_logs', 'INSERT') AS anon_ins,
      has_table_privilege('authenticated', 'public.broker_audit_logs', 'SELECT') AS auth_sel,
      has_table_privilege('authenticated', 'public.broker_audit_logs', 'INSERT') AS auth_ins,
      has_table_privilege('service_role', 'public.broker_audit_logs', 'SELECT') AS svc_sel,
      has_table_privilege('service_role', 'public.broker_audit_logs', 'INSERT') AS svc_ins,
      has_table_privilege('service_role', 'public.broker_audit_logs', 'UPDATE') AS svc_upd,
      has_table_privilege('service_role', 'public.broker_audit_logs', 'DELETE') AS svc_del,
      has_table_privilege('service_role', 'public.broker_audit_logs', 'TRUNCATE') AS svc_trn,
      has_function_privilege('anon', 'public.record_broker_audit_event(text,text,text,text,text,text,text,text,integer,text,text,integer)', 'EXECUTE') AS anon_exec,
      has_function_privilege('authenticated', 'public.record_broker_audit_event(text,text,text,text,text,text,text,text,integer,text,text,integer)', 'EXECUTE') AS auth_exec,
      has_function_privilege('service_role', 'public.record_broker_audit_event(text,text,text,text,text,text,text,text,integer,text,text,integer)', 'EXECUTE') AS svc_exec
  `);
  const p = priv.rows[0];
  check("anon and authenticated have zero table/RPC privileges", !p.anon_sel && !p.anon_ins && !p.auth_sel && !p.auth_ins && !p.anon_exec && !p.auth_exec);
  check("service_role has SELECT+INSERT+RPC only (no UPDATE/DELETE/TRUNCATE)", p.svc_sel && p.svc_ins && p.svc_exec && !p.svc_upd && !p.svc_del && !p.svc_trn);

  // 3. Real RPC persisted, duplicate, conflict, and append-only trigger tests.
  const nowIso = "2026-12-26T18:00:00.000Z";
  const baseEv = {
    eventId: "req-sql-1:prepared:presign_get",
    requestId: "req-sql-1",
    timestamp: nowIso,
    callerService: "id-scans",
    organizationId: "org-1",
    storageClass: "id_scan",
    operation: "presign_get",
    phase: "prepared" as const,
    status: 0,
    code: "prepared",
  };
  const baseHash = await sha256Hex(canonicalAuditJson(baseEv));

  const callRpc = async (client: pg.PoolClient | pg.Client, ev: typeof baseEv, hash: string) => {
    const r = await client.query(
      `SELECT public.record_broker_audit_event($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,1) AS res`,
      [ev.eventId, ev.requestId, ev.timestamp, ev.callerService, ev.organizationId, ev.storageClass, ev.operation, ev.phase, ev.status, ev.code, hash],
    );
    return r.rows[0].res as AuditStoreResult;
  };

  // Transaction rollback test leaves zero rows.
  await admin.query("BEGIN");
  await admin.query("SET LOCAL ROLE service_role");
  const rbRes = await callRpc(admin, { ...baseEv, eventId: "req-rb:prepared:head", requestId: "req-rb", operation: "head" }, baseHash);
  check("inside tx RPC returns persisted", rbRes.status === "persisted");
  await admin.query("ROLLBACK");
  const rbCount = await admin.query(`SELECT count(*)::int AS c FROM public.broker_audit_logs WHERE event_id = 'req-rb:prepared:head'`);
  check("rolled back tx leaves 0 rows", rbCount.rows[0].c === 0);

  // Persisted -> exact duplicate -> conflict.
  await admin.query("SET ROLE service_role");
  const rPersisted = await callRpc(admin, baseEv, baseHash);
  check("new event persisted with commitId + persistedAt", rPersisted.status === "persisted" && Boolean(rPersisted.commitId) && Boolean(rPersisted.persistedAt));
  const rDup = await callRpc(admin, baseEv, baseHash);
  check("exact duplicate returns same commitId", rDup.status === "duplicate" && rDup.commitId === (rPersisted as { commitId: string }).commitId);
  const altHash = await sha256Hex(canonicalAuditJson({ ...baseEv, status: 200, code: "ok" }));
  const rConflict = await callRpc(admin, { ...baseEv, status: 200, code: "ok" }, altHash);
  check("conflicting duplicate returns conflict without commitId", rConflict.status === "conflict" && !("commitId" in rConflict));
  await admin.query("RESET ROLE");

  // Verify retention_class auto-set to id_scan_compliance & row unchanged after conflict.
  const rowCheck = await admin.query(`SELECT status, code, retention_class FROM public.broker_audit_logs WHERE event_id = $1`, [baseEv.eventId]);
  check("conflict did not overwrite row and retention_class=id_scan_compliance", rowCheck.rows[0].status === 0 && rowCheck.rows[0].code === "prepared" && rowCheck.rows[0].retention_class === "id_scan_compliance");

  // Append-only triggers block UPDATE, DELETE, and TRUNCATE even for postgres superuser.
  check("UPDATE blocked by append-only trigger (42501)", await expectError(admin, `UPDATE public.broker_audit_logs SET code = 'hacked' WHERE event_id = $1`, [baseEv.eventId], "42501"));
  check("DELETE blocked by append-only trigger (42501)", await expectError(admin, `DELETE FROM public.broker_audit_logs WHERE event_id = $1`, [baseEv.eventId], "42501"));
  check("TRUNCATE blocked by append-only trigger (42501)", await expectError(admin, `TRUNCATE TABLE public.broker_audit_logs`, [], "42501"));

  // Validation rejects invalid phase/hash/event_id correlation.
  check("RPC rejects invalid phase", await expectError(admin, `SELECT public.record_broker_audit_event('r:bad:op','r','2026-12-26T18:00:00Z','id-scans','org-1','id_scan','op','authorized',0,'ok',$1,1)`, [baseHash], "22023"));
  check("RPC rejects invalid payload_hash", await expectError(admin, `SELECT public.record_broker_audit_event('r:prepared:op','r','2026-12-26T18:00:00Z','id-scans','org-1','id_scan','op','prepared',0,'ok','nothex',1)`, [], "22023"));
  check("RPC rejects mismatched event_id correlation", await expectError(admin, `SELECT public.record_broker_audit_event('x:prepared:op','r','2026-12-26T18:00:00Z','id-scans','org-1','id_scan','op','prepared',0,'ok',$1,1)`, [baseHash], "22023"));

  // 4. Real 10-connection concurrent duplicate race.
  const raceEv = { ...baseEv, eventId: "req-race-dup:prepared:copy", requestId: "req-race-dup", operation: "copy" };
  const raceHash = await sha256Hex(canonicalAuditJson(raceEv));
  const raceResults = await Promise.all(
    Array.from({ length: 10 }, async () => {
      const c = await pool.connect();
      try {
        await c.query("BEGIN");
        await c.query("SET LOCAL ROLE service_role");
        const out = await callRpc(c, raceEv, raceHash);
        await c.query("COMMIT");
        return out;
      } finally {
        c.release();
      }
    }),
  );
  check("10-way concurrent identical inserts -> 1 persisted + 9 duplicate", raceResults.filter((r) => r.status === "persisted").length === 1 && raceResults.filter((r) => r.status === "duplicate").length === 9);
  check("10-way concurrent identical inserts share 1 commitId", new Set(raceResults.map((r) => (r as { commitId: string }).commitId)).size === 1);

  // 5. Real 10-connection concurrent conflicting payload race.
  const confBase = { ...baseEv, eventId: "req-race-conf:prepared:delete", requestId: "req-race-conf", operation: "delete" };
  const confResults = await Promise.all(
    Array.from({ length: 10 }, async (_, i) => {
      const ev = { ...confBase, code: `variant_${i % 5}` };
      const h = await sha256Hex(canonicalAuditJson(ev));
      const c = await pool.connect();
      try {
        await c.query("BEGIN");
        await c.query("SET LOCAL ROLE service_role");
        const out = await callRpc(c, ev, h);
        await c.query("COMMIT");
        return out;
      } finally {
        c.release();
      }
    }),
  );
  check("10-way concurrent conflicting inserts -> exactly 1 persisted, >=1 conflict, 1 row", confResults.filter((r) => r.status === "persisted").length === 1 && confResults.filter((r) => r.status === "conflict").length >= 1);
  const confCount = await admin.query(`SELECT count(*)::int AS c FROM public.broker_audit_logs WHERE event_id = 'req-race-conf:prepared:delete'`);
  check("conflict race stored exactly 1 authoritative row", confCount.rows[0].c === 1);

  // 6. Full E2E: HttpDurableAuditSink -> broker-audit-writer handler -> REAL Postgres.
  const writerToken = "real-pg-writer-token-do-not-use-prod-98765";
  const handler = createBrokerAuditWriterHandler({
    authToken: writerToken,
    store: {
      async recordEvent(event: ValidatedAuditRecord): Promise<AuditStoreResult> {
        const c = await pool.connect();
        try {
          await c.query("BEGIN");
          await c.query("SET LOCAL ROLE service_role");
          const r = await c.query(
            `SELECT public.record_broker_audit_event($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12) AS res`,
            [event.eventId, event.requestId, event.timestamp, event.callerService, event.organizationId, event.storageClass, event.operation, event.phase, event.status, event.code, event.payloadHash, event.schemaVersion],
          );
          await c.query("COMMIT");
          return r.rows[0].res as AuditStoreResult;
        } catch (err) {
          await c.query("ROLLBACK").catch(() => {});
          throw err;
        } finally {
          c.release();
        }
      },
    },
  });
  const sink = new HttpDurableAuditSink({
    endpointUrl: "https://fn.test/broker-audit-writer",
    authToken: writerToken,
    fetchImpl: (input, init) => handler(new Request(input, init)),
  });
  const e2eEv = {
    requestId: "req-real-e2e-1",
    timestamp: nowIso,
    callerService: "id-scans",
    organizationId: "unknown",
    storageClass: "id_scan",
    operation: "cap_put",
    phase: "denied" as const,
    status: 409,
    code: "capability_replayed",
  };
  const e1 = await sink.write(e2eEv);
  const e2 = await sink.write(e2eEv);
  const e3 = await sink.write({ ...e2eEv, code: "tampered" });
  check("E2E sink->handler->Postgres persisted (unknown sentinel allowed)", e1.accepted && e1.durable && e1.duplicate === false);
  check("E2E sink->handler->Postgres duplicate returns same commitId", e2.accepted && e2.durable && e2.duplicate === true && e2.commitId === e1.commitId);
  check("E2E sink->handler->Postgres conflict rejected", !e3.accepted && !e3.durable && e3.conflict === true);
} finally {
  admin.release();
  await pool.end();
}

console.log(`BROKER_AUDIT_SQL_RESULTS passed=${passed} failed=${failed}`);
if (failed > 0) Deno.exit(1);
