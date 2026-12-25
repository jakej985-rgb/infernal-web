-- Server-side finalized-media aggregates for the platform admin storage views.
--
-- Shop Details and the Storage page need per-category byte totals and object
-- counts. Computing them in PostgreSQL avoids downloading every media_objects
-- row into Flutter and stays accurate for large shops.
--
-- SECURITY INVOKER keeps row level security in force for the calling user;
-- the explicit platform-admin check limits the RPC to platform admin screens.

CREATE OR REPLACE FUNCTION public.platform_storage_aggregates(
  p_organization_id text DEFAULT NULL
)
RETURNS TABLE (
  organization_id text,
  media_category text,
  media_item_count bigint,
  original_bytes bigint,
  thumbnail_bytes bigint,
  thumbnail_object_count bigint
)
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NOT public.is_platform_admin() THEN
    RAISE EXCEPTION 'platform admin only' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT
    m.organization_id,
    m.media_category,
    count(*)::bigint AS media_item_count,
    COALESCE(sum(m.file_size_bytes), 0)::bigint AS original_bytes,
    COALESCE(sum(m.thumbnail_size_bytes), 0)::bigint AS thumbnail_bytes,
    count(*) FILTER (
      WHERE m.thumbnail_size_bytes > 0
        OR (m.thumbnail_object_key IS NOT NULL AND m.thumbnail_object_key <> '')
    )::bigint AS thumbnail_object_count
  FROM public.media_objects m
  WHERE p_organization_id IS NULL OR m.organization_id = p_organization_id
  GROUP BY m.organization_id, m.media_category
  ORDER BY m.organization_id, m.media_category;
END;
$$;

REVOKE ALL ON FUNCTION public.platform_storage_aggregates(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.platform_storage_aggregates(text) TO authenticated;
