import { assertEquals } from "https://deno.land/std@0.168.0/testing/asserts.ts";
import { handleSubmitSpotInquiry } from "./handler.ts";

const ALLOWED_ORIGIN = "https://www.inkandsteel.xyz";

interface FakeOptions {
  org?: { id: string; status: string; public_inquiries_enabled?: boolean } | null;
  ipCount?: number;
  orgCount?: number;
}

function makeFakeAdmin(opts: FakeOptions = {}) {
  const inserts: Record<string, unknown>[] = [];
  let countCall = 0;

  const client = {
    from(table: string) {
      if (table === "organizations") {
        return {
          select() {
            return {
              eq() {
                return {
                  maybeSingle: async () => ({
                    data: opts.org === undefined
                      ? { id: "shop-a", status: "active", public_inquiries_enabled: true }
                      : opts.org,
                    error: null,
                  }),
                };
              },
            };
          },
        };
      }
      if (table === "spot_inquiries") {
        return {
          select() {
            countCall++;
            const current = countCall;
            const chain = {
              eq() {
                return chain;
              },
              gte: async () => ({
                count: current === 1 ? (opts.ipCount ?? 0) : (opts.orgCount ?? 0),
                error: null,
              }),
            };
            return chain;
          },
          insert: async (row: Record<string, unknown>) => {
            inserts.push(row);
            return { error: null };
          },
        };
      }
      throw new Error(`Unexpected table: ${table}`);
    },
  };

  return { client, inserts };
}

function makeReq(body: Record<string, unknown>, origin = ALLOWED_ORIGIN, ip = "203.0.113.10") {
  return new Request("https://example.supabase.co/functions/v1/submit-spot-inquiry", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "Origin": origin,
      "cf-connecting-ip": ip,
    },
    body: JSON.stringify(body),
  });
}

const VALID_BODY = {
  slug: "ink-steel",
  clientName: "Ada Lovelace",
  clientEmail: "ADA@Example.com",
  clientPhone: "555-0100",
  placement: "Forearm",
  sizeEstimate: "4x6 in",
  style: "Blackwork",
  budgetRange: "$300-$500",
  preferredDates: "Next month",
  description: "Fine-line geometric compass sleeve starter.",
};

Deno.test("accepts valid inquiry, hashes IP, and omits raw IP", async () => {
  const { client, inserts } = makeFakeAdmin();
  const res = await handleSubmitSpotInquiry(makeReq(VALID_BODY), {
    getEnv: (name) => name === "ALLOWED_ORIGINS" ? ALLOWED_ORIGIN : undefined,
    createAdminClient: () => client,
  });

  assertEquals(res.status, 200);
  assertEquals(inserts.length, 1);
  assertEquals(inserts[0].org_id, "shop-a");
  assertEquals(inserts[0].client_email, "ada@example.com");
  assertEquals(inserts[0].status, "new");
  const ipHash = String(inserts[0].ip_hash ?? "");
  assertEquals(ipHash.length, 64);
  assertEquals(ipHash.includes("203.0.113.10"), false);
});

Deno.test("honeypot silently returns 200 without storing", async () => {
  const { client, inserts } = makeFakeAdmin();
  const res = await handleSubmitSpotInquiry(
    makeReq({ ...VALID_BODY, website: "https://spam.example" }),
    {
      getEnv: (name) => name === "ALLOWED_ORIGINS" ? ALLOWED_ORIGIN : undefined,
      createAdminClient: () => client,
    },
  );
  assertEquals(res.status, 200);
  assertEquals(inserts.length, 0);
});

Deno.test("rejects disallowed origin", async () => {
  const { client } = makeFakeAdmin();
  const res = await handleSubmitSpotInquiry(makeReq(VALID_BODY, "https://evil.example"), {
    getEnv: (name) => name === "ALLOWED_ORIGINS" ? ALLOWED_ORIGIN : undefined,
    createAdminClient: () => client,
  });
  assertEquals(res.status, 403);
});

Deno.test("returns 404 for inactive or ADMIN orgs", async () => {
  for (const org of [
    null,
    { id: "shop-a", status: "suspended", public_inquiries_enabled: true },
    { id: "ADMIN", status: "active", public_inquiries_enabled: true },
  ]) {
    const { client } = makeFakeAdmin({ org });
    const res = await handleSubmitSpotInquiry(makeReq(VALID_BODY), {
      getEnv: (name) => name === "ALLOWED_ORIGINS" ? ALLOWED_ORIGIN : undefined,
      createAdminClient: () => client,
    });
    assertEquals(res.status, 404);
  }
});

Deno.test("returns 403 when public inquiries are paused", async () => {
  const { client, inserts } = makeFakeAdmin({
    org: { id: "shop-a", status: "active", public_inquiries_enabled: false },
  });
  const res = await handleSubmitSpotInquiry(makeReq(VALID_BODY), {
    getEnv: (name) => name === "ALLOWED_ORIGINS" ? ALLOWED_ORIGIN : undefined,
    createAdminClient: () => client,
  });
  assertEquals(res.status, 403);
  assertEquals(inserts.length, 0);
});

Deno.test("enforces per-IP and per-org hourly rate limits", async () => {
  const ipLimited = makeFakeAdmin({ ipCount: 5 });
  const r1 = await handleSubmitSpotInquiry(makeReq(VALID_BODY), {
    getEnv: (name) => name === "ALLOWED_ORIGINS" ? ALLOWED_ORIGIN : undefined,
    createAdminClient: () => ipLimited.client,
  });
  assertEquals(r1.status, 429);

  const orgLimited = makeFakeAdmin({ ipCount: 0, orgCount: 20 });
  const r2 = await handleSubmitSpotInquiry(makeReq(VALID_BODY), {
    getEnv: (name) => name === "ALLOWED_ORIGINS" ? ALLOWED_ORIGIN : undefined,
    createAdminClient: () => orgLimited.client,
  });
  assertEquals(r2.status, 429);
});
