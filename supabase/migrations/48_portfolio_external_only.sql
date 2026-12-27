-- Enforce external-only storage providers for portfolio and artist_portfolio uploads.
--
-- Policy:
--   * Platform Cloudflare R2 (infernal-media / private_media) may NOT accept new
--     uploads for storage_class = 'portfolio' (which covers both 'portfolio' and
--     'artist_portfolio' categories).
--   * Existing legacy portfolio rows on cloudflare_r2 remain readable/deletable
--     only with allow_new_uploads = false (so pre-existing staging fixtures stay
--     intact). Empty legacy rows with zero referencing media_objects or
--     media_upload_sessions are deactivated and decommissioned.
--   * New organizations no longer receive an auto-seeded portfolio -> cloudflare_r2
--     route; they receive only private_media, private_document, and id_scan.
--   * New portfolio upload routes (allow_new_uploads = true) are allowed only for
--     external providers (google_drive, onedrive, s3_compatible) with bucket_key
--     'portfolio_external' or '^ext_portfolio_[a-z0-9_]+$'.

BEGIN;

-- 1. Stop new uploads on any existing cloudflare_r2 portfolio route.
UPDATE public.storage_providers sp
SET allow_new_uploads = false,
    is_active = CASE
      WHEN EXISTS (SELECT 1 FROM public.media_objects m WHERE m.provider_id = sp.id)
        OR EXISTS (SELECT 1 FROM public.media_upload_sessions s WHERE s.provider_id = sp.id)
      THEN sp.is_active
      ELSE false
    END,
    decommissioned_at = CASE
      WHEN EXISTS (SELECT 1 FROM public.media_objects m WHERE m.provider_id = sp.id)
        OR EXISTS (SELECT 1 FROM public.media_upload_sessions s WHERE s.provider_id = sp.id)
      THEN sp.decommissioned_at
      ELSE COALESCE(sp.decommissioned_at, now())
    END
WHERE sp.storage_class = 'portfolio'
  AND sp.provider_type = 'cloudflare_r2'
  AND (
    sp.allow_new_uploads = true
    OR (
      sp.is_active = true
      AND NOT EXISTS (SELECT 1 FROM public.media_objects m WHERE m.provider_id = sp.id)
      AND NOT EXISTS (SELECT 1 FROM public.media_upload_sessions s WHERE s.provider_id = sp.id)
    )
  );

-- 2. Tighten storage_providers_class_bucket_check so portfolio can accept new
--    uploads ONLY on external providers (never platform cloudflare_r2).
ALTER TABLE public.storage_providers
  DROP CONSTRAINT IF EXISTS storage_providers_class_bucket_check;

ALTER TABLE public.storage_providers
  ADD CONSTRAINT storage_providers_class_bucket_check
  CHECK (
    (
      storage_class = 'portfolio'
      AND (
        (
          provider_type IN ('google_drive', 'onedrive', 's3_compatible')
          AND (
            bucket_key = 'portfolio_external'
            OR bucket_key ~ '^ext_portfolio_[a-z0-9_]+$'
          )
        )
        OR (
          provider_type = 'cloudflare_r2'
          AND allow_new_uploads = false
          AND (
            bucket_key = 'private_media'
            OR bucket_key ~ '^r2_media_[a-z0-9_]+$'
          )
        )
      )
    )
    OR (
      storage_class = 'private_media'
      AND provider_type IN ('cloudflare_r2', 's3_compatible')
      AND (
        bucket_key = 'private_media'
        OR bucket_key ~ '^r2_media_[a-z0-9_]+$'
      )
    )
    OR (
      storage_class = 'private_document'
      AND provider_type IN ('cloudflare_r2', 's3_compatible')
      AND (
        bucket_key = 'private_document'
        OR bucket_key ~ '^r2_docs_[a-z0-9_]+$'
      )
    )
    OR (
      storage_class = 'id_scan'
      AND provider_type IN ('cloudflare_r2', 's3_compatible')
      AND (
        bucket_key = 'id_scan'
        OR bucket_key ~ '^r2_id_scans_[a-z0-9_]+$'
      )
    )
  );

-- 3. Stop auto-seeding portfolio -> cloudflare_r2 for new organizations.
CREATE OR REPLACE FUNCTION public.initialize_organization_storage()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  quota bigint;
  default_provider text;
BEGIN
  SELECT initial_storage_quota_bytes, default_storage_provider
  INTO quota, default_provider
  FROM public.platform_settings
  WHERE id = 1;

  quota := COALESCE(quota, 5368709120);
  default_provider := COALESCE(default_provider, 'cloudflare_r2');

  INSERT INTO public.organization_storage_usage (organization_id, storage_quota_bytes)
  VALUES (NEW.id, quota)
  ON CONFLICT (organization_id) DO NOTHING;

  INSERT INTO public.storage_providers (
    organization_id, provider_type, storage_class, bucket_key, is_active, allow_new_uploads, configuration
  )
  SELECT NEW.id, default_provider, cls.storage_class, cls.bucket_key, true, true, '{}'::jsonb
  FROM (
    VALUES
      ('private_media'::text, 'private_media'::text),
      ('private_document'::text, 'private_document'::text),
      ('id_scan'::text, 'id_scan'::text)
  ) AS cls(storage_class, bucket_key)
  WHERE NOT EXISTS (
    SELECT 1
    FROM public.storage_providers sp
    WHERE sp.organization_id = NEW.id
      AND sp.storage_class = cls.storage_class
      AND sp.is_active
      AND sp.allow_new_uploads
      AND sp.decommissioned_at IS NULL
  );

  RETURN NEW;
END;
$$;

COMMIT;
