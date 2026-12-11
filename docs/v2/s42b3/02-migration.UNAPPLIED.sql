-- S4.2B.3.2 additive confirmation guard. Not applied to production.
-- Authorization is decided before any product lock or protected read.
-- An unauthorized caller receives one denial, whether the target is missing,
-- present, or stale, including when it belongs to another business.
-- The installed confirmation functions are not replaced. Authenticated clients
-- lose direct execute on them. service_role keeps the installed grants and
-- does not receive execute on these wrappers.

BEGIN;

DO $s42b32_precondition$
DECLARE
  v_signature text;
  v_expected text;
  v_owner oid;
  v_legacy text := 'public.verify_product_tire_spec(uuid,uuid,text,integer,integer,numeric,integer,integer,text,text[],text,timestamptz)';
BEGIN
  SELECT proowner INTO v_owner
  FROM pg_proc
  WHERE oid = 'public.confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)'::regprocedure;

  IF v_owner IS NULL OR v_owner IS DISTINCT FROM (SELECT oid FROM pg_roles WHERE rolname = current_user) THEN
    RAISE EXCEPTION 'precondition failed: migration role does not own the installed confirmation function';
  END IF;

  FOR v_signature, v_expected IN
    SELECT signature, normalized_md5
    FROM (
      VALUES
        ('public.confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)', 'c92bb3ac664df893034aff30be05ea4d'),
        ('public.confirm_product_tire_performance(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text)', '1997f8e0c5f7701d065b7ad4cb33f575'),
        ('public.catalog_set_product_manufacturer(uuid,uuid,uuid)', '5f31cbccc674e9ebdf7c4e34f450717e')
    ) AS expected(signature, normalized_md5)
  LOOP
    IF to_regprocedure(v_signature) IS NULL
       OR md5(replace(pg_get_functiondef(v_signature::regprocedure), E'\r\n', E'\n')) IS DISTINCT FROM v_expected THEN
      RAISE EXCEPTION 'precondition failed: % fingerprint', v_signature;
    END IF;
    IF NOT EXISTS (
      SELECT 1
      FROM pg_proc
      WHERE oid = v_signature::regprocedure
        AND prosecdef
        AND proowner = v_owner
        AND 'search_path=public' = ANY (proconfig)
    ) THEN
      RAISE EXCEPTION 'precondition failed: % ownership, security definer, or search_path', v_signature;
    END IF;
    IF NOT has_function_privilege('authenticated', v_signature, 'EXECUTE')
       OR NOT has_function_privilege('service_role', v_signature, 'EXECUTE')
       OR has_function_privilege('anon', v_signature, 'EXECUTE') THEN
      RAISE EXCEPTION 'precondition failed: % privileges are not the installed set', v_signature;
    END IF;
    IF EXISTS (
      SELECT 1
      FROM pg_proc AS proc
      CROSS JOIN LATERAL aclexplode(proc.proacl) AS acl
      LEFT JOIN pg_roles AS role ON role.oid = acl.grantee
      WHERE proc.oid = v_signature::regprocedure
        AND acl.privilege_type = 'EXECUTE'
        AND COALESCE(role.rolname, 'public') NOT IN ('authenticated', 'service_role', current_user)
    ) THEN
      RAISE EXCEPTION 'precondition failed: % has an unexpected execute grantee', v_signature;
    END IF;
  END LOOP;

  IF to_regprocedure('public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)') IS NOT NULL
     OR to_regprocedure('public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamptz)') IS NOT NULL
     OR to_regprocedure('public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)') IS NOT NULL THEN
    RAISE EXCEPTION 'precondition failed: timestamp guards are already installed';
  END IF;

  IF to_regprocedure(v_legacy) IS NULL
     OR md5(replace(pg_get_functiondef(v_legacy::regprocedure), E'\r\n', E'\n')) IS DISTINCT FROM 'd9881b1a85daba2afae8b4c638e8ab92'
     OR position('specification or brand changed before verification' IN pg_get_functiondef(v_legacy::regprocedure)) = 0
     OR NOT EXISTS (
       SELECT 1 FROM pg_proc
       WHERE oid = v_legacy::regprocedure
         AND prosecdef
         AND 'search_path=public' = ANY (proconfig)
     ) THEN
    RAISE EXCEPTION 'precondition failed: legacy verification no longer compares the loaded specification';
  END IF;
END;
$s42b32_precondition$;

CREATE FUNCTION public.confirm_product_tire_specification_at(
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
    RAISE EXCEPTION 'specification changed before confirmation' USING ERRCODE = '40001';
  END IF;
  PERFORM public.confirm_product_tire_specification(
    p_business_id, p_product_id, p_tire_model_id, p_width_mm, p_aspect_ratio, p_rim_inch,
    p_construction, p_load_index, p_speed_rating, p_extra_load, p_run_flat, p_acoustic_foam,
    p_oem_homologation, p_verification_state
  );
END;
$function$;

CREATE FUNCTION public.confirm_product_tire_performance_at(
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
    RAISE EXCEPTION 'specification changed before confirmation' USING ERRCODE = '40001';
  END IF;
  PERFORM public.confirm_product_tire_performance(
    p_business_id, p_product_id, p_wet_grip_class, p_fuel_efficiency_class, p_external_noise_db,
    p_external_noise_class, p_eu_label_applicability, p_eu_label_evidence, p_utqg_traction,
    p_utqg_temperature, p_utqg_treadwear, p_utqg_applicability, p_utqg_sidewall_evidence,
    p_performance_verification_state
  );
END;
$function$;

CREATE FUNCTION public.catalog_set_product_manufacturer_at(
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
    RAISE EXCEPTION 'manufacturer changed before correction' USING ERRCODE = '40001';
  END IF;
  PERFORM public.catalog_set_product_manufacturer(p_business_id, p_product_id, p_brand_id);
END;
$function$;

REVOKE ALL ON FUNCTION public.confirm_product_tire_specification_at(uuid, uuid, uuid, integer, integer, numeric, text, integer, text, boolean, boolean, boolean, text, text, timestamptz) FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.confirm_product_tire_performance_at(uuid, uuid, text, text, integer, text, text, text, text, text, integer, text, text, text, timestamptz) FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.catalog_set_product_manufacturer_at(uuid, uuid, uuid, uuid) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.confirm_product_tire_specification_at(uuid, uuid, uuid, integer, integer, numeric, text, integer, text, boolean, boolean, boolean, text, text, timestamptz) TO authenticated;
GRANT EXECUTE ON FUNCTION public.confirm_product_tire_performance_at(uuid, uuid, text, text, integer, text, text, text, text, text, integer, text, text, text, timestamptz) TO authenticated;
GRANT EXECUTE ON FUNCTION public.catalog_set_product_manufacturer_at(uuid, uuid, uuid, uuid) TO authenticated;

REVOKE EXECUTE ON FUNCTION public.confirm_product_tire_specification(uuid, uuid, uuid, integer, integer, numeric, text, integer, text, boolean, boolean, boolean, text, text) FROM authenticated;
REVOKE EXECUTE ON FUNCTION public.confirm_product_tire_performance(uuid, uuid, text, text, integer, text, text, text, text, text, integer, text, text, text) FROM authenticated;
REVOKE EXECUTE ON FUNCTION public.catalog_set_product_manufacturer(uuid, uuid, uuid) FROM authenticated;

DO $s42b32_postcondition$
BEGIN
  IF has_function_privilege('service_role', 'public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)', 'EXECUTE')
     OR NOT has_function_privilege('authenticated', 'public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)', 'EXECUTE')
     OR NOT has_function_privilege('service_role', 'public.confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'postcondition failed: confirmation privileges';
  END IF;
END;
$s42b32_postcondition$;

COMMIT;
