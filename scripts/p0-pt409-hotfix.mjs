import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';

const psql = 'C:\\Program Files\\PostgreSQL\\15\\bin\\psql.exe';
const root = 'D:\\MLAIKO\\mlaiko-hi1';
const database = 'p0_pt409_hotfix';
const secretPath = `${process.env.LOCALAPPDATA}\\mlaiko-tire-spec-local\\secret.txt`;
const product = '15151515-1515-4151-8151-151515151515';
const business = '11111111-1111-4111-8111-111111111111';
const otherBusiness = '22222222-2222-4222-8222-222222222222';
const otherProduct = '17171717-1717-4171-8171-171717171717';
const michelin = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd';
const falken = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';
const owner = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const outsider = 'cccccccc-cccc-4ccc-8ccc-cccccccccc02';
const missingProduct = '99999999-9999-4999-8999-999999999999';

const password = readFileSync(secretPath, 'utf8').trim();
const env = { ...process.env, PGPASSWORD: password, PGCLIENTENCODING: 'UTF8' };
const run = (args, input) => spawnSync(psql, ['-h', '127.0.0.1', '-U', 'postgres', '-v', 'ON_ERROR_STOP=1', ...args], {
  env, encoding: 'utf8', input,
});
const fail = (label, result) => {
  console.log(label);
  console.log('status', result?.status, result?.error || '');
  console.log(result?.stdout || '');
  console.log(result?.stderr || '');
  run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${database}`]);
  process.exit(1);
};
const lf = (relative) => {
  const text = readFileSync(join(root, relative), 'utf8').replace(/\r\n/g, '\n');
  const path = join(mkdtempSync(join(tmpdir(), 'p0-')), relative.split(/[/\\]/).pop());
  writeFileSync(path, text, 'utf8');
  return path;
};
const sql = (name, text) => {
  const path = join(mkdtempSync(join(tmpdir(), 'p0-')), name);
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
if (run(['-d', database, '-f', lf('docs/v2/s42b2/02-migration.UNAPPLIED.sql')]).status !== 0) fail('s42b2 migration failed');
const preflight32 = run(['-d', database, '-f', lf('docs/v2/s42b3/01-preflight.READONLY.sql')]);
if (preflight32.status !== 0 || !preflight32.stdout.includes('"status": "PASS"')) fail('s42b3 preflight failed', preflight32);
const seed = sql('seed.sql', `
SELECT set_config('mlaiko.uid', '${owner}', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
INSERT INTO public.product_tire_specs (product_id, business_id, width_mm, aspect_ratio, rim_inch, construction, load_index, speed_rating)
VALUES ('${product}', '${business}', 205, 55, 16, 'R', 91, 'H');
SELECT set_config('mlaiko.uid', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', false);
SELECT set_config('mlaiko.role', 'service_role', false);
INSERT INTO public.product_tire_specs (product_id, business_id, width_mm, aspect_ratio, rim_inch, construction, load_index, speed_rating)
VALUES ('${otherProduct}', '${otherBusiness}', 195, 65, 15, 'R', 91, 'H')
ON CONFLICT (product_id) DO NOTHING;
`);
const seeded = run(['-d', database, '-f', seed]);
if (seeded.status !== 0) fail('seed failed', seeded);
if (run(['-d', database, '-f', lf('docs/v2/s42b3/02-migration.UNAPPLIED.sql')]).status !== 0) fail('s42b3 migration failed');
const verify32 = run(['-d', database, '-f', lf('docs/v2/s42b3/03-verify.READONLY.sql')]);
if (verify32.status !== 0 || !verify32.stdout.includes('"status": "PASS"')) fail('deployed baseline verify failed', verify32);
console.log('deployed_baseline=MATCH');

const gate = run(['-d', database, '-f', lf('docs/v2/p0-pt409-hotfix/01-preflight.READONLY.sql')]);
if (gate.status !== 0 || !gate.stdout.includes('PREFLIGHT PASS')) fail('hotfix preflight failed', gate);
console.log('hotfix_preflight=PASS');
if (run(['-d', database, '-f', lf('docs/v2/p0-pt409-hotfix/02-hotfix.UNAPPLIED.sql')]).status !== 0) fail('hotfix failed');
console.log('hotfix=APPLIED');

const behavior = sql('behavior.sql', `
SELECT set_config('mlaiko.uid', '${owner}', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
CREATE TEMP TABLE p0_marks (events integer, quantity integer, brand uuid, width integer);
INSERT INTO p0_marks
SELECT
  (SELECT count(*) FROM public.product_tire_spec_events),
  (SELECT quantity FROM public.products WHERE id = '${product}'),
  (SELECT brand_id FROM public.products WHERE id = '${product}'),
  (SELECT width_mm FROM public.product_tire_specs WHERE product_id = '${product}');

DO $$
DECLARE
  v_state text;
  v_message text;
BEGIN
  BEGIN
    PERFORM public.catalog_set_product_manufacturer_at('${business}', '${product}', '${falken}', '${falken}');
    RAISE EXCEPTION 'stale manufacturer correction succeeded';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE, v_message = MESSAGE_TEXT;
    IF v_state <> 'PT409' OR v_message <> 'manufacturer changed before correction' THEN
      RAISE EXCEPTION 'stale manufacturer % %', v_state, v_message;
    END IF;
  END;
END $$;

DO $$
BEGIN
  IF (SELECT brand_id FROM public.products WHERE id = '${product}') IS DISTINCT FROM '${michelin}'
     OR (SELECT quantity FROM public.products WHERE id = '${product}') IS DISTINCT FROM (SELECT quantity FROM p0_marks)
     OR (SELECT count(*) FROM public.product_tire_spec_events) IS DISTINCT FROM (SELECT events FROM p0_marks) THEN
    RAISE EXCEPTION 'stale manufacturer changed brand, quantity, or audit';
  END IF;
END $$;

SELECT set_config('mlaiko.uid', '${owner}', false);
SELECT public.catalog_set_product_manufacturer_at('${business}', '${product}', '${falken}', '${michelin}');
DO $$
BEGIN
  IF (SELECT brand_id FROM public.products WHERE id = '${product}') IS DISTINCT FROM '${falken}'
     OR (SELECT quantity FROM public.products WHERE id = '${product}') IS DISTINCT FROM (SELECT quantity FROM p0_marks) THEN
    RAISE EXCEPTION 'valid manufacturer correction failed';
  END IF;
END $$;

CREATE TEMP TABLE p0_expected (updated_at timestamptz);
INSERT INTO p0_expected SELECT updated_at FROM public.product_tire_specs WHERE product_id = '${product}';
UPDATE public.product_tire_specs SET width_mm = 225 WHERE product_id = '${product}';
DO $$
DECLARE
  v_state text;
  v_message text;
  v_expected timestamptz;
BEGIN
  SELECT updated_at INTO v_expected FROM p0_expected;
  BEGIN
    PERFORM public.confirm_product_tire_specification_at(
      '${business}', '${product}', NULL, 205, 55, 16, 'R', 91, 'H', NULL, NULL, NULL, NULL, 'verified', v_expected
    );
    RAISE EXCEPTION 'stale technical confirmation succeeded';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE, v_message = MESSAGE_TEXT;
    IF v_state <> 'PT409' OR v_message <> 'specification changed before confirmation' THEN
      RAISE EXCEPTION 'stale technical % %', v_state, v_message;
    END IF;
  END;
  IF (SELECT width_mm FROM public.product_tire_specs WHERE product_id = '${product}') <> 225
     OR (SELECT verification_state FROM public.product_tire_specs WHERE product_id = '${product}') = 'verified' THEN
    RAISE EXCEPTION 'stale technical confirmation overwrote the specification';
  END IF;
END $$;

DELETE FROM p0_expected;
INSERT INTO p0_expected SELECT updated_at FROM public.product_tire_specs WHERE product_id = '${product}';
SELECT public.confirm_product_tire_specification_at(
  '${business}', '${product}', NULL, 225, 55, 16, 'R', 91, 'H', NULL, NULL, NULL, NULL, 'verified',
  (SELECT updated_at FROM p0_expected)
);
DO $$
BEGIN
  IF (SELECT verification_state FROM public.product_tire_specs WHERE product_id = '${product}') <> 'verified'
     OR (SELECT verified_by FROM public.product_tire_specs WHERE product_id = '${product}') IS NULL
     OR (SELECT width_mm FROM public.product_tire_specs WHERE product_id = '${product}') <> 225 THEN
    RAISE EXCEPTION 'current technical confirmation failed';
  END IF;
END $$;

DELETE FROM p0_expected;
INSERT INTO p0_expected SELECT updated_at FROM public.product_tire_specs WHERE product_id = '${product}';
UPDATE public.product_tire_specs SET wet_grip_class = 'A', eu_label_applicability = 'applicable' WHERE product_id = '${product}';
DO $$
DECLARE
  v_state text;
  v_message text;
  v_expected timestamptz;
BEGIN
  SELECT updated_at INTO v_expected FROM p0_expected;
  BEGIN
    PERFORM public.confirm_product_tire_performance_at(
      '${business}', '${product}', 'B', 'B', 71, 'B', 'applicable', 'label', NULL, NULL, NULL, 'not_applicable', NULL, 'verified', v_expected
    );
    RAISE EXCEPTION 'stale performance confirmation succeeded';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE, v_message = MESSAGE_TEXT;
    IF v_state <> 'PT409' OR v_message <> 'specification changed before confirmation' THEN
      RAISE EXCEPTION 'stale performance % %', v_state, v_message;
    END IF;
  END;
  IF (SELECT wet_grip_class FROM public.product_tire_specs WHERE product_id = '${product}') IS DISTINCT FROM 'A'
     OR (SELECT performance_verification_state FROM public.product_tire_specs WHERE product_id = '${product}') = 'verified' THEN
    RAISE EXCEPTION 'stale performance confirmation overwrote the specification';
  END IF;
END $$;

DO $$
DECLARE
  v_state text;
  v_message text;
  v_before text;
BEGIN
  SELECT verification_state INTO v_before FROM public.product_tire_specs WHERE product_id = '${product}';
  BEGIN
    PERFORM public.verify_product_tire_spec(
      '${product}', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, now()
    );
    RAISE EXCEPTION 'legacy verification accepted a conflict';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE, v_message = MESSAGE_TEXT;
    IF v_state <> 'PT409' OR v_message <> 'specification or brand changed before verification' THEN
      RAISE EXCEPTION 'legacy verification % %', v_state, v_message;
    END IF;
  END;
  IF (SELECT verification_state FROM public.product_tire_specs WHERE product_id = '${product}') IS DISTINCT FROM v_before THEN
    RAISE EXCEPTION 'legacy verification changed verification state';
  END IF;
END $$;

DO $$
DECLARE
  v_state text;
  v_message text;
BEGIN
  PERFORM set_config('mlaiko.uid', '${outsider}', true);
  BEGIN
    PERFORM public.catalog_set_product_manufacturer_at('${business}', '${product}', '${michelin}', '${falken}');
    RAISE EXCEPTION 'outsider corrected a manufacturer';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE, v_message = MESSAGE_TEXT;
    IF v_state <> '42501' THEN
      RAISE EXCEPTION 'outsider manufacturer % %', v_state, v_message;
    END IF;
  END;
  BEGIN
    PERFORM public.confirm_product_tire_specification_at(
      '${otherBusiness}', '${otherProduct}', NULL, 195, 65, 15, 'R', 91, 'H', NULL, NULL, NULL, NULL, 'verified', now()
    );
    RAISE EXCEPTION 'cross-business confirmation succeeded';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE, v_message = MESSAGE_TEXT;
    IF v_state <> '42501' THEN
      RAISE EXCEPTION 'cross-business confirmation % %', v_state, v_message;
    END IF;
  END;
  BEGIN
    PERFORM public.verify_product_tire_spec('${missingProduct}', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, now());
    RAISE EXCEPTION 'legacy verification created a specification';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE, v_message = MESSAGE_TEXT;
    IF v_message <> 'access denied' OR v_state <> '42501' THEN
      RAISE EXCEPTION 'missing legacy verification % %', v_state, v_message;
    END IF;
  END;
  PERFORM set_config('mlaiko.uid', NULL, true);
  BEGIN
    PERFORM public.catalog_set_product_manufacturer_at('${business}', '${product}', '${michelin}', '${falken}');
    RAISE EXCEPTION 'anonymous manufacturer correction succeeded';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE;
    IF v_state <> '42501' THEN
      RAISE EXCEPTION 'anonymous manufacturer %', v_state;
    END IF;
  END;
END $$;

DO $$
BEGIN
  IF (SELECT quantity FROM public.products WHERE id = '${product}') IS DISTINCT FROM (SELECT quantity FROM p0_marks)
     OR (SELECT brand_id FROM public.products WHERE id = '${product}') IS DISTINCT FROM '${falken}' THEN
    RAISE EXCEPTION 'stock or manufacturer result drifted';
  END IF;
END $$;
`);
const behaved = run(['-d', database, '-f', behavior]);
if (behaved.status !== 0) fail('behavior failed', behaved);
console.log('behavior=PASS');
const verified = run(['-d', database, '-f', lf('docs/v2/p0-pt409-hotfix/03-verify.READONLY.sql')]);
if (verified.status !== 0 || !verified.stdout.includes('VERIFY PASS')) fail('hotfix verify failed', verified);
console.log('hotfix_verify=PASS');

const refused = run(['-d', database, '-f', lf('docs/v2/p0-pt409-hotfix/06-targeted-termination.UNAPPLIED.sql')]);
const refusedText = `${refused.stdout}\n${refused.stderr}`;
if (!refusedText.includes('termination refused: approval is withheld')) fail('termination script did not refuse', refused);
console.log('termination_default=REFUSED');

const prints = sql('prints.sql', `
SELECT signature,
       md5(replace(pg_get_functiondef(to_regprocedure(signature)), E'\\r\\n', E'\\n')) AS exact_fingerprint,
       md5(regexp_replace(pg_get_functiondef(to_regprocedure(signature)), '[[:space:]]+', ' ', 'g')) AS b4_whitespace_fingerprint
FROM (VALUES
  ('public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)'),
  ('public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamptz)'),
  ('public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)'),
  ('public.verify_product_tire_spec(uuid,uuid,text,integer,integer,numeric,integer,integer,text,text[],text,timestamptz)')
) AS required(signature)
ORDER BY signature;
`);
const printed = run(['-d', database, '-f', prints]);
if (printed.status !== 0) fail('fingerprint print failed', printed);
console.log(printed.stdout);
if (run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${database}`]).status !== 0) fail('drop failed');
console.log('P0_PT409_PASS');
console.log('postgrest_http=NOT_AVAILABLE');
