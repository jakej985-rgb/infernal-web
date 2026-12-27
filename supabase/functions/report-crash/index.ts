import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { handleReportCrash } from "./handler.ts";

serve((req: Request) => {
  const edgeRuntime = (
    globalThis as { EdgeRuntime?: { waitUntil?: (promise: Promise<unknown>) => void } }
  ).EdgeRuntime;
  return handleReportCrash(req, {
    getEnv: (name) => Deno.env.get(name),
    createAdminClient: () =>
      createClient(
        Deno.env.get("SUPABASE_URL") ?? "",
        Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
        { auth: { persistSession: false } },
      ),
    waitUntil: edgeRuntime?.waitUntil?.bind(edgeRuntime),
  });
});
