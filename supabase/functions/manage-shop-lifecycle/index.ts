// Edge Function: manage-shop-lifecycle
// Platform admin (role = 'su') endpoint for suspending, reactivating, and
// scheduling/canceling 30-day shop deletions (Issue #147).

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { handleManageShopLifecycle } from "./handler.ts";

serve(async (req: Request) => {
  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
  const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  const supabaseAdmin = supabaseUrl && supabaseServiceKey
    ? createClient(supabaseUrl, supabaseServiceKey)
    : null;

  return await handleManageShopLifecycle(req, {
    getEnv: (name) => Deno.env.get(name),
    getAuthUser: async (authHeader) => {
      const supabaseClient = createClient(supabaseUrl, supabaseAnonKey, {
        global: { headers: { Authorization: authHeader } },
      });
      const { data: { user }, error } = await supabaseClient.auth.getUser();
      return { user, error };
    },
    getCallerProfile: async (userId) => {
      const { data, error } = await supabaseAdmin!
        .from("users")
        .select("role, is_deleted")
        .eq("id", userId)
        .maybeSingle();
      return { data, error };
    },
    listEvents: async (orgId) => {
      const { data, error } = await supabaseAdmin!
        .from("organization_lifecycle_events")
        .select("id, organization_id, action, actor_id, reason, previous_status, next_status, scheduled_delete_at, created_at")
        .eq("organization_id", orgId)
        .order("created_at", { ascending: false })
        .limit(25);
      return { data, error };
    },
    setOrganizationStatus: async (params) => {
      const { data, error } = await supabaseAdmin!.rpc("set_organization_status", params);
      return { data: (data as Record<string, unknown> | null) ?? null, error };
    },
  });
});
