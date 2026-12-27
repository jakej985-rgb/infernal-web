-- ============================================================================
-- READ ONLY — DO NOT EXECUTE AGAINST PRODUCTION WITHOUT EXPLICIT AUTHORIZATION
-- ============================================================================
-- Script:  PACKAGE-F-preflight-readonly.sql
-- Purpose: Aggregate-only UUID & composite FK readiness audit before Package F
-- Target:  Production Supabase nmrnbwnyivxktbjukspu (Ink N Steel, PG 17.12.0.002)
-- Status:  PROPOSED ONLY — NOT EXECUTED ON PRODUCTION
-- Safety:  ZERO rows, IDs, emails, PII, or secrets returned.
-- ============================================================================
SELECT jsonb_build_object(
  'non_uuid_ids', jsonb_build_object(
    'users', (SELECT count(*) FROM public.users WHERE id !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'),
    'clients', (SELECT count(*) FROM public.clients WHERE id !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'),
    'appointments', (SELECT count(*) FROM public.appointments WHERE id !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'),
    'communications', (SELECT count(*) FROM public.communications WHERE id !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'),
    'documents', (SELECT count(*) FROM public.documents WHERE id !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'),
    'inventory', (SELECT count(*) FROM public.inventory WHERE id !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'),
    'quotes_id', (SELECT count(*) FROM public.quotes WHERE id !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'),
    'quotes_artist_id', (SELECT count(*) FROM public.quotes WHERE artist_id !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
  ),
  'cross_org_or_orphan_refs', jsonb_build_object(
    'appointments_client', (SELECT count(*) FROM public.appointments a WHERE NOT EXISTS (SELECT 1 FROM public.clients c WHERE c.org_id=a.org_id AND c.id=a.client_id)),
    'communications_client', (SELECT count(*) FROM public.communications m WHERE NOT EXISTS (SELECT 1 FROM public.clients c WHERE c.org_id=m.org_id AND c.id=m.client_id)),
    'documents_client', (SELECT count(*) FROM public.documents d WHERE NOT EXISTS (SELECT 1 FROM public.clients c WHERE c.org_id=d.org_id AND c.id=d.client_id)),
    'quotes_client', (SELECT count(*) FROM public.quotes q WHERE q.client_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.clients c WHERE c.org_id=q.org_id AND c.id=q.client_id)),
    'quotes_artist', (SELECT count(*) FROM public.quotes q WHERE NOT EXISTS (SELECT 1 FROM public.users u WHERE u.org_id=q.org_id AND u.id=q.artist_id))
  ),
  'dup_composite_keys', jsonb_build_object(
    'clients_org_id_id', (SELECT count(*) FROM (SELECT org_id, id FROM public.clients GROUP BY 1,2 HAVING count(*)>1) s),
    'users_org_id_id', (SELECT count(*) FROM (SELECT org_id, id FROM public.users GROUP BY 1,2 HAVING count(*)>1) s)
  ),
  'users_id_auth_mismatch', (SELECT count(*) FROM public.users u WHERE NOT EXISTS (SELECT 1 FROM auth.users au WHERE au.id::text = u.id)),
  'documents_placeholder_uploader', (SELECT count(*) FROM public.documents WHERE uploaded_by_user_id = 'default-admin-uuid')
) AS package_f_preflight;
