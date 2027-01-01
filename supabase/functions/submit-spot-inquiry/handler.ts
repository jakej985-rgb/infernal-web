import {
  buildIntegrationCorsHeaders,
  isOriginAllowed,
  parseAllowedOrigins,
  safeJsonResponse,
  SECURITY_RESPONSE_HEADERS,
} from "../shared/integration_security.ts";

// deno-lint-ignore no-explicit-any
export type SupabaseAdminLike = any;

export interface SubmitSpotInquiryDeps {
  getEnv: (name: string) => string | undefined;
  createAdminClient: () => SupabaseAdminLike;
  now?: () => Date;
}

const SLUG_PATTERN = /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/;
const EMAIL_PATTERN = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;
const RATE_LIMIT_WINDOW_MS = 60 * 60 * 1000;
const MAX_PER_IP_PER_HOUR = 5;
const MAX_PER_ORG_PER_HOUR = 20;

function optString(value: unknown, maxLen: number): string | null {
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  if (!trimmed) return null;
  return trimmed.slice(0, maxLen);
}

function extractClientIp(req: Request): string {
  const cfIp = req.headers.get("cf-connecting-ip")?.trim();
  if (cfIp) return cfIp;
  const forwarded = req.headers.get("x-forwarded-for");
  if (forwarded) {
    const first = forwarded.split(",")[0]?.trim();
    if (first) return first;
  }
  return req.headers.get("x-real-ip")?.trim() || "unknown";
}

export async function hashClientIp(ip: string, salt: string): Promise<string> {
  const encoded = new TextEncoder().encode(`${salt}:${ip}`);
  const digest = await crypto.subtle.digest("SHA-256", encoded);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

export async function handleSubmitSpotInquiry(
  req: Request,
  deps: SubmitSpotInquiryDeps,
): Promise<Response> {
  const allowedOrigins = parseAllowedOrigins(deps.getEnv("ALLOWED_ORIGINS"));
  const corsHeaders = buildIntegrationCorsHeaders(req, allowedOrigins, "POST, OPTIONS");

  if (req.method === "OPTIONS") {
    if (!isOriginAllowed(req, allowedOrigins)) {
      return safeJsonResponse(403, { error: "Origin not allowed.", code: "origin_forbidden" });
    }
    return new Response("ok", { headers: { ...corsHeaders, ...SECURITY_RESPONSE_HEADERS } });
  }
  if (req.method !== "POST") {
    return safeJsonResponse(405, { error: "Method not allowed.", code: "method_not_allowed" }, corsHeaders);
  }
  if (!isOriginAllowed(req, allowedOrigins)) {
    return safeJsonResponse(403, { error: "Origin not allowed.", code: "origin_forbidden" });
  }

  try {
    const parsed = await req.json().catch(() => null);
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return safeJsonResponse(400, { error: "Invalid request body.", code: "invalid_json" }, corsHeaders);
    }
    const payload = parsed as Record<string, unknown>;

    // Silent honeypot sink for bots.
    if (typeof payload.website === "string" && payload.website.trim().length > 0) {
      return safeJsonResponse(200, { success: true }, corsHeaders);
    }

    const slug = typeof payload.slug === "string" ? payload.slug.trim().toLowerCase() : "";
    const clientName = typeof payload.clientName === "string" ? payload.clientName.trim() : "";
    const clientEmail = typeof payload.clientEmail === "string" ? payload.clientEmail.trim().toLowerCase() : "";
    const placement = typeof payload.placement === "string" ? payload.placement.trim() : "";
    const description = typeof payload.description === "string" ? payload.description.trim() : "";
    const clientPhone = optString(payload.clientPhone, 40);
    const sizeEstimate = optString(payload.sizeEstimate, 80);
    const style = optString(payload.style, 80);
    const budgetRange = optString(payload.budgetRange, 80);
    const preferredDates = optString(payload.preferredDates, 160);

    if (!SLUG_PATTERN.test(slug)) {
      return safeJsonResponse(400, { error: "Invalid studio link.", code: "invalid_slug" }, corsHeaders);
    }
    if (!clientName || clientName.length > 120) {
      return safeJsonResponse(400, { error: "Name is required.", code: "invalid_name" }, corsHeaders);
    }
    if (!clientEmail || clientEmail.length > 200 || !EMAIL_PATTERN.test(clientEmail)) {
      return safeJsonResponse(400, { error: "Enter a valid email address.", code: "invalid_email" }, corsHeaders);
    }
    if (!placement || placement.length > 120) {
      return safeJsonResponse(400, { error: "Placement is required.", code: "invalid_placement" }, corsHeaders);
    }
    if (!description || description.length > 1500) {
      return safeJsonResponse(
        400,
        { error: "Describe your tattoo idea (up to 1500 characters).", code: "invalid_description" },
        corsHeaders,
      );
    }

    const supabaseAdmin = deps.createAdminClient();
    const { data: org, error: orgError } = await supabaseAdmin
      .from("organizations")
      .select("id, status, public_inquiries_enabled")
      .eq("slug", slug)
      .maybeSingle();

    if (orgError) {
      console.error("submit-spot-inquiry org lookup failed:", orgError.code ?? "db_error");
      return safeJsonResponse(500, { error: "Request failed.", code: "internal_error" }, corsHeaders);
    }
    if (!org || org.status !== "active" || String(org.id).trim().toUpperCase() === "ADMIN") {
      return safeJsonResponse(404, { error: "Studio not available.", code: "spot_not_found" }, corsHeaders);
    }
    if (org.public_inquiries_enabled === false) {
      return safeJsonResponse(
        403,
        { error: "This studio is not accepting online inquiries right now.", code: "inquiries_disabled" },
        corsHeaders,
      );
    }

    const now = (deps.now ?? (() => new Date()))();
    const windowStartIso = new Date(now.getTime() - RATE_LIMIT_WINDOW_MS).toISOString();
    const salt = deps.getEnv("SPOT_INQUIRY_IP_SALT") || "infernal-spot-inquiry-v1";
    const ipHash = await hashClientIp(extractClientIp(req), salt);

    const { count: ipCount, error: ipCountError } = await supabaseAdmin
      .from("spot_inquiries")
      .select("id", { count: "exact", head: true })
      .eq("org_id", org.id)
      .eq("ip_hash", ipHash)
      .gte("created_at", windowStartIso);

    if (ipCountError) {
      console.error("submit-spot-inquiry ip rate check failed:", ipCountError.code ?? "db_error");
      return safeJsonResponse(500, { error: "Request failed.", code: "internal_error" }, corsHeaders);
    }
    if ((ipCount ?? 0) >= MAX_PER_IP_PER_HOUR) {
      return safeJsonResponse(
        429,
        { error: "Too many inquiries submitted recently. Please try again later.", code: "rate_limited" },
        corsHeaders,
      );
    }

    const { count: orgCount, error: orgCountError } = await supabaseAdmin
      .from("spot_inquiries")
      .select("id", { count: "exact", head: true })
      .eq("org_id", org.id)
      .gte("created_at", windowStartIso);

    if (orgCountError) {
      console.error("submit-spot-inquiry org rate check failed:", orgCountError.code ?? "db_error");
      return safeJsonResponse(500, { error: "Request failed.", code: "internal_error" }, corsHeaders);
    }
    if ((orgCount ?? 0) >= MAX_PER_ORG_PER_HOUR) {
      return safeJsonResponse(
        429,
        { error: "This studio has reached its hourly inquiry limit. Try again soon.", code: "rate_limited" },
        corsHeaders,
      );
    }

    const { error: insertError } = await supabaseAdmin
      .from("spot_inquiries")
      .insert({
        org_id: org.id,
        client_name: clientName,
        client_email: clientEmail,
        client_phone: clientPhone,
        placement,
        size_estimate: sizeEstimate,
        style,
        budget_range: budgetRange,
        preferred_dates: preferredDates,
        description,
        status: "new",
        ip_hash: ipHash,
      });

    if (insertError) {
      console.error("submit-spot-inquiry insert failed:", insertError.code ?? "db_error");
      return safeJsonResponse(500, { error: "Request failed.", code: "internal_error" }, corsHeaders);
    }

    return safeJsonResponse(200, { success: true }, corsHeaders);
  } catch (error) {
    console.error("submit-spot-inquiry error:", error instanceof Error ? error.name : "unknown_error");
    return safeJsonResponse(500, { error: "Request failed.", code: "internal_error" }, corsHeaders);
  }
}
