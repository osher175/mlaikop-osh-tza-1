-- UNAPPLIED. Do not copy into supabase/migrations and do not run on production
-- until this package is reviewed and a current recovery point exists.
--
-- S3 Manager Mode foundation. Additive.
-- Existing inventory, sale, and report contracts stay unchanged so the current
-- production application keeps working until S4 is deployed and 03-activate
-- is applied.
--
-- Import PIN tables are a reference only. This file does not alter them.

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $preflight$
BEGIN
  IF to_regclass('public.businesses') IS NULL THEN
    RAISE EXCEPTION 'businesses is missing';
  END IF;
  IF to_regclass('public.manager_pin_settings') IS NOT NULL THEN
    RAISE EXCEPTION 'manager_pin_settings already exists';
  END IF;
  IF to_regprocedure('public.inventory_products_page(uuid,text,text,integer,integer,text[])') IS NULL THEN
    RAISE EXCEPTION 'live six-argument inventory_products_page is missing';
  END IF;
  IF to_regprocedure('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)') IS NULL THEN
    RAISE EXCEPTION 'live complete_quick_sale is missing';
  END IF;
END;
$preflight$;

CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

-- ---------------------------------------------------------------------------
-- Protected PIN and elevation storage. No authenticated table access.
-- ---------------------------------------------------------------------------

CREATE TABLE public.manager_pin_settings (
  business_id uuid PRIMARY KEY REFERENCES public.businesses(id) ON DELETE CASCADE,
  pin_hash text NOT NULL,
  updated_by uuid NOT NULL,
  last_success_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.manager_pin_lockouts (
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  user_id uuid NOT NULL,
  failed_attempts integer NOT NULL DEFAULT 0,
  locked_until timestamptz,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (business_id, user_id)
);

CREATE TABLE public.manager_pin_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  user_id uuid NOT NULL,
  auth_session_id text NOT NULL,
  token_hash text NOT NULL,
  last_activity_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT manager_pin_sessions_token_hash_key UNIQUE (token_hash)
);

CREATE INDEX manager_pin_sessions_lookup
  ON public.manager_pin_sessions (business_id, user_id, auth_session_id)
  WHERE revoked_at IS NULL;

REVOKE ALL ON public.manager_pin_settings FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.manager_pin_lockouts FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.manager_pin_sessions FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.manager_pin_settings TO service_role;
GRANT ALL ON public.manager_pin_lockouts TO service_role;
GRANT ALL ON public.manager_pin_sessions TO service_role;

ALTER TABLE public.manager_pin_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.manager_pin_lockouts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.manager_pin_sessions ENABLE ROW LEVEL SECURITY;

-- ---------------------------------------------------------------------------
-- Session helpers. Client device identifiers are ignored.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.manager_auth_session_id()
RETURNS text
LANGUAGE sql
STABLE
SET search_path TO 'public'
AS $$
  SELECT NULLIF(auth.jwt() ->> 'session_id', '');
$$;

CREATE OR REPLACE FUNCTION public.manager_request_token()
RETURNS text
LANGUAGE plpgsql
STABLE
SET search_path TO 'public'
AS $$
DECLARE
  v_headers json;
  v_token text;
BEGIN
  BEGIN
    v_headers := current_setting('request.headers', true)::json;
  EXCEPTION WHEN others THEN
    RETURN NULL;
  END;
  v_token := NULLIF(v_headers ->> 'x-mlaiko-manager-token', '');
  RETURN v_token;
END;
$$;

CREATE OR REPLACE FUNCTION public.manager_token_hash(p_token text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public', 'extensions'
AS $$
  SELECT encode(extensions.digest(convert_to(p_token, 'UTF8'), 'sha256'), 'hex');
$$;

CREATE OR REPLACE FUNCTION public.manager_session_is_valid(
  p_business_id uuid,
  p_token text DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_session text := public.manager_auth_session_id();
  v_token text := COALESCE(NULLIF(p_token, ''), public.manager_request_token());
BEGIN
  IF v_uid IS NULL OR p_business_id IS NULL OR v_session IS NULL OR v_token IS NULL THEN
    RETURN false;
  END IF;
  IF v_token !~ '^[0-9a-f]{64}$' THEN
    RETURN false;
  END IF;

  RETURN EXISTS (
    SELECT 1
    FROM public.manager_pin_sessions s
    WHERE s.business_id = p_business_id
      AND s.user_id = v_uid
      AND s.auth_session_id = v_session
      AND s.token_hash = public.manager_token_hash(v_token)
      AND s.revoked_at IS NULL
      AND s.last_activity_at > now() - interval '5 minutes'
      AND s.expires_at > now()
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.has_valid_manager_session(
  p_business_id uuid,
  p_token text DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_session text := public.manager_auth_session_id();
  v_token text := COALESCE(NULLIF(p_token, ''), public.manager_request_token());
  v_id uuid;
BEGIN
  IF NOT public.manager_session_is_valid(p_business_id, p_token) THEN
    RETURN false;
  END IF;

  UPDATE public.manager_pin_sessions s
  SET last_activity_at = now(),
      expires_at = now() + interval '5 minutes'
  WHERE s.business_id = p_business_id
    AND s.user_id = v_uid
    AND s.auth_session_id = v_session
    AND s.token_hash = public.manager_token_hash(v_token)
    AND s.revoked_at IS NULL
  RETURNING s.id INTO v_id;

  RETURN v_id IS NOT NULL;
END;
$$;

CREATE OR REPLACE FUNCTION public.manager_require_session(p_business_id uuid)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  IF auth.role() = 'service_role' THEN
    RETURN;
  END IF;
  IF NOT public.has_valid_manager_session(p_business_id) THEN
    RAISE EXCEPTION 'manager elevation required' USING ERRCODE = '42501';
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.manager_auth_session_id() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.manager_request_token() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.manager_token_hash(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.manager_session_is_valid(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.has_valid_manager_session(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.manager_require_session(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.manager_auth_session_id() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.manager_request_token() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.manager_session_is_valid(uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.has_valid_manager_session(uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.manager_require_session(uuid) TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- PIN status, verify, touch, lock. Setup is service_role only.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.manager_pin_status(p_business_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL OR p_business_id IS NULL THEN
    RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501';
  END IF;
  IF NOT (
    public.is_business_member(p_business_id, v_uid)
    OR public.is_active_business_actor(p_business_id, v_uid)
  ) THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;

  RETURN jsonb_build_object(
    'configured', EXISTS (
      SELECT 1 FROM public.manager_pin_settings s WHERE s.business_id = p_business_id
    ),
    'elevated', public.manager_session_is_valid(p_business_id),
    'locked_until', (
      SELECT l.locked_until
      FROM public.manager_pin_lockouts l
      WHERE l.business_id = p_business_id AND l.user_id = v_uid
    )
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.manager_pin_verify(p_business_id uuid, p_pin text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_session text := public.manager_auth_session_id();
  v_settings public.manager_pin_settings%ROWTYPE;
  v_lock public.manager_pin_lockouts%ROWTYPE;
  v_token text;
  v_expires timestamptz;
BEGIN
  IF v_uid IS NULL OR v_session IS NULL THEN
    RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501';
  END IF;
  IF NOT (
    public.is_business_member(p_business_id, v_uid)
    OR public.is_active_business_actor(p_business_id, v_uid)
  ) THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.manager_pin_lockouts (business_id, user_id)
  VALUES (p_business_id, v_uid)
  ON CONFLICT (business_id, user_id) DO NOTHING;

  SELECT * INTO v_lock
  FROM public.manager_pin_lockouts
  WHERE business_id = p_business_id AND user_id = v_uid
  FOR UPDATE;

  IF v_lock.locked_until IS NOT NULL AND v_lock.locked_until > now() THEN
    RETURN jsonb_build_object(
      'success', false,
      'locked_until', v_lock.locked_until,
      'attempts_left', 0
    );
  END IF;

  SELECT * INTO v_settings
  FROM public.manager_pin_settings
  WHERE business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'manager PIN is not configured';
  END IF;

  IF p_pin IS NULL OR p_pin !~ '^\d{6}$'
     OR extensions.crypt(p_pin, v_settings.pin_hash) <> v_settings.pin_hash THEN
    UPDATE public.manager_pin_lockouts
    SET failed_attempts = failed_attempts + 1,
        locked_until = CASE WHEN failed_attempts + 1 >= 5 THEN now() + interval '15 minutes' ELSE NULL END,
        updated_at = now()
    WHERE business_id = p_business_id AND user_id = v_uid
    RETURNING * INTO v_lock;

    RETURN jsonb_build_object(
      'success', false,
      'locked_until', v_lock.locked_until,
      'attempts_left', GREATEST(0, 5 - v_lock.failed_attempts)
    );
  END IF;

  UPDATE public.manager_pin_lockouts
  SET failed_attempts = 0, locked_until = NULL, updated_at = now()
  WHERE business_id = p_business_id AND user_id = v_uid;

  UPDATE public.manager_pin_settings
  SET last_success_at = now(), updated_at = now()
  WHERE business_id = p_business_id;

  UPDATE public.manager_pin_sessions
  SET revoked_at = now()
  WHERE business_id = p_business_id
    AND user_id = v_uid
    AND auth_session_id = v_session
    AND revoked_at IS NULL;

  v_token := encode(extensions.gen_random_bytes(32), 'hex');
  v_expires := now() + interval '5 minutes';

  INSERT INTO public.manager_pin_sessions (
    business_id, user_id, auth_session_id, token_hash, expires_at
  ) VALUES (
    p_business_id, v_uid, v_session, public.manager_token_hash(v_token), v_expires
  );

  RETURN jsonb_build_object(
    'success', true,
    'token', v_token,
    'expires_at', v_expires,
    'attempts_left', 5
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.manager_pin_touch(p_business_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  IF NOT public.has_valid_manager_session(p_business_id) THEN
    RETURN jsonb_build_object('elevated', false);
  END IF;
  RETURN jsonb_build_object('elevated', true, 'expires_in_seconds', 300);
END;
$$;

CREATE OR REPLACE FUNCTION public.manager_pin_lock(p_business_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_session text := public.manager_auth_session_id();
  v_token text := public.manager_request_token();
BEGIN
  IF v_uid IS NULL OR v_session IS NULL THEN
    RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501';
  END IF;

  UPDATE public.manager_pin_sessions
  SET revoked_at = now()
  WHERE business_id = p_business_id
    AND user_id = v_uid
    AND auth_session_id = v_session
    AND revoked_at IS NULL
    AND (v_token IS NULL OR token_hash = public.manager_token_hash(v_token));

  RETURN jsonb_build_object('locked', true);
END;
$$;

-- service_role only. The Edge Function must re-verify the owner password first.
CREATE OR REPLACE FUNCTION public.manager_pin_set_verified(
  p_business_id uuid,
  p_owner_id uuid,
  p_new_pin text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $$
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role'
     AND current_user NOT IN ('service_role', 'postgres', 'supabase_admin') THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF p_business_id IS NULL OR p_owner_id IS NULL THEN
    RAISE EXCEPTION 'invalid manager PIN setup';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.businesses b
    WHERE b.id = p_business_id AND b.owner_id = p_owner_id
  ) THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF p_new_pin IS NULL OR p_new_pin !~ '^\d{6}$' THEN
    RAISE EXCEPTION 'manager PIN must be six digits';
  END IF;

  INSERT INTO public.manager_pin_settings (business_id, pin_hash, updated_by)
  VALUES (p_business_id, extensions.crypt(p_new_pin, extensions.gen_salt('bf')), p_owner_id)
  ON CONFLICT (business_id) DO UPDATE
    SET pin_hash = EXCLUDED.pin_hash,
        updated_by = EXCLUDED.updated_by,
        updated_at = now();

  UPDATE public.manager_pin_sessions
  SET revoked_at = now()
  WHERE business_id = p_business_id
    AND revoked_at IS NULL;

  UPDATE public.manager_pin_lockouts
  SET failed_attempts = 0, locked_until = NULL, updated_at = now()
  WHERE business_id = p_business_id;

  RETURN jsonb_build_object('configured', true);
END;
$$;

REVOKE ALL ON FUNCTION public.manager_pin_status(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.manager_pin_verify(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.manager_pin_touch(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.manager_pin_lock(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.manager_pin_set_verified(uuid, uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.manager_pin_status(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.manager_pin_verify(uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.manager_pin_touch(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.manager_pin_lock(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.manager_pin_set_verified(uuid, uuid, text) TO service_role;

-- ---------------------------------------------------------------------------
-- Operational inventory reads. Search behavior matches the live overloads.
-- Cost is omitted. Existing inventory_products_page is not replaced here.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.operational_inventory_row(p_row jsonb)
RETURNS jsonb
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public'
AS $$
  SELECT jsonb_strip_nulls(jsonb_build_object(
    'id', p_row -> 'id',
    'business_id', p_row -> 'business_id',
    'name', p_row -> 'name',
    'barcode', p_row -> 'barcode',
    'quantity', p_row -> 'quantity',
    'price', p_row -> 'price',
    'image', p_row -> 'image',
    'location', p_row -> 'location',
    'brand_id', p_row -> 'brand_id',
    'product_category_id', p_row -> 'product_category_id',
    'archived_at', p_row -> 'archived_at',
    'created_at', p_row -> 'created_at',
    'updated_at', p_row -> 'updated_at',
    'expiration_date', p_row -> 'expiration_date',
    'product_categories', p_row -> 'product_categories',
    'product_thresholds', p_row -> 'product_thresholds',
    'brands', p_row -> 'brands'
  ));
$$;

CREATE OR REPLACE FUNCTION public.operational_inventory_products_page(
  p_business_id uuid,
  p_search text DEFAULT NULL,
  p_stock_filter text DEFAULT 'all',
  p_limit integer DEFAULT 50,
  p_offset integer DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_payload jsonb;
  v_items jsonb;
BEGIN
  v_payload := public.inventory_products_page(
    p_business_id, p_search, p_stock_filter, p_limit, p_offset
  );
  SELECT COALESCE(jsonb_agg(public.operational_inventory_row(item)), '[]'::jsonb)
  INTO v_items
  FROM jsonb_array_elements(COALESCE(v_payload -> 'items', '[]'::jsonb)) AS item;
  RETURN jsonb_build_object('items', v_items, 'total', v_payload -> 'total');
END;
$$;

CREATE OR REPLACE FUNCTION public.operational_inventory_products_page(
  p_business_id uuid,
  p_search text,
  p_stock_filter text,
  p_limit integer,
  p_offset integer,
  p_search_terms text[]
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_payload jsonb;
  v_items jsonb;
BEGIN
  v_payload := public.inventory_products_page(
    p_business_id, p_search, p_stock_filter, p_limit, p_offset, p_search_terms
  );
  SELECT COALESCE(jsonb_agg(public.operational_inventory_row(item)), '[]'::jsonb)
  INTO v_items
  FROM jsonb_array_elements(COALESCE(v_payload -> 'items', '[]'::jsonb)) AS item;
  RETURN jsonb_build_object('items', v_items, 'total', v_payload -> 'total');
END;
$$;

REVOKE ALL ON FUNCTION public.operational_inventory_row(jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.operational_inventory_products_page(uuid, text, text, integer, integer) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.operational_inventory_products_page(uuid, text, text, integer, integer, text[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.operational_inventory_products_page(uuid, text, text, integer, integer) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.operational_inventory_products_page(uuid, text, text, integer, integer, text[]) TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Close verified context and membership bypasses that Manager Mode depends on.
-- Current clients pass the signed-in user id, so binding to auth.uid() is compatible.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_user_business_context(user_uuid uuid DEFAULT auth.uid())
RETURNS TABLE(business_id uuid, business_name text, user_role text, is_owner boolean)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT b.id, b.name, 'OWNER'::TEXT, true
  FROM public.businesses b
  WHERE b.owner_id = auth.uid()
    AND (user_uuid IS NULL OR user_uuid = auth.uid())

  UNION ALL

  SELECT b.id, b.name, bu.role, false
  FROM public.businesses b
  JOIN public.business_users bu ON b.id = bu.business_id
  WHERE bu.user_id = auth.uid()
    AND bu.status = 'approved'
    AND (user_uuid IS NULL OR user_uuid = auth.uid())

  LIMIT 1;
$$;

REVOKE ALL ON FUNCTION public.get_user_business_context(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_user_business_context(uuid) TO authenticated, service_role;

DROP POLICY IF EXISTS "Users can create their own business relationships" ON public.business_users;
DROP POLICY IF EXISTS business_users_insert_policy ON public.business_users;
CREATE POLICY business_users_insert_pending
  ON public.business_users
  FOR INSERT
  TO authenticated
  WITH CHECK (
    user_id = auth.uid()
    AND (
      status = 'pending'
      OR (
        status = 'approved'
        AND role = 'OWNER'
        AND EXISTS (
          SELECT 1 FROM public.businesses b
          WHERE b.id = business_id AND b.owner_id = auth.uid()
        )
      )
    )
  );

REVOKE INSERT ON public.business_users FROM anon;

COMMIT;
