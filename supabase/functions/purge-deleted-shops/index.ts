// Edge Function: purge-deleted-shops
// Scheduled purge runner for shops past their 30-day scheduled_delete_at window (Issue #147).
// Protected by INTERNAL_WEBHOOK_SECRET (constant-time check).
// Defaults to dryRun = true unless { "dryRun": false } is explicitly supplied.
// Never deletes external portfolio files (Google Drive, OneDrive, BYO S3/R2).
// Never touches the platform ADMIN organization.

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { safeJsonResponse, safeTextResponse } from "../shared/integration_security.ts";

function constantTimeEqual(a: string, b: string): boolean {
  if (a.length !== b.length || a.length === 0) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

serve(async (req: Request) => {
  if (req.method !== "POST") {
    return safeTextResponse(405, "Method not allowed.");
  }

  const expectedSecret = (Deno.env.get("INTERNAL_WEBHOOK_SECRET") ?? "").trim();
  const providedSecret = (
    req.headers.get("x-internal-secret") ??
    (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "")
  ).trim();

  if (!expectedSecret || !constantTimeEqual(providedSecret, expectedSecret)) {
    return safeJsonResponse(401, { error: "Unauthorized." });
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  if (!supabaseUrl || !supabaseServiceKey) {
    return safeJsonResponse(503, { error: "Service configuration incomplete." });
  }

  let dryRun = true;
  try {
    const parsed = await req.json();
    if (parsed && typeof parsed === "object" && parsed.dryRun === false) {
      dryRun = false;
    }
  } catch {
    dryRun = true;
  }

  const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey);
  const nowIso = new Date().toISOString();

  const { data: dueOrgs, error: dueErr } = await supabaseAdmin
    .from("organizations")
    .select("id, name, scheduled_delete_at")
    .eq("status", "pending_delete")
    .lte("scheduled_delete_at", nowIso);

  if (dueErr) {
    return safeJsonResponse(500, { error: "Failed to query pending deletions." });
  }

  const results: Array<Record<string, unknown>> = [];

  for (const org of dueOrgs ?? []) {
    const orgId = String(org.id ?? "").trim();
    if (!orgId || orgId.toUpperCase() === "ADMIN") continue;

    const [mediaRes, docsRes, scansRes, portfolioRes, usersRes] = await Promise.all([
      supabaseAdmin.from("media_objects").select("id", { count: "exact", head: true }).eq("organization_id", orgId),
      supabaseAdmin.from("client_documents").select("id", { count: "exact", head: true }).eq("organization_id", orgId),
      supabaseAdmin.from("client_id_scans").select("id", { count: "exact", head: true }).eq("organization_id", orgId),
      supabaseAdmin.from("portfolio_items").select("id", { count: "exact", head: true }).eq("organization_id", orgId),
      supabaseAdmin.from("users").select("id, role").eq("org_id", orgId),
    ]);

    const mediaCount = mediaRes.count ?? 0;
    const docCount = docsRes.count ?? 0;
    const idScanCount = scansRes.count ?? 0;
    const portfolioCount = portfolioRes.count ?? 0;
    const orgUsers = (usersRes.data ?? []) as Array<{ id: string; role: string }>;

    if (dryRun) {
      results.push({
        orgId,
        scheduledDeleteAt: org.scheduled_delete_at,
        action: "would_purge",
        mediaCount,
        docCount,
        idScanCount,
        portfolioCount,
        userCount: orgUsers.length,
      });
      continue;
    }

    // Safety gate: never orphan R2 objects silently; require R2 objects to be purged first.
    if (mediaCount > 0 || docCount > 0 || idScanCount > 0) {
      results.push({
        orgId,
        action: "skipped_r2_objects_remaining",
        mediaCount,
        docCount,
        idScanCount,
      });
      continue;
    }

    // Clear ON DELETE RESTRICT child tables explicitly before deleting the org row.
    await supabaseAdmin.from("document_upload_sessions").delete().eq("organization_id", orgId);
    await supabaseAdmin.from("client_documents").delete().eq("organization_id", orgId);
    await supabaseAdmin.from("id_scan_upload_sessions").delete().eq("organization_id", orgId);
    await supabaseAdmin.from("client_id_scans").delete().eq("organization_id", orgId);

    // Delete only DB catalog & encrypted credentials for external portfolio (never external drive files).
    await supabaseAdmin.from("portfolio_provider_secrets").delete().eq("organization_id", orgId);
    await supabaseAdmin.from("portfolio_items").delete().eq("organization_id", orgId);

    const { error: orgDelErr } = await supabaseAdmin
      .from("organizations")
      .delete()
      .eq("id", orgId)
      .eq("status", "pending_delete");

    if (orgDelErr) {
      results.push({ orgId, action: "failed_org_delete" });
      continue;
    }

    let deletedAuthUsers = 0;
    for (const u of orgUsers) {
      if (String(u.role ?? "").toLowerCase() === "su") continue;
      const { error: delUserErr } = await supabaseAdmin.auth.admin.deleteUser(u.id);
      if (!delUserErr) deletedAuthUsers += 1;
    }

    results.push({
      orgId,
      action: "purged",
      deletedAuthUsers,
      portfolioRowsRemoved: portfolioCount,
    });
  }

  return safeJsonResponse(200, {
    status: "ok",
    dryRun,
    processed: results.length,
    results,
  });
});
