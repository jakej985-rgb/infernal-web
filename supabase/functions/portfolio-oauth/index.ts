// Edge Function: portfolio-oauth
// Handles OAuth connect & callback for external shop portfolio providers:
//   - Google Drive (`drive.file` app-managed folder only)
//   - Microsoft OneDrive (`Files.ReadWrite.AppFolder` only)

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { fetchOrganizationStatus } from "../shared/integration_security.ts";
import { handlePortfolioOAuth } from "./handler.ts";

serve(async (req: Request) => {
  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
  const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  const supabaseAdmin = supabaseUrl && supabaseServiceKey
    ? createClient(supabaseUrl, supabaseServiceKey)
    : null;

  return await handlePortfolioOAuth(req, {
    getEnv: (name) => Deno.env.get(name),
    nowMs: () => Date.now(),
    randomNonce: () => crypto.randomUUID().replaceAll("-", "") + crypto.randomUUID().replaceAll("-", ""),
    getAuthUser: async (authHeader) => {
      const supabaseClient = createClient(supabaseUrl, supabaseAnonKey, {
        global: { headers: { Authorization: authHeader } },
      });
      const { data: { user }, error } = await supabaseClient.auth.getUser();
      return { user, error };
    },
    getUserProfile: async (userId) => {
      const { data, error } = await supabaseAdmin!
        .from("users")
        .select("org_id, role, is_deleted")
        .eq("id", userId)
        .maybeSingle();
      return { data, error };
    },
    getOrgStatus: (orgId) => fetchOrganizationStatus(supabaseAdmin!, orgId),
    issueNonce: async (params) => {
      const { data, error } = await supabaseAdmin!.rpc("issue_oauth_state_nonce", params);
      return { data: (data as { status?: string } | null) ?? null, error };
    },
    consumeNonce: async (params) => {
      const { data, error } = await supabaseAdmin!.rpc("consume_oauth_state_nonce", params);
      return { data: (data as { status?: string } | null) ?? null, error };
    },
    saveProvider: async (params) => {
      const { data, error } = await supabaseAdmin!.rpc("set_shop_portfolio_provider", params);
      return { data: (data as { status?: string } | null) ?? null, error };
    },
    fetchFn: fetch,
    logError: (msg) => console.error(msg),
  });
});
