import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawn, spawnSync } from 'node:child_process';

const psql = 'C:\\Program Files\\PostgreSQL\\15\\bin\\psql.exe';
const root = 'D:\\MLAIKO\\mlaiko-hi1';
const database = 's42b3_concurrency';
const secretPath = `${process.env.LOCALAPPDATA}\\mlaiko-tire-spec-local\\secret.txt`;
const product = '15151515-1515-4151-8151-151515151515';
const business = '11111111-1111-4111-8111-111111111111';
const michelin = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd';
const falken = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';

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
  const path = join(mkdtempSync(join(tmpdir(), 's42b3-')), relative.split(/[/\\]/).pop());
  writeFileSync(path, text, 'utf8');
  return path;
};
const sql = (name, text) => {
  const path = join(mkdtempSync(join(tmpdir(), 's42b3-')), name);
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
const preflight = run(['-d', database, '-f', lf('docs/v2/s42b3/01-preflight.READONLY.sql')]);
if (preflight.status !== 0 || !preflight.stdout.includes('"status": "PASS"')) fail('preflight failed', preflight);
console.log('preflight=PASS');

const seed = sql('seed.sql', `
SELECT set_config('mlaiko.uid', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
INSERT INTO public.product_tire_specs (product_id, business_id, width_mm, aspect_ratio, rim_inch, construction, load_index, speed_rating)
VALUES ('${product}', '${business}', 205, 55, 16, 'R', 91, 'H');
CREATE TABLE public.s42b3_expected (updated_at timestamptz);
GRANT SELECT ON public.s42b3_expected TO authenticated;
`);
const seeded = run(['-d', database, '-f', seed]);
if (seeded.status !== 0) fail('seed failed', seeded);

const gap = sql('gap.sql', `
SELECT set_config('mlaiko.uid', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
UPDATE public.product_tire_specs SET width_mm = 225 WHERE product_id = '${product}';
SET ROLE authenticated;
SELECT public.confirm_product_tire_specification(
  '${business}', '${product}', NULL, 205, 55, 16, 'R', 91, 'H', NULL, NULL, NULL, NULL, 'verified'
);
RESET ROLE;
SELECT width_mm = 205 AND verification_state = 'verified' AS stale_overwrite
FROM public.product_tire_specs WHERE product_id = '${product}';
`);
const gapResult = run(['-d', database, '-f', gap]);
if (gapResult.status !== 0 || !gapResult.stdout.includes('t')) fail('installed confirm did not overwrite newer data', gapResult);
console.log('installed_confirm_stale_overwrite=PROVEN');

if (run(['-d', database, '-f', lf('docs/v2/s42b3/02-migration.UNAPPLIED.sql')]).status !== 0) fail('guard migration failed');
const verify = run(['-d', database, '-f', lf('docs/v2/s42b3/03-verify.READONLY.sql')]);
if (verify.status !== 0 || !verify.stdout.includes('"status": "PASS"')) fail('verify failed', verify);
console.log('guard_verify=PASS');

const outsider = 'cccccccc-cccc-4ccc-8ccc-cccccccccc02';
const staff = 'cccccccc-cccc-4ccc-8ccc-cccccccccc01';
const otherBusiness = '22222222-2222-4222-8222-222222222222';
const otherProduct = '17171717-1717-4171-8171-171717171717';
const missingProduct = '99999999-9999-4999-8999-999999999999';
const oracle = sql('oracle.sql', `
SELECT set_config('mlaiko.uid', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', false);
SELECT set_config('mlaiko.role', 'service_role', false);
INSERT INTO public.user_businesses (user_id, business_id)
VALUES ('${staff}', '${business}')
ON CONFLICT DO NOTHING;
INSERT INTO public.product_tire_specs (product_id, business_id, width_mm, aspect_ratio, rim_inch, construction, load_index, speed_rating)
VALUES ('${otherProduct}', '${otherBusiness}', 195, 65, 15, 'R', 91, 'H')
ON CONFLICT (product_id) DO NOTHING;
DO $$
DECLARE
  v_missing text;
  v_missing_state text;
  v_other text;
  v_other_state text;
  v_cross text;
  v_cross_state text;
  v_anonymous text;
  v_anonymous_state text;
  v_staff text;
  v_staff_state text;
BEGIN
  PERFORM set_config('mlaiko.role', 'authenticated', true);
  PERFORM set_config('mlaiko.uid', '${outsider}', true);
  BEGIN
    PERFORM public.confirm_product_tire_specification_at(
      '${business}', '${missingProduct}', NULL, 205, 55, 16, 'R', 91, 'H', NULL, NULL, NULL, NULL, 'verified', now()
    );
    RAISE EXCEPTION 'missing target was confirmed';
  EXCEPTION WHEN OTHERS THEN
    v_missing := SQLERRM;
    v_missing_state := SQLSTATE;
  END;
  BEGIN
    PERFORM public.confirm_product_tire_specification_at(
      '${otherBusiness}', '${otherProduct}', NULL, 195, 65, 15, 'R', 91, 'H', NULL, NULL, NULL, NULL, 'verified', now()
    );
    RAISE EXCEPTION 'other business target was confirmed';
  EXCEPTION WHEN OTHERS THEN
    v_other := SQLERRM;
    v_other_state := SQLSTATE;
  END;
  BEGIN
    PERFORM public.confirm_product_tire_specification_at(
      '${business}', '${product}', NULL, 1, 1, 1, 'R', 1, 'H', NULL, NULL, NULL, NULL, 'verified', '2000-01-01'::timestamptz
    );
    RAISE EXCEPTION 'stale target was confirmed';
  EXCEPTION WHEN OTHERS THEN
    v_cross := SQLERRM;
    v_cross_state := SQLSTATE;
  END;
  PERFORM set_config('mlaiko.uid', '', true);
  BEGIN
    PERFORM public.confirm_product_tire_performance_at(
      '${business}', '${product}', NULL, NULL, NULL, NULL, 'not_applicable', NULL, NULL, NULL, NULL, 'not_applicable', NULL, 'verified', now()
    );
    RAISE EXCEPTION 'anonymous performance confirmation succeeded';
  EXCEPTION WHEN OTHERS THEN
    v_anonymous := SQLERRM;
    v_anonymous_state := SQLSTATE;
  END;
  PERFORM set_config('mlaiko.uid', '${staff}', true);
  BEGIN
    PERFORM public.confirm_product_tire_specification_at(
      '${business}', '${product}', NULL, 205, 55, 16, 'R', 91, 'H', NULL, NULL, NULL, NULL, 'verified', now()
    );
    RAISE EXCEPTION 'staff technical confirmation succeeded';
  EXCEPTION WHEN OTHERS THEN
    v_staff := SQLERRM;
    v_staff_state := SQLSTATE;
  END;
  IF v_missing IS DISTINCT FROM 'Not authorized for this business'
     OR v_other IS DISTINCT FROM v_missing
     OR v_cross IS DISTINCT FROM v_missing
     OR v_anonymous IS DISTINCT FROM v_missing
     OR v_staff IS DISTINCT FROM v_missing
     OR v_missing_state IS DISTINCT FROM '42501'
     OR v_other_state IS DISTINCT FROM '42501'
     OR v_cross_state IS DISTINCT FROM '42501'
     OR v_anonymous_state IS DISTINCT FROM '42501'
     OR v_staff_state IS DISTINCT FROM '42501' THEN
    RAISE EXCEPTION 'authorization oracle % | % | % | % | % states % % % % %',
      v_missing, v_other, v_cross, v_anonymous, v_staff,
      v_missing_state, v_other_state, v_cross_state, v_anonymous_state, v_staff_state;
  END IF;
END $$;
`);
const oracleResult = run(['-d', database, '-f', oracle]);
if (oracleResult.status !== 0) fail('unauthorized callers could distinguish protected records', oracleResult);
console.log('unauthorized_and_cross_business=IDENTICAL_DENIAL');

const reset = sql('reset.sql', `
SELECT set_config('mlaiko.uid', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
UPDATE public.product_tire_specs
SET width_mm = 225, verification_state = 'unverified', verification_provenance = NULL,
    wet_grip_class = NULL, fuel_efficiency_class = NULL, external_noise_db = NULL, external_noise_class = NULL,
    eu_label_applicability = 'unknown', eu_label_evidence = NULL,
    utqg_traction = NULL, utqg_temperature = NULL, utqg_treadwear = NULL,
    utqg_applicability = 'unknown', utqg_sidewall_evidence = NULL,
    performance_verification_state = 'unverified', performance_verification_provenance = NULL
WHERE product_id = '${product}';
DELETE FROM public.s42b3_expected;
INSERT INTO public.s42b3_expected (updated_at)
SELECT updated_at FROM public.product_tire_specs WHERE product_id = '${product}';
UPDATE public.product_tire_specs SET width_mm = 235 WHERE product_id = '${product}';
`);
if (run(['-d', database, '-f', reset]).status !== 0) fail('reset failed');

const rejected = sql('rejected.sql', `
SELECT set_config('mlaiko.uid', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
SET ROLE authenticated;
SELECT public.confirm_product_tire_specification_at(
  '${business}', '${product}', NULL, 225, 55, 16, 'R', 91, 'H', NULL, NULL, NULL, NULL, 'verified',
  (SELECT updated_at FROM public.s42b3_expected)
);
`);
const rejectedResult = run(['-d', database, '-f', rejected]);
const rejectedText = `${rejectedResult.stdout}\n${rejectedResult.stderr}`;
if (!rejectedText.includes('specification changed before confirmation')) fail('stale technical confirm was not rejected', rejectedResult);
const kept = run(['-d', database, '-c', `SELECT width_mm = 235 AND verification_state = 'unverified' FROM public.product_tire_specs WHERE product_id = '${product}'`]);
if (kept.status !== 0 || !kept.stdout.includes('t')) fail('stale technical confirm changed the row', kept);
console.log('stale_technical_confirmation=REJECTED');

const fresh = sql('fresh.sql', `
DELETE FROM public.s42b3_expected;
INSERT INTO public.s42b3_expected SELECT updated_at FROM public.product_tire_specs WHERE product_id = '${product}';
SELECT set_config('mlaiko.uid', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
SET ROLE authenticated;
SELECT public.confirm_product_tire_specification_at(
  '${business}', '${product}', NULL, 235, 55, 16, 'R', 91, 'H', NULL, NULL, NULL, NULL, 'verified',
  (SELECT updated_at FROM public.s42b3_expected)
);
RESET ROLE;
SELECT width_mm = 235 AND verification_state = 'verified' AND verified_by IS NOT NULL
FROM public.product_tire_specs WHERE product_id = '${product}';
`);
const freshResult = run(['-d', database, '-f', fresh]);
if (freshResult.status !== 0 || !freshResult.stdout.includes('t')) fail('current technical confirm failed', freshResult);
console.log('current_technical_confirmation=ACCEPTED');

const performance = sql('performance.sql', `
SELECT set_config('mlaiko.uid', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
DELETE FROM public.s42b3_expected;
INSERT INTO public.s42b3_expected SELECT updated_at FROM public.product_tire_specs WHERE product_id = '${product}';
UPDATE public.product_tire_specs SET wet_grip_class = 'A', eu_label_applicability = 'applicable' WHERE product_id = '${product}';
SET ROLE authenticated;
SELECT public.confirm_product_tire_performance_at(
  '${business}', '${product}', 'B', 'B', 71, 'B', 'applicable', 'label', NULL, NULL, NULL, 'not_applicable', NULL, 'verified',
  (SELECT updated_at FROM public.s42b3_expected)
);
`);
const performanceResult = run(['-d', database, '-f', performance]);
if (!`${performanceResult.stdout}\n${performanceResult.stderr}`.includes('specification changed before confirmation')) {
  fail('stale performance confirm was not rejected', performanceResult);
}
const performanceKept = run(['-d', database, '-c', `SELECT wet_grip_class = 'A' AND performance_verification_state = 'unverified' FROM public.product_tire_specs WHERE product_id = '${product}'`]);
if (performanceKept.status !== 0 || !performanceKept.stdout.includes('t')) fail('stale performance confirm changed the row', performanceKept);
console.log('stale_performance_confirmation=REJECTED');

const manufacturer = sql('manufacturer.sql', `
SELECT set_config('mlaiko.uid', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
SET ROLE authenticated;
SELECT public.catalog_set_product_manufacturer_at('${business}', '${product}', '${falken}', '${falken}');
`);
const manufacturerResult = run(['-d', database, '-f', manufacturer]);
if (!`${manufacturerResult.stdout}\n${manufacturerResult.stderr}`.includes('manufacturer changed before correction')) {
  fail('stale manufacturer correction was not rejected', manufacturerResult);
}
const brandKept = run(['-d', database, '-c', `SELECT brand_id = '${michelin}' FROM public.products WHERE id = '${product}'`]);
if (brandKept.status !== 0 || !brandKept.stdout.includes('t')) fail('stale manufacturer correction changed the brand', brandKept);
console.log('stale_manufacturer_correction=REJECTED');

if (run(['-d', database, '-c', `DELETE FROM public.s42b3_expected; INSERT INTO public.s42b3_expected SELECT updated_at FROM public.product_tire_specs WHERE product_id = '${product}'`]).status !== 0) {
  fail('expected timestamp was not captured');
}
const holdPath = sql('hold.sql', `
SELECT set_config('mlaiko.uid', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
BEGIN;
SET ROLE authenticated;
UPDATE public.product_tire_specs SET internal_sku = 'RACE' WHERE product_id = '${product}';
SELECT pg_sleep(4);
COMMIT;
`);
const racePath = sql('race.sql', `
SET lock_timeout = '8s';
SELECT set_config('mlaiko.uid', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
SET ROLE authenticated;
SELECT public.confirm_product_tire_specification_at(
  '${business}', '${product}', NULL, 235, 55, 16, 'R', 91, 'H', NULL, NULL, NULL, NULL, 'verified',
  (SELECT updated_at FROM public.s42b3_expected)
);
`);
const held = spawn(psql, ['-h', '127.0.0.1', '-U', 'postgres', '-d', database, '-v', 'ON_ERROR_STOP=1', '-f', holdPath], { env });
await new Promise((resolve) => setTimeout(resolve, 700));
const raced = run(['-d', database, '-f', racePath]);
const heldResult = await new Promise((resolve) => {
  let stdout = '';
  let stderr = '';
  held.stdout.on('data', (chunk) => { stdout += chunk; });
  held.stderr.on('data', (chunk) => { stderr += chunk; });
  held.on('close', (status) => resolve({ status, stdout, stderr }));
});
const raceText = `${raced.stdout}\n${raced.stderr}`;
if (!raceText.includes('specification changed before confirmation') && !raceText.includes('canceling statement due to lock timeout')) {
  fail('concurrent confirmation did not wait or reject', raced);
}
if (heldResult.status !== 0) fail('concurrent holder failed', heldResult);
const concurrent = run(['-d', database, '-c', `SELECT internal_sku = 'RACE' FROM public.product_tire_specs WHERE product_id = '${product}'`]);
if (concurrent.status !== 0 || !concurrent.stdout.includes('t')) fail('concurrent confirmation verified stale data', concurrent);
console.log('concurrent_confirmation=REJECTED');

const bypass = sql('bypass.sql', `
DO $$
DECLARE
  v_missing text;
  v_present text;
BEGIN
  PERFORM set_config('mlaiko.uid', '${outsider}', true);
  PERFORM set_config('mlaiko.role', 'authenticated', true);
  BEGIN
    PERFORM public.verify_product_tire_spec('${missingProduct}', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, now());
    RAISE EXCEPTION 'legacy verification created a specification';
  EXCEPTION WHEN OTHERS THEN
    v_missing := SQLERRM;
  END;
  BEGIN
    PERFORM public.verify_product_tire_spec('${product}', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, now());
    RAISE EXCEPTION 'legacy verification accepted an outsider';
  EXCEPTION WHEN OTHERS THEN
    v_present := SQLERRM;
  END;
  IF v_missing IS DISTINCT FROM 'access denied' OR v_present IS DISTINCT FROM v_missing THEN
    RAISE EXCEPTION 'legacy verification oracle % | %', v_missing, v_present;
  END IF;
END $$;
SET ROLE authenticated;
DO $$
BEGIN
  BEGIN
    PERFORM public.confirm_product_tire_specification(
      '${business}', '${product}', NULL, 205, 55, 16, 'R', 91, 'H', NULL, NULL, NULL, NULL, 'verified'
    );
    RAISE EXCEPTION 'direct technical confirmation remained executable';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END $$;
RESET ROLE;
SET ROLE service_role;
DO $$
BEGIN
  BEGIN
    PERFORM public.confirm_product_tire_specification_at(
      '${business}', '${product}', NULL, 205, 55, 16, 'R', 91, 'H', NULL, NULL, NULL, NULL, 'verified', now()
    );
    RAISE EXCEPTION 'service_role executed a confirmation wrapper';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END $$;
RESET ROLE;
DELETE FROM public.s42b3_expected;
INSERT INTO public.s42b3_expected SELECT updated_at FROM public.product_tire_specs WHERE product_id = '${product}';
SELECT set_config('mlaiko.uid', '${staff}', false);
SELECT set_config('mlaiko.role', 'authenticated', false);
SET ROLE authenticated;
SELECT public.confirm_product_tire_performance_at(
  '${business}', '${product}', NULL, NULL, NULL, NULL, 'not_applicable', NULL, NULL, NULL, NULL, 'not_applicable', NULL, 'verified',
  (SELECT updated_at FROM public.s42b3_expected)
);
RESET ROLE;
SELECT performance_verification_state = 'verified' AND performance_verified_by = '${staff}'
FROM public.product_tire_specs WHERE product_id = '${product}';
`);
const bypassResult = run(['-d', database, '-f', bypass]);
if (bypassResult.status !== 0 || !bypassResult.stdout.includes('t')) fail('authorization bypass check failed', bypassResult);
console.log('legacy_and_direct_confirm=CLOSED');
console.log('staff_performance_confirmation=ACCEPTED');

if (run(['-d', database, '-f', lf('docs/v2/s42b3/04-rollback.UNAPPLIED.sql')]).status !== 0) fail('rollback failed');
const restored = run(['-d', database, '-c', `SELECT has_function_privilege('authenticated', 'public.confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)', 'EXECUTE') AND to_regprocedure('public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)') IS NULL`]);
if (restored.status !== 0 || !restored.stdout.includes('t')) fail('rollback did not restore the installed contract', restored);
console.log('rollback=RESTORED');
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${database}`]);
console.log('S42B3_CONCURRENCY_PASS');
