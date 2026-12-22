-- Baseline tables for local development and tests.
-- Production already has these tables; migrations 12-14 build on them.
-- Keep the columns used by the app flows covered by the security checks.

CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE TABLE IF NOT EXISTS public.organizations (
  id text PRIMARY KEY,
  name text NOT NULL,
  labels jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.settings (
  org_id text PRIMARY KEY REFERENCES public.organizations(id) ON DELETE CASCADE,
  shop_name text,
  logo_path text,
  accent_color text,
  deposit_type text DEFAULT 'percentage',
  deposit_amount numeric DEFAULT 20,
  tattoo_per_hour numeric DEFAULT 150,
  piercing_single numeric DEFAULT 50,
  piercing_multi numeric DEFAULT 80,
  shop_minimum_rate numeric DEFAULT 80,
  tax_rate numeric DEFAULT 0.08,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.users (
  id uuid PRIMARY KEY,
  org_id text REFERENCES public.organizations(id) ON DELETE CASCADE,
  email text NOT NULL,
  username text,
  display_name text,
  role text NOT NULL DEFAULT 'artist',
  hourly_rate numeric DEFAULT 150,
  is_deleted boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email text NOT NULL,
  shop_name text NOT NULL,
  shop_id text NOT NULL,
  display_name text,
  status text NOT NULL DEFAULT 'pending',
  invite_token text,
  requested_at timestamptz NOT NULL DEFAULT now(),
  approved_at timestamptz,
  rejected_at timestamptz,
  claimed_at timestamptz
);

-- Minimal related tables needed for the triggers created in migration 12.
CREATE TABLE IF NOT EXISTS public.clients (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.appointments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.communications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id text,
  client_id uuid,
  type text,
  direction text,
  status text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
GRANT ALL ON ALL TABLES IN SCHEMA public TO anon, authenticated, service_role;
GRANT ALL ON ALL SEQUENCES IN SCHEMA public TO anon, authenticated, service_role;
