import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { safeJsonResponse } from "../shared/integration_security.ts";
import {
  createBrokerAuditWriterHandler,
  type AuditStoreResult,
  type ValidatedAuditRecord,
} from "./handler.ts";

// Server-to-server durable audit writer for the V-12 Cloudflare Worker.
//
// Deploy note (separate authorization required — NOT deployed):
//   * Set dedicated secret BROKER_AUDIT_WRITER_TOKEN (>= 32 CSPRNG bytes).
//   * Deploy with --no-verify-jwt (config.toml entry documented in B2.74)
//     because callers authenticate via BROKER_AUDIT_WRITER_TOKEN, not user JWT.

function parseAllowedOrgs(raw: string | undefined): ReadonlySet<string> | undefined {
  const trimmed = (raw ?? "").trim();
  if (!trimmed) return undefined;
  const set = new Set(trimmed.split(",").map((s) => s.trim()).filter(Boolean));
  return set.size > 0 ? set : undefined;
}

serve(async (req: Request) => {
  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  const writerToken = Deno.env.get("BROKER_AUDIT_WRITER_TOKEN");
  if (!supabaseUrl || !serviceKey) {
    return safeJsonResponse(503, { error: "Audit writer is not configured.", code: "writer_unconfigured" });
  }

  const supabaseAdmin = createClient(supabaseUrl, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const handler = createBrokerAuditWriterHandler({
    authToken: writerToken,
    allowedOrganizations: parseAllowedOrgs(Deno.env.get("BROKER_AUDIT_ALLOWED_ORGS")),
    store: {
      async recordEvent(event: ValidatedAuditRecord): Promise<AuditStoreResult> {
        const { data, error } = await supabaseAdmin.rpc("record_broker_audit_event", {
          p_event_id: event.eventId,
          p_request_id: event.requestId,
          p_event_timestamp: event.timestamp,
          p_caller_service: event.callerService,
          p_organization_id: event.organizationId,
          p_storage_class: event.storageClass,
          p_operation: event.operation,
          p_phase: event.phase,
          p_status: event.status,
          p_code: event.code,
          p_payload_hash: event.payloadHash,
          p_schema_version: event.schemaVersion,
        });
        if (error || !data || typeof data !== "object") {
          throw new Error("rpc_failed");
        }
        return data as AuditStoreResult;
      },
    },
  });

  return await handler(req);
});
