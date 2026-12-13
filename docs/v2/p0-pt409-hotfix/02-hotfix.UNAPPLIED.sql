-- UNAPPLIED. Do not execute on production until this package has been independently reviewed.
-- Intentionally outside supabase/migrations.
-- Replaces only the business-conflict SQLSTATE 40001 with PT409 in four installed functions.
-- Messages, signatures, locks, authorization, and the called inner functions stay as deployed.
-- Refuses to run unless each live fingerprint matches the S4.2B.3.2 / S4.2B.2 baseline.

BEGIN;

DO $p0_guard$
DECLARE
  v_signature text;
  v_expected text;
  v_actual text;
  v_body text;
BEGIN
  FOR v_signature, v_expected IN
    SELECT signature, fingerprint
    FROM (VALUES
      ('public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)', 'd51f18a4236c5c6bd44ca74a041e733a'),
      ('public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamptz)', 'b33e23a4ce25ec82a89fa3fe080751cf'),
      ('public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)', '5a30694a735e74c0737c415c0e7fac6b'),
      ('public.verify_product_tire_spec(uuid,uuid,text,integer,integer,numeric,integer,integer,text,text[],text,timestamptz)', 'd9881b1a85daba2afae8b4c638e8ab92')
    ) AS deployed(signature, fingerprint)
  LOOP
    IF to_regprocedure(v_signature) IS NULL THEN
      RAISE EXCEPTION 'hotfix refused: % is not installed', v_signature;
    END IF;
    v_body := pg_get_functiondef(to_regprocedure(v_signature));
    v_actual := md5(replace(v_body, E'\r\n', E'\n'));
    IF v_actual IS DISTINCT FROM v_expected THEN
      RAISE EXCEPTION 'hotfix refused: % fingerprint % does not match deployed baseline %', v_signature, v_actual, v_expected;
    END IF;
    IF position('40001' IN v_body) = 0 THEN
      RAISE EXCEPTION 'hotfix refused: % has no business 40001', v_signature;
    END IF;
    IF NOT EXISTS (
      SELECT 1
      FROM pg_proc AS proc
      JOIN pg_namespace AS ns ON ns.oid = proc.pronamespace
      WHERE ns.nspname = 'public'
        AND proc.oid = to_regprocedure(v_signature)
        AND proc.prosecdef
        AND EXISTS (
          SELECT 1 FROM unnest(COALESCE(proc.proconfig, ARRAY[]::text[])) AS cfg
          WHERE cfg LIKE 'search_path=public%'
        )
    ) THEN
      RAISE EXCEPTION 'hotfix refused: % is not security definer with search_path public', v_signature;
    END IF;
  END LOOP;
END
$p0_guard$;

CREATE OR REPLACE FUNCTION public.confirm_product_tire_specification_at(
  p_business_id uuid,
  p_product_id uuid,
  p_tire_model_id uuid,
  p_width_mm integer,
  p_aspect_ratio integer,
  p_rim_inch numeric,
  p_construction text,
  p_load_index integer,
  p_speed_rating text,
  p_extra_load boolean,
  p_run_flat boolean,
  p_acoustic_foam boolean,
  p_oem_homologation text,
  p_verification_state text,
  p_expected_updated_at timestamptz
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_updated_at timestamptz;
BEGIN
  IF auth.uid() IS NULL
     OR public.catalog_actor_can_write(p_business_id) IS DISTINCT FROM true
     OR public.can_verify_product_tire_spec(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
  END IF;
  IF p_expected_updated_at IS NULL THEN
    RAISE EXCEPTION 'confirmation requires the loaded specification timestamp' USING ERRCODE = '22023';
  END IF;
  PERFORM public.catalog_lock_product(p_product_id);
  SELECT spec.updated_at
    INTO v_updated_at
  FROM public.product_tire_specs AS spec
  WHERE spec.product_id = p_product_id
    AND spec.business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'tire specification does not exist' USING ERRCODE = '23503';
  END IF;
  IF v_updated_at IS DISTINCT FROM p_expected_updated_at THEN
    RAISE EXCEPTION 'specification changed before confirmation' USING ERRCODE = 'PT409';
  END IF;
  PERFORM public.confirm_product_tire_specification(
    p_business_id, p_product_id, p_tire_model_id, p_width_mm, p_aspect_ratio, p_rim_inch,
    p_construction, p_load_index, p_speed_rating, p_extra_load, p_run_flat, p_acoustic_foam,
    p_oem_homologation, p_verification_state
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.confirm_product_tire_performance_at(
  p_business_id uuid,
  p_product_id uuid,
  p_wet_grip_class text,
  p_fuel_efficiency_class text,
  p_external_noise_db integer,
  p_external_noise_class text,
  p_eu_label_applicability text,
  p_eu_label_evidence text,
  p_utqg_traction text,
  p_utqg_temperature text,
  p_utqg_treadwear integer,
  p_utqg_applicability text,
  p_utqg_sidewall_evidence text,
  p_performance_verification_state text,
  p_expected_updated_at timestamptz
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_updated_at timestamptz;
BEGIN
  IF auth.uid() IS NULL
     OR public.catalog_actor_can_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
  END IF;
  IF p_expected_updated_at IS NULL THEN
    RAISE EXCEPTION 'confirmation requires the loaded specification timestamp' USING ERRCODE = '22023';
  END IF;
  PERFORM public.catalog_lock_product(p_product_id);
  SELECT spec.updated_at
    INTO v_updated_at
  FROM public.product_tire_specs AS spec
  WHERE spec.product_id = p_product_id
    AND spec.business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'tire specification does not exist' USING ERRCODE = '23503';
  END IF;
  IF v_updated_at IS DISTINCT FROM p_expected_updated_at THEN
    RAISE EXCEPTION 'specification changed before confirmation' USING ERRCODE = 'PT409';
  END IF;
  PERFORM public.confirm_product_tire_performance(
    p_business_id, p_product_id, p_wet_grip_class, p_fuel_efficiency_class, p_external_noise_db,
    p_external_noise_class, p_eu_label_applicability, p_eu_label_evidence, p_utqg_traction,
    p_utqg_temperature, p_utqg_treadwear, p_utqg_applicability, p_utqg_sidewall_evidence,
    p_performance_verification_state
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.catalog_set_product_manufacturer_at(
  p_business_id uuid,
  p_product_id uuid,
  p_brand_id uuid,
  p_expected_brand_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_brand_id uuid;
BEGIN
  IF auth.uid() IS NULL
     OR public.catalog_actor_can_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
  END IF;
  PERFORM public.catalog_lock_product(p_product_id);
  SELECT product.brand_id
    INTO v_brand_id
  FROM public.products AS product
  WHERE product.id = p_product_id
    AND product.business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'product does not exist' USING ERRCODE = '23503';
  END IF;
  IF v_brand_id IS DISTINCT FROM p_expected_brand_id THEN
    RAISE EXCEPTION 'manufacturer changed before correction' USING ERRCODE = 'PT409';
  END IF;
  PERFORM public.catalog_set_product_manufacturer(p_business_id, p_product_id, p_brand_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.verify_product_tire_spec(
  p_product_id uuid,
  p_expected_brand_id uuid,
  p_expected_model_name text,
  p_expected_width_mm integer,
  p_expected_aspect_ratio integer,
  p_expected_rim_inch numeric,
  p_expected_load_index integer,
  p_expected_load_index_secondary integer,
  p_expected_speed_rating text,
  p_expected_extra_marks text[],
  p_expected_manufacturer_marking text,
  p_expected_updated_at timestamptz
)
RETURNS timestamptz
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_business uuid;
  v_locked_business uuid;
  v_brand uuid;
  v_verified timestamptz;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'verification requires an authenticated user' USING ERRCODE = '42501';
  END IF;
  SELECT business_id INTO v_business
  FROM public.products
  WHERE id = p_product_id;
  IF v_business IS NULL
     OR public.import_upgrade_is_member(v_business) IS DISTINCT FROM true
     OR public.can_business_write(v_business) IS DISTINCT FROM true
     OR public.can_verify_product_tire_spec(v_business) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  SELECT business_id, brand_id INTO v_locked_business, v_brand
  FROM public.products
  WHERE id = p_product_id AND business_id = v_business
  FOR UPDATE;
  IF v_locked_business IS DISTINCT FROM v_business
     OR public.import_upgrade_is_member(v_locked_business) IS DISTINCT FROM true
     OR public.can_business_write(v_locked_business) IS DISTINCT FROM true
     OR public.can_verify_product_tire_spec(v_locked_business) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  PERFORM 1
  FROM public.product_tire_specs
  WHERE product_id = p_product_id AND business_id = v_locked_business
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'specification does not exist and was not verified' USING ERRCODE = '23514';
  END IF;
  IF v_brand IS DISTINCT FROM p_expected_brand_id
     OR EXISTS (
       SELECT 1 FROM public.product_tire_specs AS spec
       WHERE spec.product_id = p_product_id
         AND (
           spec.model_name IS DISTINCT FROM p_expected_model_name
           OR spec.width_mm IS DISTINCT FROM p_expected_width_mm
           OR spec.aspect_ratio IS DISTINCT FROM p_expected_aspect_ratio
           OR spec.rim_inch IS DISTINCT FROM p_expected_rim_inch
           OR spec.load_index IS DISTINCT FROM p_expected_load_index
           OR spec.load_index_secondary IS DISTINCT FROM p_expected_load_index_secondary
           OR spec.speed_rating IS DISTINCT FROM p_expected_speed_rating
           OR spec.extra_marks IS DISTINCT FROM p_expected_extra_marks
           OR spec.manufacturer_marking IS DISTINCT FROM p_expected_manufacturer_marking
           OR spec.updated_at IS DISTINCT FROM p_expected_updated_at
           OR spec.width_mm IS NULL
           OR spec.aspect_ratio IS NULL
           OR spec.rim_inch IS NULL
         )
     ) THEN
    RAISE EXCEPTION 'specification or brand changed before verification' USING ERRCODE = 'PT409';
  END IF;
  INSERT INTO public.s42b2_catalog_tickets (product_id, actor_id, purpose)
  VALUES (p_product_id, auth.uid(), 'reverify');
  UPDATE public.product_tire_specs
  SET verification_state = 'verified'
  WHERE product_id = p_product_id
    AND business_id = v_locked_business
    AND model_name IS NOT DISTINCT FROM p_expected_model_name
    AND width_mm IS NOT DISTINCT FROM p_expected_width_mm
    AND aspect_ratio IS NOT DISTINCT FROM p_expected_aspect_ratio
    AND rim_inch IS NOT DISTINCT FROM p_expected_rim_inch
    AND load_index IS NOT DISTINCT FROM p_expected_load_index
    AND load_index_secondary IS NOT DISTINCT FROM p_expected_load_index_secondary
    AND speed_rating IS NOT DISTINCT FROM p_expected_speed_rating
    AND extra_marks IS NOT DISTINCT FROM p_expected_extra_marks
    AND manufacturer_marking IS NOT DISTINCT FROM p_expected_manufacturer_marking
    AND updated_at IS NOT DISTINCT FROM p_expected_updated_at
  RETURNING verified_at INTO v_verified;
  IF v_verified IS NULL OR EXISTS (
    SELECT 1 FROM public.s42b2_catalog_tickets WHERE product_id = p_product_id
  ) THEN
    RAISE EXCEPTION 'specification or brand changed before verification' USING ERRCODE = 'PT409';
  END IF;
  RETURN v_verified;
END;
$function$;

REVOKE ALL ON FUNCTION public.confirm_product_tire_specification_at(uuid, uuid, uuid, integer, integer, numeric, text, integer, text, boolean, boolean, boolean, text, text, timestamptz) FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.confirm_product_tire_performance_at(uuid, uuid, text, text, integer, text, text, text, text, text, integer, text, text, text, timestamptz) FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.catalog_set_product_manufacturer_at(uuid, uuid, uuid, uuid) FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.verify_product_tire_spec(uuid, uuid, text, integer, integer, numeric, integer, integer, text, text[], text, timestamptz) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.confirm_product_tire_specification_at(uuid, uuid, uuid, integer, integer, numeric, text, integer, text, boolean, boolean, boolean, text, text, timestamptz) TO authenticated;
GRANT EXECUTE ON FUNCTION public.confirm_product_tire_performance_at(uuid, uuid, text, text, integer, text, text, text, text, text, integer, text, text, text, timestamptz) TO authenticated;
GRANT EXECUTE ON FUNCTION public.catalog_set_product_manufacturer_at(uuid, uuid, uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.verify_product_tire_spec(uuid, uuid, text, integer, integer, numeric, integer, integer, text, text[], text, timestamptz) TO authenticated;

DO $p0_post$
DECLARE
  v_signature text;
  v_body text;
BEGIN
  FOREACH v_signature IN ARRAY ARRAY[
    'public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)',
    'public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamptz)',
    'public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)',
    'public.verify_product_tire_spec(uuid,uuid,text,integer,integer,numeric,integer,integer,text,text[],text,timestamptz)'
  ]
  LOOP
    v_body := pg_get_functiondef(to_regprocedure(v_signature));
    IF position('PT409' IN v_body) = 0 OR position('40001' IN v_body) > 0 THEN
      RAISE EXCEPTION 'hotfix failed: % still raises 40001 or lost PT409', v_signature;
    END IF;
  END LOOP;
  IF position('manufacturer changed before correction' IN pg_get_functiondef('public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)'::regprocedure)) = 0
     OR position('specification changed before confirmation' IN pg_get_functiondef('public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)'::regprocedure)) = 0
     OR position('specification changed before confirmation' IN pg_get_functiondef('public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamptz)'::regprocedure)) = 0
     OR position('specification or brand changed before verification' IN pg_get_functiondef('public.verify_product_tire_spec(uuid,uuid,text,integer,integer,numeric,integer,integer,text,text[],text,timestamptz)'::regprocedure)) = 0 THEN
    RAISE EXCEPTION 'hotfix failed: a conflict message changed';
  END IF;
END
$p0_post$;

COMMIT;
