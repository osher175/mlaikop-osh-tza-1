-- S4.2B.3.3 narrow registration. Not applied to production.
-- Business managers may register a manufacturer or a tire model.
-- They do not receive catalog_shared_can_write, and they receive no direct
-- INSERT, UPDATE, or DELETE on the shared catalog tables.
-- An existing unambiguous identity is returned. Records are not merged.
-- Aliases are stored only when this call creates the identity.
-- A resolved identity accepts an alias that already belongs to it and
-- rejects a new or conflicting alias. Submitted aliases are not discarded.

BEGIN;

DO $s42b33_precondition$
DECLARE
  v_signature text;
  v_expected text;
BEGIN
  IF to_regprocedure('public.register_catalog_manufacturer(uuid,text,text[])') IS NOT NULL
     OR to_regprocedure('public.register_catalog_tire_model(uuid,uuid,text,text[])') IS NOT NULL
     OR to_regprocedure('public.catalog_manager_may_register(uuid)') IS NOT NULL THEN
    RAISE EXCEPTION 'precondition failed: registration functions are already installed';
  END IF;

  IF to_regprocedure('public.can_manage_business_imports(uuid,uuid)') IS NULL
     OR to_regprocedure('public.catalog_name_lock(text,text)') IS NULL
     OR to_regprocedure('public.catalog_normalize_name(text)') IS NULL
     OR to_regprocedure('public.catalog_shared_can_write()') IS NULL
     OR to_regprocedure('public.can_business_write(uuid)') IS NULL
     OR to_regprocedure('public.is_business_member(uuid,uuid)') IS NULL THEN
    RAISE EXCEPTION 'precondition failed: required authorization or catalog primitives are missing';
  END IF;

  IF to_regclass('public.brands') IS NULL
     OR to_regclass('public.brand_aliases') IS NULL
     OR to_regclass('public.tire_models') IS NULL
     OR to_regclass('public.tire_model_aliases') IS NULL THEN
    RAISE EXCEPTION 'precondition failed: canonical catalog tables are missing';
  END IF;

  IF (SELECT relowner FROM pg_class WHERE oid = 'public.brands'::regclass)
     IS DISTINCT FROM (SELECT oid FROM pg_roles WHERE rolname = current_user) THEN
    RAISE EXCEPTION 'precondition failed: migration role does not own brands';
  END IF;

  IF NOT has_table_privilege('authenticated', 'public.brands', 'SELECT')
     OR has_table_privilege('authenticated', 'public.brands', 'INSERT')
     OR has_table_privilege('authenticated', 'public.brands', 'UPDATE')
     OR has_table_privilege('authenticated', 'public.brands', 'DELETE')
     OR NOT has_table_privilege('authenticated', 'public.brand_aliases', 'SELECT')
     OR has_table_privilege('authenticated', 'public.brand_aliases', 'INSERT')
     OR NOT has_table_privilege('authenticated', 'public.tire_models', 'SELECT')
     OR has_table_privilege('authenticated', 'public.tire_models', 'INSERT')
     OR NOT has_table_privilege('authenticated', 'public.tire_model_aliases', 'SELECT')
     OR has_table_privilege('authenticated', 'public.tire_model_aliases', 'INSERT') THEN
    RAISE EXCEPTION 'precondition failed: shared catalog grants are not the installed read-only set';
  END IF;

  IF position('has_role_or_higher' IN pg_get_functiondef('public.catalog_shared_can_write()'::regprocedure)) = 0
     OR position('can_manage_business_imports' IN pg_get_functiondef('public.catalog_shared_can_write()'::regprocedure)) > 0
     OR position('auth.uid()' IN pg_get_functiondef('public.catalog_shared_can_write()'::regprocedure)) = 0
     OR position('auth.role()' IN pg_get_functiondef('public.catalog_shared_can_write()'::regprocedure)) = 0
     OR position('current_user' IN pg_get_functiondef('public.catalog_shared_can_write()'::regprocedure)) > 0 THEN
    RAISE EXCEPTION 'precondition failed: catalog_shared_can_write does not evaluate the caller session';
  END IF;

  FOR v_signature, v_expected IN
    SELECT signature, normalized_md5
    FROM (
      VALUES
        ('public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)', 'd51f18a4236c5c6bd44ca74a041e733a'),
        ('public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamptz)', 'b33e23a4ce25ec82a89fa3fe080751cf'),
        ('public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)', '5a30694a735e74c0737c415c0e7fac6b'),
        ('public.catalog_normalize_name(text)', '29b2071d91ac5f4387db923019474f36'),
        ('public.catalog_name_lock(text,text)', '28c0a9485bbf2aa29b09ee22a9d88f8e'),
        ('public.catalog_shared_can_write()', '0b5aa6ccb9dd3be7645bb48a8723e89b'),
        ('public.catalog_actor_can_write(uuid)', '3a45f601fc7fab169e771924a9254e3c'),
        ('public.register_brand_alias(uuid,uuid,text)', 'a51cf81e5496a5948c3aa12a03efe401'),
        ('public.register_tire_model(uuid,uuid,text)', 'dbbc2eea403ac16192746658feabe2b6'),
        ('public.register_tire_model_alias(uuid,uuid,text)', '5748cd343cc0881ce8ab88ca0aa81132'),
        ('public.brands_s42b2_name_guard()', 'a63f49662fd1f616c5947a94ff568a6c'),
        ('public.tire_models_s42b2_name_guard()', '9eb8a19caf05612cb4d7c772efce370a'),
        ('public.brand_alias_before_write()', '459f18a8bb9b89235853dad8bf3cca33'),
        ('public.tire_model_alias_before_write()', '5f1206f8a5b71a875ff941322ca42c47'),
        ('public.can_manage_business_imports(uuid,uuid)', '9bcdfc44985b090d9ada68b399beaf0a'),
        ('public.can_business_write(uuid)', 'b622e5ac18bf1e53bf89550d90b9d666')
    ) AS expected(signature, normalized_md5)
  LOOP
    IF to_regprocedure(v_signature) IS NULL
       OR md5(replace(pg_get_functiondef(v_signature::regprocedure), E'\r\n', E'\n')) IS DISTINCT FROM v_expected THEN
      RAISE EXCEPTION 'precondition failed: S4.2B.3.2 guard % is not the installed baseline', v_signature;
    END IF;
  END LOOP;
END;
$s42b33_precondition$;

DO $s42b33_provenance_shape$
BEGIN
  IF to_regclass('public.catalog_registration_events') IS NULL THEN
    RETURN;
  END IF;
  IF (
    SELECT count(*)
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'catalog_registration_events'
  ) IS DISTINCT FROM 7
  OR EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'catalog_registration_events'
      AND column_name NOT IN (
        'id', 'business_id', 'actor_id', 'entity_kind', 'entity_id', 'outcome', 'created_at'
      )
  )
  OR EXISTS (
    SELECT 1
    FROM (
      VALUES
        ('id', 'uuid', 'NO'),
        ('business_id', 'uuid', 'NO'),
        ('actor_id', 'uuid', 'NO'),
        ('entity_kind', 'text', 'NO'),
        ('entity_id', 'uuid', 'NO'),
        ('outcome', 'text', 'NO'),
        ('created_at', 'timestamp with time zone', 'NO')
    ) AS expected(column_name, data_type, is_nullable)
    WHERE NOT EXISTS (
      SELECT 1
      FROM information_schema.columns AS actual
      WHERE actual.table_schema = 'public'
        AND actual.table_name = 'catalog_registration_events'
        AND actual.column_name = expected.column_name
        AND actual.data_type = expected.data_type
        AND actual.is_nullable = expected.is_nullable
    )
  )
  OR NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conrelid = 'public.catalog_registration_events'::regclass
      AND contype = 'p'
  )
  OR NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conrelid = 'public.catalog_registration_events'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) LIKE '%manufacturer%'
      AND pg_get_constraintdef(oid) LIKE '%tire_model%'
  )
  OR NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conrelid = 'public.catalog_registration_events'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) LIKE '%created%'
      AND pg_get_constraintdef(oid) LIKE '%resolved%'
  ) THEN
    RAISE EXCEPTION 'precondition failed: existing provenance table does not match the expected shape';
  END IF;
END;
$s42b33_provenance_shape$;

CREATE TABLE IF NOT EXISTS public.catalog_registration_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL,
  actor_id uuid NOT NULL,
  entity_kind text NOT NULL CHECK (entity_kind IN ('manufacturer', 'tire_model')),
  entity_id uuid NOT NULL,
  outcome text NOT NULL CHECK (outcome IN ('created', 'resolved')),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

COMMENT ON TABLE public.catalog_registration_events IS
  'Private registration provenance for one business. Other businesses cannot read it. It is not a shared catalog record and it is not deleted by rollback.';

CREATE INDEX IF NOT EXISTS catalog_registration_events_business_idx
  ON public.catalog_registration_events (business_id, created_at);

ALTER TABLE public.catalog_registration_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.catalog_registration_events FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.catalog_registration_events FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.catalog_registration_events TO authenticated;

DROP POLICY IF EXISTS catalog_registration_events_select_own_business ON public.catalog_registration_events;
CREATE POLICY catalog_registration_events_select_own_business
  ON public.catalog_registration_events
  FOR SELECT TO authenticated
  USING (
    public.is_business_member(business_id)
    OR (
      actor_id = auth.uid()
      AND public.can_manage_business_imports(business_id, auth.uid())
    )
  );

CREATE FUNCTION public.catalog_manager_may_register(p_business_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT auth.uid() IS NOT NULL
    AND (
      public.catalog_shared_can_write()
      OR (
        public.can_manage_business_imports(p_business_id, auth.uid())
        AND public.can_business_write(p_business_id)
      )
    );
$function$;

REVOKE ALL ON FUNCTION public.catalog_manager_may_register(uuid) FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.register_catalog_manufacturer(
  p_business_id uuid,
  p_name text,
  p_aliases text[] DEFAULT ARRAY[]::text[]
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_name text;
  v_norm text;
  v_by_name uuid;
  v_by_alias uuid;
  v_brand_id uuid;
  v_outcome text;
  v_alias text;
  v_alias_norm text;
  v_owner uuid;
  v_canonical text;
BEGIN
  IF public.catalog_manager_may_register(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
  END IF;

  v_name := regexp_replace(btrim(coalesce(p_name, '')), '[[:space:]]+', ' ', 'g');
  IF v_name = '' OR char_length(v_name) > 80 THEN
    RAISE EXCEPTION 'invalid manufacturer name' USING ERRCODE = '22023';
  END IF;
  v_norm := public.catalog_normalize_name(v_name);
  IF v_norm IS NULL THEN
    RAISE EXCEPTION 'invalid manufacturer name' USING ERRCODE = '22023';
  END IF;

  PERFORM public.catalog_name_lock('s42b2-mfr', v_norm);

  BEGIN
    SELECT brand.id INTO STRICT v_by_name
    FROM public.brands AS brand
    WHERE public.catalog_normalize_name(brand.name) = v_norm;
  EXCEPTION
    WHEN NO_DATA_FOUND THEN
      v_by_name := NULL;
    WHEN TOO_MANY_ROWS THEN
      RAISE EXCEPTION 'manufacturer name is ambiguous' USING ERRCODE = '23505';
  END;

  SELECT alias.brand_id INTO v_by_alias
  FROM public.brand_aliases AS alias
  WHERE alias.normalized_alias = v_norm;

  IF v_by_name IS NOT NULL AND v_by_alias IS NOT NULL AND v_by_name IS DISTINCT FROM v_by_alias THEN
    RAISE EXCEPTION 'manufacturer name is ambiguous' USING ERRCODE = '23505';
  END IF;

  v_brand_id := COALESCE(v_by_name, v_by_alias);
  v_outcome := 'resolved';
  IF v_brand_id IS NULL THEN
    BEGIN
      INSERT INTO public.brands (id, name, tier)
      VALUES (gen_random_uuid(), v_name, 'C')
      RETURNING id INTO v_brand_id;
      v_outcome := 'created';
    EXCEPTION
      WHEN unique_violation THEN
        BEGIN
          SELECT brand.id INTO STRICT v_brand_id
          FROM public.brands AS brand
          WHERE public.catalog_normalize_name(brand.name) = v_norm;
        EXCEPTION
          WHEN NO_DATA_FOUND THEN
            RAISE;
          WHEN TOO_MANY_ROWS THEN
            RAISE EXCEPTION 'manufacturer name is ambiguous' USING ERRCODE = '23505';
        END;
        v_outcome := 'resolved';
    END;
  END IF;

  SELECT brand.name INTO v_canonical
  FROM public.brands AS brand
  WHERE brand.id = v_brand_id;
  IF v_canonical IS NULL THEN
    RAISE EXCEPTION 'manufacturer does not exist' USING ERRCODE = '23503';
  END IF;

  FOREACH v_alias IN ARRAY COALESCE(p_aliases, ARRAY[]::text[]) LOOP
    v_alias := regexp_replace(btrim(coalesce(v_alias, '')), '[[:space:]]+', ' ', 'g');
    IF v_alias = '' THEN
      CONTINUE;
    END IF;
    IF char_length(v_alias) > 80 THEN
      RAISE EXCEPTION 'invalid manufacturer alias' USING ERRCODE = '22023';
    END IF;
    v_alias_norm := public.catalog_normalize_name(v_alias);
    IF v_alias_norm IS NULL THEN
      RAISE EXCEPTION 'invalid manufacturer alias' USING ERRCODE = '22023';
    END IF;
    IF v_alias_norm = public.catalog_normalize_name(v_canonical) THEN
      CONTINUE;
    END IF;
    PERFORM public.catalog_name_lock('s42b2-mfr', v_alias_norm);
    IF EXISTS (
      SELECT 1
      FROM public.brands AS brand
      WHERE public.catalog_normalize_name(brand.name) = v_alias_norm
        AND brand.id IS DISTINCT FROM v_brand_id
    ) OR EXISTS (
      SELECT 1
      FROM public.brand_aliases AS alias
      WHERE alias.normalized_alias = v_alias_norm
        AND alias.brand_id IS DISTINCT FROM v_brand_id
    ) THEN
      RAISE EXCEPTION 'normalized manufacturer alias is already owned' USING ERRCODE = '23505';
    END IF;
    SELECT alias.brand_id INTO v_owner
    FROM public.brand_aliases AS alias
    WHERE alias.normalized_alias = v_alias_norm;
    IF v_owner IS NOT NULL THEN
      CONTINUE;
    END IF;
    IF v_outcome IS DISTINCT FROM 'created' THEN
      RAISE EXCEPTION 'new alias cannot be attached to an existing identity' USING ERRCODE = '23514';
    END IF;
    INSERT INTO public.brand_aliases (brand_id, alias_name)
    VALUES (v_brand_id, v_alias);
  END LOOP;

  INSERT INTO public.catalog_registration_events (business_id, actor_id, entity_kind, entity_id, outcome)
  VALUES (p_business_id, auth.uid(), 'manufacturer', v_brand_id, v_outcome);

  RETURN jsonb_build_object('id', v_brand_id, 'outcome', v_outcome, 'name', v_canonical);
END;
$function$;

CREATE FUNCTION public.register_catalog_tire_model(
  p_business_id uuid,
  p_brand_id uuid,
  p_name text,
  p_aliases text[] DEFAULT ARRAY[]::text[]
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_name text;
  v_norm text;
  v_by_name uuid;
  v_by_alias uuid;
  v_model_id uuid;
  v_outcome text;
  v_alias text;
  v_alias_norm text;
  v_owner uuid;
  v_canonical text;
BEGIN
  IF public.catalog_manager_may_register(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.brands WHERE id = p_brand_id) THEN
    RAISE EXCEPTION 'manufacturer does not exist' USING ERRCODE = '23503';
  END IF;

  v_name := regexp_replace(btrim(coalesce(p_name, '')), '[[:space:]]+', ' ', 'g');
  IF v_name = '' OR char_length(v_name) > 80 THEN
    RAISE EXCEPTION 'invalid tire model name' USING ERRCODE = '22023';
  END IF;
  v_norm := public.catalog_normalize_name(v_name);
  IF v_norm IS NULL THEN
    RAISE EXCEPTION 'invalid tire model name' USING ERRCODE = '22023';
  END IF;

  PERFORM public.catalog_name_lock('s42b2-model', p_brand_id::text || ':' || v_norm);

  SELECT model.id INTO v_by_name
  FROM public.tire_models AS model
  WHERE model.brand_id = p_brand_id
    AND public.catalog_normalize_name(model.model_name) = v_norm;

  SELECT alias.tire_model_id INTO v_by_alias
  FROM public.tire_model_aliases AS alias
  WHERE alias.brand_id = p_brand_id
    AND alias.normalized_alias = v_norm;

  IF v_by_name IS NOT NULL AND v_by_alias IS NOT NULL AND v_by_name IS DISTINCT FROM v_by_alias THEN
    RAISE EXCEPTION 'tire model name is ambiguous' USING ERRCODE = '23505';
  END IF;

  v_model_id := COALESCE(v_by_name, v_by_alias);
  v_outcome := 'resolved';
  IF v_model_id IS NULL THEN
    BEGIN
      INSERT INTO public.tire_models (brand_id, model_name)
      VALUES (p_brand_id, v_name)
      RETURNING id INTO v_model_id;
      v_outcome := 'created';
    EXCEPTION
      WHEN unique_violation THEN
        SELECT model.id INTO v_model_id
        FROM public.tire_models AS model
        WHERE model.brand_id = p_brand_id
          AND public.catalog_normalize_name(model.model_name) = v_norm;
        IF v_model_id IS NULL THEN
          RAISE;
        END IF;
        v_outcome := 'resolved';
    END;
  END IF;

  SELECT model.model_name INTO v_canonical
  FROM public.tire_models AS model
  WHERE model.id = v_model_id
    AND model.brand_id = p_brand_id;
  IF v_canonical IS NULL THEN
    RAISE EXCEPTION 'tire model belongs to a different manufacturer' USING ERRCODE = '23514';
  END IF;

  FOREACH v_alias IN ARRAY COALESCE(p_aliases, ARRAY[]::text[]) LOOP
    v_alias := regexp_replace(btrim(coalesce(v_alias, '')), '[[:space:]]+', ' ', 'g');
    IF v_alias = '' THEN
      CONTINUE;
    END IF;
    IF char_length(v_alias) > 80 THEN
      RAISE EXCEPTION 'invalid tire model alias' USING ERRCODE = '22023';
    END IF;
    v_alias_norm := public.catalog_normalize_name(v_alias);
    IF v_alias_norm IS NULL THEN
      RAISE EXCEPTION 'invalid tire model alias' USING ERRCODE = '22023';
    END IF;
    IF v_alias_norm = public.catalog_normalize_name(v_canonical) THEN
      CONTINUE;
    END IF;
    PERFORM public.catalog_name_lock('s42b2-model', p_brand_id::text || ':' || v_alias_norm);
    IF EXISTS (
      SELECT 1
      FROM public.tire_models AS model
      WHERE model.brand_id = p_brand_id
        AND public.catalog_normalize_name(model.model_name) = v_alias_norm
        AND model.id IS DISTINCT FROM v_model_id
    ) OR EXISTS (
      SELECT 1
      FROM public.tire_model_aliases AS alias
      WHERE alias.brand_id = p_brand_id
        AND alias.normalized_alias = v_alias_norm
        AND alias.tire_model_id IS DISTINCT FROM v_model_id
    ) THEN
      RAISE EXCEPTION 'normalized model alias is already owned' USING ERRCODE = '23505';
    END IF;
    SELECT alias.tire_model_id INTO v_owner
    FROM public.tire_model_aliases AS alias
    WHERE alias.brand_id = p_brand_id
      AND alias.normalized_alias = v_alias_norm;
    IF v_owner IS NOT NULL THEN
      CONTINUE;
    END IF;
    IF v_outcome IS DISTINCT FROM 'created' THEN
      RAISE EXCEPTION 'new alias cannot be attached to an existing identity' USING ERRCODE = '23514';
    END IF;
    INSERT INTO public.tire_model_aliases (tire_model_id, brand_id, alias_name)
    VALUES (v_model_id, p_brand_id, v_alias);
  END LOOP;

  INSERT INTO public.catalog_registration_events (business_id, actor_id, entity_kind, entity_id, outcome)
  VALUES (p_business_id, auth.uid(), 'tire_model', v_model_id, v_outcome);

  RETURN jsonb_build_object('id', v_model_id, 'outcome', v_outcome, 'name', v_canonical);
END;
$function$;

REVOKE ALL ON FUNCTION public.register_catalog_manufacturer(uuid, text, text[]) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.register_catalog_tire_model(uuid, uuid, text, text[]) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.register_catalog_manufacturer(uuid, text, text[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.register_catalog_tire_model(uuid, uuid, text, text[]) TO authenticated;

COMMENT ON FUNCTION public.register_catalog_manufacturer(uuid, text, text[]) IS
  'Resolves or creates one canonical manufacturer for an authorized business manager. Aliases are stored only when this call creates the manufacturer. A resolved identity accepts an alias that already belongs to it and rejects a new or conflicting alias. Does not rename, merge, delete, or verify a product specification. New rows use tier C, the existing lowest catalog tier.';

COMMENT ON FUNCTION public.register_catalog_tire_model(uuid, uuid, text, text[]) IS
  'Resolves or creates one tire model under the given manufacturer. Aliases are stored only when this call creates the model. A resolved model accepts an alias that already belongs to it and rejects a new or conflicting alias. Does not move a model between manufacturers or verify a specification.';

DO $s42b33_legacy_brand$
BEGIN
  IF to_regprocedure('public.create_brand_if_missing(uuid,text,text)') IS NULL THEN
    RAISE EXCEPTION 'precondition failed: create_brand_if_missing is missing';
  END IF;
  IF md5(replace(pg_get_functiondef('public.create_brand_if_missing(uuid,text,text)'::regprocedure), E'\r\n', E'\n'))
     IS DISTINCT FROM '88512c9bd635ab278663dc3614615938' THEN
    RAISE EXCEPTION 'precondition failed: create_brand_if_missing is not the installed baseline';
  END IF;
  IF has_function_privilege('authenticated', 'public.create_brand_if_missing(uuid,text,text)', 'EXECUTE') IS DISTINCT FROM true
     OR has_function_privilege('service_role', 'public.create_brand_if_missing(uuid,text,text)', 'EXECUTE') IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'precondition failed: create_brand_if_missing grants are not the installed baseline';
  END IF;
END;
$s42b33_legacy_brand$;

REVOKE EXECUTE ON FUNCTION public.create_brand_if_missing(uuid, text, text) FROM authenticated;

COMMIT;
