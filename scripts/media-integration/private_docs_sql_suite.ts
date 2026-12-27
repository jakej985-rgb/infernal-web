// Isolated local PostgreSQL integration & security verification for migrations
// 36_storage_routing_and_immutability.sql through
// 39_storage_reconcile_aggregates_and_legacy_lockdown.sql.
//
// Refuses non-local database hosts. Never contacts hosted Supabase.

import pg from "npm:pg@8";

const databaseUrl = Deno.env.get("DATABASE_URL") ??
  "postgres://postgres:postgres@127.0.0.1:55432/infernal_test";
const parsed = new URL(databaseUrl);
if (!["localhost", "127.0.0.1", "::1"].includes(parsed.hostname)) {
  console.error(`Refusing non-local database host: ${parsed.hostname}`);
  Deno.exit(2);
}

let passed = 0;
let failed = 0;

function assert(cond: unknown, name: string, detail?: unknown) {
  if (cond) {
    console.log(`PASS ${name}`);
    passed++;
  } else {
    console.error(`FAIL ${name}${detail !== undefined ? `: ${JSON.stringify(detail)}` : ""}`);
    failed++;
  }
}

async function expectThrows(fn: () => Promise<unknown>, name: string, pattern?: RegExp) {
  try {
    await fn();
    console.error(`FAIL ${name}: expected error but succeeded`);
    failed++;
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    if (pattern && !pattern.test(msg)) {
      console.error(`FAIL ${name}: error "${msg}" did not match ${pattern}`);
      failed++;
    } else {
      console.log(`PASS ${name}`);
      passed++;
    }
  }
}

const ORG_A = "org-pd-alpha";
const ORG_B = "org-pd-beta";
const ADMIN_A = "10000000-0000-4000-8000-000000000001";
const ARTIST_A = "10000000-0000-4000-8000-000000000002";
const ARTIST_A2 = "10000000-0000-4000-8000-000000000003";
const ADMIN_A_DEL = "10000000-0000-4000-8000-000000000004";
const SU_WITH_ORG = "10000000-0000-4000-8000-000000000005";
const ADMIN_B = "20000000-0000-4000-8000-000000000001";
const CLIENT_A = "30000000-0000-4000-8000-000000000001";
const CLIENT_B = "30000000-0000-4000-8000-000000000002";

const client = new pg.Client({ connectionString: databaseUrl });
await client.connect();

async function asRole<T>(
  role: "anon" | "authenticated",
  userId: string | null,
  fn: (c: pg.Client) => Promise<T>,
): Promise<T> {
  await client.query("BEGIN");
  try {
    await client.query(`SET LOCAL ROLE ${role}`);
    if (userId) {
      await client.query(`SELECT set_config('request.jwt.claim.sub', $1, true)`, [userId]);
      await client.query(
        `SELECT set_config('request.jwt.claims', $1, true)`,
        [JSON.stringify({ sub: userId, role })],
      );
    }
    const res = await fn(client);
    await client.query("COMMIT");
    return res;
  } catch (err) {
    await client.query("ROLLBACK");
    throw err;
  }
}

try {
  // 1. Realtime publication has exactly the 8 expected tables (never private docs, ID scans, or integration_secrets).
  const rt = await client.query(
    `SELECT tablename FROM pg_publication_tables WHERE pubname = 'supabase_realtime' ORDER BY tablename`,
  );
  const rtNames = rt.rows.map((r) => r.tablename).join(",");
  assert(
    rtNames === "appointments,clients,communications,integration_settings,organizations,requests,settings,users",
    "supabase_realtime keeps the 8 expected tables",
    rtNames,
  );

  // 2. Raise shop limit in isolated test DB & seed orgs, users, clients.
  await client.query(`UPDATE public.platform_settings SET max_active_shops = 10 WHERE id = 1`);
  await client.query(`
    INSERT INTO public.organizations (id, name) VALUES ($1, 'Alpha'), ($2, 'Beta')
    ON CONFLICT (id) DO NOTHING
  `, [ORG_A, ORG_B]);
  await client.query(`
    INSERT INTO auth.users (id, email) VALUES
      ($1, 'admin-a@t.local'), ($2, 'artist-a@t.local'), ($3, 'artist-a2@t.local'),
      ($4, 'del-admin@t.local'), ($5, 'su@t.local'), ($6, 'admin-b@t.local')
    ON CONFLICT (id) DO NOTHING
  `, [ADMIN_A, ARTIST_A, ARTIST_A2, ADMIN_A_DEL, SU_WITH_ORG, ADMIN_B]);
  await client.query(`
    INSERT INTO public.users (id, org_id, email, role, is_deleted) VALUES
      ($1, $7, 'admin-a@t.local', 'admin', false),
      ($2, $7, 'artist-a@t.local', 'artist', false),
      ($3, $7, 'artist-a2@t.local', 'artist', false),
      ($4, $7, 'del-admin@t.local', 'admin', true),
      ($5, $7, 'su@t.local', 'su', false),
      ($6, $8, 'admin-b@t.local', 'admin', false)
    ON CONFLICT (id) DO UPDATE SET org_id = EXCLUDED.org_id, role = EXCLUDED.role, is_deleted = EXCLUDED.is_deleted
  `, [ADMIN_A, ARTIST_A, ARTIST_A2, ADMIN_A_DEL, SU_WITH_ORG, ADMIN_B, ORG_A, ORG_B]);
  await client.query(`
    INSERT INTO public.clients (id, org_id, is_deleted) VALUES ($1, $3, false), ($2, $4, false)
    ON CONFLICT (id) DO NOTHING
  `, [CLIENT_A, CLIENT_B, ORG_A, ORG_B]);

  // Organizations trigger initialize_organization_storage() automatically on insert (4 routes each).
  const provCount = await client.query(
    `SELECT count(*)::int AS c FROM public.storage_providers WHERE organization_id = $1 AND is_active = true`,
    [ORG_A],
  );
  assert(provCount.rows[0].c === 4, "initialize_organization_storage creates 4 active class routes", provCount.rows[0]);

  const provs = await client.query(
    `SELECT id, storage_class, bucket_key FROM public.storage_providers WHERE organization_id = $1 AND is_active = true`,
    [ORG_A],
  );
  const provByClass = new Map<string, { id: string; bucketKey: string }>(
    provs.rows.map((r) => [r.storage_class, { id: r.id, bucketKey: r.bucket_key }]),
  );

  // 3. Hardened secret-key filter blocks nested/case-variant/pem keys.
  assert(
    (await client.query(`SELECT public.storage_config_has_secret_key('{"nested":{"SecretAccessKey":"x"}}'::jsonb) AS h`)).rows[0].h === true,
    "storage_config_has_secret_key blocks nested secret keys",
  );
  assert(
    (await client.query(`SELECT public.storage_config_has_secret_key('{"endpoint":"https://x.r2.cloudflarestorage.com"}'::jsonb) AS h`)).rows[0].h === false,
    "storage_config_has_secret_key permits non-secret metadata",
  );

  // 4. Shop-privileged helpers exclude artist, deleted admin, cross-org, AND platform su (even when su has org_id!).
  const rAdminA = await asRole("authenticated", ADMIN_A, (c) => c.query(`SELECT public.is_shop_admin($1) AS ok`, [ORG_A]));
  const rArtistA = await asRole("authenticated", ARTIST_A, (c) => c.query(`SELECT public.is_shop_admin($1) AS ok`, [ORG_A]));
  const rDelA = await asRole("authenticated", ADMIN_A_DEL, (c) => c.query(`SELECT public.is_shop_admin($1) AS ok`, [ORG_A]));
  const rCross = await asRole("authenticated", ADMIN_B, (c) => c.query(`SELECT public.is_shop_admin($1) AS ok`, [ORG_A]));
  const rSu = await asRole("authenticated", SU_WITH_ORG, (c) => c.query(`SELECT public.is_shop_admin($1) AS ok`, [ORG_A]));
  assert(rAdminA.rows[0].ok === true, "is_shop_admin allows active shop admin");
  assert(rArtistA.rows[0].ok === false, "is_shop_admin denies artist");
  assert(rDelA.rows[0].ok === false, "is_shop_admin denies deleted admin");
  assert(rCross.rows[0].ok === false, "is_shop_admin denies cross-org admin");
  assert(rSu.rows[0].ok === false, "is_shop_admin denies platform su even with org_id");

  // 5. V-03 atomic finalize/abort race on media_upload_sessions.
  const mediaId1 = "40000000-0000-4000-8000-000000000001";
  const futureExp = new Date(Date.now() + 900_000).toISOString();
  const res1 = (await client.query(
    `SELECT public.media_reserve_upload($1,$2,$3,$4,$5,$6,'a.webp','client_photo','client-1','image/webp','image/webp',100,20,10,10,'idem-sql-1',$7,NULL,'fp-1') AS r`,
    [ORG_A, ARTIST_A, provByClass.get("private_media")!.id, mediaId1, `shops/${ORG_A}/clients/client-1/${mediaId1}.webp`, `shops/${ORG_A}/clients/client-1/${mediaId1}_thumb.webp`, futureExp],
  )).rows[0].r;
  assert(res1.status === "ok", "media_reserve_upload succeeds", res1);

  // V-07 idempotency conflict when fingerprint differs.
  const idemConflict = (await client.query(
    `SELECT public.media_reserve_upload($1,$2,$3,$4,$5,$6,'a.webp','client_photo','client-1','image/webp','image/webp',100,20,10,10,'idem-sql-1',$7,NULL,'fp-DIFFERENT') AS r`,
    [ORG_A, ARTIST_A, provByClass.get("private_media")!.id, "40000000-0000-4000-8000-000000000099", `shops/${ORG_A}/clients/client-1/40000000-0000-4000-8000-000000000099.webp`, `shops/${ORG_A}/clients/client-1/40000000-0000-4000-8000-000000000099_thumb.webp`, futureExp],
  )).rows[0].r;
  assert(idemConflict.status === "idempotency_conflict", "V-07 idempotency conflict detected", idemConflict);

  const claim = (await client.query(`SELECT public.media_begin_finalize($1,$2) AS r`, [res1.session_id, ARTIST_A])).rows[0].r;
  assert(claim.status === "claimed" && claim.finalizing_token, "V-03 media_begin_finalize claims lock", claim);

  const blockedAbort = (await client.query(`SELECT public.media_fail_upload($1,'cancel','cancelled',NULL,$2,'artist') AS r`, [res1.session_id, ARTIST_A])).rows[0].r;
  assert(blockedAbort.status === "finalizing", "V-03 abort blocked during finalizing", blockedAbort);

  const fin1 = (await client.query(`SELECT public.media_finalize_upload($1,100,20,$2,$3,'artist') AS r`, [res1.session_id, claim.finalizing_token, ARTIST_A])).rows[0].r;
  assert(fin1.status === "ok", "V-03 media_finalize_upload commits with matching token", fin1);

  const blockedAbortPost = (await client.query(`SELECT public.media_fail_upload($1,'cancel','cancelled',NULL,$2,'artist') AS r`, [res1.session_id, ARTIST_A])).rows[0].r;
  assert(blockedAbortPost.status === "completed", "V-03 abort blocked after completed", blockedAbortPost);

  // 6. V-04 replacement authorization bypass blocked in SQL.
  const unauthReplace = (await client.query(
    `SELECT public.media_reserve_upload($1,$2,$3,$4,$5,$6,'b.webp','client_photo','client-1','image/webp','image/webp',100,20,10,10,'idem-sql-2',$7,$8,'fp-2') AS r`,
    [ORG_A, ARTIST_A2, provByClass.get("private_media")!.id, "40000000-0000-4000-8000-000000000002", `shops/${ORG_A}/clients/client-1/40000000-0000-4000-8000-000000000002.webp`, `shops/${ORG_A}/clients/client-1/40000000-0000-4000-8000-000000000002_thumb.webp`, futureExp, mediaId1],
  )).rows[0].r;
  assert(unauthReplace.status === "replacement_not_allowed", "V-04 non-owner artist cannot replace media", unauthReplace);

  // 7. Immutable provider identity triggers block changing provider_id/bucket_key.
  await expectThrows(
    () => client.query(`UPDATE public.media_objects SET bucket_key = 'hacked' WHERE id = $1`, [mediaId1]),
    "media_objects rejects bucket_key mutation",
  );

  // 8. Private documents lifecycle + shared quota + D6 client FK restrict.
  const docId = "50000000-0000-4000-8000-000000000001";
  const dRes = (await client.query(
    `SELECT public.document_reserve_upload($1,$2,$3,NULL,$4,$5,$6,'waiver.jpg','Waiver','','waiver','image/jpeg',200,'doc-idem-1','doc-fp-1',$7) AS r`,
    [ORG_A, ADMIN_A, CLIENT_A, docId, `docs/${ORG_A}/${docId}`, `staging/${ORG_A}/tmp-doc-1`, futureExp],
  )).rows[0].r;
  assert(dRes.status === "ok", "document_reserve_upload succeeds", dRes);
  const dClaim = (await client.query(`SELECT public.document_begin_finalize($1,$2) AS r`, [dRes.session_id, ADMIN_A])).rows[0].r;
  const dFin = (await client.query(`SELECT public.document_finalize_upload($1,$2,200,$3,NULL) AS r`, [dRes.session_id, ADMIN_A, dClaim.finalizing_token])).rows[0].r;
  assert(dFin.status === "ok", "document_finalize_upload succeeds", dFin);

  // 9. Client ID scans lifecycle + legal hold + no-hard-delete tombstone.
  const scanId = "60000000-0000-4000-8000-000000000001";
  const sRes = (await client.query(
    `SELECT public.id_scan_reserve_upload($1,$2,$3,$4,$5,$6,'passport','front','image/jpeg',300,'scan-idem-1','scan-fp-1',$7,NULL) AS r`,
    [ORG_A, ADMIN_A, CLIENT_A, scanId, `o/${ORG_A}/${scanId}`, `staging/${ORG_A}/tmp-scan-1`, futureExp],
  )).rows[0].r;
  assert(sRes.status === "ok", "id_scan_reserve_upload succeeds", sRes);
  const sClaim = (await client.query(`SELECT public.id_scan_begin_finalize($1,$2) AS r`, [sRes.session_id, ADMIN_A])).rows[0].r;
  const sFin = (await client.query(`SELECT public.id_scan_finalize_upload($1,$2,300,$3,NULL) AS r`, [sRes.session_id, ADMIN_A, sClaim.finalizing_token])).rows[0].r;
  assert(sFin.status === "ok", "id_scan_finalize_upload succeeds", sFin);

  // Reject artist/su actor inside SQL RPC.
  await expectThrows(
    () => client.query(`SELECT public.id_scan_begin_delete($1,$2,$3,'try')`, [scanId, ORG_A, SU_WITH_ORG]),
    "id_scan_begin_delete rejects platform su actor",
  );

  // D6: hard delete of client blocked while documents/ID scans exist.
  await expectThrows(
    () => client.query(`DELETE FROM public.clients WHERE id = $1`, [CLIENT_A]),
    "D6 client hard delete blocked by ON DELETE RESTRICT",
  );

  // D5: legal hold blocks manual delete until released; hard delete of id_scan row blocked.
  await client.query(`SELECT public.id_scan_set_legal_hold($1,$2,$3,true,'Litigation hold')`, [scanId, ORG_A, ADMIN_A]);
  const holdDel = (await client.query(`SELECT public.id_scan_begin_delete($1,$2,$3,'delete') AS r`, [scanId, ORG_A, ADMIN_A])).rows[0].r;
  assert(holdDel.status === "legal_hold_active", "D5 legal hold blocks ID scan deletion", holdDel);
  await expectThrows(
    () => client.query(`DELETE FROM public.client_id_scans WHERE id = $1`, [scanId]),
    "D5 physical DELETE of client_id_scans blocked by tombstone trigger",
  );

  // 10. D11: zero direct client SELECT on private_documents & id_scans tables for anon, artist, admin, AND su.
  for (const tbl of [
    "client_documents",
    "document_upload_sessions",
    "document_audit_logs",
    "client_id_scans",
    "id_scan_upload_sessions",
    "id_scan_audit_logs",
  ]) {
    await expectThrows(
      () => asRole("authenticated", ADMIN_A, (c) => c.query(`SELECT * FROM public.${tbl}`)),
      `D11 admin denied direct SELECT on ${tbl}`,
    );
    await expectThrows(
      () => asRole("authenticated", SU_WITH_ORG, (c) => c.query(`SELECT * FROM public.${tbl}`)),
      `D11 su denied direct SELECT on ${tbl}`,
    );
    await expectThrows(
      () => asRole("anon", null, (c) => c.query(`SELECT * FROM public.${tbl}`)),
      `D11 anon denied direct SELECT on ${tbl}`,
    );
  }

  // 11. V-06: su gets 0 rows from direct media_objects / media_upload_sessions SELECT (policies dropped).
  const suMediaRows = await asRole("authenticated", SU_WITH_ORG, (c) => c.query(`SELECT id FROM public.media_objects`));
  assert(suMediaRows.rows.length === 0, "V-06 su sees 0 rows on direct media_objects SELECT", suMediaRows.rows);
  const suSessRows = await asRole("authenticated", SU_WITH_ORG, (c) => c.query(`SELECT id FROM public.media_upload_sessions`));
  assert(suSessRows.rows.length === 0, "V-06 su sees 0 rows on direct media_upload_sessions SELECT", suSessRows.rows);

  // 12. Append-only audit triggers block UPDATE/DELETE.
  for (const tbl of ["storage_audit_logs", "document_audit_logs", "id_scan_audit_logs"]) {
    await expectThrows(
      () => client.query(`DELETE FROM public.${tbl}`),
      `append-only trigger blocks DELETE on ${tbl}`,
    );
  }

  // 13. Shared multi-domain reconcile & platform_storage_aggregates (120 + 200 + 300 = 620 bytes).
  const rec = (await client.query(`SELECT public.media_reconcile_usage($1) AS r`, [ORG_A])).rows[0].r;
  assert(Number(rec.used_after_bytes) === 620, "multi-domain reconcile totals media + doc + id_scan = 620", rec);

  const aggs = await asRole("authenticated", SU_WITH_ORG, (c) => c.query(`SELECT * FROM public.platform_storage_aggregates($1)`, [ORG_A]));
  const totalAggBytes = aggs.rows.reduce((s, r) => s + Number(r.original_bytes) + Number(r.thumbnail_bytes), 0);
  assert(totalAggBytes === 620, "platform_storage_aggregates matches 620 bytes across 3 domains", aggs.rows);

  await expectThrows(
    () => asRole("authenticated", ADMIN_A, (c) => c.query(`SELECT * FROM public.platform_storage_session_summary($1)`, [ORG_A])),
    "platform_storage_session_summary denies shop admin",
  );
  const suSum = await asRole("authenticated", SU_WITH_ORG, (c) => c.query(`SELECT * FROM public.platform_storage_session_summary($1)`, [ORG_A]));
  assert(Array.isArray(suSum.rows), "platform_storage_session_summary allows platform su");

  const suFailSum = await asRole("authenticated", SU_WITH_ORG, (c) => c.query(`SELECT * FROM public.platform_storage_failed_summary(50)`));
  assert(Array.isArray(suFailSum.rows), "platform_storage_failed_summary allows platform su");
} finally {
  await client.end();
}

console.log(`PRIVATE_DOCS_SQL_RESULTS passed=${passed} failed=${failed}`);
if (failed > 0) Deno.exit(1);
