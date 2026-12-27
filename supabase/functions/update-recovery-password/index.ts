import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { handleUpdateRecoveryPassword } from "./handler.ts";

serve((req: Request) =>
  handleUpdateRecoveryPassword(req, {
    getEnv: (name) => Deno.env.get(name),
    createAdminClient: () =>
      createClient(
        Deno.env.get("SUPABASE_URL") ?? "",
        Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
        { auth: { persistSession: false, autoRefreshToken: false } },
      ),
  })
);
