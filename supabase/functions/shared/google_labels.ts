// Pure helpers for naming & tagging Google Calendar events and Google Contacts
// by sub-shop / contractor name (falling back to the main shop name).

const GOOGLE_CONTACT_GROUP_REGEX = /^contactGroups\/[A-Za-z0-9._-]{1,128}$/;

function clean(value: unknown, maxLen = 120): string {
  if (typeof value !== "string") return "";
  return value.replace(/[\r\n\t]+/g, " ").trim().replace(/\s+/g, " ").slice(0, maxLen);
}

export function isValidGoogleContactGroupResourceName(value: unknown): value is string {
  if (typeof value !== "string") return false;
  if (value.includes("..") || value.includes("\\")) return false;
  return GOOGLE_CONTACT_GROUP_REGEX.test(value);
}

export function encodeGoogleContactGroupPath(resourceName: string): string {
  if (!isValidGoogleContactGroupResourceName(resourceName)) {
    throw new Error("Invalid Google contact group resource name.");
  }
  const suffix = resourceName.slice("contactGroups/".length);
  return `contactGroups/${encodeURIComponent(suffix)}`;
}

/**
 * Resolves the display label used for Google Calendar name & Google Contacts Label.
 * Prefers the sub-shop / contractor's own name (settings.shop_name, then organizations.name),
 * falls back to the parent/main shop name when empty, and finally "Ink & Steel".
 */
export function pickShopLabel(input: {
  ownShopName?: string | null;
  ownOrgName?: string | null;
  parentShopName?: string | null;
  parentOrgName?: string | null;
  hasParent?: boolean;
}): string {
  const own = clean(input.ownShopName, 80) || clean(input.ownOrgName, 80);
  if (own) return own;
  if (input.hasParent) {
    const parent = clean(input.parentShopName, 80) || clean(input.parentOrgName, 80);
    if (parent) return parent;
  }
  return "Ink & Steel";
}

/**
 * Formats a Google Calendar event summary as "<Client Name> — <Type>"
 * (e.g. "Alex Rivera — Sleeve" or "Alex Rivera — Flash"), avoiding duplicate
 * client prefixes when the title already begins with the client name.
 */
export function formatAppointmentEventSummary(
  clientName?: string | null,
  appointmentType?: string | null,
): string {
  const c = clean(clientName, 100);
  const t = clean(appointmentType, 120);
  if (c && t) {
    if (t.toLowerCase().startsWith(c.toLowerCase())) {
      return t;
    }
    return `${c} — ${t}`;
  }
  if (c) return `${c} — Tattoo Appointment`;
  if (t) return t;
  return "Tattoo Appointment";
}

export function buildCalendarEventPayload(input: {
  apptId: string;
  orgId: string;
  shopName: string;
  clientName?: string | null;
  title?: string | null;
  notes?: string | null;
  startIso: string;
  endIso: string;
}): Record<string, unknown> {
  return {
    summary: formatAppointmentEventSummary(input.clientName, input.title),
    description: typeof input.notes === "string" ? input.notes : "",
    start: { dateTime: input.startIso },
    end: { dateTime: input.endIso },
    extendedProperties: {
      private: {
        infernal_org_id: input.orgId.slice(0, 128),
        infernal_appointment_id: input.apptId.slice(0, 128),
        infernal_shop_name: clean(input.shopName, 120),
      },
    },
  };
}

/**
 * Builds a Google People API contact payload tagged with the shop's Contact Group
 * label (`memberships`) and searchable `userDefined` metadata — without placing the
 * shop name in the client's Company/Organization field.
 */
export function buildGoogleContactPayload(input: {
  clientId: string;
  orgId: string;
  shopName: string;
  firstName?: string | null;
  lastName?: string | null;
  email?: string | null;
  phone?: string | null;
  notes?: string | null;
  contactGroupResourceName?: string | null;
}): Record<string, unknown> {
  const shop = clean(input.shopName, 120);
  const payload: Record<string, unknown> = {
    names: [{
      givenName: typeof input.firstName === "string" ? input.firstName : "",
      familyName: typeof input.lastName === "string" ? input.lastName : "",
    }],
    emailAddresses: input.email ? [{ value: input.email }] : [],
    phoneNumbers: input.phone ? [{ value: input.phone }] : [],
    biographies: input.notes ? [{ value: input.notes }] : [],
    userDefined: [
      { key: "Infernal Shop", value: shop },
      { key: "Infernal Client ID", value: input.clientId },
      { key: "Infernal Org ID", value: input.orgId },
    ],
  };

  if (isValidGoogleContactGroupResourceName(input.contactGroupResourceName)) {
    payload.memberships = [
      {
        contactGroupMembership: {
          contactGroupResourceName: input.contactGroupResourceName,
        },
      },
    ];
  }

  return payload;
}

export function personBelongsToContactGroup(
  person: Record<string, unknown>,
  groupResourceName: string,
): boolean {
  const memberships = Array.isArray(person?.memberships) ? person.memberships : [];
  return memberships.some((entry) => {
    const rec = entry as { contactGroupMembership?: { contactGroupResourceName?: unknown } };
    return rec?.contactGroupMembership?.contactGroupResourceName === groupResourceName;
  });
}

/**
 * Resolves the active outbound email provider from `integration_settings`.
 * When Google is connected with `google_email_enabled = true`, Gmail wins and
 * SMTP is not used. When unchecked, SMTP sends while Google Calendar/Contacts
 * stay connected.
 */
export function resolveOutboundEmailProvider(settings: {
  type?: string | null;
  google_connected?: boolean | null;
  google_email_enabled?: boolean | null;
  smtp_connected?: boolean | null;
}): "google" | "smtp" | null {
  const hasNewFlags = typeof settings.google_connected === "boolean" ||
    typeof settings.smtp_connected === "boolean";
  if (hasNewFlags) {
    if (settings.google_connected === true && settings.google_email_enabled !== false) {
      return "google";
    }
    if (settings.smtp_connected === true) {
      return "smtp";
    }
    return null;
  }
  if (settings.type === "google" || settings.type === "smtp") {
    return settings.type;
  }
  return null;
}
