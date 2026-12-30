import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { fetchOrganizationStatus, isValidGoogleCalendarId } from "./integration_security.ts";
import {
  isValidGoogleContactGroupResourceName,
  pickShopLabel,
} from "./google_labels.ts";

export interface GoogleCredentials {
  accessToken: string;
  refreshToken?: string;
  expiryDate: number;
  calendarId?: string;
  contactGroupResourceName?: string;
}

function createAdminClient() {
  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  if (!supabaseUrl || !supabaseServiceKey) {
    throw new Error("Supabase configuration is incomplete.");
  }
  return createClient(supabaseUrl, supabaseServiceKey);
}

/**
 * Resolves the shop/sub-shop/contractor display label for Google Calendar and
 * Google Contacts Labels. Prefers the child spot's own name and falls back to
 * the parent/main shop name if unset.
 */
export async function resolveGoogleShopLabel(orgId: string): Promise<string> {
  const supabaseAdmin = createAdminClient();
  const [{ data: org }, { data: settings }] = await Promise.all([
    supabaseAdmin
      .from("organizations")
      .select("name, parent_org_id")
      .eq("id", orgId)
      .maybeSingle(),
    supabaseAdmin
      .from("settings")
      .select("shop_name")
      .eq("org_id", orgId)
      .maybeSingle(),
  ]);

  const parentId = typeof org?.parent_org_id === "string" && org.parent_org_id.trim().length > 0
    ? org.parent_org_id.trim()
    : null;
  let parentOrgName: string | null = null;
  let parentShopName: string | null = null;

  if (parentId && !(settings?.shop_name?.trim()) && !(org?.name?.trim())) {
    const [{ data: parentOrg }, { data: parentSettings }] = await Promise.all([
      supabaseAdmin
        .from("organizations")
        .select("name")
        .eq("id", parentId)
        .maybeSingle(),
      supabaseAdmin
        .from("settings")
        .select("shop_name")
        .eq("org_id", parentId)
        .maybeSingle(),
    ]);
    parentOrgName = typeof parentOrg?.name === "string" ? parentOrg.name : null;
    parentShopName = typeof parentSettings?.shop_name === "string" ? parentSettings.shop_name : null;
  }

  return pickShopLabel({
    ownShopName: typeof settings?.shop_name === "string" ? settings.shop_name : null,
    ownOrgName: typeof org?.name === "string" ? org.name : null,
    parentShopName,
    parentOrgName,
    hasParent: parentId !== null,
  });
}

export async function getActiveGoogleToken(orgId: string): Promise<GoogleCredentials> {
  const supabaseAdmin = createAdminClient();

  // Fail closed for suspended or pending-deletion shops across all callers
  // (including internal webhook-triggered sync-contact, sync-appointment, send-email).
  const orgStatus = await fetchOrganizationStatus(supabaseAdmin, orgId);
  if (orgStatus !== "active") {
    throw new Error("Organization is not active.");
  }

  const { data: secrets, error: secretsError } = await supabaseAdmin
    .from("integration_secrets")
    .select(
      "google_access_token, google_refresh_token, google_expiry_date, " +
      "google_calendar_id, google_contact_group_resource_name",
    )
    .eq("org_id", orgId)
    .maybeSingle();

  if (secretsError || !secrets) {
    throw new Error("Google credentials not found.");
  }

  const secretRow = secrets as unknown as Record<string, unknown>;
  const accessToken = typeof secretRow.google_access_token === "string" ? secretRow.google_access_token : "";
  const refreshToken = typeof secretRow.google_refresh_token === "string" ? secretRow.google_refresh_token : "";
  const expiryDate = Number(secretRow.google_expiry_date || 0);
  const calendarId = secretRow.google_calendar_id;
  const contactGroupResourceName = secretRow.google_contact_group_resource_name;

  if (!accessToken || !refreshToken) {
    throw new Error("Google integration is not connected.");
  }

  const validCalId = isValidGoogleCalendarId(calendarId) ? calendarId : undefined;
  const validGroupId = isValidGoogleContactGroupResourceName(contactGroupResourceName)
    ? contactGroupResourceName
    : undefined;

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
      calendarId: validCalId,
      contactGroupResourceName: validGroupId,
    };
  }

  return {
    accessToken,
    refreshToken,
    expiryDate,
    calendarId: validCalId,
    contactGroupResourceName: validGroupId,
  };
}

export async function getOrCreateCalendar(
  orgId: string,
  accessToken: string,
  existingCalendarId?: string,
  calendarTitleOverride?: string,
  forceRefresh = false,
): Promise<{ calendarId: string; calendarName: string }> {
  const calendarTitle = calendarTitleOverride?.trim() || await resolveGoogleShopLabel(orgId);
  if (
    !forceRefresh &&
    existingCalendarId &&
    existingCalendarId !== "primary" &&
    isValidGoogleCalendarId(existingCalendarId)
  ) {
    return { calendarId: existingCalendarId, calendarName: calendarTitle };
  }

  let supabaseAdmin: ReturnType<typeof createAdminClient> | null = null;
  try {
    supabaseAdmin = createAdminClient();
  } catch {
    return { calendarId: "primary", calendarName: calendarTitle };
  }

  const persistCalendar = async (id: string) => {
    await Promise.all([
      supabaseAdmin!
        .from("integration_secrets")
        .update({ google_calendar_id: id, updated_at: new Date().toISOString() })
        .eq("org_id", orgId),
      supabaseAdmin!
        .from("integration_settings")
        .update({ google_calendar_name: calendarTitle, updated_at: new Date().toISOString() })
        .eq("org_id", orgId),
    ]);
  };

  try {
    const listRes = await fetch("https://www.googleapis.com/calendar/v3/users/me/calendarList?minAccessRole=owner", {
      headers: { Authorization: `Bearer ${accessToken}` },
    });
    if (listRes.ok) {
      const listData = await listRes.json();
      const existing = (Array.isArray(listData.items) ? listData.items : []).find(
        (entry: Record<string, unknown>) =>
          typeof entry?.summary === "string" &&
          entry.summary.trim().toLowerCase() === calendarTitle.toLowerCase() &&
          isValidGoogleCalendarId(entry?.id),
      );
      if (existing) {
        await persistCalendar(existing.id as string);
        return { calendarId: existing.id as string, calendarName: calendarTitle };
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
        await persistCalendar(createData.id);
        return { calendarId: createData.id, calendarName: calendarTitle };
      }
    }
  } catch {
    console.error("Google calendar creation failed");
  }

  return { calendarId: "primary", calendarName: calendarTitle };
}

/**
 * Finds or creates a Google People API Contact Group (Label) named after the
 * shop / sub-shop so synced clients stay cleanly grouped away from personal contacts.
 */
export async function getOrCreateContactGroup(
  orgId: string,
  accessToken: string,
  labelNameOverride?: string,
  existingResourceName?: string,
  forceRefresh = false,
): Promise<{ resourceName: string | null; groupName: string }> {
  const groupName = labelNameOverride?.trim() || await resolveGoogleShopLabel(orgId);
  if (
    !forceRefresh &&
    existingResourceName &&
    isValidGoogleContactGroupResourceName(existingResourceName)
  ) {
    return { resourceName: existingResourceName, groupName };
  }

  let supabaseAdmin: ReturnType<typeof createAdminClient> | null = null;
  try {
    supabaseAdmin = createAdminClient();
  } catch {
    return { resourceName: null, groupName };
  }

  const persistGroup = async (resourceName: string) => {
    await Promise.all([
      supabaseAdmin!
        .from("integration_secrets")
        .update({
          google_contact_group_resource_name: resourceName,
          updated_at: new Date().toISOString(),
        })
        .eq("org_id", orgId),
      supabaseAdmin!
        .from("integration_settings")
        .update({
          google_contact_group_name: groupName,
          updated_at: new Date().toISOString(),
        })
        .eq("org_id", orgId),
    ]);
  };

  try {
    const listRes = await fetch("https://people.googleapis.com/v1/contactGroups?pageSize=200", {
      headers: { Authorization: `Bearer ${accessToken}` },
    });
    if (listRes.ok) {
      const listData = await listRes.json();
      const groups = Array.isArray(listData?.contactGroups) ? listData.contactGroups : [];
      const existing = groups.find((g: Record<string, unknown>) => {
        if (g?.groupType !== "USER_CONTACT_GROUP") return false;
        const name = typeof g?.formattedName === "string"
          ? g.formattedName
          : (typeof g?.name === "string" ? g.name : "");
        return (
          name.trim().toLowerCase() === groupName.toLowerCase() &&
          isValidGoogleContactGroupResourceName(g?.resourceName)
        );
      });
      if (existing) {
        await persistGroup(existing.resourceName as string);
        return { resourceName: existing.resourceName as string, groupName };
      }
    }
  } catch {
    console.warn("Google contact group list lookup failed");
  }

  try {
    const createRes = await fetch("https://people.googleapis.com/v1/contactGroups", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${accessToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ contactGroup: { name: groupName } }),
    });
    if (createRes.ok) {
      const created = await createRes.json();
      if (isValidGoogleContactGroupResourceName(created?.resourceName)) {
        await persistGroup(created.resourceName);
        return { resourceName: created.resourceName, groupName };
      }
    }
  } catch {
    console.error("Google contact group creation failed");
  }

  return { resourceName: null, groupName };
}
