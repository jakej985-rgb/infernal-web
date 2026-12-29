// Edge Function: purge-deleted-shops
// Scheduled purge runner for shops past their 30-day scheduled_delete_at window (Issue #147).
// Protected by INTERNAL_WEBHOOK_SECRET (constant-time check).
// Uses atomic service_role-only RPC `purge_due_organization(p_org_id)`.

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { safeJsonResponse } from "../shared/integration_security.ts";
import { handlePurgeDeletedShops } from "./handler.ts";
import type { PurgeRpcResponse } from "./handler.ts";

serve(async (req: Request) => {
  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  if (!supabaseUrl || !supabaseServiceKey) {
    return safeJsonResponse(503, { error: "Service configuration incomplete." });
  }

  const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey);

  return await handlePurgeDeletedShops(req, {
    getEnv: (name) => Deno.env.get(name),
    nowIso: () => new Date().toISOString(),
    listDueOrgs: async (nowIso) => {
      const { data, error } = await supabaseAdmin
        .from("organizations")
        .select("id, name, scheduled_delete_at")
        .eq("status", "pending_delete")
        .lte("scheduled_delete_at", nowIso);
      return { data, error };
    },
    countOrgData: async (orgId) => {
      const [mediaRes, docsRes, scansRes, portfolioRes, usersRes] = await Promise.all([
        supabaseAdmin.from("media_objects").select("id", { count: "exact", head: true }).eq("organization_id", orgId),
        supabaseAdmin.from("client_documents").select("id", { count: "exact", head: true }).eq("organization_id", orgId),
        supabaseAdmin.from("client_id_scans").select("id", { count: "exact", head: true }).eq("organization_id", orgId),
        supabaseAdmin.from("portfolio_items").select("id", { count: "exact", head: true }).eq("organization_id", orgId),
        supabaseAdmin.from("users").select("id", { count: "exact", head: true }).eq("org_id", orgId),
      ]);
      return {
        mediaCount: mediaRes.count ?? 0,
        docCount: docsRes.count ?? 0,
        idScanCount: scansRes.count ?? 0,
        portfolioCount: portfolioRes.count ?? 0,
        userCount: usersRes.count ?? 0,
      };
    },
    purgeOrgAtomic: async (orgId) => {
      const { data, error } = await supabaseAdmin.rpc("purge_due_organization", {
        p_org_id: orgId,
      });
      return { data: (data as PurgeRpcResponse | null) ?? null, error };
    },
    deleteAuthUser: async (userId) => {
      const { error } = await supabaseAdmin.auth.admin.deleteUser(userId);
      return { error };
    },
    logError: (msg) => console.error(msg),
  });
});
