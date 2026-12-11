import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawn, spawnSync } from 'node:child_process';

const psql = 'C:\\Program Files\\PostgreSQL\\15\\bin\\psql.exe';
const root = 'D:\\MLAIKO\\mlaiko-hi1';
const database = 's42b33_registration';
const secretPath = `${process.env.LOCALAPPDATA}\\mlaiko-tire-spec-local\\secret.txt`;
const business = '11111111-1111-4111-8111-111111111111';
const otherBusiness = '22222222-2222-4222-8222-222222222222';
const owner = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const otherOwner = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const staff = 'cccccccc-cccc-4ccc-8ccc-cccccccccc01';
const manager = 'cccccccc-cccc-4ccc-8ccc-cccccccccc03';
const admin = 'abababab-abab-4aba-8aba-abababababab';
const michelin = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd';
const falken = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';
const product = '15151515-1515-4151-8151-151515151515';
const otherProduct = '17171717-1717-4171-8171-171717171717';

let password = '';
try {
  password = readFileSync(secretPath, 'utf8').trim();
} catch {
  console.log('ISOLATED_DB_UNAVAILABLE');
  process.exit(1);
}
const env = { ...process.env, PGPASSWORD: password, PGCLIENTENCODING: 'UTF8' };
const run = (args, input) => spawnSync(psql, ['-h', '127.0.0.1', '-U', 'postgres', '-v', 'ON_ERROR_STOP=1', ...args], {
  env, encoding: 'utf8', input,
});
const fail = (label, result) => {
  console.log(label);
  console.log(result?.stdout || '');
  console.log(result?.stderr || '');
  run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${database}`]);
  process.exit(1);
};
const lf = (relative) => {
  const text = readFileSync(join(root, relative), 'utf8').replace(/\r\n/g, '\n');
  const path = join(mkdtempSync(join(tmpdir(), 's42b33-')), relative.split(/[/\\]/).pop());
  writeFileSync(path, text, 'utf8');
  return path;
};
const sql = (name, text) => {
  const path = join(mkdtempSync(join(tmpdir(), 's42b33-')), name);
  writeFileSync(path, text.replace(/\r\n/g, '\n'), 'utf8');
  return path;
};
const roles = `
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;`;

run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${database}`]);
if (run(['-d', 'postgres', '-c', `CREATE DATABASE ${database}`]).status !== 0) fail('create database failed');
if (run(['-d', database, '-c', roles]).status !== 0) fail('roles failed');
if (run(['-d', database, '-f', lf('scripts/s42b2-catalog-fixture.sql')]).status !== 0) fail('fixture failed');
if (run(['-d', database, '-f', lf('scripts/s42b2-production-baseline.sql')]).status !== 0) fail('baseline failed');
if (run(['-d', database, '-f', lf('docs/v2/s42b2/02-migration.UNAPPLIED.sql')]).status !== 0) fail('catalog migration failed');
if (run(['-d', database, '-f', lf('docs/v2/s42b3/02-migration.UNAPPLIED.sql')]).status !== 0) fail('guard migration failed');

const managerHelper = sql('manager.sql', `
ALTER TABLE public.business_users ADD COLUMN IF NOT EXISTS role text;
ALTER TABLE public.user_businesses ADD COLUMN IF NOT EXISTS role text;
ALTER TABLE public.user_roles
  ALTER COLUMN role TYPE public.user_role USING role::public.user_role;
CREATE OR REPLACE FUNCTION public.has_role_or_higher(required_role public.user_role, user_uuid uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles
    WHERE user_id = user_uuid AND role = required_role
  );
$$;
CREATE OR REPLACE FUNCTION public.is_active_business_actor(_business_id uuid, _user_id uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT _business_id IS NOT NULL AND _user_id IS NOT NULL AND (
    EXISTS (
      SELECT 1 FROM public.businesses
      WHERE id = _business_id AND owner_id = _user_id
    )
    OR EXISTS (
      SELECT 1 FROM public.business_users
      WHERE business_id = _business_id AND user_id = _user_id AND status = 'approved'
    )
    OR EXISTS (
      SELECT 1 FROM public.user_businesses
      WHERE business_id = _business_id AND user_id = _user_id
    )
    OR EXISTS (
      SELECT 1 FROM public.user_roles
      WHERE user_id = _user_id AND role::text = 'admin'
    )
  );
$$;
CREATE OR REPLACE FUNCTION public.can_manage_business_imports(_business_id uuid, _user_id uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT _business_id IS NOT NULL AND _user_id IS NOT NULL AND (
    EXISTS (SELECT 1 FROM public.businesses b
            WHERE b.id = _business_id AND b.owner_id = _user_id)
    OR EXISTS (SELECT 1 FROM public.business_users bu
               WHERE bu.business_id = _business_id AND bu.user_id = _user_id
                 AND bu.status = 'approved' AND bu.role IN ('OWNER', 'admin'))
    OR EXISTS (SELECT 1 FROM public.user_businesses ub
               WHERE ub.business_id = _business_id AND ub.user_id = _user_id
                 AND ub.role IN ('OWNER', 'admin'))
    OR EXISTS (SELECT 1 FROM public.user_roles ur
               WHERE ur.user_id = _user_id AND ur.role = 'admin'::user_role)
  );
$$;
REVOKE ALL ON FUNCTION public.can_manage_business_imports(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_manage_business_imports(uuid, uuid) TO authenticated, service_role;
CREATE TABLE public.user_subscriptions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid,
  status text,
  trial_ends_at timestamptz
);
CREATE OR REPLACE FUNCTION public.business_billing_status(p_business_id uuid)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_has_active boolean;
  v_has_valid_trial boolean;
  v_has_past_due boolean;
  v_has_incomplete boolean;
  v_has_expired_trial boolean;
  v_has_cancelled boolean;
  v_any boolean;
BEGIN
  IF p_business_id IS NULL THEN RETURN 'none'; END IF;

  SELECT
    bool_or(status = 'active'),
    bool_or(status = 'trial' AND trial_ends_at IS NOT NULL AND trial_ends_at >= now()),
    bool_or(status = 'past_due'),
    bool_or(status = 'incomplete'),
    bool_or(status = 'trial' AND (trial_ends_at IS NULL OR trial_ends_at < now())),
    bool_or(status = 'cancelled'),
    COUNT(*) > 0
  INTO v_has_active, v_has_valid_trial, v_has_past_due, v_has_incomplete,
       v_has_expired_trial, v_has_cancelled, v_any
  FROM public.user_subscriptions
  WHERE business_id = p_business_id;

  IF NOT v_any THEN RETURN 'none'; END IF;
  IF v_has_active THEN RETURN 'active'; END IF;
  IF v_has_valid_trial THEN RETURN 'trial'; END IF;
  IF v_has_past_due THEN RETURN 'past_due'; END IF;
  IF v_has_incomplete THEN RETURN 'incomplete'; END IF;
  IF v_has_expired_trial THEN RETURN 'restricted'; END IF;
  IF v_has_cancelled THEN RETURN 'cancelled'; END IF;
  RETURN 'none';
END;
$$;
CREATE OR REPLACE FUNCTION public.can_business_write(p_business_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.business_billing_status(p_business_id) IN ('active','trial');
$$;
INSERT INTO public.user_subscriptions (business_id, status) VALUES
  ('${business}', 'active'),
  ('${otherBusiness}', 'active');
INSERT INTO public.business_users (business_id, user_id, status, role) VALUES
  ('${business}', '${staff}', 'approved', 'user'),
  ('${business}', '${manager}', 'approved', 'admin');
CREATE OR REPLACE FUNCTION public.create_brand_if_missing(p_business_id uuid, p_name text, p_tier text DEFAULT 'standard')
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_name text := btrim(coalesce(p_name, ''));
  v_id uuid;
BEGIN
  IF auth.uid() IS NULL OR NOT public.is_active_business_actor(p_business_id, auth.uid()) THEN
    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
  END IF;

  IF length(v_name) < 2 OR length(v_name) > 80 THEN
    RAISE EXCEPTION 'Invalid brand name';
  END IF;

  SELECT id INTO v_id FROM public.brands WHERE lower(name) = lower(v_name) LIMIT 1;
  IF v_id IS NOT NULL THEN
    RETURN v_id;
  END IF;

  INSERT INTO public.brands (name, tier)
  VALUES (v_name, COALESCE(NULLIF(btrim(p_tier), ''), 'standard'))
  RETURNING id INTO v_id;

  RETURN v_id;
END;
$function$;
REVOKE ALL ON FUNCTION public.create_brand_if_missing(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_brand_if_missing(uuid, text, text) TO authenticated, service_role;
ALTER TABLE public.brands ALTER COLUMN id SET DEFAULT gen_random_uuid();
`);
if (run(['-d', database, '-f', managerHelper]).status !== 0) fail('manager helper failed');

const preflight = run(['-d', database, '-f', lf('docs/v2/s42b33/01-preflight.READONLY.sql')]);
if (preflight.status !== 0 || !preflight.stdout.includes('"status": "PASS"')) fail('preflight failed', preflight);
console.log('preflight=PASS');
if (run(['-d', database, '-f', lf('docs/v2/s42b33/02-migration.UNAPPLIED.sql')]).status !== 0) fail('registration migration failed');
const verify = run(['-d', database, '-f', lf('docs/v2/s42b33/03-verify.READONLY.sql')]);
if (verify.status !== 0 || !verify.stdout.includes('"status": "PASS"')) fail('verify failed', verify);
console.log('verify=PASS');

const proof = sql('proof.sql', `
CREATE FUNCTION public.s42b33_probe_shared_write()
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path TO 'public'
AS $$ SELECT public.catalog_shared_can_write() IS TRUE $$;
REVOKE ALL ON FUNCTION public.s42b33_probe_shared_write() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.s42b33_probe_shared_write() TO authenticated;
SELECT set_config('mlaiko.uid', '${owner}', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
SET ROLE authenticated;
SELECT count(*) >= 3 AS existing_manufacturers_visible
FROM public.brands
WHERE name IN ('Michelin', 'Falken', 'Continental');
RESET ROLE;

DO $$
DECLARE
  v_first jsonb;
  v_second jsonb;
  v_alias jsonb;
  v_model jsonb;
  v_model_again jsonb;
  v_other_brand jsonb;
  v_count integer;
  v_name text;
  v_state text;
  v_spec_count integer;
  v_denied text;
  v_brand uuid;
BEGIN
  PERFORM set_config('mlaiko.uid', '${owner}', true);
  PERFORM set_config('mlaiko.role', 'authenticated', true);
  IF (SELECT count(*) FROM public.brands WHERE name IN ('Michelin', 'Falken', 'Continental')) < 3 THEN
    RAISE EXCEPTION 'existing manufacturers are not readable';
  END IF;
  SELECT count(*) INTO v_spec_count FROM public.product_tire_specs;
  INSERT INTO public.product_tire_specs (product_id, business_id, width_mm, aspect_ratio, rim_inch, construction, load_index, speed_rating)
  VALUES ('${product}', '${business}', 205, 55, 16, 'R', 91, 'H');
  SET LOCAL ROLE authenticated;
  IF public.s42b33_probe_shared_write() IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'function ownership authorized the business owner';
  END IF;

  BEGIN
    PERFORM public.register_catalog_manufacturer('${business}', '  MICHELIN  ', ARRAY['מישלן']);
    RAISE EXCEPTION 'new alias was attached to an existing manufacturer';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;
  SELECT public.register_catalog_manufacturer('${business}', '  MICHELIN  ', ARRAY['Michelin']) INTO v_first;
  IF v_first->>'id' IS DISTINCT FROM '${michelin}' OR v_first->>'outcome' IS DISTINCT FROM 'resolved' OR v_first->>'name' IS DISTINCT FROM 'Michelin' THEN
    RAISE EXCEPTION 'existing manufacturer was not reused: %', v_first;
  END IF;
  SELECT count(*) INTO v_count FROM public.brands WHERE public.catalog_normalize_name(name) = 'michelin';
  IF v_count IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'michelin identity was duplicated';
  END IF;
  IF EXISTS (SELECT 1 FROM public.brand_aliases WHERE alias_name = 'מישלן') THEN
    RAISE EXCEPTION 'rejected alias was stored on the existing manufacturer';
  END IF;

  SELECT public.register_catalog_manufacturer('${business}', 'האנק בדיקה', ARRAY['האנק']) INTO v_second;
  IF v_second->>'outcome' IS DISTINCT FROM 'created' THEN
    RAISE EXCEPTION 'hebrew manufacturer was not created: %', v_second;
  END IF;
  IF (SELECT tier FROM public.brands WHERE id = (v_second->>'id')::uuid) IS DISTINCT FROM 'C' THEN
    RAISE EXCEPTION 'new manufacturer was not stored as tier C';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.brand_aliases
    WHERE brand_id = (v_second->>'id')::uuid AND alias_name = 'האנק'
  ) THEN
    RAISE EXCEPTION 'alias was not stored on the new manufacturer';
  END IF;
  SELECT public.register_catalog_manufacturer('${business}', 'האנק בדיקה', ARRAY['האנק']) INTO v_alias;
  IF v_alias->>'id' IS DISTINCT FROM v_second->>'id' OR v_alias->>'outcome' IS DISTINCT FROM 'resolved' THEN
    RAISE EXCEPTION 'repeated registration with the same alias did not resolve: %', v_alias;
  END IF;
  IF (SELECT count(*) FROM public.brand_aliases WHERE brand_id = (v_second->>'id')::uuid AND alias_name = 'האנק') IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'repeated registration duplicated an alias';
  END IF;
  BEGIN
    PERFORM public.register_catalog_manufacturer('${business}', 'האנק בדיקה', ARRAY['Hankook Local']);
    RAISE EXCEPTION 'new alias was attached to a resolved manufacturer';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;
  IF EXISTS (SELECT 1 FROM public.brand_aliases WHERE alias_name = 'Hankook Local') THEN
    RAISE EXCEPTION 'rejected alias was stored';
  END IF;
  BEGIN
    PERFORM public.register_catalog_manufacturer('${business}', 'Atomic Maker', ARRAY['Atomic Alias', 'Michelin']);
    RAISE EXCEPTION 'conflicting alias was accepted';
  EXCEPTION WHEN unique_violation THEN
    NULL;
  END;
  IF EXISTS (SELECT 1 FROM public.brands WHERE name = 'Atomic Maker')
     OR EXISTS (SELECT 1 FROM public.brand_aliases WHERE alias_name = 'Atomic Alias') THEN
    RAISE EXCEPTION 'conflicting registration left a manufacturer or alias behind';
  END IF;

  BEGIN
    PERFORM public.register_catalog_manufacturer('${business}', 'Other Maker', ARRAY['Michelin']);
    RAISE EXCEPTION 'conflicting alias was accepted';
  EXCEPTION WHEN unique_violation THEN
    NULL;
  END;
  IF EXISTS (SELECT 1 FROM public.brands WHERE name = 'Other Maker') THEN
    RAISE EXCEPTION 'conflicting registration left a manufacturer behind';
  END IF;

  BEGIN
    PERFORM public.register_catalog_manufacturer('${business}', 'conti', ARRAY[]::text[]);
    RAISE EXCEPTION 'ambiguous conti identity was accepted';
  EXCEPTION WHEN unique_violation THEN
    NULL;
  END;

  SELECT public.register_catalog_tire_model('${business}', '${michelin}', 'Pilot Sport 333', ARRAY['PS333']) INTO v_model;
  IF v_model->>'outcome' IS DISTINCT FROM 'created' THEN
    RAISE EXCEPTION 'model was not created: %', v_model;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.tire_model_aliases
    WHERE tire_model_id = (v_model->>'id')::uuid AND alias_name = 'PS333'
  ) THEN
    RAISE EXCEPTION 'alias was not stored on the new model';
  END IF;
  SELECT public.register_catalog_tire_model('${business}', '${michelin}', 'pilot sport 333', ARRAY['PS333']) INTO v_model_again;
  IF v_model_again->>'id' IS DISTINCT FROM v_model->>'id' OR v_model_again->>'outcome' IS DISTINCT FROM 'resolved' THEN
    RAISE EXCEPTION 'model identity was not reused: %', v_model_again;
  END IF;
  IF (SELECT count(*) FROM public.tire_model_aliases WHERE tire_model_id = (v_model->>'id')::uuid AND alias_name = 'PS333') IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'repeated model registration duplicated an alias';
  END IF;
  BEGIN
    PERFORM public.register_catalog_tire_model('${business}', '${michelin}', 'pilot sport 333', ARRAY['PS333 Extra']);
    RAISE EXCEPTION 'new alias was attached to a resolved model';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;
  IF EXISTS (SELECT 1 FROM public.tire_model_aliases WHERE alias_name = 'PS333 Extra') THEN
    RAISE EXCEPTION 'rejected model alias was stored';
  END IF;
  SELECT public.register_catalog_tire_model('${business}', '${falken}', 'Pilot Sport 333', ARRAY[]::text[]) INTO v_other_brand;
  IF v_other_brand->>'id' = v_model->>'id' THEN
    RAISE EXCEPTION 'same model name was attached to the wrong manufacturer';
  END IF;
  SELECT brand_id INTO v_brand FROM public.tire_models WHERE id = (v_model->>'id')::uuid;
  IF v_brand IS DISTINCT FROM '${michelin}' THEN
    RAISE EXCEPTION 'model manufacturer changed';
  END IF;

  BEGIN
    PERFORM public.register_catalog_tire_model('${business}', '${michelin}', 'Different Model', ARRAY['PS333']);
    RAISE EXCEPTION 'conflicting model alias was accepted';
  EXCEPTION WHEN unique_violation THEN
    NULL;
  END;
  IF EXISTS (SELECT 1 FROM public.tire_models WHERE model_name = 'Different Model') THEN
    RAISE EXCEPTION 'conflicting model registration left a row behind';
  END IF;

  SELECT verification_state INTO v_state FROM public.product_tire_specs WHERE product_id = '${product}';
  IF v_state IS DISTINCT FROM 'unverified' THEN
    RAISE EXCEPTION 'registration verified a specification';
  END IF;
  IF (SELECT count(*) FROM public.product_tire_specs) IS DISTINCT FROM v_spec_count + 1 THEN
    RAISE EXCEPTION 'registration created an extra specification';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.catalog_registration_events
    WHERE business_id = '${business}' AND actor_id = '${owner}' AND entity_id = (v_second->>'id')::uuid AND outcome = 'created'
  ) THEN
    RAISE EXCEPTION 'manufacturer provenance was not recorded for the acting business';
  END IF;
END $$;
RESET ROLE;

SELECT set_config('mlaiko.uid', '${otherOwner}', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
SET ROLE authenticated;
DO $$
BEGIN
  IF (SELECT count(*) FROM public.catalog_registration_events WHERE business_id = '${business}') IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'another business read registration provenance';
  END IF;
END $$;
RESET ROLE;

DO $$
DECLARE
  v_message text;
  v_before integer;
BEGIN
  SELECT count(*) INTO v_before FROM public.brands;
  PERFORM set_config('mlaiko.uid', '${staff}', true);
  PERFORM set_config('mlaiko.role', 'authenticated', true);
  BEGIN
    SET LOCAL ROLE authenticated;
    PERFORM public.register_catalog_manufacturer('${business}', 'Staff Maker', ARRAY[]::text[]);
    RAISE EXCEPTION 'unauthorized staff registered a manufacturer';
  EXCEPTION WHEN insufficient_privilege OR SQLSTATE '42501' THEN
    GET STACKED DIAGNOSTICS v_message = MESSAGE_TEXT;
  END;
  IF v_message IS DISTINCT FROM 'Not authorized for this business' AND v_message IS DISTINCT FROM 'permission denied for function register_catalog_manufacturer' THEN
    IF v_message IS NULL OR v_message NOT LIKE '%Not authorized%' THEN
      RAISE EXCEPTION 'staff denial was not authorization: %', v_message;
    END IF;
  END IF;
  IF (SELECT count(*) FROM public.brands) IS DISTINCT FROM v_before THEN
    RAISE EXCEPTION 'staff denial created a manufacturer';
  END IF;
  SET LOCAL ROLE authenticated;
  IF public.s42b33_probe_shared_write() IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'function ownership authorized an ordinary staff caller';
  END IF;
  BEGIN
    PERFORM public.register_tire_model('${business}', '${michelin}', 'Staff Model');
    RAISE EXCEPTION 'staff used register_tire_model';
  EXCEPTION WHEN SQLSTATE '42501' THEN
    NULL;
  END;
  BEGIN
    PERFORM public.register_brand_alias('${business}', '${michelin}', 'Staff Alias');
    RAISE EXCEPTION 'staff used register_brand_alias';
  EXCEPTION WHEN SQLSTATE '42501' THEN
    NULL;
  END;
  BEGIN
    PERFORM public.register_tire_model_alias('${business}', (SELECT id FROM public.tire_models WHERE model_name = 'Pilot Sport 333' LIMIT 1), 'Staff Model Alias');
    RAISE EXCEPTION 'staff used register_tire_model_alias';
  EXCEPTION WHEN SQLSTATE '42501' THEN
    NULL;
  END;
  BEGIN
    PERFORM public.create_brand_if_missing('${business}', 'Staff Legacy', 'C');
    RAISE EXCEPTION 'staff used create_brand_if_missing';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  IF EXISTS (SELECT 1 FROM public.brands WHERE name IN ('Staff Model', 'Staff Legacy'))
     OR EXISTS (SELECT 1 FROM public.brand_aliases WHERE alias_name IN ('Staff Alias', 'Staff Model Alias')) THEN
    RAISE EXCEPTION 'a legacy registration path stored a staff write';
  END IF;

  PERFORM set_config('mlaiko.uid', '${manager}', true);
  SET LOCAL ROLE authenticated;
  IF public.s42b33_probe_shared_write() IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'function ownership authorized an ordinary manager';
  END IF;
  PERFORM public.register_catalog_manufacturer('${business}', 'Manager Maker', ARRAY['Manager Alias']);
  IF NOT EXISTS (SELECT 1 FROM public.brands WHERE name = 'Manager Maker' AND tier = 'C') THEN
    RAISE EXCEPTION 'approved business manager could not register';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.brand_aliases AS alias
    JOIN public.brands AS brand ON brand.id = alias.brand_id
    WHERE brand.name = 'Manager Maker' AND alias.alias_name = 'Manager Alias'
  ) THEN
    RAISE EXCEPTION 'manager alias was not stored on the new manufacturer';
  END IF;
  BEGIN
    PERFORM public.register_catalog_manufacturer('${business}', 'Manager Maker', ARRAY['Manager Alias Two']);
    RAISE EXCEPTION 'manager attached a new alias to an existing manufacturer';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;
  PERFORM public.register_catalog_tire_model(
    '${business}',
    (SELECT id FROM public.brands WHERE name = 'Manager Maker'),
    'Manager Model',
    ARRAY['MM Alias']
  );
  IF NOT EXISTS (
    SELECT 1 FROM public.tire_model_aliases AS alias
    JOIN public.tire_models AS model ON model.id = alias.tire_model_id
    WHERE model.model_name = 'Manager Model' AND alias.alias_name = 'MM Alias'
  ) THEN
    RAISE EXCEPTION 'manager model alias was not stored';
  END IF;
  BEGIN
    PERFORM public.create_brand_if_missing('${business}', 'Manager Legacy', 'C');
    RAISE EXCEPTION 'manager bypassed registration through create_brand_if_missing';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  BEGIN
    PERFORM public.register_catalog_manufacturer('${otherBusiness}', 'Cross Business Maker', ARRAY[]::text[]);
    RAISE EXCEPTION 'manager registered into another business';
  EXCEPTION WHEN SQLSTATE '42501' THEN
    NULL;
  END;
  IF EXISTS (SELECT 1 FROM public.brands WHERE name = 'Cross Business Maker') THEN
    RAISE EXCEPTION 'cross-business registration left a manufacturer';
  END IF;

  BEGIN
    PERFORM public.register_tire_model('${business}', '${michelin}', 'Admin Only Model');
    RAISE EXCEPTION 'manager used the platform registration function';
  EXCEPTION WHEN SQLSTATE '42501' THEN
    NULL;
  END;

  BEGIN
    UPDATE public.brands SET name = 'Renamed Michelin' WHERE id = '${michelin}';
    RAISE EXCEPTION 'manager renamed a manufacturer';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  BEGIN
    DELETE FROM public.brands WHERE id = '${falken}';
    RAISE EXCEPTION 'manager deleted a manufacturer';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  BEGIN
    UPDATE public.tire_models SET brand_id = '${falken}' WHERE model_name = 'Pilot Sport 333' AND brand_id = '${michelin}';
    RAISE EXCEPTION 'manager reassigned a model';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  IF EXISTS (SELECT 1 FROM public.brands WHERE name = 'Renamed Michelin') THEN
    RAISE EXCEPTION 'manufacturer name changed';
  END IF;
END $$;
RESET ROLE;

SELECT set_config('mlaiko.uid', '', false);
SELECT set_config('mlaiko.role', 'anon', false);
SET ROLE anon;
DO $$
BEGIN
  PERFORM public.register_catalog_manufacturer('${business}', 'Anon Maker', ARRAY[]::text[]);
  RAISE EXCEPTION 'anonymous caller registered a manufacturer';
EXCEPTION WHEN insufficient_privilege THEN
  NULL;
END $$;
RESET ROLE;

SET ROLE service_role;
DO $$
DECLARE
  v_legacy uuid;
  v_conti integer;
BEGIN
  PERFORM set_config('mlaiko.uid', '${owner}', true);
  PERFORM set_config('mlaiko.role', 'service_role', true);
  BEGIN
    PERFORM public.register_catalog_manufacturer('${business}', 'Service Maker', ARRAY[]::text[]);
    RAISE EXCEPTION 'service_role executed registration';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  SELECT public.create_brand_if_missing('${business}', 'MICHELIN', 'A') INTO v_legacy;
  IF v_legacy IS DISTINCT FROM '${michelin}' THEN
    RAISE EXCEPTION 'legacy lookup did not return the existing manufacturer';
  END IF;
  IF (SELECT count(*) FROM public.brands WHERE public.catalog_normalize_name(name) = 'michelin') IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'legacy lookup duplicated Michelin';
  END IF;
  BEGIN
    PERFORM public.create_brand_if_missing('${business}', 'האנק', 'C');
    RAISE EXCEPTION 'legacy insert bypassed the alias guard';
  EXCEPTION WHEN unique_violation THEN
    NULL;
  END;
  BEGIN
    PERFORM public.create_brand_if_missing('${business}', 'Standard Tier Maker');
    RAISE EXCEPTION 'legacy default tier was stored';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;
  SELECT count(*) INTO v_conti FROM public.brands WHERE lower(name) = 'conti';
  PERFORM public.create_brand_if_missing('${business}', 'conti', 'A');
  IF (SELECT count(*) FROM public.brands WHERE lower(name) = 'conti') IS DISTINCT FROM v_conti THEN
    RAISE EXCEPTION 'legacy lookup changed the ambiguous conti rows';
  END IF;
  IF EXISTS (SELECT 1 FROM public.brands WHERE name IN ('Service Maker', 'Standard Tier Maker')) THEN
    RAISE EXCEPTION 'a denied legacy call left a manufacturer';
  END IF;
END $$;
RESET ROLE;

SELECT set_config('mlaiko.uid', '${owner}', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
UPDATE public.user_subscriptions SET status = 'cancelled' WHERE business_id = '${business}';
SET ROLE authenticated;
DO $$
BEGIN
  PERFORM public.register_catalog_manufacturer('${business}', 'Locked Maker', ARRAY[]::text[]);
  RAISE EXCEPTION 'locked business manager registered a manufacturer';
EXCEPTION WHEN SQLSTATE '42501' THEN
  NULL;
END $$;
RESET ROLE;
SELECT set_config('mlaiko.uid', '${admin}', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
SET ROLE authenticated;
DO $$
DECLARE
  v_alias uuid;
BEGIN
  IF public.s42b33_probe_shared_write() IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'platform administrator was not recognized inside a definer';
  END IF;
  IF (public.register_catalog_manufacturer('${business}', 'Admin Maker', ARRAY[]::text[])->>'outcome') IS DISTINCT FROM 'created' THEN
    RAISE EXCEPTION 'platform admin could not register when billing was closed';
  END IF;
  BEGIN
    PERFORM public.register_catalog_manufacturer('${business}', 'Michelin', ARRAY['Admin New Alias']);
    RAISE EXCEPTION 'platform admin attached a new alias through registration';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;
  IF EXISTS (SELECT 1 FROM public.brand_aliases WHERE alias_name = 'Admin New Alias') THEN
    RAISE EXCEPTION 'registration stored an admin alias on an existing manufacturer';
  END IF;
  SELECT public.register_brand_alias('${business}', '${michelin}', 'מישלן') INTO v_alias;
  IF v_alias IS DISTINCT FROM '${michelin}' THEN
    RAISE EXCEPTION 'platform admin alias path did not keep the existing identity';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.brand_aliases WHERE brand_id = '${michelin}' AND alias_name = 'מישלן') THEN
    RAISE EXCEPTION 'platform admin alias path did not store the alias';
  END IF;
END $$;
RESET ROLE;
UPDATE public.user_subscriptions SET status = 'active' WHERE business_id = '${business}';

SELECT set_config('mlaiko.uid', '${owner}', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
SET ROLE authenticated;
DO $$
BEGIN
  PERFORM public.catalog_set_product_manufacturer_at('${otherBusiness}', '${otherProduct}', '${falken}', '${michelin}');
  RAISE EXCEPTION 'cross-business product update was accepted';
EXCEPTION WHEN SQLSTATE '42501' THEN
  NULL;
END $$;
RESET ROLE;
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.brands WHERE name = 'Admin Maker') THEN
    RAISE EXCEPTION 'platform admin registration did not persist';
  END IF;
  IF EXISTS (SELECT 1 FROM public.brands WHERE name IN ('Locked Maker', 'Anon Maker', 'Service Maker', 'Staff Maker', 'Staff Model', 'Staff Legacy', 'Manager Legacy', 'Standard Tier Maker', 'Cross Business Maker', 'Other Maker', 'Atomic Maker', 'Different Model')) THEN
    RAISE EXCEPTION 'a denied registration left a catalog row';
  END IF;
  IF EXISTS (SELECT 1 FROM public.brand_aliases WHERE alias_name IN ('Hankook Local', 'Atomic Alias', 'Admin New Alias', 'Staff Alias', 'Manager Alias Two')) THEN
    RAISE EXCEPTION 'a rejected alias was stored';
  END IF;
  IF EXISTS (SELECT 1 FROM public.products WHERE id = '${otherProduct}' AND brand_id IS DISTINCT FROM '${michelin}') THEN
    RAISE EXCEPTION 'cross-business product manufacturer changed';
  END IF;
  IF EXISTS (SELECT 1 FROM public.products WHERE id = '${product}' AND brand_id IS DISTINCT FROM '${michelin}') THEN
    RAISE EXCEPTION 'registration changed the product manufacturer';
  END IF;
END $$;
`);
const proofResult = run(['-d', database, '-f', proof]);
if (proofResult.status !== 0) fail('registration proof failed', proofResult);
console.log('authorized_registration=PASS');
console.log('unauthorized_and_conflict=PASS');
console.log('provenance_hidden_from_other_business=PASS');
console.log('cross_business_product=DENIED');

const parallelName = 'S42B33 Parallel';
const one = sql('one.sql', `
SELECT set_config('mlaiko.uid', '${owner}', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
SET ROLE authenticated;
SELECT public.register_catalog_manufacturer('${business}', '${parallelName}', ARRAY[]::text[])->>'id';
`);
const two = sql('two.sql', `
SELECT set_config('mlaiko.uid', '${manager}', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
SET ROLE authenticated;
SELECT public.register_catalog_manufacturer('${business}', '${parallelName}', ARRAY[]::text[])->>'id';
`);
const first = spawn(psql, ['-h', '127.0.0.1', '-U', 'postgres', '-d', database, '-v', 'ON_ERROR_STOP=1', '-f', one], { env });
const second = spawn(psql, ['-h', '127.0.0.1', '-U', 'postgres', '-d', database, '-v', 'ON_ERROR_STOP=1', '-f', two], { env });
const finished = (child) => new Promise((resolve) => {
  let stdout = '';
  let stderr = '';
  child.stdout.on('data', (chunk) => { stdout += chunk; });
  child.stderr.on('data', (chunk) => { stderr += chunk; });
  child.on('close', (status) => resolve({ status, stdout, stderr }));
});
const [firstResult, secondResult] = await Promise.all([finished(first), finished(second)]);
if (firstResult.status !== 0 || secondResult.status !== 0) fail('concurrent registration failed', { stdout: `${firstResult.stdout}\n${secondResult.stdout}`, stderr: `${firstResult.stderr}\n${secondResult.stderr}` });
const lastId = (text) => {
  const found = text.match(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/g) || [];
  return found[found.length - 1] ?? '';
};
const firstId = lastId(firstResult.stdout);
const secondId = lastId(secondResult.stdout);
if (!firstId || firstId !== secondId) fail('concurrent registration did not return one identity', { stdout: `${firstResult.stdout}\n${secondResult.stdout}`, stderr: '' });
const counted = run(['-d', database, '-c', `SELECT count(*) = 1 FROM public.brands WHERE name = '${parallelName}'`]);
if (counted.status !== 0 || !counted.stdout.includes('t')) fail('concurrent registration created a duplicate', counted);
console.log('concurrent_registration=ONE_IDENTITY');

const kept = sql('kept.sql', `
SELECT name = 'האנק בדיקה' AS hebrew_kept FROM public.brands WHERE name = 'האנק בדיקה';
`);
const createdName = run(['-d', database, '-f', kept]);
if (createdName.status !== 0 || !createdName.stdout.includes('t')) fail('hebrew manufacturer did not survive until rollback', createdName);
if (run(['-d', database, '-f', lf('docs/v2/s42b33/04-rollback.UNAPPLIED.sql')]).status !== 0) fail('rollback failed');
const restored = run(['-d', database, '-f', sql('restored.sql', `
SELECT to_regprocedure('public.register_catalog_manufacturer(uuid,text,text[])') IS NULL
  AND to_regclass('public.catalog_registration_events') IS NOT NULL
  AND EXISTS (SELECT 1 FROM public.catalog_registration_events)
  AND EXISTS (SELECT 1 FROM public.brands WHERE name = 'האנק בדיקה')
  AND EXISTS (SELECT 1 FROM public.brand_aliases WHERE alias_name = 'האנק')
  AND EXISTS (SELECT 1 FROM public.brand_aliases WHERE brand_id = '${michelin}' AND alias_name = 'מישלן')
  AND NOT EXISTS (SELECT 1 FROM public.brand_aliases WHERE alias_name = 'Hankook Local')
  AND EXISTS (SELECT 1 FROM public.brands WHERE id = '${michelin}' AND name = 'Michelin')
  AND EXISTS (SELECT 1 FROM public.products WHERE id = '${product}' AND brand_id = '${michelin}')
  AND EXISTS (SELECT 1 FROM public.products WHERE id = '${otherProduct}' AND brand_id = '${michelin}')
  AND has_function_privilege('authenticated', 'public.create_brand_if_missing(uuid,text,text)', 'EXECUTE') AS rollback_kept_identities;
`)]);
if (restored.status !== 0 || !restored.stdout.includes('t')) fail('rollback removed a catalog identity or product association', restored);
console.log('rollback_keeps_identities=PASS');
const secondRollback = run(['-d', database, '-f', lf('docs/v2/s42b33/04-rollback.UNAPPLIED.sql')]);
if (secondRollback.status === 0) fail('a second rollback succeeded after the functions were gone', secondRollback);
const drifted = run(['-d', database, '-c', 'ALTER TABLE public.catalog_registration_events ADD COLUMN leaked text']);
if (drifted.status !== 0) fail('could not simulate a drifted provenance table', drifted);
const driftedInstall = run(['-d', database, '-f', lf('docs/v2/s42b33/02-migration.UNAPPLIED.sql')]);
if (driftedInstall.status === 0) fail('reinstall accepted a drifted provenance table', driftedInstall);
if (run(['-d', database, '-c', 'ALTER TABLE public.catalog_registration_events DROP COLUMN leaked']).status !== 0) fail('could not restore provenance shape');
if (run(['-d', database, '-f', lf('docs/v2/s42b33/02-migration.UNAPPLIED.sql')]).status !== 0) fail('reinstall of a valid provenance table failed');
const reinstalled = run(['-d', database, '-f', sql('reinstalled.sql', `
SELECT to_regprocedure('public.register_catalog_manufacturer(uuid,text,text[])') IS NOT NULL
  AND EXISTS (SELECT 1 FROM public.catalog_registration_events)
  AND EXISTS (SELECT 1 FROM public.brands WHERE name = 'האנק בדיקה')
  AND EXISTS (SELECT 1 FROM public.brand_aliases WHERE alias_name = 'האנק')
  AND NOT has_function_privilege('authenticated', 'public.create_brand_if_missing(uuid,text,text)', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.create_brand_if_missing(uuid,text,text)', 'EXECUTE') AS reinstall_kept_provenance;
`)]);
if (reinstalled.status !== 0 || !reinstalled.stdout.includes('t')) fail('reinstall changed provenance or identities', reinstalled);
console.log('reinstall_validates_provenance=PASS');
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${database}`]);
console.log('S42B33_REGISTRATION_PASS');
