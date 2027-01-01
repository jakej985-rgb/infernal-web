import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  buildIcsCalendar,
  FEED_TOKEN_PATTERN,
  sha256Hex,
} from "../shared/ics.ts";
import { SECURITY_RESPONSE_HEADERS } from "../shared/integration_security.ts";

const LOOKBACK_DAYS = 30;
const LOOKAHEAD_DAYS = 365;
const ACCESS_UPDATE_DEBOUNCE_MS = 5 * 60 * 1000;

function notFound(): Response {
  return new Response("Not found\n", {
    status: 404,
    headers: {
      "Content-Type": "text/plain; charset=utf-8",
      "Cache-Control": "no-store",
      ...SECURITY_RESPONSE_HEADERS,
    },
  });
}

serve(async (req: Request) => {
  if (req.method !== "GET" && req.method !== "HEAD") {
    return new Response("Method not allowed\n", {
      status: 405,
      headers: {
        "Content-Type": "text/plain; charset=utf-8",
        "Cache-Control": "no-store",
        ...SECURITY_RESPONSE_HEADERS,
      },
    });
  }

  try {
    const url = new URL(req.url);
    const token = (url.searchParams.get("token") ?? "").trim().toLowerCase();
    if (!FEED_TOKEN_PATTERN.test(token)) {
      return notFound();
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    if (!supabaseUrl || !supabaseServiceKey) {
      return new Response("Service unavailable\n", { status: 503 });
    }

    const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey, {
      auth: { persistSession: false },
    });
    const tokenHash = await sha256Hex(token);

    const { data: tokenRow, error: tokenErr } = await supabaseAdmin
      .from("calendar_feed_tokens")
      .select("id, org_id, label, last_accessed_at, revoked_at")
      .eq("token_hash", tokenHash)
      .is("revoked_at", null)
      .maybeSingle();

    if (tokenErr || !tokenRow) {
      return notFound();
    }

    const { data: orgRow } = await supabaseAdmin
      .from("organizations")
      .select("name, status")
      .eq("id", tokenRow.org_id)
      .maybeSingle();
    if (!orgRow || orgRow.status !== "active") {
      return notFound();
    }

    const { data: settingsRow } = await supabaseAdmin
      .from("settings")
      .select("shop_name")
      .eq("org_id", tokenRow.org_id)
      .maybeSingle();

    const now = new Date();
    const minStart = new Date(now.getTime() - LOOKBACK_DAYS * 86400_000).toISOString();
    const maxStart = new Date(now.getTime() + LOOKAHEAD_DAYS * 86400_000).toISOString();

    const { data: appointments, error: apptErr } = await supabaseAdmin
      .from("appointments")
      .select("id, client_name, title, status, start_time, end_time, updated_at")
      .eq("org_id", tokenRow.org_id)
      .eq("is_deleted", false)
      .gte("start_time", minStart)
      .lte("start_time", maxStart)
      .order("start_time", { ascending: true })
      .limit(1000);

    if (apptErr) {
      console.error("calendar-ics-feed appointments error:", apptErr.code ?? "db_error");
      return new Response("Unavailable\n", { status: 500 });
    }

    const calName = (settingsRow?.shop_name ?? "").trim() ||
      (orgRow.name ?? "").trim() ||
      "Studio Calendar";
    const body = buildIcsCalendar({
      calendarName: calName,
      appointments: appointments ?? [],
      now,
    });

    const lastMs = tokenRow.last_accessed_at ? new Date(tokenRow.last_accessed_at).getTime() : 0;
    if (now.getTime() - lastMs > ACCESS_UPDATE_DEBOUNCE_MS) {
      await supabaseAdmin
        .from("calendar_feed_tokens")
        .update({ last_accessed_at: now.toISOString() })
        .eq("id", tokenRow.id);
    }

    return new Response(req.method === "HEAD" ? null : body, {
      status: 200,
      headers: {
        "Content-Type": "text/calendar; charset=utf-8",
        "Content-Disposition": 'inline; filename="studio-calendar.ics"',
        "Cache-Control": "private, no-store, max-age=0",
        ...SECURITY_RESPONSE_HEADERS,
      },
    });
  } catch (error) {
    console.error("calendar-ics-feed error:", error instanceof Error ? error.name : "unknown_error");
    return new Response("Unavailable\n", { status: 500 });
  }
});
