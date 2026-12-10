-- Isolated proof for the canonical tire catalog. Runs after the migration.
-- Hebrew names are decoded from UTF-8 bytes so the client encoding cannot change them.

CREATE TABLE public.s42b2_results (
  check_name text PRIMARY KEY,
  ok boolean NOT NULL,
  detail text
);

CREATE FUNCTION public.s42b2_utf8(p_hex text)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT convert_from(decode(p_hex, 'hex'), 'UTF8')
$$;

GRANT INSERT, SELECT ON public.s42b2_results TO authenticated, anon, service_role;

INSERT INTO public.s42b2_results (check_name, ok, detail)
SELECT
  'products_unchanged_before_catalog_use',
  NOT EXISTS (
    SELECT id, name, barcode, brand_id, quantity, cost, price FROM public.s42b2_product_snapshot
    EXCEPT
    SELECT id, name, barcode, brand_id, quantity, cost, price FROM public.products
  )
  AND NOT EXISTS (
    SELECT id, name, barcode, brand_id, quantity, cost, price FROM public.products
    EXCEPT
    SELECT id, name, barcode, brand_id, quantity, cost, price FROM public.s42b2_product_snapshot
  ),
  NULL;

SELECT set_config('mlaiko.uid', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
SET ROLE authenticated;

DO $ordinary_actor$
BEGIN
  BEGIN
    PERFORM public.register_brand_alias(
      '11111111-1111-4111-8111-111111111111',
      'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
      'michelin'
    );
    INSERT INTO public.s42b2_results VALUES ('ordinary_actor_shared_catalog_rejected', false, 'alias accepted');
  EXCEPTION WHEN insufficient_privilege THEN
    INSERT INTO public.s42b2_results VALUES ('ordinary_actor_shared_catalog_rejected', true, SQLSTATE);
  END;
  BEGIN
    PERFORM public.register_tire_model(
      '11111111-1111-4111-8111-111111111111',
      'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
      'Pilot Sport 5'
    );
    INSERT INTO public.s42b2_results VALUES ('ordinary_actor_model_rejected', false, 'model accepted');
  EXCEPTION WHEN insufficient_privilege THEN
    INSERT INTO public.s42b2_results VALUES ('ordinary_actor_model_rejected', true, SQLSTATE);
  END;
END;
$ordinary_actor$;

RESET ROLE;
SELECT set_config('mlaiko.uid', 'abababab-abab-4aba-8aba-abababababab', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
SET ROLE authenticated;

DO $admin$
DECLARE
  v_michelin uuid := 'dddddddd-dddd-4ddd-8ddd-dddddddddddd';
  v_falken uuid := 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';
  v_continental uuid := '14141414-1414-4141-8141-141414141414';
  v_business uuid := '11111111-1111-4111-8111-111111111111';
  v_michelin_he text := public.s42b2_utf8('d79ed799d7a9d79cd79f');
  v_continental_he text := public.s42b2_utf8('d7a7d795d7a0d798d799d7a0d7a0d798d79c');
  v_falken_he text := public.s42b2_utf8('d7a4d790d79cd7a7d79f');
  v_model uuid;
  v_other_model uuid;
  v_sport4 uuid;
BEGIN
  IF public.register_brand_alias(v_business, v_michelin, 'michelin') IS DISTINCT FROM v_michelin
     OR public.register_brand_alias(v_business, v_michelin, 'Michelin') IS DISTINCT FROM v_michelin THEN
    RAISE EXCEPTION 'same manufacturer spelling did not resolve once';
  END IF;
  BEGIN
    PERFORM public.register_brand_alias(v_business, v_falken, 'MICHELIN');
    RAISE EXCEPTION 'ambiguous alias was accepted';
  EXCEPTION WHEN unique_violation THEN
    NULL;
  END;
  PERFORM public.register_brand_alias(v_business, v_michelin, v_michelin_he);
  BEGIN
    PERFORM public.register_brand_alias(v_business, v_falken, v_michelin_he);
    RAISE EXCEPTION 'hebrew alias became ambiguous';
  EXCEPTION WHEN unique_violation THEN
    NULL;
  END;
  IF public.resolve_manufacturer('Michelin') IS DISTINCT FROM v_michelin
     OR public.resolve_manufacturer(v_michelin_he) IS DISTINCT FROM v_michelin THEN
    RAISE EXCEPTION 'michelin aliases did not resolve to one manufacturer';
  END IF;
  PERFORM public.register_brand_alias(v_business, v_continental, v_continental_he);
  PERFORM public.register_brand_alias(v_business, v_falken, v_falken_he);
  IF public.resolve_manufacturer(v_continental_he) IS DISTINCT FROM v_continental
     OR public.resolve_manufacturer(v_falken_he) IS DISTINCT FROM v_falken THEN
    RAISE EXCEPTION 'continental or falken alias missed its manufacturer';
  END IF;
  BEGIN
    PERFORM public.resolve_manufacturer('Conti');
    RAISE EXCEPTION 'ambiguous manufacturer name was resolved';
  EXCEPTION WHEN unique_violation THEN
    NULL;
  END;

  v_model := public.register_tire_model(v_business, v_michelin, 'Pilot Sport 5');
  IF public.register_tire_model(v_business, v_michelin, 'pilot sport 5') IS DISTINCT FROM v_model THEN
    RAISE EXCEPTION 'duplicate model was created for one manufacturer';
  END IF;
  v_other_model := public.register_tire_model(v_business, v_falken, 'Pilot Sport 5');
  IF v_other_model = v_model THEN
    RAISE EXCEPTION 'manufacturers lost their separate models';
  END IF;
  PERFORM public.register_tire_model_alias(v_business, v_model, 'PS5');
  PERFORM public.register_tire_model_alias(v_business, v_other_model, 'PS5');
  PERFORM public.register_tire_model(v_business, v_michelin, 'Pilot Sport 4');
  SELECT id INTO v_sport4
  FROM public.tire_models
  WHERE brand_id = v_michelin AND model_name = 'Pilot Sport 4';
  BEGIN
    PERFORM public.register_tire_model_alias(v_business, v_sport4, 'PS5');
    RAISE EXCEPTION 'model alias became ambiguous';
  EXCEPTION WHEN unique_violation THEN
    NULL;
  END;
  BEGIN
    PERFORM public.register_tire_model_alias(v_business, v_sport4, 'Pilot Sport 5');
    RAISE EXCEPTION 'model alias matched another canonical model';
  EXCEPTION WHEN unique_violation THEN
    NULL;
  END;
  BEGIN
    PERFORM public.register_tire_model(v_business, v_michelin, 'PS5');
    RAISE EXCEPTION 'canonical model matched an existing alias';
  EXCEPTION WHEN unique_violation THEN
    NULL;
  END;
  BEGIN
    PERFORM public.register_brand_alias(v_business, v_michelin, 'Falken');
    RAISE EXCEPTION 'alias matched another canonical manufacturer';
  EXCEPTION WHEN unique_violation THEN
    NULL;
  END;
  PERFORM public.register_brand_alias(v_business, v_michelin, 'Roadhawk');
  IF public.catalog_identity_conflicts()->'manufacturer_names' = '[]'::jsonb THEN
    RAISE EXCEPTION 'existing ambiguous manufacturer names were not reported';
  END IF;

  INSERT INTO public.s42b2_results (check_name, ok, detail)
  VALUES ('platform_admin_catalog_registration', true, NULL);
EXCEPTION WHEN OTHERS THEN
  INSERT INTO public.s42b2_results (check_name, ok, detail)
  VALUES ('platform_admin_catalog_registration', false, SQLSTATE || ' ' || SQLERRM);
END;
$admin$;

RESET ROLE;
SELECT set_config('mlaiko.uid', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
SET ROLE authenticated;

DO $member$
DECLARE
  v_michelin uuid := 'dddddddd-dddd-4ddd-8ddd-dddddddddddd';
  v_business uuid := '11111111-1111-4111-8111-111111111111';
  v_product uuid := '15151515-1515-4151-8151-151515151515';
  v_plain uuid := '16161616-1616-4161-8161-161616161616';
  v_user uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  v_other_model uuid;
  v_verified_at timestamptz;
BEGIN
  SELECT id INTO v_other_model
  FROM public.tire_models
  WHERE brand_id = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee'
    AND model_name = 'Pilot Sport 5';

  INSERT INTO public.product_tire_specs (
    product_id, business_id, width_mm, aspect_ratio, rim_inch,
    construction, load_index, speed_rating
  ) VALUES (
    v_product, v_business, 205, 55, 16.0, 'R', 98, 'Y'
  );

  UPDATE public.product_tire_specs
  SET verification_state = 'partial'
  WHERE product_id = v_product;

  BEGIN
    INSERT INTO public.product_tire_specs (product_id, business_id)
    VALUES (v_product, v_business);
    RAISE EXCEPTION 'duplicate specification was accepted';
  EXCEPTION WHEN unique_violation THEN
    NULL;
  END;

  UPDATE public.product_tire_specs
  SET width_mm = 206,
      verification_state = 'unverified'
  WHERE product_id = v_product;

  UPDATE public.product_tire_specs
  SET width_mm = 205,
      rim_inch = 17.5,
      verification_state = 'verified'
  WHERE product_id = v_product;

  SELECT verified_at INTO v_verified_at
  FROM public.product_tire_specs
  WHERE product_id = v_product;
  BEGIN
    UPDATE public.product_tire_specs
    SET verified_by = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
        verified_at = '2000-01-01 00:00:00+00'
    WHERE product_id = v_product;
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  IF EXISTS (
    SELECT 1 FROM public.product_tire_specs
    WHERE product_id = v_product
      AND (verified_by IS DISTINCT FROM v_user OR verified_at IS DISTINCT FROM v_verified_at)
  ) THEN
    RAISE EXCEPTION 'unrelated update changed verification attribution';
  END IF;

  BEGIN
    UPDATE public.product_tire_specs
    SET width_mm = 210
    WHERE product_id = v_product;
    RAISE EXCEPTION 'verified technical data changed without confirmation';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;

  BEGIN
    INSERT INTO public.product_tire_specs (
      product_id, business_id, verification_state
    ) VALUES (
      v_plain, v_business, 'verified'
    );
    RAISE EXCEPTION 'empty specification was verified';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;

  BEGIN
    UPDATE public.product_tire_specs
    SET tire_model_id = v_other_model
    WHERE product_id = v_product;
    RAISE EXCEPTION 'conflicting model was assigned';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;

  BEGIN
    UPDATE public.product_tire_specs
    SET speed_rating = '98Y'
    WHERE product_id = v_product;
    RAISE EXCEPTION 'combined load and speed was stored in one column';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;

  BEGIN
    UPDATE public.product_tire_specs
    SET verification_state = 'verified',
        verification_provenance = 'parsed_name',
        verified_by = v_user,
        verified_at = clock_timestamp()
    WHERE product_id = v_product;
    RAISE EXCEPTION 'parsed name became verified';
  EXCEPTION WHEN insufficient_privilege OR check_violation THEN
    NULL;
  END;

  BEGIN
    INSERT INTO public.product_tire_specs (product_id, business_id, tire_model_id)
    VALUES (
      v_plain,
      v_business,
      (SELECT id FROM public.tire_models WHERE brand_id = v_michelin AND model_name = 'Pilot Sport 5')
    );
    RAISE EXCEPTION 'model was assigned without a manufacturer';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;

  BEGIN
    INSERT INTO public.brand_aliases (brand_id, alias_name)
    VALUES (v_michelin, 'Another');
    RAISE EXCEPTION 'direct manufacturer alias write was accepted';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  INSERT INTO public.s42b2_results (check_name, ok, detail)
  VALUES ('member_catalog_writes', true, NULL);
EXCEPTION WHEN OTHERS THEN
  INSERT INTO public.s42b2_results (check_name, ok, detail)
  VALUES ('member_catalog_writes', false, SQLSTATE || ' ' || SQLERRM);
END;
$member$;

RESET ROLE;

SELECT set_config('mlaiko.uid', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
SET ROLE authenticated;

DO $cross$
BEGIN
  IF EXISTS (
    SELECT 1 FROM public.product_tire_specs
    WHERE product_id = '15151515-1515-4151-8151-151515151515'
  ) THEN
    INSERT INTO public.s42b2_results VALUES ('cross_business_read_rejected', false, 'row was visible');
  ELSE
    INSERT INTO public.s42b2_results VALUES ('cross_business_read_rejected', true, NULL);
  END IF;
  BEGIN
    INSERT INTO public.product_tire_specs (product_id, business_id)
    VALUES (
      '15151515-1515-4151-8151-151515151515',
      '11111111-1111-4111-8111-111111111111'
    );
    INSERT INTO public.s42b2_results VALUES ('cross_business_rejected', false, 'insert succeeded');
  EXCEPTION WHEN insufficient_privilege OR check_violation THEN
    INSERT INTO public.s42b2_results VALUES ('cross_business_rejected', true, SQLSTATE);
  END;
END;
$cross$;

RESET ROLE;

SELECT set_config('mlaiko.uid', 'cccccccc-cccc-4ccc-8ccc-cccccccccccc', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
SET ROLE authenticated;

DO $outsider$
DECLARE
  v_updated integer;
BEGIN
  BEGIN
    UPDATE public.product_tire_specs
    SET verification_state = 'verified',
        verification_provenance = 'authorized_user',
        verified_by = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
        verified_at = clock_timestamp()
    WHERE product_id = '15151515-1515-4151-8151-151515151515';
    GET DIAGNOSTICS v_updated = ROW_COUNT;
    INSERT INTO public.s42b2_results VALUES (
      'outsider_verification_rejected',
      v_updated = 0,
      'updated ' || v_updated::text
    );
  EXCEPTION WHEN insufficient_privilege THEN
    INSERT INTO public.s42b2_results VALUES ('outsider_verification_rejected', true, SQLSTATE);
  END;
END;
$outsider$;

RESET ROLE;

SELECT set_config('mlaiko.uid', NULL, false);
SELECT set_config('mlaiko.role', 'anon', false);
SET ROLE anon;

DO $anon$
BEGIN
  BEGIN
    INSERT INTO public.product_tire_specs (product_id, business_id)
    VALUES (
      '17171717-1717-4171-8171-171717171717',
      '22222222-2222-4222-8222-222222222222'
    );
    INSERT INTO public.s42b2_results VALUES ('anon_write_rejected', false, 'insert succeeded');
  EXCEPTION WHEN insufficient_privilege THEN
    INSERT INTO public.s42b2_results VALUES ('anon_write_rejected', true, SQLSTATE);
  END;
END;
$anon$;

RESET ROLE;
REVOKE INSERT ON public.s42b2_results FROM anon;

SELECT set_config('mlaiko.role', 'service_role', false);
SELECT set_config('mlaiko.uid', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);

SET ROLE service_role;

DO $service$
DECLARE
  v_before timestamptz;
BEGIN
  SELECT verified_at INTO v_before
  FROM public.product_tire_specs
  WHERE product_id = '15151515-1515-4151-8151-151515151515';
  BEGIN
    UPDATE public.product_tire_specs
    SET verified_by = NULL,
        verified_at = '1999-01-01 00:00:00+00'
    WHERE product_id = '15151515-1515-4151-8151-151515151515';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  INSERT INTO public.s42b2_results
  SELECT 'service_verification_attribution_preserved',
    verified_by = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
    AND verified_at = v_before,
    verified_at::text
  FROM public.product_tire_specs
  WHERE product_id = '15151515-1515-4151-8151-151515151515';
  BEGIN
    INSERT INTO public.brands (id, name, tier)
    VALUES ('19191919-1919-4191-8191-191919191919', 'roadhawk', 'C');
    INSERT INTO public.s42b2_results VALUES ('canonical_name_after_alias_rejected', false, 'brand created');
  EXCEPTION WHEN unique_violation THEN
    INSERT INTO public.s42b2_results VALUES ('canonical_name_after_alias_rejected', true, SQLSTATE);
  END;
  BEGIN
    UPDATE public.tire_models
    SET brand_id = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee'
    WHERE brand_id = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd'
      AND model_name = 'Pilot Sport 5';
    INSERT INTO public.s42b2_results VALUES ('model_manufacturer_change_rejected', false, 'brand changed');
  EXCEPTION WHEN check_violation OR insufficient_privilege THEN
    INSERT INTO public.s42b2_results VALUES ('model_manufacturer_change_rejected', true, SQLSTATE);
  END;
  BEGIN
    DELETE FROM public.product_tire_spec_events;
    INSERT INTO public.s42b2_results VALUES ('audit_delete_rejected', false, 'delete succeeded');
  EXCEPTION WHEN insufficient_privilege THEN
    INSERT INTO public.s42b2_results VALUES ('audit_delete_rejected', true, SQLSTATE);
  END;
  BEGIN
    TRUNCATE public.product_tire_spec_events;
    INSERT INTO public.s42b2_results VALUES ('audit_truncate_rejected', false, 'truncate succeeded');
  EXCEPTION WHEN insufficient_privilege THEN
    INSERT INTO public.s42b2_results VALUES ('audit_truncate_rejected', true, SQLSTATE);
  END;
END;
$service$;

RESET ROLE;
SELECT set_config('mlaiko.role', 'authenticated', false);
SELECT set_config('mlaiko.uid', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);
SET ROLE authenticated;

DO $audit_member$
BEGIN
  BEGIN
    UPDATE public.product_tire_spec_events SET action = 'INSERT';
    INSERT INTO public.s42b2_results VALUES ('audit_update_rejected', false, 'update succeeded');
  EXCEPTION WHEN insufficient_privilege THEN
    INSERT INTO public.s42b2_results VALUES ('audit_update_rejected', true, SQLSTATE);
  END;
  BEGIN
    TRUNCATE public.product_tire_specs;
    INSERT INTO public.s42b2_results VALUES ('spec_truncate_rejected', false, 'truncate succeeded');
  EXCEPTION WHEN insufficient_privilege THEN
    INSERT INTO public.s42b2_results VALUES ('spec_truncate_rejected', true, SQLSTATE);
  END;
END;
$audit_member$;

RESET ROLE;

SELECT set_config('mlaiko.role', 'authenticated', false);

CREATE OR REPLACE FUNCTION public.can_business_write(p_business_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT false
$$;

SELECT set_config('mlaiko.uid', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);
SET ROLE authenticated;

DO $billing$
BEGIN
  BEGIN
    INSERT INTO public.product_tire_specs (product_id, business_id, width_mm)
    VALUES (
      '16161616-1616-4161-8161-161616161616',
      '11111111-1111-4111-8111-111111111111',
      205
    );
    INSERT INTO public.s42b2_results VALUES ('billing_gate_rejected', false, 'insert succeeded');
  EXCEPTION WHEN insufficient_privilege THEN
    INSERT INTO public.s42b2_results VALUES ('billing_gate_rejected', true, SQLSTATE);
  END;
END;
$billing$;

RESET ROLE;

CREATE OR REPLACE FUNCTION public.can_business_write(p_business_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT true
$$;

INSERT INTO public.s42b2_results (check_name, ok, detail)
SELECT 'specification_shape',
  width_mm = 205
  AND aspect_ratio = 55
  AND rim_inch = 17.5
  AND construction = 'R'
  AND load_index = 98
  AND speed_rating = 'Y'
  AND tire_model_id IS NULL
  AND extra_load IS NULL
  AND run_flat IS NULL
  AND acoustic_foam IS NULL
  AND oem_homologation IS NULL
  AND verification_state = 'verified'
  AND verification_provenance = 'authorized_user'
  AND verified_by = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
  AND public.catalog_format_load_speed(load_index, speed_rating) = '98Y'
  AND public.catalog_format_manufacturer_model('Michelin', 'Pilot Sport 5') = 'Michelin Pilot Sport 5',
  verification_state || '/' || COALESCE(speed_rating, '')
FROM public.product_tire_specs
WHERE product_id = '15151515-1515-4151-8151-151515151515';

INSERT INTO public.s42b2_results (check_name, ok, detail)
SELECT 'verification_was_invalidated',
  EXISTS (
    SELECT 1
    FROM public.product_tire_spec_events
    WHERE product_id = '15151515-1515-4151-8151-151515151515'
      AND action = 'UPDATE'
      AND new_row->>'verification_state' = 'unverified'
      AND new_row->>'width_mm' = '206'
      AND new_row->>'verified_by' IS NULL
  ),
  NULL;

INSERT INTO public.s42b2_results (check_name, ok, detail)
SELECT 'audit_records_actor',
  EXISTS (
    SELECT 1
    FROM public.product_tire_spec_events
    WHERE product_id = '15151515-1515-4151-8151-151515151515'
      AND action = 'INSERT'
      AND actor_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
  ),
  NULL;

INSERT INTO public.s42b2_results (check_name, ok, detail)
SELECT 'one_normalized_alias_owner',
  (
    SELECT count(*) FROM public.brand_aliases
    WHERE normalized_alias = public.catalog_normalize_name('Michelin')
  ) = 1
  AND (
    SELECT count(*) FROM public.tire_models
    WHERE brand_id = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd'
      AND normalized_name = public.catalog_normalize_name('Pilot Sport 5')
  ) = 1,
  NULL;

INSERT INTO public.s42b2_results (check_name, ok, detail)
SELECT 'plain_product_has_no_spec',
  NOT EXISTS (
    SELECT 1 FROM public.product_tire_specs
    WHERE product_id = '16161616-1616-4161-8161-161616161616'
  ),
  NULL;

SELECT set_config('mlaiko.uid', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
SET ROLE authenticated;

DO $manufacturer$
DECLARE
  v_product uuid := '15151515-1515-4151-8151-151515151515';
  v_business uuid := '11111111-1111-4111-8111-111111111111';
  v_michelin uuid := 'dddddddd-dddd-4ddd-8ddd-dddddddddddd';
  v_falken uuid := 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';
  v_model uuid;
BEGIN
  SELECT id INTO v_model
  FROM public.tire_models
  WHERE brand_id = v_michelin AND model_name = 'Pilot Sport 5';
  PERFORM public.confirm_product_tire_specification(
    v_business, v_product, v_model, 205, 55, 17.5, 'R', 98, 'Y',
    NULL, NULL, NULL, NULL, 'verified'
  );
  BEGIN
    UPDATE public.products SET brand_id = v_falken WHERE id = v_product;
    RAISE EXCEPTION 'verified manufacturer change was accepted';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;
  IF (SELECT brand_id FROM public.products WHERE id = v_product) IS DISTINCT FROM v_michelin
     OR (SELECT verification_state FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'verified'
     OR (SELECT tire_model_id FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM v_model THEN
    RAISE EXCEPTION 'conflicting manufacturer change altered verified data';
  END IF;
  PERFORM public.confirm_product_tire_specification(
    v_business, v_product, NULL, 205, 55, 17.5, 'R', 98, 'Y',
    NULL, NULL, NULL, NULL, 'verified'
  );
  PERFORM public.catalog_set_product_manufacturer(v_business, v_product, v_falken);
  IF (SELECT brand_id FROM public.products WHERE id = v_product) IS DISTINCT FROM v_falken
     OR (SELECT verification_state FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'unverified' THEN
    RAISE EXCEPTION 'explicit manufacturer correction did not invalidate verification';
  END IF;
  PERFORM public.catalog_set_product_manufacturer(v_business, v_product, v_michelin);
  UPDATE public.products SET quantity = 8, price = price WHERE id = v_product;
  INSERT INTO public.inventory_actions (id, product_id, business_id, action_type, quantity_changed)
  VALUES ('1b1b1b1b-1b1b-41b1-81b1-1b1b1b1b1b1b', v_product, v_business, 'add', 1);
  INSERT INTO public.sale_lines (id, product_id, business_id, line_total)
  VALUES ('1c1c1c1c-1c1c-41c1-81c1-1c1c1c1c1c1c', v_product, v_business, 10.00);
  DELETE FROM public.sale_lines WHERE id = '1c1c1c1c-1c1c-41c1-81c1-1c1c1c1c1c1c';
  DELETE FROM public.inventory_actions WHERE id = '1b1b1b1b-1b1b-41b1-81b1-1b1b1b1b1b1b';
  UPDATE public.products SET quantity = 7 WHERE id = v_product;
  UPDATE public.product_tire_specs
  SET verification_state = 'verified'
  WHERE product_id = v_product;
  INSERT INTO public.s42b2_results VALUES ('manufacturer_and_operations', true, NULL);
EXCEPTION WHEN OTHERS THEN
  INSERT INTO public.s42b2_results VALUES ('manufacturer_and_operations', false, SQLSTATE || ' ' || SQLERRM);
END;
$manufacturer$;

RESET ROLE;

INSERT INTO public.user_businesses (user_id, business_id)
VALUES (
  'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
  '11111111-1111-4111-8111-111111111111'
)
ON CONFLICT DO NOTHING;

DO $lifecycle$
DECLARE
  v_product uuid := '15151515-1515-4151-8151-151515151515';
  v_business uuid := '11111111-1111-4111-8111-111111111111';
  v_michelin uuid := 'dddddddd-dddd-4ddd-8ddd-dddddddddddd';
  v_falken uuid := 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';
  v_user_a uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  v_user_b uuid := 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  v_model uuid;
  v_width integer;
  v_aspect integer;
  v_rim numeric;
  v_construction text;
  v_load integer;
  v_speed text;
  v_verified_by uuid;
  v_verified_at timestamptz;
  v_events integer;
BEGIN
  SELECT tire_model_id, width_mm, aspect_ratio, rim_inch, construction,
         load_index, speed_rating, verified_by, verified_at
    INTO v_model, v_width, v_aspect, v_rim, v_construction,
         v_load, v_speed, v_verified_by, v_verified_at
  FROM public.product_tire_specs
  WHERE product_id = v_product;

  PERFORM set_config('mlaiko.uid', v_user_b::text, false);
  PERFORM set_config('mlaiko.role', 'authenticated', false);
  SET ROLE authenticated;
  UPDATE public.product_tire_specs
  SET width_mm = width_mm
  WHERE product_id = v_product;
  RESET ROLE;
  IF (SELECT verified_by FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM v_verified_by
     OR (SELECT verified_at FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM v_verified_at
     OR EXISTS (SELECT 1 FROM public.s42b2_catalog_tickets) THEN
    RAISE EXCEPTION 'ordinary update changed verification attribution';
  END IF;
  INSERT INTO public.s42b2_results VALUES ('ordinary_update_preserves_attribution', true, NULL);

  PERFORM set_config('mlaiko.uid', v_user_b::text, false);
  SET ROLE authenticated;
  BEGIN
    PERFORM public.confirm_product_tire_specification(
      v_business, v_product, v_model, v_width, v_aspect, v_rim, v_construction,
      v_load, v_speed, NULL, NULL, NULL, NULL, 'verified'
    );
    RAISE EXCEPTION 'ordinary member confirmed a specification';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  RESET ROLE;
  INSERT INTO public.user_roles (user_id, role) VALUES (v_user_b, 'admin');
  INSERT INTO public.s42b2_results VALUES ('ordinary_member_cannot_verify', true, NULL);
  PERFORM set_config('mlaiko.uid', v_user_b::text, false);
  SET ROLE authenticated;
  PERFORM public.confirm_product_tire_specification(
    v_business, v_product, v_model, v_width, v_aspect, v_rim, v_construction,
    v_load, v_speed, NULL, NULL, NULL, NULL, 'verified'
  );
  RESET ROLE;
  IF (SELECT verified_by FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM v_user_b
     OR (SELECT verified_at FROM public.product_tire_specs WHERE product_id = v_product) < v_verified_at
     OR (SELECT verification_state FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'verified'
     OR EXISTS (SELECT 1 FROM public.s42b2_catalog_tickets) THEN
    RAISE EXCEPTION 'explicit reconfirmation did not record the current actor';
  END IF;
  INSERT INTO public.s42b2_results VALUES ('explicit_reconfirmation_records_new_actor', true, NULL);

  SELECT count(*) INTO v_events
  FROM public.product_tire_spec_events
  WHERE product_id = v_product;
  PERFORM set_config('mlaiko.uid', v_user_a::text, false);
  SET ROLE authenticated;
  PERFORM public.catalog_set_product_manufacturer(v_business, v_product, v_michelin);
  PERFORM public.catalog_set_product_manufacturer(v_business, v_product, v_michelin);
  PERFORM public.catalog_set_product_manufacturer(v_business, v_product, v_michelin);
  RESET ROLE;
  IF (SELECT brand_id FROM public.products WHERE id = v_product) IS DISTINCT FROM v_michelin
     OR (SELECT verification_state FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'verified'
     OR (SELECT verified_by FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM v_user_b
     OR (SELECT count(*) FROM public.product_tire_spec_events WHERE product_id = v_product) IS DISTINCT FROM v_events
     OR EXISTS (SELECT 1 FROM public.s42b2_catalog_tickets) THEN
    RAISE EXCEPTION 'same-manufacturer correction was not a no-op';
  END IF;
  INSERT INTO public.s42b2_results VALUES ('same_manufacturer_correction_is_noop', true, NULL);

  PERFORM set_config('mlaiko.uid', v_user_b::text, false);
  SET ROLE authenticated;
  BEGIN
    PERFORM public.confirm_product_tire_specification(
      v_business, v_product, v_model, v_width, v_aspect, v_rim, v_construction,
      v_load, '98Y', NULL, NULL, NULL, NULL, 'verified'
    );
    RAISE EXCEPTION 'invalid confirmation was accepted';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;
  RESET ROLE;
  IF EXISTS (SELECT 1 FROM public.s42b2_catalog_tickets)
     OR (SELECT verified_by FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM v_user_b
     OR (SELECT verification_state FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'verified' THEN
    RAISE EXCEPTION 'failed confirmation left a ticket or changed attribution';
  END IF;

  PERFORM set_config('mlaiko.uid', v_user_a::text, false);
  SET ROLE authenticated;
  BEGIN
    UPDATE public.products SET brand_id = v_falken WHERE id = v_product;
    RAISE EXCEPTION 'direct manufacturer change reused an earlier authorization';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;
  RESET ROLE;
  IF (SELECT brand_id FROM public.products WHERE id = v_product) IS DISTINCT FROM v_michelin
     OR EXISTS (SELECT 1 FROM public.s42b2_catalog_tickets) THEN
    RAISE EXCEPTION 'direct manufacturer change altered the product';
  END IF;
  INSERT INTO public.s42b2_results VALUES ('direct_manufacturer_change_not_reused', true, NULL);

  PERFORM set_config('mlaiko.uid', v_user_a::text, false);
  SET ROLE authenticated;
  SELECT id INTO v_model
  FROM public.tire_models
  WHERE brand_id = v_michelin AND model_name = 'Pilot Sport 5';
  PERFORM public.confirm_product_tire_specification(
    v_business, v_product, v_model, v_width, v_aspect, v_rim, v_construction,
    v_load, v_speed, NULL, NULL, NULL, NULL, 'verified'
  );
  BEGIN
    PERFORM public.catalog_set_product_manufacturer(v_business, v_product, v_falken);
    RAISE EXCEPTION 'conflicting manufacturer correction was accepted';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;
  RESET ROLE;
  IF EXISTS (SELECT 1 FROM public.s42b2_catalog_tickets)
     OR (SELECT brand_id FROM public.products WHERE id = v_product) IS DISTINCT FROM v_michelin
     OR (SELECT verification_state FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'verified' THEN
    RAISE EXCEPTION 'failed manufacturer correction left a ticket';
  END IF;
  INSERT INTO public.s42b2_results VALUES ('no_residual_tickets', true, NULL);

  PERFORM set_config('mlaiko.uid', v_user_a::text, false);
  SET ROLE authenticated;
  PERFORM public.confirm_product_tire_specification(
    v_business, v_product, NULL, v_width, v_aspect, v_rim, v_construction,
    v_load, v_speed, NULL, NULL, NULL, NULL, 'verified'
  );
  PERFORM public.catalog_set_product_manufacturer(v_business, v_product, v_falken);
  RESET ROLE;
  IF NOT EXISTS (
    SELECT 1
    FROM public.product_tire_spec_events
    WHERE product_id = v_product
      AND previous_brand_id = v_michelin
      AND new_brand_id = v_falken
      AND new_row->>'verification_state' = 'unverified'
  ) OR EXISTS (SELECT 1 FROM public.s42b2_catalog_tickets)
    OR (SELECT brand_id FROM public.products WHERE id = v_product) IS DISTINCT FROM v_falken
    OR (SELECT verification_state FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'unverified' THEN
    RAISE EXCEPTION 'manufacturer correction audit is missing';
  END IF;
  INSERT INTO public.s42b2_results VALUES ('manufacturer_correction_audit', true, NULL);

  PERFORM set_config('mlaiko.uid', v_user_a::text, false);
  SET ROLE authenticated;
  PERFORM public.catalog_set_product_manufacturer(v_business, v_product, v_michelin);
  UPDATE public.product_tire_specs
  SET verification_state = 'verified'
  WHERE product_id = v_product;
  RESET ROLE;
EXCEPTION WHEN OTHERS THEN
  RESET ROLE;
  INSERT INTO public.s42b2_results
  SELECT missing.name, false, SQLSTATE || ' ' || SQLERRM
  FROM (
    VALUES
      ('ordinary_update_preserves_attribution'),
      ('ordinary_member_cannot_verify'),
      ('explicit_reconfirmation_records_new_actor'),
      ('same_manufacturer_correction_is_noop'),
      ('direct_manufacturer_change_not_reused'),
      ('no_residual_tickets'),
      ('manufacturer_correction_audit')
  ) AS missing(name)
  WHERE NOT EXISTS (
    SELECT 1 FROM public.s42b2_results AS existing
    WHERE existing.check_name = missing.name
  );
END;
$lifecycle$;

DO $performance$
DECLARE
  v_product uuid := '15151515-1515-4151-8151-151515151515';
  v_plain uuid := '16161616-1616-4161-8161-161616161616';
  v_other uuid := '17171717-1717-4171-8171-171717171717';
  v_business uuid := '11111111-1111-4111-8111-111111111111';
  v_michelin uuid := 'dddddddd-dddd-4ddd-8ddd-dddddddddddd';
  v_falken uuid := 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';
  v_user_a uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  v_user_b uuid := 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  v_outsider uuid := 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
  v_width integer;
  v_aspect integer;
  v_rim numeric;
  v_construction text;
  v_load integer;
  v_speed text;
  v_technical_by uuid;
  v_technical_at timestamptz;
  v_performance_by uuid;
  v_performance_at timestamptz;
BEGIN
  SELECT width_mm, aspect_ratio, rim_inch, construction, load_index, speed_rating,
         verified_by, verified_at
    INTO v_width, v_aspect, v_rim, v_construction, v_load, v_speed,
         v_technical_by, v_technical_at
  FROM public.product_tire_specs
  WHERE product_id = v_product;

  IF v_technical_by IS NULL
     OR EXISTS (
       SELECT 1 FROM public.product_tire_specs
       WHERE product_id = v_product
         AND (wet_grip_class IS NOT NULL OR fuel_efficiency_class IS NOT NULL
              OR external_noise_db IS NOT NULL OR external_noise_class IS NOT NULL
              OR utqg_traction IS NOT NULL OR utqg_temperature IS NOT NULL
              OR utqg_treadwear IS NOT NULL
              OR performance_verification_state IS DISTINCT FROM 'unverified')
     )
     OR NOT EXISTS (
       SELECT 1 FROM public.catalog_products_missing_performance
       WHERE product_id = v_product
     )
     OR EXISTS (
       SELECT 1 FROM public.catalog_products_missing_performance
       WHERE product_id = v_plain
     ) THEN
    RAISE EXCEPTION 'null performance metadata was not accepted';
  END IF;
  INSERT INTO public.s42b2_results VALUES ('performance_null_allowed', true, NULL);

  PERFORM set_config('mlaiko.uid', v_user_a::text, false);
  PERFORM set_config('mlaiko.role', 'authenticated', false);
  SET ROLE authenticated;
  BEGIN
    UPDATE public.product_tire_specs SET wet_grip_class = 'F' WHERE product_id = v_product;
    RAISE EXCEPTION 'invalid wet grip was accepted';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  BEGIN
    UPDATE public.product_tire_specs SET external_noise_db = 0 WHERE product_id = v_product;
    RAISE EXCEPTION 'zero noise was accepted';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  BEGIN
    UPDATE public.product_tire_specs SET utqg_treadwear = 0 WHERE product_id = v_product;
    RAISE EXCEPTION 'zero treadwear was accepted';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  BEGIN
    UPDATE public.product_tire_specs SET utqg_traction = 'D' WHERE product_id = v_product;
    RAISE EXCEPTION 'invalid UTQG traction was accepted';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  BEGIN
    UPDATE public.product_tire_specs
    SET wet_grip_class = 'A',
        eu_label_applicability = 'applicable',
        eu_label_evidence = 'label',
        performance_verification_state = 'verified'
    WHERE product_id = v_product;
    RAISE EXCEPTION 'partial ratings were marked fully verified';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  RESET ROLE;
  IF EXISTS (SELECT 1 FROM public.s42b2_catalog_tickets)
     OR (SELECT wet_grip_class FROM public.product_tire_specs WHERE product_id = v_product) IS NOT NULL THEN
    RAISE EXCEPTION 'invalid performance write was stored';
  END IF;
  INSERT INTO public.s42b2_results VALUES ('performance_invalid_rejected', true, NULL);

  PERFORM set_config('mlaiko.uid', v_user_a::text, false);
  SET ROLE authenticated;
  UPDATE public.product_tire_specs
  SET wet_grip_class = 'A',
      eu_label_applicability = 'applicable',
      eu_label_evidence = 'label',
      performance_verification_state = 'partial'
  WHERE product_id = v_product;
  RESET ROLE;
  IF (SELECT verified_by FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM v_technical_by
     OR (SELECT verified_at FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM v_technical_at
     OR (SELECT performance_verification_state FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'partial'
     OR (SELECT performance_verified_by FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM v_user_a
     OR (SELECT fuel_efficiency_class FROM public.product_tire_specs WHERE product_id = v_product) IS NOT NULL
     OR NOT EXISTS (
       SELECT 1 FROM public.product_tire_spec_events
       WHERE product_id = v_product AND new_row->>'wet_grip_class' = 'A'
     ) THEN
    RAISE EXCEPTION 'partial performance changed technical verification';
  END IF;
  INSERT INTO public.s42b2_results VALUES ('performance_partial_independent', true, NULL);
  INSERT INTO public.s42b2_results VALUES ('performance_audit_recorded', true, NULL);

  PERFORM set_config('mlaiko.uid', v_user_a::text, false);
  SET ROLE authenticated;
  PERFORM public.confirm_product_tire_performance(
    v_business, v_product,
    'A', 'C', 71, 'B', 'applicable', 'label',
    'AA', 'A', 400, 'applicable', 'sidewall',
    'verified'
  );
  RESET ROLE;
  SELECT performance_verified_by, performance_verified_at
    INTO v_performance_by, v_performance_at
  FROM public.product_tire_specs
  WHERE product_id = v_product;
  IF v_performance_by IS DISTINCT FROM v_user_a
     OR v_performance_at IS NULL
     OR (SELECT verified_by FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM v_technical_by
     OR (SELECT verified_at FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM v_technical_at
     OR EXISTS (SELECT 1 FROM public.catalog_products_missing_performance WHERE product_id = v_product)
     OR EXISTS (SELECT 1 FROM public.catalog_products_missing_performance WHERE product_id = v_plain)
     OR EXISTS (SELECT 1 FROM public.s42b2_catalog_tickets) THEN
    RAISE EXCEPTION 'complete performance verification was not independent';
  END IF;
  IF (SELECT eu_label_evidence FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'label'
     OR (SELECT utqg_sidewall_evidence FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'sidewall' THEN
    RAISE EXCEPTION 'EU label evidence and UTQG sidewall evidence were not both stored';
  END IF;
  INSERT INTO public.s42b2_results VALUES ('performance_verified_complete', true, NULL);
  INSERT INTO public.s42b2_results VALUES ('performance_evidence_coexists', true, NULL);

  PERFORM set_config('mlaiko.uid', v_user_a::text, false);
  SET ROLE authenticated;
  BEGIN
    UPDATE public.product_tire_specs
    SET performance_verified_by = v_outsider,
        performance_verified_at = '2000-01-01'
    WHERE product_id = v_product;
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  INSERT INTO public.inventory_actions (id, product_id, business_id, action_type, quantity_changed)
  VALUES ('2d2d2d2d-2d2d-42d2-82d2-2d2d2d2d2d2d', v_product, v_business, 'add', 1);
  INSERT INTO public.purchase_lines (id, product_id, business_id, quantity, unit_cost)
  VALUES ('2e2e2e2e-2e2e-42e2-82e2-2e2e2e2e2e2e', v_product, v_business, 1, 10.00);
  INSERT INTO public.sale_lines (id, product_id, business_id, line_total)
  VALUES ('2f2f2f2f-2f2f-42f2-82f2-2f2f2f2f2f2f', v_product, v_business, 10.00);
  DELETE FROM public.sale_lines WHERE id = '2f2f2f2f-2f2f-42f2-82f2-2f2f2f2f2f2f';
  DELETE FROM public.purchase_lines WHERE id = '2e2e2e2e-2e2e-42e2-82e2-2e2e2e2e2e2e';
  DELETE FROM public.inventory_actions WHERE id = '2d2d2d2d-2d2d-42d2-82d2-2d2d2d2d2d2d';
  RESET ROLE;
  IF (SELECT performance_verified_by FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM v_performance_by
     OR (SELECT performance_verified_at FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM v_performance_at
     OR (SELECT verified_by FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM v_technical_by THEN
    RAISE EXCEPTION 'ordinary activity changed performance attribution';
  END IF;
  INSERT INTO public.s42b2_results VALUES ('performance_attribution_preserved', true, NULL);
  INSERT INTO public.s42b2_results VALUES ('performance_does_not_block_operations', true, NULL);

  PERFORM set_config('mlaiko.uid', v_user_b::text, false);
  SET ROLE authenticated;
  PERFORM public.confirm_product_tire_performance(
    v_business, v_product,
    'A', 'C', 71, 'B', 'applicable', 'label',
    'AA', 'A', 400, 'applicable', 'sidewall',
    'verified'
  );
  RESET ROLE;
  IF (SELECT performance_verified_by FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM v_user_b
     OR (SELECT performance_verified_at FROM public.product_tire_specs WHERE product_id = v_product) <= v_performance_at
     OR (SELECT verified_by FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM v_technical_by
     OR EXISTS (SELECT 1 FROM public.s42b2_catalog_tickets) THEN
    RAISE EXCEPTION 'performance reconfirmation did not record the current actor';
  END IF;
  INSERT INTO public.s42b2_results VALUES ('performance_reconfirmation', true, NULL);

  PERFORM set_config('mlaiko.uid', v_user_a::text, false);
  SET ROLE authenticated;
  PERFORM public.confirm_product_tire_performance(
    v_business, v_product,
    'A', 'C', 71, 'B', 'applicable', 'label',
    NULL, NULL, NULL, 'not_applicable', NULL,
    'verified'
  );
  RESET ROLE;
  IF (SELECT utqg_traction FROM public.product_tire_specs WHERE product_id = v_product) IS NOT NULL
     OR (SELECT utqg_temperature FROM public.product_tire_specs WHERE product_id = v_product) IS NOT NULL
     OR (SELECT utqg_treadwear FROM public.product_tire_specs WHERE product_id = v_product) IS NOT NULL
     OR (SELECT utqg_applicability FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'not_applicable'
     OR (SELECT utqg_sidewall_evidence FROM public.product_tire_specs WHERE product_id = v_product) IS NOT NULL
     OR (SELECT wet_grip_class FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'A'
     OR (SELECT eu_label_applicability FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'applicable'
     OR (SELECT performance_verification_state FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'verified'
     OR (SELECT verified_by FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM v_technical_by
     OR EXISTS (SELECT 1 FROM public.catalog_products_missing_performance WHERE product_id IN (v_product, v_plain)) THEN
    RAISE EXCEPTION 'not applicable was stored as a rating or left the review incomplete';
  END IF;
  INSERT INTO public.s42b2_results VALUES ('performance_not_applicable_distinct', true, NULL);

  PERFORM set_config('mlaiko.uid', v_user_a::text, false);
  SET ROLE authenticated;
  BEGIN
    UPDATE public.product_tire_specs SET wet_grip_class = 'B' WHERE product_id = v_product;
    RAISE EXCEPTION 'performance change skipped confirmation';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  RESET ROLE;
  IF (SELECT wet_grip_class FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'A'
     OR (SELECT performance_verification_state FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'verified' THEN
    RAISE EXCEPTION 'unconfirmed performance change was stored';
  END IF;
  INSERT INTO public.s42b2_results VALUES ('performance_change_requires_confirmation', true, NULL);

  PERFORM set_config('mlaiko.uid', v_user_a::text, false);
  SET ROLE authenticated;
  PERFORM public.confirm_product_tire_specification(
    v_business, v_product, NULL, v_width + 10, v_aspect, v_rim, v_construction,
    v_load, v_speed, NULL, NULL, NULL, NULL, 'verified'
  );
  RESET ROLE;
  IF (SELECT performance_verification_state FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'unverified'
     OR (SELECT performance_verified_by FROM public.product_tire_specs WHERE product_id = v_product) IS NOT NULL
     OR (SELECT wet_grip_class FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'A'
     OR (SELECT verification_state FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'verified'
     OR (SELECT width_mm FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM v_width + 10 THEN
    RAISE EXCEPTION 'technical change did not invalidate performance verification';
  END IF;
  INSERT INTO public.s42b2_results VALUES ('technical_change_invalidates_performance', true, NULL);

  PERFORM set_config('mlaiko.uid', v_user_a::text, false);
  SET ROLE authenticated;
  PERFORM public.confirm_product_tire_performance(
    v_business, v_product,
    'A', 'C', 71, 'B', 'applicable', 'label',
    'AA', 'A', 400, 'applicable', 'sidewall',
    'verified'
  );
  PERFORM public.catalog_set_product_manufacturer(v_business, v_product, v_falken);
  RESET ROLE;
  IF (SELECT brand_id FROM public.products WHERE id = v_product) IS DISTINCT FROM v_falken
     OR (SELECT performance_verification_state FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'unverified'
     OR (SELECT wet_grip_class FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'A'
     OR (SELECT verification_state FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'unverified'
     OR EXISTS (SELECT 1 FROM public.s42b2_catalog_tickets) THEN
    RAISE EXCEPTION 'manufacturer change did not invalidate performance verification';
  END IF;
  INSERT INTO public.s42b2_results VALUES ('manufacturer_change_invalidates_performance', true, NULL);

  PERFORM set_config('mlaiko.uid', v_outsider::text, false);
  SET ROLE authenticated;
  BEGIN
    UPDATE public.product_tire_specs SET wet_grip_class = 'C' WHERE product_id = v_product;
    IF FOUND THEN
      RAISE EXCEPTION 'outsider updated performance';
    END IF;
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  PERFORM set_config('mlaiko.uid', v_user_a::text, false);
  BEGIN
    UPDATE public.product_tire_specs SET wet_grip_class = 'C' WHERE product_id = v_other;
    IF FOUND THEN
      RAISE EXCEPTION 'cross-business performance update was accepted';
    END IF;
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  RESET ROLE;
  IF (SELECT wet_grip_class FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'A' THEN
    RAISE EXCEPTION 'rejected performance write was stored';
  END IF;
  INSERT INTO public.s42b2_results VALUES ('performance_unauthorized_rejected', true, NULL);

  PERFORM set_config('mlaiko.uid', v_user_a::text, false);
  SET ROLE authenticated;
  UPDATE public.products SET brand_id = v_falken WHERE id = v_plain;
  INSERT INTO public.inventory_actions (id, product_id, business_id, action_type, quantity_changed)
  VALUES ('3a3a3a3a-3a3a-43a3-83a3-3a3a3a3a3a3a', v_plain, v_business, 'add', 1);
  INSERT INTO public.sale_lines (id, product_id, business_id, line_total)
  VALUES ('3b3b3b3b-3b3b-43b3-83b3-3b3b3b3b3b3b', v_plain, v_business, 12.00);
  DELETE FROM public.sale_lines WHERE id = '3b3b3b3b-3b3b-43b3-83b3-3b3b3b3b3b3b';
  DELETE FROM public.inventory_actions WHERE id = '3a3a3a3a-3a3a-43a3-83a3-3a3a3a3a3a3a';
  UPDATE public.products SET brand_id = NULL, quantity = 3 WHERE id = v_plain;
  RESET ROLE;
  IF EXISTS (SELECT 1 FROM public.product_tire_specs WHERE product_id = v_plain)
     OR EXISTS (SELECT 1 FROM public.product_tire_spec_events WHERE product_id = v_plain)
     OR EXISTS (SELECT 1 FROM public.catalog_products_missing_performance WHERE product_id = v_plain)
     OR (SELECT brand_id FROM public.products WHERE id = v_plain) IS NOT NULL
     OR (SELECT quantity FROM public.products WHERE id = v_plain) IS DISTINCT FROM 3 THEN
    RAISE EXCEPTION 'non-tire product was classified or blocked as a tire';
  END IF;
  INSERT INTO public.s42b2_results VALUES ('nontire_product_excluded', true, NULL);

  PERFORM set_config('mlaiko.uid', v_user_a::text, false);
  SET ROLE authenticated;
  PERFORM public.catalog_set_product_manufacturer(v_business, v_product, v_michelin);
  PERFORM public.confirm_product_tire_specification(
    v_business, v_product, NULL, v_width, v_aspect, v_rim, v_construction,
    v_load, v_speed, NULL, NULL, NULL, NULL, 'verified'
  );
  UPDATE public.product_tire_specs
  SET wet_grip_class = NULL,
      fuel_efficiency_class = NULL,
      external_noise_db = NULL,
      external_noise_class = NULL,
      utqg_traction = NULL,
      utqg_temperature = NULL,
      utqg_treadwear = NULL,
      eu_label_applicability = 'unknown',
      utqg_applicability = 'unknown',
      eu_label_evidence = NULL,
      utqg_sidewall_evidence = NULL,
      performance_verification_state = 'unverified'
  WHERE product_id = v_product;
  UPDATE public.product_tire_specs
  SET internal_sku = 'S42B2-SKU'
  WHERE product_id = v_product;
  IF (SELECT verification_state FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'verified'
     OR (SELECT verified_by FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM v_user_a THEN
    RAISE EXCEPTION 'sku edit cleared verification';
  END IF;
  INSERT INTO public.s42b2_results VALUES ('sku_edit_preserves_verification', true, NULL);
  BEGIN
    UPDATE public.product_tire_specs
    SET load_index_secondary = 96
    WHERE product_id = v_product;
    RAISE EXCEPTION 'secondary load change skipped confirmation';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;
  UPDATE public.product_tire_specs
  SET load_index_secondary = 96,
      verification_state = 'unverified'
  WHERE product_id = v_product;
  IF (SELECT verification_state FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'unverified'
     OR (SELECT load_index_secondary FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 96 THEN
    RAISE EXCEPTION 'secondary load did not invalidate verification';
  END IF;
  INSERT INTO public.s42b2_results VALUES ('secondary_load_invalidates_verification', true, NULL);
  UPDATE public.product_tire_specs
  SET load_index_secondary = NULL,
      verification_state = 'verified'
  WHERE product_id = v_product;
  BEGIN
    UPDATE public.products
    SET business_id = '22222222-2222-4222-8222-222222222222'
    WHERE id = v_product;
    RAISE EXCEPTION 'business reassignment was accepted';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;
  IF (SELECT business_id FROM public.products WHERE id = v_product) IS DISTINCT FROM v_business THEN
    RAISE EXCEPTION 'business reassignment was stored';
  END IF;
  INSERT INTO public.s42b2_results VALUES ('business_reassignment_rejected', true, NULL);
  DECLARE
    v_model text;
    v_marks text[];
    v_marking text;
    v_updated timestamptz;
    v_brand uuid;
    v_live_width integer;
    v_live_aspect integer;
    v_live_rim numeric;
    v_live_load integer;
    v_live_secondary integer;
    v_live_speed text;
  BEGIN
    SELECT spec.model_name, spec.extra_marks, spec.manufacturer_marking, spec.updated_at,
           product.brand_id, spec.width_mm, spec.aspect_ratio, spec.rim_inch,
           spec.load_index, spec.load_index_secondary, spec.speed_rating
      INTO v_model, v_marks, v_marking, v_updated, v_brand, v_live_width, v_live_aspect,
           v_live_rim, v_live_load, v_live_secondary, v_live_speed
    FROM public.product_tire_specs AS spec
    JOIN public.products AS product ON product.id = spec.product_id
    WHERE spec.product_id = v_product;
    PERFORM public.verify_product_tire_spec(
      v_product, v_brand, v_model, v_live_width, v_live_aspect, v_live_rim,
      v_live_load, v_live_secondary, v_live_speed, v_marks, v_marking, v_updated
    );
    IF (SELECT verification_state FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'verified'
       OR (SELECT verification_provenance FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM 'authorized_user'
       OR (SELECT verified_by FROM public.product_tire_specs WHERE product_id = v_product) IS DISTINCT FROM v_user_a THEN
      RAISE EXCEPTION 'legacy verification bypassed the catalog workflow';
    END IF;
    INSERT INTO public.s42b2_results VALUES ('legacy_rpc_uses_catalog_verification', true, NULL);
    BEGIN
      PERFORM public.verify_product_tire_spec(
        v_product, v_brand, v_model, v_live_width, v_live_aspect, v_live_rim,
        v_live_load, v_live_secondary, v_live_speed, v_marks, v_marking,
        '2000-01-01 00:00:00+00'
      );
      RAISE EXCEPTION 'stale verification snapshot was accepted';
    EXCEPTION WHEN serialization_failure THEN
      NULL;
    END;
    INSERT INTO public.s42b2_results VALUES ('stale_snapshot_rejected', true, NULL);
  END;
  RESET ROLE;
  IF EXISTS (SELECT 1 FROM public.s42b2_catalog_tickets) THEN
    RAISE EXCEPTION 'legacy verification left a confirmation ticket';
  END IF;
EXCEPTION WHEN OTHERS THEN
  RESET ROLE;
  BEGIN
    UPDATE public.products SET brand_id = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd'
    WHERE id = '15151515-1515-4151-8151-151515151515';
    UPDATE public.products SET brand_id = NULL, quantity = 3
    WHERE id = '16161616-1616-4161-8161-161616161616';
  EXCEPTION WHEN OTHERS THEN NULL;
  END;
  INSERT INTO public.s42b2_results
  SELECT missing.name, false, SQLSTATE || ' ' || SQLERRM
  FROM (
    VALUES
      ('performance_null_allowed'),
      ('performance_invalid_rejected'),
      ('performance_partial_independent'),
      ('performance_audit_recorded'),
      ('performance_verified_complete'),
      ('performance_evidence_coexists'),
      ('performance_attribution_preserved'),
      ('performance_does_not_block_operations'),
      ('performance_reconfirmation'),
      ('performance_not_applicable_distinct'),
      ('performance_change_requires_confirmation'),
      ('technical_change_invalidates_performance'),
      ('manufacturer_change_invalidates_performance'),
      ('performance_unauthorized_rejected'),
      ('nontire_product_excluded'),
      ('sku_edit_preserves_verification'),
      ('secondary_load_invalidates_verification'),
      ('business_reassignment_rejected'),
      ('legacy_rpc_uses_catalog_verification'),
      ('stale_snapshot_rejected')
  ) AS missing(name)
  WHERE NOT EXISTS (
    SELECT 1 FROM public.s42b2_results AS existing
    WHERE existing.check_name = missing.name
  );
END;
$performance$;

DO $model_brand$
BEGIN
  BEGIN
    UPDATE public.tire_models
    SET brand_id = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee'
    WHERE brand_id = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd'
      AND model_name = 'Pilot Sport 5';
    INSERT INTO public.s42b2_results VALUES ('model_manufacturer_trigger_rejected', false, 'updated');
  EXCEPTION WHEN check_violation THEN
    INSERT INTO public.s42b2_results VALUES ('model_manufacturer_trigger_rejected', true, SQLSTATE);
  END;
END;
$model_brand$;

INSERT INTO public.s42b2_results (check_name, ok, detail)
SELECT 'products_unchanged',
  NOT EXISTS (
    SELECT id, name, barcode, brand_id, quantity, cost, price FROM public.s42b2_product_snapshot
    EXCEPT
    SELECT id, name, barcode, brand_id, quantity, cost, price FROM public.products
  )
  AND NOT EXISTS (
    SELECT id, name, barcode, brand_id, quantity, cost, price FROM public.products
    EXCEPT
    SELECT id, name, barcode, brand_id, quantity, cost, price FROM public.s42b2_product_snapshot
  ),
  NULL;

INSERT INTO public.s42b2_results (check_name, ok, detail)
SELECT 'brands_unchanged',
  NOT EXISTS (
    SELECT id, name, tier FROM public.s42b2_brand_snapshot
    EXCEPT
    SELECT id, name, tier FROM public.brands
  )
  AND (SELECT count(*) FROM public.brands) = (SELECT count(*) FROM public.s42b2_brand_snapshot),
  NULL;

INSERT INTO public.s42b2_results (check_name, ok, detail)
SELECT 'inventory_purchases_sales_unchanged',
  NOT EXISTS (SELECT * FROM public.s42b2_inventory_snapshot EXCEPT SELECT * FROM public.inventory_actions)
  AND NOT EXISTS (SELECT * FROM public.inventory_actions EXCEPT SELECT * FROM public.s42b2_inventory_snapshot)
  AND NOT EXISTS (SELECT * FROM public.s42b2_purchase_snapshot EXCEPT SELECT * FROM public.purchase_lines)
  AND NOT EXISTS (SELECT * FROM public.purchase_lines EXCEPT SELECT * FROM public.s42b2_purchase_snapshot)
  AND NOT EXISTS (SELECT * FROM public.s42b2_sale_snapshot EXCEPT SELECT * FROM public.sale_lines)
  AND NOT EXISTS (SELECT * FROM public.sale_lines EXCEPT SELECT * FROM public.s42b2_sale_snapshot),
  NULL;

INSERT INTO public.s42b2_results (check_name, ok, detail)
SELECT 'reports_function_unchanged',
  md5(replace(
    pg_get_functiondef('public.reports_aggregate(uuid,timestamp with time zone,timestamp with time zone)'::regprocedure),
    E'\r\n',
    E'\n'
  )) = (SELECT value FROM public.s42b2_meta WHERE name = 'reports_aggregate'),
  NULL;

DO $done$
DECLARE
  v_failed text;
BEGIN
  SELECT string_agg(check_name || ': ' || COALESCE(detail, 'failed'), '; ' ORDER BY check_name)
    INTO v_failed
  FROM public.s42b2_results
  WHERE NOT ok;
  IF v_failed IS NOT NULL THEN
    RAISE EXCEPTION 'S42B2_FAIL %', v_failed;
  END IF;
  SELECT string_agg(required.name, ', ' ORDER BY required.name)
    INTO v_failed
  FROM (
    SELECT required.name
    FROM (
      VALUES
        ('products_unchanged_before_catalog_use'),
        ('member_catalog_writes'),
        ('cross_business_read_rejected'),
        ('cross_business_rejected'),
        ('outsider_verification_rejected'),
        ('anon_write_rejected'),
        ('service_verification_attribution_preserved'),
        ('billing_gate_rejected'),
        ('specification_shape'),
        ('verification_was_invalidated'),
        ('audit_records_actor'),
        ('one_normalized_alias_owner'),
        ('plain_product_has_no_spec'),
        ('products_unchanged'),
        ('brands_unchanged'),
        ('inventory_purchases_sales_unchanged'),
        ('reports_function_unchanged'),
        ('ordinary_actor_shared_catalog_rejected'),
        ('ordinary_actor_model_rejected'),
        ('platform_admin_catalog_registration'),
        ('canonical_name_after_alias_rejected'),
        ('model_manufacturer_change_rejected'),
        ('model_manufacturer_trigger_rejected'),
        ('audit_delete_rejected'),
        ('audit_truncate_rejected'),
        ('audit_update_rejected'),
        ('spec_truncate_rejected'),
        ('manufacturer_and_operations'),
        ('ordinary_update_preserves_attribution'),
        ('ordinary_member_cannot_verify'),
        ('explicit_reconfirmation_records_new_actor'),
        ('same_manufacturer_correction_is_noop'),
        ('direct_manufacturer_change_not_reused'),
        ('no_residual_tickets'),
        ('manufacturer_correction_audit'),
        ('performance_null_allowed'),
        ('performance_invalid_rejected'),
        ('performance_partial_independent'),
        ('performance_audit_recorded'),
        ('performance_verified_complete'),
        ('performance_evidence_coexists'),
        ('performance_attribution_preserved'),
        ('performance_does_not_block_operations'),
        ('performance_reconfirmation'),
        ('performance_not_applicable_distinct'),
        ('performance_change_requires_confirmation'),
        ('technical_change_invalidates_performance'),
        ('manufacturer_change_invalidates_performance'),
        ('performance_unauthorized_rejected'),
        ('nontire_product_excluded'),
      ('sku_edit_preserves_verification'),
      ('secondary_load_invalidates_verification'),
      ('business_reassignment_rejected'),
      ('legacy_rpc_uses_catalog_verification'),
      ('stale_snapshot_rejected')
    ) AS required(name)
    LEFT JOIN public.s42b2_results AS result ON result.check_name = required.name
    WHERE result.check_name IS NULL
  ) AS required;
  IF v_failed IS NOT NULL THEN
    RAISE EXCEPTION 'S42B2_FAIL missing checks %', v_failed;
  END IF;
END;
$done$;

SELECT check_name, ok FROM public.s42b2_results ORDER BY check_name;
