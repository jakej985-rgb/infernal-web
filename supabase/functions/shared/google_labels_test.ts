import { assertEquals } from "https://deno.land/std@0.168.0/testing/asserts.ts";
import {
  buildCalendarEventPayload,
  buildGoogleContactPayload,
  encodeGoogleContactGroupPath,
  formatAppointmentEventSummary,
  isValidGoogleContactGroupResourceName,
  personBelongsToContactGroup,
  pickShopLabel,
  resolveOutboundEmailProvider,
} from "./google_labels.ts";

Deno.test("pickShopLabel prefers sub-shop name, falls back to main shop, then default", () => {
  assertEquals(
    pickShopLabel({ ownShopName: "Alex Booth", ownOrgName: "alex-org", parentShopName: "Main Shop", hasParent: true }),
    "Alex Booth",
  );
  assertEquals(
    pickShopLabel({ ownShopName: "  ", ownOrgName: "alex-org", parentShopName: "Main Shop", hasParent: true }),
    "alex-org",
  );
  assertEquals(
    pickShopLabel({ ownShopName: "", ownOrgName: "", parentShopName: "Main Shop", hasParent: true }),
    "Main Shop",
  );
  assertEquals(
    pickShopLabel({ ownShopName: "", ownOrgName: "", parentOrgName: "Main Org", hasParent: true }),
    "Main Org",
  );
  assertEquals(pickShopLabel({}), "Ink & Steel");
});

Deno.test("formatAppointmentEventSummary formats client name and type cleanly without duplicating", () => {
  assertEquals(formatAppointmentEventSummary("Alex Rivera", "Sleeve"), "Alex Rivera — Sleeve");
  assertEquals(formatAppointmentEventSummary("Alex Rivera", "Flash"), "Alex Rivera — Flash");
  assertEquals(
    formatAppointmentEventSummary("Alex Rivera", "Alex Rivera — Touch Up"),
    "Alex Rivera — Touch Up",
  );
  assertEquals(formatAppointmentEventSummary("Alex Rivera", ""), "Alex Rivera — Tattoo Appointment");
  assertEquals(formatAppointmentEventSummary("", "Consultation"), "Consultation");
  assertEquals(formatAppointmentEventSummary("", ""), "Tattoo Appointment");
});

Deno.test("buildCalendarEventPayload attaches private shop/org extendedProperties", () => {
  const event = buildCalendarEventPayload({
    apptId: "appt-1",
    orgId: "con-1",
    shopName: "Alex Ink",
    clientName: "Sam Lee",
    title: "Sleeve",
    notes: "Bring reference",
    startIso: "2026-12-30T18:00:00.000Z",
    endIso: "2026-12-30T21:00:00.000Z",
  });
  assertEquals(event.summary, "Sam Lee — Sleeve");
  assertEquals(event.description, "Bring reference");
  assertEquals(event.extendedProperties, {
    private: {
      infernal_org_id: "con-1",
      infernal_appointment_id: "appt-1",
      infernal_shop_name: "Alex Ink",
    },
  });
});

Deno.test("buildGoogleContactPayload uses Contact Group membership + userDefined without organizations", () => {
  const payload = buildGoogleContactPayload({
    clientId: "client-1",
    orgId: "shop-a",
    shopName: "Ink & Steel",
    firstName: "Sam",
    lastName: "Lee",
    email: "sam@example.com",
    phone: "555-0100",
    notes: "Prefers blackwork",
    contactGroupResourceName: "contactGroups/abc123",
  });
  assertEquals("organizations" in payload, false);
  assertEquals(payload.memberships, [
    { contactGroupMembership: { contactGroupResourceName: "contactGroups/abc123" } },
  ]);
  assertEquals(payload.userDefined, [
    { key: "Infernal Shop", value: "Ink & Steel" },
    { key: "Infernal Client ID", value: "client-1" },
    { key: "Infernal Org ID", value: "shop-a" },
  ]);
});

Deno.test("contact group validators and membership matching", () => {
  assertEquals(isValidGoogleContactGroupResourceName("contactGroups/abc_123-XYZ.1"), true);
  assertEquals(isValidGoogleContactGroupResourceName("contactGroups/../evil"), false);
  assertEquals(isValidGoogleContactGroupResourceName("people/c123"), false);
  assertEquals(encodeGoogleContactGroupPath("contactGroups/abc_123"), "contactGroups/abc_123");

  assertEquals(
    personBelongsToContactGroup(
      { memberships: [{ contactGroupMembership: { contactGroupResourceName: "contactGroups/g1" } }] },
      "contactGroups/g1",
    ),
    true,
  );
  assertEquals(
    personBelongsToContactGroup(
      { memberships: [{ contactGroupMembership: { contactGroupResourceName: "contactGroups/other" } }] },
      "contactGroups/g1",
    ),
    false,
  );
});

Deno.test("resolveOutboundEmailProvider respects google_email_enabled toggle", () => {
  assertEquals(
    resolveOutboundEmailProvider({
      type: "google",
      google_connected: true,
      google_email_enabled: true,
      smtp_connected: true,
    }),
    "google",
  );
  assertEquals(
    resolveOutboundEmailProvider({
      type: "google",
      google_connected: true,
      google_email_enabled: false,
      smtp_connected: true,
    }),
    "smtp",
  );
  assertEquals(
    resolveOutboundEmailProvider({
      type: "google",
      google_connected: true,
      google_email_enabled: false,
      smtp_connected: false,
    }),
    null,
  );
  assertEquals(
    resolveOutboundEmailProvider({
      type: "smtp",
      google_connected: false,
      google_email_enabled: false,
      smtp_connected: true,
    }),
    "smtp",
  );
  assertEquals(resolveOutboundEmailProvider({ type: "smtp" }), "smtp");
});
