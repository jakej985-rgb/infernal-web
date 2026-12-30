-- Migration 56: Durable retry queue for post-commit auth.users deletions (F-003 follow-up).
-- Enqueues non-'su' user IDs atomically inside purge_due_organization() before deleting
-- the organization row, so transient Auth API errors or Edge Function crashes never
-- silently orphan auth.users accounts.

BEGIN;

CREATE TABLE IF NOT EXISTS public.pending_auth_user_deletions (
  user_id uuid PRIMARY KEY,
  org_id text NOT NULL,
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
  last_error text,
  next_attempt_at timestamptz NOT NULL DEFAULT now(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS pending_auth_user_deletions_due_idx
  ON public.pending_auth_user_deletions (next_attempt_at, created_at);

ALTER TABLE public.pending_auth_user_deletions ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.pending_auth_user_deletions
  FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.pending_auth_user_deletions
  TO service_role;

CREATE OR REPLACE FUNCTION public.purge_due_organization(
  p_org_id text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_now timestamptz := now();
  v_org public.organizations%ROWTYPE;
  v_media_count bigint := 0;
  v_doc_count bigint := 0;
  v_id_scan_count bigint := 0;
  v_portfolio_count bigint := 0;
  v_auth_user_ids jsonb := '[]'::jsonb;
BEGIN
  IF p_org_id IS NULL OR btrim(p_org_id) = '' THEN
    RETURN jsonb_build_object('status', 'invalid_input');
  END IF;

  IF upper(btrim(p_org_id)) = 'ADMIN' THEN
    RETURN jsonb_build_object('status', 'protected_org');
  END IF;

  -- Lock the organization row first so concurrent cancel_delete / restore /
  -- duplicate purge invocations serialize cleanly with zero TOCTOU race.
  SELECT * INTO v_org
  FROM public.organizations
  WHERE id = p_org_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'not_found', 'org_id', p_org_id);
  END IF;

  IF v_org.status <> 'pending_delete' THEN
    RETURN jsonb_build_object(
      'status', 'not_pending_delete',
      'org_id', p_org_id,
      'org_status', v_org.status
    );
  END IF;

  IF v_org.scheduled_delete_at IS NULL OR v_org.scheduled_delete_at > v_now THEN
    RETURN jsonb_build_object(
      'status', 'not_due',
      'org_id', p_org_id,
      'scheduled_delete_at', v_org.scheduled_delete_at
    );
  END IF;

  -- Safety gate: never orphan platform R2 objects; require R2 purge first.
  SELECT count(*) INTO v_media_count
  FROM public.media_objects
  WHERE organization_id = p_org_id;

  SELECT count(*) INTO v_doc_count
  FROM public.client_documents
  WHERE organization_id = p_org_id;

  SELECT count(*) INTO v_id_scan_count
  FROM public.client_id_scans
  WHERE organization_id = p_org_id;

  IF v_media_count > 0 OR v_doc_count > 0 OR v_id_scan_count > 0 THEN
    RETURN jsonb_build_object(
      'status', 'skipped_r2_objects_remaining',
      'org_id', p_org_id,
      'media_count', v_media_count,
      'doc_count', v_doc_count,
      'id_scan_count', v_id_scan_count
    );
  END IF;

  SELECT count(*) INTO v_portfolio_count
  FROM public.portfolio_items
  WHERE organization_id = p_org_id;

  SELECT COALESCE(jsonb_agg(u.id), '[]'::jsonb) INTO v_auth_user_ids
  FROM public.users u
  WHERE u.org_id = p_org_id
    AND lower(btrim(COALESCE(u.role, ''))) <> 'su';

  -- Persist non-'su' auth user IDs in the same transaction before deleting the
  -- organization row so post-commit Auth API failures or crashes can be retried.
  INSERT INTO public.pending_auth_user_deletions (user_id, org_id, next_attempt_at, updated_at)
  SELECT u.id, p_org_id, v_now, v_now
  FROM public.users u
  WHERE u.org_id = p_org_id
    AND lower(btrim(COALESCE(u.role, ''))) <> 'su'
  ON CONFLICT (user_id) DO UPDATE
    SET org_id = EXCLUDED.org_id,
        next_attempt_at = EXCLUDED.next_attempt_at,
        updated_at = EXCLUDED.updated_at;

  -- Delete ON DELETE RESTRICT child tables in FK-safe order.
  -- Any failure raises an exception and rolls back the entire transaction.
  DELETE FROM public.document_upload_sessions WHERE organization_id = p_org_id;
  DELETE FROM public.client_documents WHERE organization_id = p_org_id;
  DELETE FROM public.id_scan_upload_sessions WHERE organization_id = p_org_id;
  DELETE FROM public.client_id_scans WHERE organization_id = p_org_id;

  -- Delete only DB catalog & encrypted credentials for external portfolio
  -- (never deletes customer files on Google Drive, OneDrive, or BYO S3/R2).
  DELETE FROM public.portfolio_provider_secrets WHERE organization_id = p_org_id;
  DELETE FROM public.portfolio_items WHERE organization_id = p_org_id;

  DELETE FROM public.organizations
  WHERE id = p_org_id
    AND status = 'pending_delete';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Organization % could not be deleted atomically.', p_org_id
      USING ERRCODE = 'P0001';
  END IF;

  RETURN jsonb_build_object(
    'status', 'purged',
    'org_id', p_org_id,
    'portfolio_rows_removed', v_portfolio_count,
    'auth_user_ids', v_auth_user_ids
  );
END;
$$;

REVOKE ALL ON FUNCTION public.purge_due_organization(text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.purge_due_organization(text)
  TO service_role;

COMMIT;
