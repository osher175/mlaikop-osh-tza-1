-- Isolated reconstruction of the observed production product_tire_specs baseline.
-- Not a migration. Applied only to disposable PostgreSQL databases before S4.2B.2.

CREATE UNIQUE INDEX IF NOT EXISTS i2_products_business_id_id_key
  ON public.products (business_id, id);

CREATE TABLE public.product_tire_specs (
  product_id uuid PRIMARY KEY,
  business_id uuid NOT NULL,
  model_name text,
  width_mm integer,
  aspect_ratio integer,
  rim_inch numeric(4,1),
  load_index integer,
  speed_rating text,
  extra_marks text[],
  manufacturer_marking text,
  internal_sku text,
  manufacturer_sku text,
  created_at timestamptz NOT NULL DEFAULT now(),
  load_index_secondary integer,
  updated_at timestamptz NOT NULL DEFAULT now(),
  verified_at timestamptz,
  verified_by uuid,
  CONSTRAINT i2_product_tire_specs_product_fkey
    FOREIGN KEY (business_id, product_id)
    REFERENCES public.products (business_id, id),
  CONSTRAINT i2_product_tire_specs_width_check
    CHECK (width_mm IS NULL OR width_mm > 0),
  CONSTRAINT i2_product_tire_specs_aspect_check
    CHECK (aspect_ratio IS NULL OR aspect_ratio > 0),
  CONSTRAINT i2_product_tire_specs_rim_check
    CHECK (rim_inch IS NULL OR rim_inch > 0),
  CONSTRAINT i2_product_tire_specs_load_check
    CHECK (load_index IS NULL OR load_index >= 0),
  CONSTRAINT i2_product_tire_specs_speed_check
    CHECK (speed_rating IS NULL OR speed_rating ~ '^[A-Z]{1,2}$'),
  CONSTRAINT i2_product_tire_specs_marks_check
    CHECK (extra_marks IS NULL OR extra_marks <@ ARRAY['xl', 'run_flat', 'foam', 'oem']::text[]),
  CONSTRAINT product_tire_specs_secondary_load_check
    CHECK (load_index_secondary IS NULL OR (load_index IS NOT NULL AND load_index_secondary >= 0)),
  CONSTRAINT product_tire_specs_verification_pair_check
    CHECK ((verified_at IS NULL) = (verified_by IS NULL))
);

CREATE UNIQUE INDEX i2_product_tire_specs_internal_sku_key
  ON public.product_tire_specs (business_id, internal_sku)
  WHERE internal_sku IS NOT NULL;
CREATE UNIQUE INDEX i2_product_tire_specs_manufacturer_sku_key
  ON public.product_tire_specs (business_id, manufacturer_sku)
  WHERE manufacturer_sku IS NOT NULL;

CREATE OR REPLACE FUNCTION public.import_upgrade_is_member(_business_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path = public
AS $fn$
  SELECT public.is_business_member(_business_id, auth.uid()) IS TRUE;
$fn$;

REVOKE ALL ON FUNCTION public.import_upgrade_is_member(uuid) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.import_upgrade_is_member(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.can_verify_product_tire_spec(p_business_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $fn$
  SELECT auth.uid() IS NOT NULL
    AND public.can_business_write(p_business_id)
    AND (
      EXISTS (
        SELECT 1 FROM public.businesses b
        WHERE b.id = p_business_id AND b.owner_id = auth.uid()
      )
      OR public.has_role_or_higher('admin'::public.user_role, auth.uid())
    );
$fn$;

CREATE OR REPLACE FUNCTION public.product_tire_specs_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public
AS $fn$
DECLARE
  parent_business uuid;
  spec_changed boolean;
  v_owner name;
BEGIN
  SELECT business_id INTO parent_business
  FROM public.products
  WHERE id = NEW.product_id;
  IF parent_business IS NULL OR parent_business IS DISTINCT FROM NEW.business_id THEN
    RAISE EXCEPTION 'specification business does not match the product'
      USING ERRCODE = '23514';
  END IF;

  IF TG_OP = 'INSERT' THEN
    NEW.verified_at := NULL;
    NEW.verified_by := NULL;
    NEW.updated_at := now();
    RETURN NEW;
  END IF;

  IF NEW.product_id IS DISTINCT FROM OLD.product_id
     OR NEW.business_id IS DISTINCT FROM OLD.business_id THEN
    RAISE EXCEPTION 'specification identity cannot change'
      USING ERRCODE = '23514';
  END IF;

  NEW.created_at := OLD.created_at;

  -- internal_sku and manufacturer_sku are catalog identifiers.
  -- They are intentionally absent here and from verify_product_tire_spec.
  -- Editing them keeps verified_at and verified_by. updated_at still advances,
  -- so a confirmation that captured the previous updated_at is rejected.
  spec_changed :=
    NEW.model_name IS DISTINCT FROM OLD.model_name OR
    NEW.width_mm IS DISTINCT FROM OLD.width_mm OR
    NEW.aspect_ratio IS DISTINCT FROM OLD.aspect_ratio OR
    NEW.rim_inch IS DISTINCT FROM OLD.rim_inch OR
    NEW.load_index IS DISTINCT FROM OLD.load_index OR
    NEW.load_index_secondary IS DISTINCT FROM OLD.load_index_secondary OR
    NEW.speed_rating IS DISTINCT FROM OLD.speed_rating OR
    NEW.extra_marks IS DISTINCT FROM OLD.extra_marks OR
    NEW.manufacturer_marking IS DISTINCT FROM OLD.manufacturer_marking;

  IF spec_changed THEN
    NEW.verified_at := NULL;
    NEW.verified_by := NULL;
  ELSIF NEW.verified_at IS DISTINCT FROM OLD.verified_at
     OR NEW.verified_by IS DISTINCT FROM OLD.verified_by THEN
    SELECT r.rolname INTO v_owner
    FROM pg_class c
    JOIN pg_roles r ON r.oid = c.relowner
    WHERE c.oid = 'public.product_tire_specs'::regclass;
    IF NEW.verified_at IS NULL AND NEW.verified_by IS NULL THEN
      NULL;
    ELSIF CURRENT_USER = v_owner
       AND SESSION_USER IS DISTINCT FROM v_owner
       AND public.import_upgrade_is_member(NEW.business_id) IS TRUE
       AND public.can_verify_product_tire_spec(NEW.business_id) IS TRUE THEN
      NEW.verified_by := auth.uid();
      NEW.verified_at := now();
    ELSE
      RAISE EXCEPTION 'verification metadata cannot be written directly'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  NEW.updated_at := now();
  RETURN NEW;
END;
$fn$;

CREATE TRIGGER product_tire_specs_guard
  BEFORE INSERT OR UPDATE ON public.product_tire_specs
  FOR EACH ROW
  EXECUTE FUNCTION public.product_tire_specs_guard();

CREATE OR REPLACE FUNCTION public.product_tire_specs_on_product_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $fn$
DECLARE
  v_cleared integer;
BEGIN
  IF TG_RELID IS DISTINCT FROM 'public.products'::regclass
     OR TG_TABLE_SCHEMA IS DISTINCT FROM 'public'
     OR TG_TABLE_NAME IS DISTINCT FROM 'products'
     OR TG_LEVEL IS DISTINCT FROM 'ROW'
     OR TG_OP IS DISTINCT FROM 'UPDATE' THEN
    RAISE EXCEPTION 'product_tire_specs_on_product_change is a public.products row update trigger'
      USING ERRCODE = '42501';
  END IF;

  IF TG_WHEN = 'BEFORE' THEN
    IF NEW.business_id IS DISTINCT FROM OLD.business_id
       AND EXISTS (SELECT 1 FROM public.product_tire_specs WHERE product_id = OLD.id) THEN
      RAISE EXCEPTION 'product business cannot change while a tire specification exists'
        USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
  END IF;

  IF TG_WHEN = 'AFTER' AND NEW.brand_id IS DISTINCT FROM OLD.brand_id THEN
    -- The product row lock is already held. The specification update is the second lock.
    UPDATE public.product_tire_specs
    SET verified_at = NULL,
        verified_by = NULL
    WHERE product_id = NEW.id
      AND business_id = NEW.business_id
      AND (verified_at IS NOT NULL OR verified_by IS NOT NULL);
    GET DIAGNOSTICS v_cleared = ROW_COUNT;
    IF v_cleared = 0 AND EXISTS (
      SELECT 1 FROM public.product_tire_specs
      WHERE product_id = NEW.id
        AND (verified_at IS NOT NULL OR verified_by IS NOT NULL)
    ) THEN
      RAISE EXCEPTION 'brand change did not clear tire verification'
        USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN NULL;
END;
$fn$;

CREATE TRIGGER product_tire_specs_guard_product_business
  BEFORE UPDATE ON public.products
  FOR EACH ROW
  EXECUTE FUNCTION public.product_tire_specs_on_product_change();

CREATE TRIGGER product_tire_specs_invalidate_on_brand_change
  AFTER UPDATE ON public.products
  FOR EACH ROW
  EXECUTE FUNCTION public.product_tire_specs_on_product_change();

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
SET search_path = public
AS $fn$
DECLARE
  v_business uuid;
  v_locked_business uuid;
  v_brand uuid;
  v_spec public.product_tire_specs%ROWTYPE;
  v_verified timestamptz;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'verification requires an authenticated user' USING ERRCODE = '42501';
  END IF;

  -- No row lock until this product's business passes membership, billing, and verification.
  -- The owner is exempt from forced row security, so these predicates are mandatory.
  SELECT business_id
    INTO v_business
  FROM public.products
  WHERE id = p_product_id;

  IF v_business IS NULL
     OR public.import_upgrade_is_member(v_business) IS DISTINCT FROM true
     OR public.can_business_write(v_business) IS DISTINCT FROM true
     OR public.can_verify_product_tire_spec(v_business) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;

  -- Same product, then its specification. A business change after the unlocked read does not
  -- lock the new business: the locked read requires the business that was authorized.
  SELECT business_id, brand_id
    INTO v_locked_business, v_brand
  FROM public.products
  WHERE id = p_product_id
    AND business_id = v_business
  FOR UPDATE;

  IF v_locked_business IS DISTINCT FROM v_business
     OR public.import_upgrade_is_member(v_locked_business) IS DISTINCT FROM true
     OR public.can_business_write(v_locked_business) IS DISTINCT FROM true
     OR public.can_verify_product_tire_spec(v_locked_business) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;

  SELECT *
    INTO v_spec
  FROM public.product_tire_specs
  WHERE product_id = p_product_id
    AND business_id = v_locked_business
  FOR UPDATE;

  IF v_spec.product_id IS NULL THEN
    RAISE EXCEPTION 'specification does not exist and was not verified'
      USING ERRCODE = '23514';
  END IF;

  IF v_brand IS DISTINCT FROM p_expected_brand_id
     OR v_spec.model_name IS DISTINCT FROM p_expected_model_name
     OR v_spec.width_mm IS DISTINCT FROM p_expected_width_mm
     OR v_spec.aspect_ratio IS DISTINCT FROM p_expected_aspect_ratio
     OR v_spec.rim_inch IS DISTINCT FROM p_expected_rim_inch
     OR v_spec.load_index IS DISTINCT FROM p_expected_load_index
     OR v_spec.load_index_secondary IS DISTINCT FROM p_expected_load_index_secondary
     OR v_spec.speed_rating IS DISTINCT FROM p_expected_speed_rating
     OR v_spec.extra_marks IS DISTINCT FROM p_expected_extra_marks
     OR v_spec.manufacturer_marking IS DISTINCT FROM p_expected_manufacturer_marking
     OR v_spec.updated_at IS DISTINCT FROM p_expected_updated_at THEN
    RAISE EXCEPTION 'specification or brand changed before verification'
      USING ERRCODE = '40001';
  END IF;

  IF v_spec.width_mm IS NULL OR v_spec.aspect_ratio IS NULL OR v_spec.rim_inch IS NULL THEN
    RAISE EXCEPTION 'specification is missing dimensions and was not verified'
      USING ERRCODE = '23514';
  END IF;

  UPDATE public.product_tire_specs
  SET verified_at = now(),
      verified_by = auth.uid()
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
    AND width_mm IS NOT NULL
    AND aspect_ratio IS NOT NULL
    AND rim_inch IS NOT NULL
  RETURNING verified_at INTO v_verified;

  IF v_verified IS NULL THEN
    RAISE EXCEPTION 'specification or brand changed before verification'
      USING ERRCODE = '40001';
  END IF;
  RETURN v_verified;
END;
$fn$;

REVOKE ALL ON FUNCTION public.can_verify_product_tire_spec(uuid) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.can_verify_product_tire_spec(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.product_tire_specs_guard() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.product_tire_specs_on_product_change() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.product_tire_specs_guard() TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.verify_product_tire_spec(
  uuid, uuid, text, integer, integer, numeric, integer, integer, text, text[], text, timestamptz
) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.verify_product_tire_spec(
  uuid, uuid, text, integer, integer, numeric, integer, integer, text, text[], text, timestamptz
) TO authenticated;

GRANT SELECT ON TABLE public.product_tire_specs TO authenticated;
-- Column lists omit verified_at, verified_by, created_at, and updated_at.
GRANT INSERT (
  product_id, business_id, model_name, width_mm, aspect_ratio, rim_inch,
  load_index, load_index_secondary, speed_rating, extra_marks,
  manufacturer_marking, internal_sku, manufacturer_sku
) ON TABLE public.product_tire_specs TO authenticated;
GRANT UPDATE (
  model_name, width_mm, aspect_ratio, rim_inch,
  load_index, load_index_secondary, speed_rating, extra_marks,
  manufacturer_marking, internal_sku, manufacturer_sku
) ON TABLE public.product_tire_specs TO authenticated;
GRANT DELETE ON TABLE public.product_tire_specs TO authenticated;
REVOKE INSERT (verified_at, verified_by) ON TABLE public.product_tire_specs FROM authenticated;
REVOKE UPDATE (verified_at, verified_by) ON TABLE public.product_tire_specs FROM authenticated;


CREATE POLICY i2_product_tire_specs_select ON public.product_tire_specs
  FOR SELECT TO authenticated
  USING (public.import_upgrade_is_member(business_id));

CREATE POLICY product_tire_specs_insert ON public.product_tire_specs
  FOR INSERT TO authenticated
  WITH CHECK (public.is_business_member(business_id) AND public.can_business_write(business_id));

CREATE POLICY product_tire_specs_update ON public.product_tire_specs
  FOR UPDATE TO authenticated
  USING (public.is_business_member(business_id))
  WITH CHECK (public.is_business_member(business_id) AND public.can_business_write(business_id));

CREATE POLICY product_tire_specs_delete ON public.product_tire_specs
  FOR DELETE TO authenticated
  USING (public.is_business_member(business_id) AND public.can_business_write(business_id));

ALTER TABLE public.product_tire_specs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_tire_specs FORCE ROW LEVEL SECURITY;
