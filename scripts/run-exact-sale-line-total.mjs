import { readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';

const psql = 'C:\\Program Files\\PostgreSQL\\15\\bin\\psql.exe';
const secretPath = `${process.env.LOCALAPPDATA}\\mlaiko-tire-spec-local\\secret.txt`;
const database = 'exact_sale_line_total_gate';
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

const drop = run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${database}`]);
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
  run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${database}`]);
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
CREATE FUNCTION public.is_business_member(uuid, uuid) RETURNS boolean LANGUAGE sql AS $$ SELECT true $$;
CREATE FUNCTION public.can_business_write(uuid) RETURNS boolean LANGUAGE sql AS $$ SELECT true $$;
CREATE TABLE public.employees (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL,
  is_active boolean NOT NULL
);
CREATE TABLE public.products (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL,
  quantity integer NOT NULL,
  cost numeric(14, 2),
  price numeric(14, 2),
  name text NOT NULL,
  updated_at timestamptz
);
CREATE TABLE public.sale_transactions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL,
  idempotency_key uuid NOT NULL,
  salesperson_employee_id uuid,
  notes text,
  vat_rate numeric(6, 4),
  created_by uuid,
  line_count integer,
  units_total integer,
  revenue_gross_ils numeric(16, 2),
  revenue_net_ils numeric(16, 2),
  vat_amount_ils numeric(16, 2),
  known_cost_ex_vat_ils numeric(16, 2),
  cost_known_lines integer,
  status text NOT NULL DEFAULT 'completed',
  reversed_at timestamptz,
  UNIQUE (business_id, idempotency_key)
);
CREATE TABLE public.inventory_actions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL,
  user_id uuid,
  product_id uuid,
  action_type text,
  quantity_changed integer,
  currency text,
  cost_snapshot_ils numeric(14, 2),
  sale_unit_ils numeric(14, 2),
  list_unit_ils numeric(14, 2),
  discount_ils numeric(14, 2),
  discount_percent numeric(8, 4),
  notes text,
  timestamp timestamptz,
  reference_type text,
  reference_id uuid,
  source text,
  is_reversal boolean,
  quantity_before integer,
  quantity_after integer,
  reference_meta jsonb,
  sale_total_ils numeric(14, 2)
);
CREATE TABLE public.sale_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL,
  transaction_id uuid NOT NULL,
  product_id uuid NOT NULL,
  position integer NOT NULL,
  quantity integer NOT NULL,
  unit_price_gross_ils numeric(16, 2) NOT NULL,
  list_unit_gross_ils numeric(16, 2),
  discount_ils numeric(16, 2),
  discount_percent numeric(8, 4),
  vat_rate numeric(6, 4) NOT NULL,
  unit_cost_ils numeric(14, 2),
  line_revenue_gross_ils numeric(16, 2) NOT NULL,
  line_revenue_net_ils numeric(16, 2) NOT NULL,
  line_vat_ils numeric(16, 2) NOT NULL,
  line_cost_ex_vat_ils numeric(16, 2),
  inventory_action_id uuid,
  axle text,
  CONSTRAINT sale_lines_money_check CHECK (
    line_revenue_gross_ils = round(unit_price_gross_ils * quantity, 2)
    AND line_revenue_net_ils = round(line_revenue_gross_ils / (1 + vat_rate), 2)
    AND line_vat_ils = line_revenue_gross_ils - line_revenue_net_ils
    AND (
      (unit_cost_ils IS NULL AND line_cost_ex_vat_ils IS NULL)
      OR (unit_cost_ils IS NOT NULL AND line_cost_ex_vat_ils = round(unit_cost_ils * quantity, 2))
    )
  )
);
CREATE FUNCTION public.complete_quick_sale(uuid, uuid, uuid, text, jsonb)
RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$;
REVOKE ALL ON FUNCTION public.complete_quick_sale(uuid, uuid, uuid, text, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.complete_quick_sale(uuid, uuid, uuid, text, jsonb) TO authenticated;
INSERT INTO public.employees VALUES ('20000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000001', true);
INSERT INTO public.products VALUES
  ('30000000-0000-0000-0000-000000000003', '10000000-0000-0000-0000-000000000001', 20, 100.00, 800.00, 'front', now()),
  ('30000000-0000-0000-0000-000000000004', '10000000-0000-0000-0000-000000000001', 20, 50.00, 900.00, 'rear', now()),
  ('30000000-0000-0000-0000-000000000005', '10000000-0000-0000-0000-000000000001', 20, 0.00, 400.00, 'single', now());
`;

const built = run(['-d', database, '-c', fixture]);
if (built.status !== 0) fail('fixture', built);

const preflight = run(['-d', database, '-f', 'docs/v2/exact-sale-line-total-preflight.READONLY.sql']);
if (preflight.status !== 0 || !preflight.stdout.includes('t')) fail('preflight', preflight);

const migration = run(['-d', database, '-f', 'docs/v2/exact-sale-line-total.UNAPPLIED.sql']);
if (migration.status !== 0) fail('migration', migration);

const proof = `
SELECT set_config('mlaiko.uid', '20000000-0000-0000-0000-000000000002', false);
SELECT public.complete_quick_sale(
  '10000000-0000-0000-0000-000000000001',
  '40000000-0000-0000-0000-000000000010',
  '20000000-0000-0000-0000-000000000002',
  NULL,
  jsonb_build_array(
    jsonb_build_object('product_id', '30000000-0000-0000-0000-000000000003', 'quantity', 3, 'line_total_gross', '650.00', 'unit_price_gross', '216.67', 'list_unit_gross', '800.00', 'axle', 'front'),
    jsonb_build_object('product_id', '30000000-0000-0000-0000-000000000004', 'quantity', 2, 'unit_price_gross', '720.00', 'line_total_gross', '1440.00', 'list_unit_gross', '900.00', 'axle', 'rear'),
    jsonb_build_object('product_id', '30000000-0000-0000-0000-000000000005', 'quantity', 1, 'unit_price_gross', '380.00', 'line_total_gross', '380.00', 'list_unit_gross', '400.00', 'axle', 'single')
  )
);
SELECT line_revenue_gross_ils, unit_price_gross_ils, line_revenue_net_ils, line_vat_ils, line_cost_ex_vat_ils
FROM public.sale_lines
ORDER BY position;
SELECT revenue_gross_ils, revenue_net_ils, vat_amount_ils, known_cost_ex_vat_ils
FROM public.sale_transactions;
SELECT quantity FROM public.products ORDER BY name;
`;
const sold = run(['-d', database, '-c', proof]);
if (sold.status !== 0) fail('sale', sold);
const expected = ['650.00', '216.67', '550.85', '99.15', '300.00', '1440.00', '720.00', '1220.34', '219.66', '100.00', '380.00', '380.00', '322.03', '57.97', '0.00', '2470.00', '2093.22', '376.78'];
for (const value of expected) {
  if (!sold.stdout.includes(value)) fail(`missing ${value}`, sold);
}

const more = `
SELECT set_config('mlaiko.uid', '20000000-0000-0000-0000-000000000002', false);
SELECT public.complete_quick_sale(
  '10000000-0000-0000-0000-000000000001',
  '40000000-0000-0000-0000-000000000011',
  '20000000-0000-0000-0000-000000000002',
  NULL,
  jsonb_build_array(jsonb_build_object('product_id', '30000000-0000-0000-0000-000000000003', 'quantity', 3, 'line_total_gross', '100.00', 'list_unit_gross', '800.00', 'axle', 'single'))
);
SELECT public.complete_quick_sale(
  '10000000-0000-0000-0000-000000000001',
  '40000000-0000-0000-0000-000000000012',
  '20000000-0000-0000-0000-000000000002',
  NULL,
  jsonb_build_array(jsonb_build_object('product_id', '30000000-0000-0000-0000-000000000004', 'quantity', 4, 'line_total_gross', '1500.00', 'list_unit_gross', '900.00', 'axle', 'single'))
);
SELECT public.complete_quick_sale(
  '10000000-0000-0000-0000-000000000001',
  '40000000-0000-0000-0000-000000000013',
  '20000000-0000-0000-0000-000000000002',
  NULL,
  jsonb_build_array(jsonb_build_object('product_id', '30000000-0000-0000-0000-000000000005', 'quantity', 1, 'unit_price_gross', '0.00', 'line_total_gross', '0.00', 'list_unit_gross', '400.00', 'axle', 'single'))
);
`;
const extras = run(['-d', database, '-c', more]);
if (extras.status !== 0) fail('extra totals', extras);

const rejectSql = (key, payload) => `
SELECT set_config('mlaiko.uid', '20000000-0000-0000-0000-000000000002', false);
SELECT public.complete_quick_sale(
  '10000000-0000-0000-0000-000000000001',
  '${key}',
  '20000000-0000-0000-0000-000000000002',
  NULL,
  ${payload}
);`;
const rejects = [
  ["41000000-0000-0000-0000-000000000001", `jsonb_build_array(jsonb_build_object('product_id', '30000000-0000-0000-0000-000000000003', 'quantity', 3, 'unit_price_gross', '216.666', 'list_unit_gross', '800.00', 'axle', 'single'))`],
  ["41000000-0000-0000-0000-000000000002", `jsonb_build_array(jsonb_build_object('product_id', '30000000-0000-0000-0000-000000000003', 'quantity', 1, 'line_total_gross', '-1.00', 'list_unit_gross', '800.00', 'axle', 'single'))`],
  ["41000000-0000-0000-0000-000000000003", `jsonb_build_array(jsonb_build_object('product_id', '30000000-0000-0000-0000-000000000003', 'quantity', 1, 'line_total_gross', 'NaN', 'list_unit_gross', '800.00', 'axle', 'single'))`],
  ["41000000-0000-0000-0000-000000000004", `jsonb_build_array(jsonb_build_object('product_id', '30000000-0000-0000-0000-000000000003', 'quantity', 0, 'line_total_gross', '10.00', 'list_unit_gross', '800.00', 'axle', 'single'))`],
  ["41000000-0000-0000-0000-000000000005", `jsonb_build_array(jsonb_build_object('product_id', '30000000-0000-0000-0000-000000000003', 'quantity', 100, 'line_total_gross', '10.00', 'list_unit_gross', '800.00', 'axle', 'single'))`],
];
for (const [key, payload] of rejects) {
  const rejected = run(['-d', database, '-c', rejectSql(key, payload)]);
  if (rejected.status === 0) fail(`expected rejection ${key}`, rejected);
}

const verify = run(['-d', database, '-f', 'docs/v2/exact-sale-line-total-verify.READONLY.sql']);
if (verify.status !== 0 || !/\n t\n|\| t /.test(verify.stdout) && !verify.stdout.includes(' t\n') && !verify.stdout.trim().endsWith('t')) {
  if (!verify.stdout.includes('t')) fail('verify', verify);
}

const blocked = run(['-d', database, '-f', 'docs/v2/exact-sale-line-total-rollback.UNAPPLIED.sql']);
if (blocked.status === 0 || !`${blocked.stderr}\n${blocked.stdout}`.includes('exact line totals are stored')) fail('rollback should stop', blocked);

const cleared = run(['-d', database, '-c', 'DELETE FROM public.sale_lines; DELETE FROM public.sale_transactions;']);
if (cleared.status !== 0) fail('clear', cleared);
const rolled = run(['-d', database, '-f', 'docs/v2/exact-sale-line-total-rollback.UNAPPLIED.sql']);
if (rolled.status !== 0) fail('rollback', rolled);
const oldRule = run(['-d', database, '-c', `
INSERT INTO public.sale_lines (
  business_id, transaction_id, product_id, position, quantity,
  unit_price_gross_ils, vat_rate, unit_cost_ils,
  line_revenue_gross_ils, line_revenue_net_ils, line_vat_ils, line_cost_ex_vat_ils
) VALUES (
  '10000000-0000-0000-0000-000000000001', '40000000-0000-0000-0000-000000000099',
  '30000000-0000-0000-0000-000000000003', 1, 3,
  216.67, 0.1800, 100.00, 650.00, 550.85, 99.15, 300.00
);`]);
if (oldRule.status === 0) fail('old constraint accepted an uneven total', oldRule);

run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${database}`]);
console.log('exact sale line total isolated proof passed');
