import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

// Anonymous endpoint: a new shop sends a setup request.
// Writes with the service role so the public anon key needs no table access.

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return json({ error: "Method not allowed" }, 405);
  }

  try {
    const payload = await req.json();
    const email = typeof payload.email === "string" ? payload.email.trim().toLowerCase() : "";
    const shopName = typeof payload.shopName === "string" ? payload.shopName.trim() : "";
    const shopId = typeof payload.shopId === "string" ? payload.shopId.trim().toLowerCase() : "";
    const displayName = typeof payload.displayName === "string" ? payload.displayName.trim() : "";

    if (!email || !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) {
      return json({ error: "Enter a valid email address." }, 400);
    }
    if (!shopName || shopName.length > 120) {
      return json({ error: "Shop name is required." }, 400);
    }
    if (!shopId || shopId.length > 60 || !/^[a-z0-9-]+$/.test(shopId)) {
      return json({ error: "Shop code must use lowercase letters, numbers and dashes only." }, 400);
    }
    if (!displayName || displayName.length > 120) {
      return json({ error: "Owner display name is required." }, 400);
    }

    const supabaseAdmin = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
      { auth: { persistSession: false } },
    );

    // Do not allow a request for a shop code that already exists.
    const { data: existingOrg, error: orgError } = await supabaseAdmin
      .from("organizations")
      .select("id")
      .eq("id", shopId)
      .maybeSingle();

    if (orgError) {
      throw new Error(`Failed to check shop code: ${orgError.message}`);
    }
    if (existingOrg) {
      return json({ error: "This shop code is already taken." }, 409);
    }

    const requestId = crypto.randomUUID();
    const { error: insertError } = await supabaseAdmin
      .from("requests")
      .insert({
        id: requestId,
        email,
        shop_name: shopName,
        shop_id: shopId,
        display_name: displayName,
        status: "pending",
        requested_at: new Date().toISOString(),
      });

    if (insertError) {
      // The partial unique index allows only one open or claimed request per
      // shop code, including when two requests race.
      if (insertError.code === "23505") {
        return json({ error: "An open request already exists for this shop code." }, 409);
      }
      throw new Error(`Failed to submit request: ${insertError.message}`);
    }

    return json({ success: true, requestId });
  } catch (error) {
    console.error("submit-shop-request error:", error);
    return json({ error: error instanceof Error ? error.message : "Request failed." }, 500);
  }
});
