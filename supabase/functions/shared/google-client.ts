import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { isValidGoogleCalendarId } from "./integration_security.ts";

export interface GoogleCredentials {
  accessToken: string;
  refreshToken?: string;
  expiryDate: number;
  calendarId?: string;
}

export async function getActiveGoogleToken(orgId: string): Promise<GoogleCredentials> {
  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  if (!supabaseUrl || !supabaseServiceKey) {
    throw new Error("Supabase configuration is incomplete.");
  }
  const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey);

  const { data: secrets, error: secretsError } = await supabaseAdmin
    .from("integration_secrets")
    .select("google_access_token, google_refresh_token, google_expiry_date, google_calendar_id")
    .eq("org_id", orgId)
    .maybeSingle();

  if (secretsError || !secrets) {
    throw new Error("Google credentials not found.");
  }

  const {
    google_access_token: accessToken,
    google_refresh_token: refreshToken,
    google_expiry_date: expiryDateVal,
    google_calendar_id: calendarId,
  } = secrets;

  const expiryDate = Number(expiryDateVal || 0);
  if (!accessToken || !refreshToken) {
    throw new Error("Google integration is not connected.");
  }

  const now = Date.now();
  if (expiryDate - now < 5 * 60 * 1000) {
    const clientId = Deno.env.get("GOOGLE_CLIENT_ID");
    const clientSecret = Deno.env.get("GOOGLE_CLIENT_SECRET");
    if (!clientId || !clientSecret) {
      throw new Error("Google OAuth credentials are not configured.");
    }

    const refreshRes = await fetch("https://oauth2.googleapis.com/token", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({
        client_id: clientId,
        client_secret: clientSecret,
        refresh_token: refreshToken,
        grant_type: "refresh_token",
      }),
    });

    if (!refreshRes.ok) {
      console.error(`Google token refresh failed status=${refreshRes.status}`);
      throw new Error("Google credential refresh failed.");
    }

    const newTokens = await refreshRes.json();
    const newAccessToken = typeof newTokens.access_token === "string" ? newTokens.access_token : "";
    const newExpiresIn = typeof newTokens.expires_in === "number" ? newTokens.expires_in : 0;
    if (!newAccessToken || !Number.isFinite(newExpiresIn) || newExpiresIn <= 0) {
      throw new Error("Invalid Google token refresh response.");
    }
    const newExpiryDate = Date.now() + newExpiresIn * 1000;

    const { error: updateError } = await supabaseAdmin
      .from("integration_secrets")
      .update({
        google_access_token: newAccessToken,
        google_expiry_date: newExpiryDate,
        updated_at: new Date().toISOString(),
      })
      .eq("org_id", orgId);

    if (updateError) {
      console.error("Failed to persist refreshed Google token");
    }

    return {
      accessToken: newAccessToken,
      refreshToken,
      expiryDate: newExpiryDate,
      calendarId: isValidGoogleCalendarId(calendarId) ? calendarId : undefined,
    };
  }

  return {
    accessToken,
    refreshToken,
    expiryDate,
    calendarId: isValidGoogleCalendarId(calendarId) ? calendarId : undefined,
  };
}

export async function getOrCreateCalendar(
  orgId: string,
  accessToken: string,
  existingCalendarId?: string,
): Promise<string> {
  if (existingCalendarId && existingCalendarId !== "primary" && isValidGoogleCalendarId(existingCalendarId)) {
    return existingCalendarId;
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  if (!supabaseUrl || !supabaseServiceKey) {
    return "primary";
  }
  const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey);
  const calendarTitle = "Ink & Steel";

  try {
    const listRes = await fetch("https://www.googleapis.com/calendar/v3/users/me/calendarList?minAccessRole=owner", {
      headers: { Authorization: `Bearer ${accessToken}` },
    });
    if (listRes.ok) {
      const listData = await listRes.json();
      const existing = (Array.isArray(listData.items) ? listData.items : []).find(
        (entry: Record<string, unknown>) => entry?.summary === calendarTitle && isValidGoogleCalendarId(entry?.id),
      );
      if (existing) {
        await supabaseAdmin
          .from("integration_secrets")
          .update({ google_calendar_id: existing.id })
          .eq("org_id", orgId);
        return existing.id as string;
      }
    }
  } catch {
    console.warn("Google calendar list lookup failed");
  }

  try {
    const createRes = await fetch("https://www.googleapis.com/calendar/v3/calendars", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${accessToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ summary: calendarTitle, timeZone: "UTC" }),
    });
    if (createRes.ok) {
      const createData = await createRes.json();
      if (isValidGoogleCalendarId(createData?.id)) {
        await supabaseAdmin
          .from("integration_secrets")
          .update({ google_calendar_id: createData.id })
          .eq("org_id", orgId);
        return createData.id;
      }
    }
  } catch {
    console.error("Google calendar creation failed");
  }

  return "primary";
}
