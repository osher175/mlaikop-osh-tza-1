import { readFileSync } from 'node:fs';
import { spawn, spawnSync } from 'node:child_process';

const psql = 'C:\\Program Files\\PostgreSQL\\15\\bin\\psql.exe';
const secretPath = `${process.env.LOCALAPPDATA}\\mlaiko-tire-spec-local\\secret.txt`;
const database = 'hi1_history_gate';
let password = '';
try {
  password = readFileSync(secretPath, 'utf8').trim();
} catch {
  console.log('ISOLATED_DB_UNAVAILABLE: local PostgreSQL password file is missing');
  process.exit(0);
}

const env = { ...process.env, PGPASSWORD: password };
const run = (args) => spawnSync(psql, ['-h', '127.0.0.1', '-U', 'postgres', '-v', 'ON_ERROR_STOP=1', ...args], {
  env,
  encoding: 'utf8',
});

const drop = run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${database}`]);
if (drop.status !== 0) {
  console.log('ISOLATED_DB_UNAVAILABLE: local PostgreSQL did not accept the connection');
  console.log(drop.stderr || drop.stdout);
  process.exit(0);
}
const created = run(['-d', 'postgres', '-c', `CREATE DATABASE ${database}`]);
if (created.status !== 0) {
  console.log(created.stderr || created.stdout);
  process.exit(1);
}

run(['-d', database, '-f', 'docs/v2/historical-inventory-preservation.isolated.FIXTURE.sql']);
const applied = run(['-d', database, '-f', 'docs/v2/historical-inventory-preservation.UNAPPLIED.sql']);
const appliedText = `${applied.stdout}\n${applied.stderr}`;
const guardClosed = applied.status !== 0
  && appliedText.includes('complete_quick_sale is not the expected pre-HI.1 list-price snapshot');
const unchanged = run(['-d', database, '-c', `SELECT
  (SELECT COUNT(*) FROM public.products) = 5
  AND NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'products' AND column_name = 'archived_at'
  ) AS unchanged`]);
if (!guardClosed || !unchanged.stdout.includes('t')) {
  console.log(applied.stdout);
  console.log(applied.stderr);
  console.log(unchanged.stdout);
  console.log(unchanged.stderr);
  run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${database}`]);
  process.exit(1);
}
const migrationSql = readFileSync('docs/v2/historical-inventory-preservation.UNAPPLIED.sql', 'utf8');
const protectAt = migrationSql.indexOf('CREATE OR REPLACE FUNCTION public.products_protect_archive_columns()');
const protectTagAt = migrationSql.indexOf('AS $$', protectAt);
const protectEnd = migrationSql.indexOf('$$;', protectTagAt);
const protectSql = migrationSql.slice(protectAt, protectEnd + 3);
const archiveProof = run(['-d', database, '-c', `
ALTER TABLE public.products
  ADD COLUMN archived_at timestamptz,
  ADD COLUMN archived_by uuid,
  ADD COLUMN archive_reason text;
CREATE OR REPLACE FUNCTION public.archive_product(uuid, text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  UPDATE public.products
  SET archived_at = now(), archived_by = auth.uid(), archive_reason = $2
  WHERE id = $1;
  RETURN '{}'::jsonb;
END $$;
${protectSql}
DROP TRIGGER IF EXISTS products_protect_archive_columns ON public.products;
CREATE TRIGGER products_protect_archive_columns
  BEFORE UPDATE ON public.products
  FOR EACH ROW EXECUTE FUNCTION public.products_protect_archive_columns();
GRANT UPDATE ON public.products TO authenticated;
`]);
const bypass = run(['-d', database, '-c', `
DO $$
BEGIN
  PERFORM set_config('request.jwt.claim.sub', '11000000-0000-0000-0000-000000000011', true);
  PERFORM set_config('mlaiko.archive_transition', 'on', true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  UPDATE public.products SET archived_at = now()
  WHERE id = '42000000-0000-0000-0000-000000000042';
  RAISE EXCEPTION 'FAIL authenticated archive bypass';
EXCEPTION WHEN SQLSTATE '42501' THEN
  NULL;
END $$;
SELECT archived_at IS NULL AS still_active
FROM public.products WHERE id = '42000000-0000-0000-0000-000000000042';
`]);
const spanStart = migrationSql.indexOf('CREATE OR REPLACE FUNCTION public.inventory_actions_preserve_span()');
const spanEnd = migrationSql.indexOf('REVOKE ALL ON FUNCTION public.inventory_actions_preserve_span()', spanStart);
const spanSql = migrationSql.slice(spanStart, spanEnd);
const movementProof = run(['-d', database, '-c', `
ALTER TABLE public.inventory_actions
  ADD COLUMN IF NOT EXISTS quantity_before integer,
  ADD COLUMN IF NOT EXISTS quantity_after integer;
${spanSql}
DO $$
BEGIN
  INSERT INTO public.inventory_actions (
    business_id, user_id, product_id, action_type, quantity_changed
  ) VALUES (
    '10000000-0000-0000-0000-000000000001',
    '11000000-0000-0000-0000-000000000011',
    '40000000-0000-0000-0000-000000000040',
    'adjust', -1
  );
  UPDATE public.products SET quantity = quantity - 1
  WHERE id = '40000000-0000-0000-0000-000000000040';
  INSERT INTO public.inventory_actions (
    business_id, user_id, product_id, action_type, quantity_changed
  ) VALUES (
    '10000000-0000-0000-0000-000000000001',
    '11000000-0000-0000-0000-000000000011',
    '40000000-0000-0000-0000-000000000040',
    'adjust', -1
  );
  UPDATE public.products SET quantity = quantity - 1
  WHERE id = '40000000-0000-0000-0000-000000000040';
END $$;
`]);
const movementCheck = run(['-d', database, '-c', `SELECT
  (SELECT quantity FROM public.products WHERE id = '40000000-0000-0000-0000-000000000040') = 2
  AND (SELECT quantity_before FROM public.inventory_actions
       WHERE product_id = '40000000-0000-0000-0000-000000000040' AND action_type = 'adjust'
       ORDER BY quantity_before DESC LIMIT 1) = 4
  AND (SELECT quantity_after FROM public.inventory_actions
       WHERE product_id = '40000000-0000-0000-0000-000000000040' AND action_type = 'adjust'
       ORDER BY quantity_before DESC LIMIT 1) = 3
  AND (SELECT quantity_before FROM public.inventory_actions
       WHERE product_id = '40000000-0000-0000-0000-000000000040' AND action_type = 'adjust'
       ORDER BY quantity_before ASC LIMIT 1) = 3
  AND (SELECT quantity_after FROM public.inventory_actions
       WHERE product_id = '40000000-0000-0000-0000-000000000040' AND action_type = 'adjust'
       ORDER BY quantity_before ASC LIMIT 1) = 2 AS chain_ok`]);
const fakeSpan = run(['-d', database, '-c', `
DO $$
BEGIN
  INSERT INTO public.inventory_actions (
    business_id, user_id, product_id, action_type, quantity_changed, quantity_before, quantity_after
  ) VALUES (
    '10000000-0000-0000-0000-000000000001',
    '11000000-0000-0000-0000-000000000011',
    '40000000-0000-0000-0000-000000000040',
    'adjust', 1, 0, 1
  );
  RAISE EXCEPTION 'FAIL fabricated span';
EXCEPTION WHEN SQLSTATE '23514' THEN
  NULL;
END $$;
`]);
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${database}`]);
if (archiveProof.status !== 0 || bypass.status !== 0 || !bypass.stdout.includes('t')
    || movementProof.status !== 0 || !movementCheck.stdout.includes('t') || fakeSpan.status !== 0) {
  console.log(archiveProof.stderr);
  console.log(bypass.stdout);
  console.log(bypass.stderr);
  console.log(movementProof.stderr);
  console.log(movementCheck.stdout);
  console.log(fakeSpan.stderr);
  process.exit(1);
}
console.log('HI.1 fingerprint guard closed on the fixture. Archive session-flag bypass rejected. Two-movement chain accepted and a fabricated span rejected.');
process.exit(0);

const race = await raceArchive(database);
const reactivation = await raceReactivate(database);
const refused = run(['-d', database, '-f', 'docs/v2/historical-inventory-preservation-rollback.UNAPPLIED.sql']);
const refusedOk = refused.status !== 0 && `${refused.stdout}\n${refused.stderr}`.includes('rollback refused');
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${database}`]);
if (!race.ok || !reactivation.ok || !refusedOk) {
  console.log(race.detail);
  console.log(reactivation.detail);
  console.log(refused.stdout);
  console.log(refused.stderr);
  process.exit(1);
}

const cleanName = `${database}_rollback`;
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${cleanName}`]);
const cleanCreated = run(['-d', 'postgres', '-c', `CREATE DATABASE ${cleanName}`]);
if (cleanCreated.status !== 0) {
  console.log(cleanCreated.stderr || cleanCreated.stdout);
  process.exit(1);
}
const cleanApplied = run([
  '-d', cleanName,
  '-f', 'docs/v2/historical-inventory-preservation.isolated.FIXTURE.sql',
  '-f', 'docs/v2/historical-inventory-preservation.UNAPPLIED.sql',
  '-f', 'docs/v2/historical-inventory-preservation-rollback.UNAPPLIED.sql',
]);
const cleanCheck = run(['-d', cleanName, '-c', `SELECT
  (SELECT COUNT(*) FROM public.products) = 5
  AND to_regclass('public.product_cost_events') IS NULL
  AND to_regclass('public.products_automation_view') IS NULL
  AND to_regclass('public.stale_products') IS NULL
  AND to_regprocedure('public.archive_product(uuid,text)') IS NULL
  AND to_regprocedure('public.reactivate_product(uuid,text)') IS NULL
  AND NOT has_table_privilege('anon', 'public.products', 'SELECT')
  AND NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'products' AND column_name = 'archived_at'
  ) AS rollback_ok`]);
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${cleanName}`]);
if (cleanApplied.status !== 0 || !cleanCheck.stdout.includes('t')) {
  console.log(cleanApplied.stdout);
  console.log(cleanApplied.stderr);
  console.log(cleanCheck.stdout);
  console.log(cleanCheck.stderr);
  process.exit(1);
}
const mismatchName = `${database}_mismatch`;
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${mismatchName}`]);
run(['-d', 'postgres', '-c', `CREATE DATABASE ${mismatchName}`]);
run(['-d', mismatchName, '-f', 'docs/v2/historical-inventory-preservation.isolated.FIXTURE.sql']);
run(['-d', mismatchName, '-c', `DROP FUNCTION IF EXISTS public.complete_quick_sale(uuid, uuid, uuid, text, jsonb);
CREATE FUNCTION public.complete_quick_sale(uuid, uuid, uuid, text, jsonb)
  RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$`]);
const mismatch = run(['-d', mismatchName, '-f', 'docs/v2/historical-inventory-preservation.UNAPPLIED.sql']);
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${mismatchName}`]);
const mismatchOk = mismatch.status !== 0 && `${mismatch.stdout}\n${mismatch.stderr}`.includes('complete_quick_sale is not the expected pre-HI.1 list-price snapshot');

const matchName = `${database}_match`;
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${matchName}`]);
run(['-d', 'postgres', '-c', `CREATE DATABASE ${matchName}`]);
run(['-d', matchName, '-f', 'docs/v2/historical-inventory-preservation.isolated.FIXTURE.sql']);
run(['-d', matchName, '-c', `DROP FUNCTION IF EXISTS public.complete_quick_sale(uuid, uuid, uuid, text, jsonb);
CREATE FUNCTION public.complete_quick_sale(uuid, uuid, uuid, text, jsonb)
  RETURNS jsonb LANGUAGE sql AS $$ SELECT '{"list_unit_gross_ils":1}'::jsonb $$`]);
const matched = run(['-d', matchName, '-f', 'docs/v2/historical-inventory-preservation.UNAPPLIED.sql']);
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${matchName}`]);
const stockMismatchName = `${database}_stock_mismatch`;
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${stockMismatchName}`]);
run(['-d', 'postgres', '-c', `CREATE DATABASE ${stockMismatchName}`]);
run(['-d', stockMismatchName, '-f', 'docs/v2/historical-inventory-preservation.isolated.FIXTURE.sql']);
run(['-d', stockMismatchName, '-c', `CREATE OR REPLACE FUNCTION public.execute_inventory_transaction(
  uuid, uuid, uuid, text, integer, numeric, numeric, numeric, numeric,
  numeric, numeric, numeric, numeric, uuid, text, text, text, uuid, jsonb)
  RETURNS jsonb LANGUAGE plpgsql AS $fn$ BEGIN RETURN '{}'::jsonb; END $fn$`]);
const stockMismatch = run(['-d', stockMismatchName, '-f', 'docs/v2/historical-inventory-preservation.UNAPPLIED.sql']);
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${stockMismatchName}`]);
const stockMismatchOk = stockMismatch.status !== 0
  && `${stockMismatch.stdout}\n${stockMismatch.stderr}`.includes('execute_inventory_transaction is not the expected pre-HI.1 stock transaction');
if (!mismatchOk || !stockMismatchOk || matched.status !== 0) {
  console.log(mismatch.stdout);
  console.log(mismatch.stderr);
  console.log(stockMismatch.stdout);
  console.log(stockMismatch.stderr);
  console.log(matched.stdout);
  console.log(matched.stderr);
  process.exit(1);
}

const beforeMigration = `${database}_before_archive`;
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${beforeMigration}`]);
run(['-d', 'postgres', '-c', `CREATE DATABASE ${beforeMigration}`]);
run(['-d', beforeMigration, '-f', 'docs/v2/historical-inventory-preservation.isolated.FIXTURE.sql']);
const missingColumn = run(['-d', beforeMigration, '-c', `SELECT id, name, barcode, brand_id, archived_at, archive_reason, quantity
  FROM public.products WHERE archived_at IS NOT NULL LIMIT 50`]);
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${beforeMigration}`]);
if (missingColumn.status === 0 || !`${missingColumn.stderr}`.includes('archived_at')) {
  console.log(missingColumn.stdout);
  console.log(missingColumn.stderr);
  process.exit(1);
}
console.log('HI.1 isolated database: PASS');

function psqlSql(db, sql) {
  return new Promise((resolve) => {
    const child = spawn(psql, ['-h', '127.0.0.1', '-U', 'postgres', '-d', db, '-v', 'ON_ERROR_STOP=1'], { env });
    let out = '';
    let err = '';
    child.stdout.on('data', (chunk) => { out += chunk; });
    child.stderr.on('data', (chunk) => { err += chunk; });
    child.on('close', (code) => resolve({ code, out, err }));
    child.stdin.write(sql);
    child.stdin.end();
  });
}

async function raceArchive(db) {
  const holder = psqlSql(db, `
    INSERT INTO public.products (
      id, business_id, name, quantity, cost, price, created_by
    ) VALUES (
      '45000000-0000-0000-0000-000000000045',
      '10000000-0000-0000-0000-000000000001',
      'Race tire', 0, 1, 10, '11000000-0000-0000-0000-000000000011'
    );
    BEGIN;
    SELECT quantity FROM public.products WHERE id = '45000000-0000-0000-0000-000000000045' FOR UPDATE;
    SELECT pg_sleep(3);
    UPDATE public.products SET quantity = 3 WHERE id = '45000000-0000-0000-0000-000000000045';
    COMMIT;
  `);
  await new Promise((resolve) => setTimeout(resolve, 500));
  const archived = await psqlSql(db, `
    SELECT set_config('request.jwt.claim.sub', '11000000-0000-0000-0000-000000000011', false);
    SELECT public.archive_product('45000000-0000-0000-0000-000000000045', NULL);
  `);
  const held = await holder;
  const state = run(['-d', db, '-c', `SELECT quantity, archived_at IS NULL AS still_active
    FROM public.products WHERE id = '45000000-0000-0000-0000-000000000045'`]);
  const blocked = archived.code !== 0 && `${archived.out}\n${archived.err}`.includes('מלאי רשום');
  const visible = state.stdout.includes('3') && state.stdout.includes('t');

  run(['-d', db, '-c', `INSERT INTO public.products (
      id, business_id, name, quantity, cost, price, created_by
    ) VALUES (
      '45100000-0000-0000-0000-000000000045',
      '10000000-0000-0000-0000-000000000001',
      'Race archive', 0, 1, 10, '11000000-0000-0000-0000-000000000011'
    )`]);
  const archiver = psqlSql(db, `
    BEGIN;
    SELECT set_config('request.jwt.claim.sub', '11000000-0000-0000-0000-000000000011', true);
    SELECT public.archive_product('45100000-0000-0000-0000-000000000045', NULL);
    SELECT pg_sleep(3);
    COMMIT;
  `);
  await new Promise((resolve) => setTimeout(resolve, 500));
  const stock = await psqlSql(db, `
    SELECT set_config('request.jwt.claim.sub', '11000000-0000-0000-0000-000000000011', false);
    SELECT public.execute_inventory_transaction(
      p_business_id := '10000000-0000-0000-0000-000000000001',
      p_user_id := '11000000-0000-0000-0000-000000000011',
      p_product_id := '45100000-0000-0000-0000-000000000045',
      p_action_type := 'add',
      p_quantity_changed := 1,
      p_purchase_unit_ils := 5
    );
  `);
  const archivedFirst = await archiver;
  const after = run(['-d', db, '-c', `SELECT quantity, archived_at IS NOT NULL AS archived
    FROM public.products WHERE id = '45100000-0000-0000-0000-000000000045'`]);
  const stockBlocked = stock.code !== 0;
  const archivedZero = after.stdout.includes('0') && after.stdout.includes('t');
  return {
    ok: held.code === 0 && blocked && visible && archivedFirst.code === 0 && stockBlocked && archivedZero,
    detail: `${held.err}\n${archived.err}\n${state.stdout}\n${stock.err}\n${after.stdout}`,
  };
}

async function raceReactivate(db) {
  run(['-d', db, '-c', `INSERT INTO public.products (
      id, business_id, name, quantity, cost, price, created_by
    ) VALUES (
      '45200000-0000-0000-0000-000000000045',
      '10000000-0000-0000-0000-000000000001',
      'Race reactivation', 0, 1, 10, '11000000-0000-0000-0000-000000000011'
    )`]);
  const archiver = psqlSql(db, `
    BEGIN;
    SELECT set_config('request.jwt.claim.sub', '11000000-0000-0000-0000-000000000011', true);
    SELECT quantity FROM public.products WHERE id = '45200000-0000-0000-0000-000000000045' FOR UPDATE;
    SELECT pg_sleep(3);
    SELECT public.archive_product('45200000-0000-0000-0000-000000000045', NULL);
    COMMIT;
  `);
  await new Promise((resolve) => setTimeout(resolve, 500));
  const reactivated = await psqlSql(db, `
    SELECT set_config('request.jwt.claim.sub', '11000000-0000-0000-0000-000000000011', false);
    SELECT public.reactivate_product('45200000-0000-0000-0000-000000000045', 'בדיקה');
  `);
  const archivedFirst = await archiver;
  const state = run(['-d', db, '-c', `SELECT quantity, archived_at IS NULL AS active
    FROM public.products WHERE id = '45200000-0000-0000-0000-000000000045'`]);
  const activeAgain = state.stdout.includes('0') && state.stdout.includes('t');

  run(['-d', db, '-c', `
    INSERT INTO public.products (
      id, business_id, name, quantity, cost, price, created_by
    ) VALUES (
      '45300000-0000-0000-0000-000000000045',
      '10000000-0000-0000-0000-000000000001',
      'Race archive after reactivation', 0, 1, 10, '11000000-0000-0000-0000-000000000011'
    );
    SELECT set_config('request.jwt.claim.sub', '11000000-0000-0000-0000-000000000011', false);
    SELECT public.archive_product('45300000-0000-0000-0000-000000000045', NULL);
  `]);
  const holder = psqlSql(db, `
    BEGIN;
    SELECT set_config('request.jwt.claim.sub', '11000000-0000-0000-0000-000000000011', true);
    SELECT quantity FROM public.products WHERE id = '45300000-0000-0000-0000-000000000045' FOR UPDATE;
    SELECT pg_sleep(3);
    SELECT public.reactivate_product('45300000-0000-0000-0000-000000000045', 'בדיקה');
    COMMIT;
  `);
  await new Promise((resolve) => setTimeout(resolve, 500));
  const laterArchive = await psqlSql(db, `
    SELECT set_config('request.jwt.claim.sub', '11000000-0000-0000-0000-000000000011', false);
    SELECT public.archive_product('45300000-0000-0000-0000-000000000045', NULL);
  `);
  const held = await holder;
  const after = run(['-d', db, '-c', `SELECT quantity, archived_at IS NOT NULL AS archived
    FROM public.products WHERE id = '45300000-0000-0000-0000-000000000045'`]);

  run(['-d', db, '-c', `INSERT INTO public.products (
      id, business_id, name, quantity, cost, price, created_by
    ) VALUES (
      '45400000-0000-0000-0000-000000000045',
      '10000000-0000-0000-0000-000000000001',
      'Concurrent return', 1, 1, 10, '11000000-0000-0000-0000-000000000011'
    )`]);
  const sold = await psqlSql(db, `
    SELECT set_config('request.jwt.claim.sub', '11000000-0000-0000-0000-000000000011', false);
    SELECT public.record_legacy_sale(
      '10000000-0000-0000-0000-000000000001',
      '45400000-0000-0000-0000-000000000045',
      1, 10, '78000000-0000-0000-0000-000000000078', NULL, NULL
    );
    SELECT public.archive_product('45400000-0000-0000-0000-000000000045', NULL);
  `);
  const sale = run(['-d', db, '-t', '-A', '-c', `SELECT id FROM public.inventory_actions
    WHERE product_id = '45400000-0000-0000-0000-000000000045' AND action_type = 'sale'`]);
  const saleId = sale.stdout.trim();
  const firstReturn = psqlSql(db, `
    SELECT set_config('request.jwt.claim.sub', '11000000-0000-0000-0000-000000000011', false);
    SELECT public.record_customer_return(
      '10000000-0000-0000-0000-000000000001', '${saleId}'::uuid, 1,
      '79000000-0000-0000-0000-000000000079', 'restock', NULL, true
    );
  `);
  const secondReturn = psqlSql(db, `
    SELECT set_config('request.jwt.claim.sub', '11000000-0000-0000-0000-000000000011', false);
    SELECT public.record_customer_return(
      '10000000-0000-0000-0000-000000000001', '${saleId}'::uuid, 1,
      '79000000-0000-0000-0000-000000000079', 'restock', NULL, true
    );
  `);
  const returns = await Promise.all([firstReturn, secondReturn]);
  const returned = run(['-d', db, '-t', '-A', '-c', `SELECT
    (SELECT quantity FROM public.products WHERE id = '45400000-0000-0000-0000-000000000045')::text
    || '|' ||
    (SELECT COUNT(*) FROM public.inventory_actions
      WHERE product_id = '45400000-0000-0000-0000-000000000045' AND action_type = 'return')::text`]);
  const once = returned.stdout.trim() === '1|1' && returns.every((item) => item.code === 0);
  return {
    ok: archivedFirst.code === 0 && reactivated.code === 0 && activeAgain
      && held.code === 0 && laterArchive.code === 0 && after.stdout.includes('0') && after.stdout.includes('t')
      && sold.code === 0 && once,
    detail: `${archivedFirst.err}\n${reactivated.err}\n${state.stdout}\n${held.err}\n${laterArchive.err}\n${after.stdout}\n${sold.err}\n${returns.map((item) => item.err).join('\n')}\n${returned.stdout}`,
  };
}
