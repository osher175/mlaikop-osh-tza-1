import { readFileSync, writeFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';

const psql = 'C:\\Program Files\\PostgreSQL\\15\\bin\\psql.exe';
const secretPath = `${process.env.LOCALAPPDATA}\\mlaiko-tire-spec-local\\secret.txt`;
const database = 'reports_revenue_integrity_gate';
let password = '';
try {
  password = readFileSync(secretPath, 'utf8').trim();
} catch {
  console.log('ISOLATED_DB_UNAVAILABLE: local PostgreSQL password file is missing');
  process.exit(0);
}

const env = { ...process.env, PGPASSWORD: password };
const run = (args, input) => spawnSync(psql, ['-h', '127.0.0.1', '-U', 'postgres', '-v', 'ON_ERROR_STOP=1', ...args], {
  env,
  encoding: 'utf8',
  input,
});

const dropDb = () => run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${database}`]);
const drop = dropDb();
if (drop.status !== 0) {
  console.log('ISOLATED_DB_UNAVAILABLE: local PostgreSQL did not accept the connection');
  process.exit(0);
}
const created = run(['-d', 'postgres', '-c', `CREATE DATABASE ${database}`]);
if (created.status !== 0) {
  console.log(created.stderr || created.stdout);
  process.exit(1);
}

const fail = (label, result) => {
  console.log(label);
  console.log(result.stdout);
  console.log(result.stderr);
  dropDb();
  process.exit(1);
};

const fixture = `
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    CREATE ROLE authenticated NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    CREATE ROLE anon NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    CREATE ROLE service_role NOLOGIN;
  END IF;
END $$;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT NULLIF(current_setting('mlaiko.uid', true), '')::uuid
$$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$
  SELECT NULLIF(current_setting('mlaiko.role', true), '')
$$;
CREATE TYPE public.user_role AS ENUM ('admin');
CREATE FUNCTION public.has_role_or_higher(public.user_role, uuid) RETURNS boolean
LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE TABLE public.businesses (id uuid PRIMARY KEY, owner_id uuid);
CREATE TABLE public.user_businesses (business_id uuid, user_id uuid);
CREATE TABLE public.business_users (business_id uuid, user_id uuid, status text);
INSERT INTO public.businesses VALUES
  ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),
  ('dddddddd-dddd-4ddd-8ddd-dddddddddddd', NULL),
  ('0ed7a81d-cd0b-45fe-9ed7-6961412a7f5f', NULL);
CREATE FUNCTION public.sale_cost_known(p_cost numeric, p_reference_type text)
RETURNS boolean LANGUAGE sql IMMUTABLE AS $known$
  SELECT CASE
    WHEN p_reference_type = 'legacy_sale_request' THEN p_cost IS NOT NULL
    ELSE p_cost IS NOT NULL AND p_cost > 0
  END;
$known$;
CREATE TABLE public.brands (id uuid PRIMARY KEY, name text);
CREATE TABLE public.product_categories (id uuid PRIMARY KEY, name text);
CREATE TABLE public.suppliers (id uuid PRIMARY KEY, name text);
CREATE TABLE public.products (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL,
  name text NOT NULL,
  cost numeric(14, 2),
  supplier_id uuid,
  brand_id uuid,
  product_category_id uuid
);
CREATE TABLE public.sale_transactions (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL,
  status text NOT NULL,
  reversed_at timestamptz,
  sold_at timestamptz NOT NULL
);
CREATE TABLE public.sale_lines (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL,
  transaction_id uuid NOT NULL,
  product_id uuid NOT NULL,
  position integer NOT NULL,
  quantity integer NOT NULL,
  unit_price_gross_ils numeric(16, 2) NOT NULL,
  vat_rate numeric(6, 4) NOT NULL,
  unit_cost_ils numeric(14, 2),
  line_revenue_gross_ils numeric(16, 2) NOT NULL,
  line_revenue_net_ils numeric(16, 2) NOT NULL,
  line_vat_ils numeric(16, 2) NOT NULL,
  line_cost_ex_vat_ils numeric(16, 2)
);
CREATE TABLE public.inventory_actions (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL,
  product_id uuid,
  action_type text,
  quantity_changed integer,
  sale_total_ils numeric(14, 2),
  cost_snapshot_ils numeric(14, 2),
  purchase_unit_ils numeric(14, 2),
  purchase_total_ils numeric(14, 2),
  timestamp timestamptz,
  reference_type text,
  reference_id uuid,
  is_reversal boolean NOT NULL DEFAULT false,
  reversed_at timestamptz
);
INSERT INTO public.brands VALUES ('55555555-5555-4555-8555-555555555555', 'Michelin');
INSERT INTO public.products VALUES
  ('11111111-1111-4111-8111-111111111111', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'Legacy Tire', 40, NULL, NULL, NULL),
  ('22222222-2222-4222-8222-222222222222', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'Quick Tire', 100, NULL, '55555555-5555-4555-8555-555555555555', NULL),
  ('33333333-3333-4333-8333-333333333333', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'Other Tire', 10, NULL, NULL, NULL),
  ('44444444-4444-4444-8444-444444444444', 'dddddddd-dddd-4ddd-8ddd-dddddddddddd', 'Other Business', 100, NULL, NULL, NULL),
  ('99999999-9999-4999-8999-999999999999', '0ed7a81d-cd0b-45fe-9ed7-6961412a7f5f', 'Peer Tire', 40, NULL, NULL, NULL);
INSERT INTO public.sale_transactions VALUES
  ('66666666-6666-4666-8666-666666666661', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'completed', NULL, '2026-12-10 12:00:00+02'),
  ('66666666-6666-4666-8666-666666666662', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'completed', NULL, '2026-12-09 22:30:00+00'),
  ('66666666-6666-4666-8666-666666666663', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'reversed', '2026-12-10 13:05:00+02', '2026-12-10 13:00:00+02'),
  ('66666666-6666-4666-8666-666666666664', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'cancelled', NULL, '2026-12-10 13:30:00+02'),
  ('66666666-6666-4666-8666-666666666665', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'completed', NULL, '2026-12-10 14:00:00+02'),
  ('66666666-6666-4666-8666-666666666666', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'completed', NULL, '2026-12-10 15:00:00+02'),
  ('66666666-6666-4666-8666-666666666667', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'completed', NULL, '2026-12-10 16:00:00+02'),
  ('66666666-6666-4666-8666-666666666668', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'completed', NULL, '2026-12-11 00:00:00+02');
INSERT INTO public.sale_lines VALUES
  ('77777777-7777-4777-8777-777777777771', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '66666666-6666-4666-8666-666666666661', '22222222-2222-4222-8222-222222222222', 1, 3, 216.67, 0.1800, 100, 650.00, 550.85, 99.15, 300.00),
  ('77777777-7777-4777-8777-777777777772', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '66666666-6666-4666-8666-666666666662', '33333333-3333-4333-8333-333333333333', 1, 1, 10.00, 0.1800, 4, 10.00, 8.47, 1.53, 4.00),
  ('77777777-7777-4777-8777-777777777773', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '66666666-6666-4666-8666-666666666663', '33333333-3333-4333-8333-333333333333', 1, 1, 100.00, 0.1800, 10, 100.00, 84.75, 15.25, 10.00),
  ('77777777-7777-4777-8777-777777777774', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '66666666-6666-4666-8666-666666666664', '33333333-3333-4333-8333-333333333333', 1, 1, 40.00, 0.1800, NULL, 40.00, 33.90, 6.10, NULL),
  ('77777777-7777-4777-8777-777777777775', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '66666666-6666-4666-8666-666666666665', '33333333-3333-4333-8333-333333333333', 1, 1, 50.00, 0.1800, NULL, 50.00, 42.37, 7.63, NULL),
  ('77777777-7777-4777-8777-777777777776', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '66666666-6666-4666-8666-666666666666', '33333333-3333-4333-8333-333333333333', 1, 1, 20.00, 0.1800, 0, 20.00, 16.95, 3.05, 0.00),
  ('77777777-7777-4777-8777-777777777777', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '66666666-6666-4666-8666-666666666667', '33333333-3333-4333-8333-333333333333', 1, 1, 80.00, 0.1800, 10, 80.00, 67.80, 12.20, 10.00),
  ('77777777-7777-4777-8777-777777777778', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '66666666-6666-4666-8666-666666666668', '33333333-3333-4333-8333-333333333333', 1, 1, 7.00, 0.1800, 1, 7.00, 5.93, 1.07, 1.00);
INSERT INTO public.inventory_actions (
  id, business_id, product_id, action_type, quantity_changed, sale_total_ils, cost_snapshot_ils,
  timestamp, reference_type, reference_id, is_reversal, reversed_at
) VALUES
  ('88888888-8888-4888-8888-888888888881', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '11111111-1111-4111-8111-111111111111', 'sale', -1, 118.00, 40, '2026-12-10 10:00:00+02', 'legacy_sale_request', NULL, false, NULL),
  ('88888888-8888-4888-8888-888888888882', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '22222222-2222-4222-8222-222222222222', 'sale', -3, NULL, 100, '2026-12-10 12:00:00+02', 'sale_transaction', '66666666-6666-4666-8666-666666666661', false, NULL),
  ('88888888-8888-4888-8888-888888888883', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '33333333-3333-4333-8333-333333333333', 'sale', -1, NULL, 4, '2026-12-09 22:30:00+00', 'sale_transaction', '66666666-6666-4666-8666-666666666662', false, NULL),
  ('88888888-8888-4888-8888-888888888884', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '33333333-3333-4333-8333-333333333333', 'sale', -1, NULL, 10, '2026-12-10 13:00:00+02', 'sale_transaction', '66666666-6666-4666-8666-666666666663', false, '2026-12-10 13:05:00+02'),
  ('88888888-8888-4888-8888-888888888885', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '33333333-3333-4333-8333-333333333333', 'sale', -1, 80.00, 10, '2026-12-10 16:00:00+02', 'sale_transaction', '66666666-6666-4666-8666-666666666667', false, NULL),
  ('88888888-8888-4888-8888-888888888886', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '33333333-3333-4333-8333-333333333333', 'sale', -1, 80.00, 10, '2026-12-10 16:00:00+02', 'sale_transaction', '66666666-6666-4666-8666-666666666667', false, NULL),
  ('88888888-8888-4888-8888-888888888887', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '11111111-1111-4111-8111-111111111111', 'sale', -1, 40.00, 0, '2026-12-12 10:00:00+02', 'legacy_sale_request', NULL, false, NULL),
  ('88888888-8888-4888-8888-888888888888', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '11111111-1111-4111-8111-111111111111', 'sale', -1, 30.00, 0, '2026-12-13 10:00:00+02', NULL, NULL, false, NULL),
  ('88888888-8888-4888-8888-888888888889', 'dddddddd-dddd-4ddd-8ddd-dddddddddddd', '44444444-4444-4444-8444-444444444444', 'sale', -1, 999.00, 100, '2026-12-10 11:00:00+02', 'legacy_sale_request', NULL, false, NULL),
  ('88888888-8888-4888-8888-888888888890', '0ed7a81d-cd0b-45fe-9ed7-6961412a7f5f', '99999999-9999-4999-8999-999999999999', 'sale', -1, 118.00, 40, '2026-06-15 12:00:00+02', 'legacy_sale_request', NULL, false, NULL);
`;

const built = run(['-d', database, '-c', fixture]);
if (built.status !== 0) fail('fixture', built);

const shown = spawnSync('git', ['show', 'HEAD:supabase/migrations/20260809091239_e21e7464-ac81-4e3a-84b1-197c7e037d8f.sql'], {
  encoding: 'utf8',
});
if (shown.status !== 0) fail('git show', shown);
const gitSql = shown.stdout.replace(/\r\n/g, '\n');
const accessStart = gitSql.indexOf('CREATE OR REPLACE FUNCTION public.can_access_business_analytics');
const marker = 'CREATE OR REPLACE FUNCTION public.reports_aggregate';
const accessPath = `${process.env.TEMP}\\mlaiko-access-function.sql`;
writeFileSync(accessPath, gitSql.slice(accessStart, gitSql.indexOf(marker)));
const accessInstalled = run(['-d', database, '-f', accessPath]);
if (accessInstalled.status !== 0) fail('access function', accessInstalled);
const oldFunctions = gitSql.slice(gitSql.indexOf(marker));
const oldPath = `${process.env.TEMP}\\mlaiko-old-report-functions.sql`;
writeFileSync(oldPath, oldFunctions);
const installed = run(['-d', database, '-f', oldPath]);
if (installed.status !== 0) fail('old functions', installed);
const profitSource = readFileSync('docs/v2/sale-profit-reporting.UNAPPLIED.sql', 'utf8').replace(/\r\n/g, '\n');
const productionPath = `${process.env.TEMP}\\mlaiko-production-reports.sql`;
writeFileSync(productionPath, profitSource.slice(
  profitSource.indexOf('CREATE OR REPLACE FUNCTION public.reports_aggregate'),
  profitSource.indexOf('CREATE OR REPLACE FUNCTION public.yoy_financials'),
));
const productionInstalled = run(['-d', database, '-f', productionPath]);
if (productionInstalled.status !== 0) fail('production baseline', productionInstalled);

const grants = `
REVOKE ALL ON FUNCTION public.reports_aggregate(uuid, timestamptz, timestamptz) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.reports_aggregate(uuid, timestamptz, timestamptz) FROM anon;
GRANT EXECUTE ON FUNCTION public.reports_aggregate(uuid, timestamptz, timestamptz) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.get_top_sales_by_dimension(uuid, timestamptz, timestamptz, text, integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_top_sales_by_dimension(uuid, timestamptz, timestamptz, text, integer) FROM anon;
GRANT EXECUTE ON FUNCTION public.get_top_sales_by_dimension(uuid, timestamptz, timestamptz, text, integer) TO authenticated, service_role;
`;
const granted = run(['-d', database, '-c', grants]);
if (granted.status !== 0) fail('grants', granted);

const preflight = run(['-d', database, '-f', 'docs/v2/reports-revenue-integrity-preflight.READONLY.sql']);
if (preflight.status !== 0 || !preflight.stdout.includes('"result": "PASS"')) fail('preflight', preflight);

const before = `
DO $before$
DECLARE
  payload jsonb;
  amount numeric;
BEGIN
  PERFORM set_config('mlaiko.uid', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);
  PERFORM set_config('mlaiko.role', '', false);
  payload := public.reports_aggregate('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '2026-12-10 09:00:00+02', '2026-12-10 12:30:00+02');
  amount := (SELECT COALESCE(SUM((item->>'sales_amount')::numeric), 0) FROM jsonb_array_elements(payload->'timeline_breakdown') item);
  IF amount IS DISTINCT FROM 118 THEN
    RAISE EXCEPTION 'pre-fix mixed window %', amount;
  END IF;
  payload := public.reports_aggregate('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '2026-12-10 15:45:00+02', '2026-12-10 16:15:00+02');
  amount := (SELECT COALESCE(SUM((item->>'sales_amount')::numeric), 0) FROM jsonb_array_elements(payload->'timeline_breakdown') item);
  IF amount IS DISTINCT FROM 160 THEN
    RAISE EXCEPTION 'pre-fix duplicate window %', amount;
  END IF;
END;
$before$;
`;
const beforeResult = run(['-d', database, '-c', before]);
if (beforeResult.status !== 0) fail('before', beforeResult);

const migration = run(['-d', database, '-f', 'docs/v2/reports-revenue-integrity.UNAPPLIED.sql']);
if (migration.status !== 0) fail('migration', migration);

const proof = run(['-d', database, '-f', 'scripts/reports-revenue-integrity-proof.sql']);
if (proof.status !== 0) fail('proof', proof);

const observe = (name, prefix, file) => {
  const wrapper = `${process.env.TEMP}\\mlaiko-observe-${name}.sql`;
  writeFileSync(wrapper, `${prefix}\n\\i ${file.replace(/\\/g, '/')}\n`);
  const result = run(['-d', database, '-t', '-A', '-f', wrapper]);
  const line = (result.stdout || '').split(/\r?\n/).find((row) => row.startsWith('{'));
  let parsed = null;
  try {
    parsed = line ? JSON.parse(line) : null;
  } catch {
    parsed = null;
  }
  if (result.status !== 0 || !parsed) fail(name, result);
  return parsed;
};

const authorized = observe(
  'reconcile-authorized',
  "SELECT set_config('mlaiko.role', 'service_role', false);\nSELECT set_config('mlaiko.uid', '', false);",
  'docs/v2/reports-revenue-integrity-reconcile.READONLY.sql',
);
if (authorized.observation_status !== 'OBSERVED' || Number(authorized.revenue_discrepancy) !== 0 || Number(authorized.expected_combined_revenue) !== 118) {
  fail('reconcile-authorized', { status: 1, stdout: JSON.stringify(authorized), stderr: '' });
}
const unauthorized = observe(
  'reconcile-unauthorized',
  "SELECT set_config('mlaiko.role', '', false);\nSELECT set_config('mlaiko.uid', '', false);",
  'docs/v2/reports-revenue-integrity-reconcile.READONLY.sql',
);
if (
  unauthorized.observation_status !== 'NOT_VERIFIED'
  || unauthorized.revenue_discrepancy !== null
  || unauthorized.observed_reports_revenue !== null
  || Number(unauthorized.expected_combined_revenue) !== 118
) {
  fail('reconcile-unauthorized', { status: 1, stdout: JSON.stringify(unauthorized), stderr: '' });
}
const seen = observe(
  'observe-authorized',
  "SELECT set_config('mlaiko.role', 'service_role', false);\nSELECT set_config('mlaiko.uid', '', false);",
  'docs/v2/reports-revenue-integrity-observe.READONLY.sql',
);
if (seen.observation_status !== 'OBSERVED' || Number(seen.observed_reports_revenue) !== 118) {
  fail('observe-authorized', { status: 1, stdout: JSON.stringify(seen), stderr: '' });
}
const unseen = observe(
  'observe-unauthorized',
  "SELECT set_config('mlaiko.role', '', false);\nSELECT set_config('mlaiko.uid', '', false);",
  'docs/v2/reports-revenue-integrity-observe.READONLY.sql',
);
if (unseen.observation_status !== 'NOT_VERIFIED' || unseen.observed_reports_revenue !== null) {
  fail('observe-unauthorized', { status: 1, stdout: JSON.stringify(unseen), stderr: '' });
}

const negativePath = `${process.env.TEMP}\\mlaiko-reconcile-negative.sql`;
writeFileSync(negativePath, `
BEGIN;
CREATE OR REPLACE FUNCTION public.reports_aggregate(business_id uuid, date_from timestamptz, date_to timestamptz)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO public
AS $wrong$
BEGIN
  IF business_id IS NULL
     OR public.can_access_business_analytics(business_id, auth.uid()) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied for this business' USING ERRCODE = '42501';
  END IF;
  RETURN jsonb_build_object(
    'timeline_breakdown',
    jsonb_build_array(jsonb_build_object('date', '2026-06-15', 'sales', 1, 'sales_amount', 1))
  );
END;
$wrong$;
SELECT set_config('mlaiko.role', 'service_role', false);
SELECT set_config('mlaiko.uid', '', false);
\\i docs/v2/reports-revenue-integrity-reconcile.READONLY.sql
ROLLBACK;
`);
const negative = run(['-d', database, '-t', '-A', '-f', negativePath]);
const negativeLine = (negative.stdout || '').split(/\r?\n/).find((row) => row.startsWith('{'));
let negativeRow = null;
try {
  negativeRow = negativeLine ? JSON.parse(negativeLine) : null;
} catch {
  negativeRow = null;
}
if (
  negative.status !== 0
  || !negativeRow
  || negativeRow.observation_status !== 'OBSERVED'
  || Number(negativeRow.observed_reports_revenue) !== 1
  || Number(negativeRow.revenue_discrepancy) === 0
) {
  fail('negative-reconcile', negative.status === 0 ? { status: 1, stdout: negative.stdout, stderr: negative.stderr } : negative);
}

const nullGuard = run(['-d', database, '-c', `
CREATE OR REPLACE FUNCTION public.can_access_business_analytics(_business_id uuid, _user_id uuid DEFAULT auth.uid())
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO public AS $$
  SELECT NULL::boolean
$$;
DO $$
BEGIN
  PERFORM set_config('mlaiko.role', 'service_role', false);
  PERFORM set_config('mlaiko.uid', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);
  BEGIN
    PERFORM public.reports_aggregate('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '2026-12-10 00:00:00+02', '2026-12-10 23:59:59+02');
    RAISE EXCEPTION 'null authorization result was allowed';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END $$;
`]);
if (nullGuard.status !== 0) fail('null-guard', nullGuard);
const accessRestored = run(['-d', database, '-f', accessPath]);
if (accessRestored.status !== 0) fail('restore access', accessRestored);

const hashes = run(['-d', database, '-t', '-A', '-F', '|', '-c', `
SELECT md5(pg_get_functiondef('public.reports_aggregate(uuid,timestamptz,timestamptz)'::regprocedure)),
       md5(pg_get_functiondef('public.get_top_sales_by_dimension(uuid,timestamptz,timestamptz,text,integer)'::regprocedure));
`]);
if (hashes.status !== 0) fail('hashes', hashes);
const [reportsMd5, dimensionMd5] = hashes.stdout.trim().split('|');
console.log(`reports_md5=${reportsMd5}`);
console.log(`dimension_md5=${dimensionMd5}`);

let verifyText = '';
try {
  verifyText = readFileSync('docs/v2/reports-revenue-integrity-verify.READONLY.sql', 'utf8');
} catch {
  verifyText = '';
}
let rollbackText = '';
try {
  rollbackText = readFileSync('docs/v2/reports-revenue-integrity-rollback.UNAPPLIED.sql', 'utf8');
} catch {
  rollbackText = '';
}
if (!verifyText.includes(reportsMd5) || !verifyText.includes(dimensionMd5) || !rollbackText.includes(reportsMd5)) {
  console.log('FINGERPRINTS_UNPINNED');
  dropDb();
  process.exit(2);
}

const verify = run(['-d', database, '-f', 'docs/v2/reports-revenue-integrity-verify.READONLY.sql']);
if (verify.status !== 0 || !verify.stdout.includes('"result": "PASS"')) fail('verify', verify);

const rolled = run(['-d', database, '-f', 'docs/v2/reports-revenue-integrity-rollback.UNAPPLIED.sql']);
if (rolled.status !== 0) fail('rollback', rolled);
const restored = run(['-d', database, '-c', before]);
if (restored.status !== 0) fail('restored', restored);

const crlfCopy = (sourcePath, label) => {
  const text = readFileSync(sourcePath, 'utf8').replace(/\r\n/g, '\n').replace(/\n/g, '\r\n');
  const path = `${process.env.TEMP}\\mlaiko-${label}-crlf.sql`;
  writeFileSync(path, text);
  return path;
};
const reportFingerprint = () => {
  const result = run(['-d', database, '-t', '-A', '-F', '|', '-c', "SELECT md5(reports_body), md5(replace(reports_body, E'\\r\\n', E'\\n')), md5(dimension_body), md5(replace(dimension_body, E'\\r\\n', E'\\n')) FROM (SELECT pg_get_functiondef('public.reports_aggregate(uuid,timestamptz,timestamptz)'::regprocedure) AS reports_body, pg_get_functiondef('public.get_top_sales_by_dimension(uuid,timestamptz,timestamptz,text,integer)'::regprocedure) AS dimension_body) f;"]);
  if (result.status !== 0) fail('line-ending-fingerprint', result);
  return result.stdout.trim().split('|');
};

const crlfMigration = run(['-d', database, '-f', crlfCopy('docs/v2/reports-revenue-integrity.UNAPPLIED.sql', 'migration')]);
if (crlfMigration.status !== 0) fail('crlf-migration', crlfMigration);
const [crlfReportsRaw, crlfReportsNorm, crlfDimensionRaw, crlfDimensionNorm] = reportFingerprint();
if (
  crlfReportsRaw === '7d964a213ef5773d21a31e8540ba8dcb'
  || crlfReportsNorm !== '7d964a213ef5773d21a31e8540ba8dcb'
  || crlfDimensionRaw === '64e743dc997f1f4b1ad73719a239e77d'
  || crlfDimensionNorm !== '64e743dc997f1f4b1ad73719a239e77d'
) {
  fail('crlf-migration-fingerprint', { status: 1, stdout: [crlfReportsRaw, crlfReportsNorm, crlfDimensionRaw, crlfDimensionNorm].join('|'), stderr: '' });
}
const crlfVerify = run(['-d', database, '-f', 'docs/v2/reports-revenue-integrity-verify.READONLY.sql']);
if (crlfVerify.status !== 0 || !crlfVerify.stdout.includes('"result": "PASS"')) fail('crlf-verify', crlfVerify);

const crlfRollback = run(['-d', database, '-f', crlfCopy('docs/v2/reports-revenue-integrity-rollback.UNAPPLIED.sql', 'rollback')]);
if (crlfRollback.status !== 0) fail('crlf-rollback', crlfRollback);
const [restoredRaw, restoredNorm, restoredDimensionRaw, restoredDimensionNorm] = reportFingerprint();
if (
  restoredRaw !== '92544d9decb5e3c097e4f0ed46ae939f'
  || restoredNorm !== '563bbcc31a57cc74902e8c46c69afbc2'
  || restoredDimensionRaw === '71a45104f7ce4599b418f00cad042749'
  || restoredDimensionNorm !== '71a45104f7ce4599b418f00cad042749'
) {
  fail('crlf-rollback-fingerprint', { status: 1, stdout: [restoredRaw, restoredNorm, restoredDimensionRaw, restoredDimensionNorm].join('|'), stderr: '' });
}
const crlfPreflight = run(['-d', database, '-f', 'docs/v2/reports-revenue-integrity-preflight.READONLY.sql']);
if (crlfPreflight.status !== 0 || !crlfPreflight.stdout.includes('"result": "PASS"')) fail('crlf-preflight', crlfPreflight);

const mismatchText = readFileSync('docs/v2/reports-revenue-integrity.UNAPPLIED.sql', 'utf8').replaceAll(
  "reference_type IS DISTINCT FROM 'sale_transaction'",
  "reference_type IS DISTINCT FROM 'sale_transaction_mismatch'",
);
const mismatchPath = `${process.env.TEMP}\\mlaiko-migration-mismatch.sql`;
writeFileSync(mismatchPath, mismatchText);
const mismatch = run(['-d', database, '-f', mismatchPath]);
const mismatchOutput = `${mismatch.stdout || ''}\n${mismatch.stderr || ''}`;
if (
  mismatch.status === 0
  || !mismatchOutput.includes('mismatch raw')
  || !mismatchOutput.includes('normalized')
  || !mismatchOutput.includes('7d964a213ef5773d21a31e8540ba8dcb')
) {
  fail('semantic-mismatch', mismatch.status === 0 ? { status: 1, stdout: mismatch.stdout, stderr: mismatch.stderr } : mismatch);
}
const [afterMismatchRaw, afterMismatchNorm] = reportFingerprint();
if (afterMismatchRaw !== '92544d9decb5e3c097e4f0ed46ae939f' || afterMismatchNorm !== '563bbcc31a57cc74902e8c46c69afbc2') {
  fail('semantic-mismatch-rolled-back', { status: 1, stdout: `${afterMismatchRaw}|${afterMismatchNorm}`, stderr: '' });
}

dropDb();
console.log('ISOLATED_DB_PASS');
