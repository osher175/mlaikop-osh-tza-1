import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { tmpdir } from 'node:os';
import { test } from 'node:test';
import { actorForAuthorizedMember, HistoricalInventoryReportError, reconstructFromEvidence } from './historicalInventoryReport.ts';
import { historicalReportSummary } from './historicalInventoryPresentation.ts';
import { excelNumber, historicalInventoryWorkbookBytes } from './historicalInventoryWorkbook.ts';
import { loadSnapshotExport, parseSnapshotExportText } from './historicalInventorySnapshot.ts';
import { reconstructHistoricalInventory } from './historicalInventoryReconstruction.ts';
import * as XLSX from 'xlsx';

const businessId = '11111111-1111-4111-8111-111111111111';
const userId = '33333333-3333-4333-8333-333333333333';
const reconstructedAt = '2026-12-09T12:00:00.000Z';

test('an authorized member report keeps nulls, decimals, and the Jerusalem cutoff', () => {
  const envelope = reconstructFromEvidence(actorForAuthorizedMember(userId, businessId), {
    businessId,
    businessDate: '2025-07-31',
    reconstructedAt,
  }, {
    businessId,
    businessName: 'Fixture',
    snapshotTimestamp: reconstructedAt,
    limitations: [],
    products: [{ id: 'p1', businessId, name: '=Fixture', barcode: null, quantity: 4, cost: null, createdAt: '2025-01-01T00:00:00.000Z', archivedAt: null }],
    movements: [],
    audits: [{
      id: 'a1', businessId, productId: 'p1', actionType: 'product_updated',
      occurredAt: '2025-07-01T10:00:00.000Z', recordedAt: '2025-07-01T10:00:00.000Z',
      details: { old_values: { quantity: 4, cost: '10.123456' }, new_values: { quantity: 4, cost: '10.123456' } },
    }],
    costEvents: [],
    saleLines: [],
    purchaseReceiptLines: [],
    importReceiptLines: [],
  });
  const row = envelope.report.rows[0];
  assert.equal(envelope.report.exclusiveCutoffUtc, '2025-07-31T21:00:00.000Z');
  assert.equal(row.quantity, '4');
  assert.equal(row.recordedUnitCostExVat, '10.123456');
  assert.equal(row.inventoryValueExVat, '40.493824');
  assert.equal(envelope.report.summary.knownSubtotalExVat, '40.493824');
  assert.equal(row.physicalCount, 'absent');
});

test('authorization failures and a foreign evidence row stop the report', () => {
  const payload = { businessId, businessName: 'Fixture', snapshotTimestamp: reconstructedAt, products: [], movements: [], audits: [], costEvents: [], saleLines: [], purchaseReceiptLines: [], importReceiptLines: [] };
  const request = { businessId, businessDate: '2024-01-15', reconstructedAt };
  assert.throws(() => reconstructFromEvidence(actorForAuthorizedMember(userId, businessId), request, { ...payload, error: 'required_source_missing' }), (error: unknown) => error instanceof HistoricalInventoryReportError && error.code === 'required_source_missing');
  assert.throws(() => reconstructFromEvidence({ ...actorForAuthorizedMember(userId, businessId), businessId: '22222222-2222-4222-8222-222222222222' }, request, payload), (error: unknown) => error instanceof HistoricalInventoryReportError && error.code === 'cross_business');
  assert.throws(() => reconstructFromEvidence(actorForAuthorizedMember(userId, businessId), request, { ...payload, products: [{ id: 'p1', businessId: '22222222-2222-4222-8222-222222222222', name: 'Other', barcode: null, quantity: 1, cost: null, createdAt: null, archivedAt: null }] }), (error: unknown) => error instanceof HistoricalInventoryReportError && error.code === 'cross_business_snapshot');
  assert.throws(() => reconstructFromEvidence({ ...actorForAuthorizedMember(userId, businessId), analyticsAccess: false }, request, payload), (error: unknown) => error instanceof HistoricalInventoryReportError && error.code === 'analytics_required');
  assert.equal(actorForAuthorizedMember(userId, businessId).owner, false);
});

test('the workbook uses the same report, blanks unknowns, keeps zeros, and neutralizes formulas', async () => {
  const envelope = reconstructFromEvidence(actorForAuthorizedMember(userId, businessId), {
    businessId, businessDate: '2024-01-15', reconstructedAt,
  }, {
    businessId,
    businessName: 'Fixture',
    snapshotTimestamp: reconstructedAt,
    products: [
      { id: 'p-zero', businessId, name: '=Fixture', barcode: null, quantity: 0, cost: '0', createdAt: '2024-01-01T00:00:00.000Z', archivedAt: null },
      { id: 'p-unknown', businessId, name: 'Unknown', barcode: null, quantity: null, cost: null, createdAt: '2024-01-01T00:00:00.000Z', archivedAt: null },
    ],
    movements: [],
    audits: [{
      id: 'a-zero', businessId, productId: 'p-zero', actionType: 'product_updated',
      occurredAt: '2024-01-02T00:00:00.000Z', recordedAt: '2024-01-02T00:00:00.000Z',
      details: { name: '=Fixture', quantity_before: 0, quantity_after: 0, cost: '0' },
    }],
    costEvents: [], saleLines: [], purchaseReceiptLines: [], importReceiptLines: [],
  });
  const summary = historicalReportSummary(envelope.report);
  const bytes = await historicalInventoryWorkbookBytes(envelope);
  const book = XLSX.read(bytes, { type: 'array' });
  assert.deepEqual(book.SheetNames, ['מלאי היסטורי', 'סיכום', 'פערים']);
  const inventory = book.Sheets['מלאי היסטורי'];
  const rows = XLSX.utils.sheet_to_json<unknown[]>(inventory, { header: 1, raw: true, defval: null });
  const zero = rows.find((row) => row[1] === 'p-zero');
  const unknown = rows.find((row) => row[1] === 'p-unknown');
  assert.equal(zero?.[0], "'=Fixture");
  assert.equal(zero?.[2], 0);
  assert.equal(zero?.[3], 0);
  assert.equal(unknown?.[2], null);
  assert.equal(unknown?.[3], null);
  assert.equal(unknown?.[4], null);
  const summarySheet = XLSX.utils.sheet_to_json<unknown[]>(book.Sheets['סיכום'], { header: 1, raw: true });
  const subtotal = summarySheet.find((row) => row[0] === 'סיכום ביניים ידוע ללא מע״מ');
  assert.equal(String(subtotal?.[1]), summary.knownSubtotalExVat);
  const status = summarySheet.find((row) => row[0] === 'סטטוס שווי');
  assert.equal(status?.[1], 'חלקי');
  assert.equal(JSON.stringify(summarySheet).includes('חלקי'), true);
  assert.equal(excelNumber('123456789012345.123456'), '123456789012345.123456');
  assert.equal(excelNumber('0'), 0);
  assert.equal(excelNumber(null), null);
});

test('the screen source does not embed the measured production result', () => {
  const screen = readFileSync(new URL('../../components/v2/reports/HistoricalInventoryReport.tsx', import.meta.url), 'utf8');
  const presentation = readFileSync(new URL('./historicalInventoryPresentation.ts', import.meta.url), 'utf8');
  for (const source of [screen, presentation]) {
    assert.equal(source.includes('80760'), false);
    assert.equal(source.includes('1686'), false);
    assert.equal(source.includes('0ed7a81d-cd0b-45fe-9ed7-6961412a7f5f'), false);
    assert.equal(source.includes('reconstructHistoricalInventory'), false);
  }
});

test('the unchanged local snapshot still matches the hi2.4 comparison', () => {
  const file = 'C:\\Users\\oshri\\Desktop\\Mlaiko-HI1-Review\\peer-tires-2025-12-31.snapshot.json';
  const text = readFileSync(file);
  assert.equal(createHash('sha256').update(text).digest('hex').toUpperCase(), '112AB103140CC7B0D7FDF829218390D2E07AA49419EF6958254203808638BC6F');
  const loaded = loadSnapshotExport(parseSnapshotExportText(text.toString('utf8')), {
    businessId: '0ed7a81d-cd0b-45fe-9ed7-6961412a7f5f',
    businessDate: '2025-12-31',
  });
  const report = reconstructHistoricalInventory({
    userId: '33333333-3333-4333-8333-333333333333',
    businessId: loaded.snapshot.businessId,
    owner: true,
    approvedMember: false,
    revokedMember: false,
    analyticsAccess: true,
  }, {
    businessId: loaded.snapshot.businessId,
    businessDate: '2025-12-31',
    reconstructedAt: '2026-12-09T12:00:00.000Z',
  }, loaded.snapshot);
  const summary = historicalReportSummary(report);
  assert.equal(summary.historicalProducts, 514);
  assert.equal(summary.supportedQuantities, 503);
  assert.equal(summary.positiveProducts, 354);
  assert.equal(summary.positiveUnits, '1686');
  assert.equal(summary.zeroProducts, 149);
  assert.equal(summary.unresolvedQuantities, 11);
  assert.equal(summary.supportedCosts, 113);
  assert.equal(summary.valuedProducts, 247);
  assert.equal(summary.nonzeroValuedProducts, 53);
  assert.equal(summary.zeroValuedProducts, 194);
  assert.equal(summary.positiveProductsWithoutCost, 256);
  assert.equal(summary.positiveUnitsWithoutCost, '1375');
  assert.equal(summary.knownSubtotalExVat, '80760');
  assert.equal(summary.partial, true);
});

test('the unapplied evidence function isolates a business for an authenticated caller', () => {
  const secretPath = path.join(process.env.LOCALAPPDATA ?? '', 'mlaiko-tire-spec-local', 'secret.txt');
  const password = readFileSync(secretPath, 'utf8').trim();
  const psql = 'C:\\Program Files\\PostgreSQL\\15\\bin\\psql.exe';
  const database = 'hi3_report_evidence';
  const caller = 'hi3_report_caller';
  const env = { ...process.env, PGPASSWORD: password, PGCLIENTENCODING: 'UTF8' };
  const run = (db: string, args: string[]) => spawnSync(psql, ['-h', '127.0.0.1', '-U', 'postgres', '-d', db, '-v', 'ON_ERROR_STOP=1', ...args], { encoding: 'utf8', env });
  const jsonResult = (stdout: string) => JSON.parse(stdout.split(/\r?\n/).map((line) => line.trim()).filter((line) => line.startsWith('{')).at(-1) ?? '');
  const directory = mkdtempSync(path.join(tmpdir(), 'hi3-sql-'));
  const member = '33333333-3333-4333-8333-333333333331';
  const outsider = '33333333-3333-4333-8333-333333333332';
  const revoked = '33333333-3333-4333-8333-333333333333';
  const noAnalytics = '33333333-3333-4333-8333-333333333334';
  const staff = '33333333-3333-4333-8333-333333333335';
  const own = '11111111-1111-4111-8111-111111111111';
  const other = '22222222-2222-4222-8222-222222222222';
  const ownProduct = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1';
  const otherProduct = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2';
  const secondProduct = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa3';
  writeFileSync(path.join(directory, 'seed.sql'), `
    DO $$ BEGIN
      IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN NOSUPERUSER NOBYPASSRLS; END IF;
      IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN NOSUPERUSER NOBYPASSRLS; END IF;
      IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN NOSUPERUSER NOBYPASSRLS; END IF;
    END $$;
    DROP ROLE IF EXISTS ${caller};
    CREATE ROLE ${caller} NOLOGIN NOSUPERUSER NOBYPASSRLS INHERIT;
    GRANT authenticated TO ${caller};
    CREATE SCHEMA IF NOT EXISTS auth;
    GRANT USAGE ON SCHEMA auth, public TO authenticated;
    CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
      SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid
    $$;
    GRANT EXECUTE ON FUNCTION auth.uid() TO authenticated;
    CREATE TABLE public.businesses (id uuid PRIMARY KEY, name text, owner_id uuid);
    CREATE TABLE public.user_businesses (user_id uuid, business_id uuid);
    CREATE TABLE public.analytics_access (user_id uuid, business_id uuid);
    CREATE TABLE public.business_users (business_id uuid, user_id uuid, status text);
    CREATE FUNCTION public.is_business_member(p_business_id uuid, p_user_id uuid DEFAULT auth.uid()) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
      SELECT EXISTS (SELECT 1 FROM public.user_businesses WHERE user_id = p_user_id AND business_id = p_business_id)
        OR EXISTS (SELECT 1 FROM public.businesses WHERE id = p_business_id AND owner_id = p_user_id)
    $$;
    CREATE FUNCTION public.can_access_business_analytics(p_business_id uuid, p_user_id uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
      SELECT EXISTS (SELECT 1 FROM public.analytics_access WHERE user_id = p_user_id AND business_id = p_business_id)
    $$;
    REVOKE ALL ON FUNCTION public.is_business_member(uuid, uuid) FROM PUBLIC, anon;
    REVOKE ALL ON FUNCTION public.can_access_business_analytics(uuid, uuid) FROM PUBLIC, anon;
    GRANT EXECUTE ON FUNCTION public.is_business_member(uuid, uuid), public.can_access_business_analytics(uuid, uuid) TO authenticated;
    CREATE FUNCTION public.can_manage_business_imports(p_business_id uuid, p_user_id uuid) RETURNS boolean
    LANGUAGE sql STABLE AS $$ SELECT false $$;
    CREATE FUNCTION public.has_role_or_higher(p_role text) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
    CREATE TABLE public.products (id uuid PRIMARY KEY, business_id uuid, name text, barcode text, quantity integer, cost numeric, created_at timestamptz, archived_at timestamptz);
    CREATE TABLE public.inventory_actions (id uuid PRIMARY KEY, business_id uuid, product_id uuid, action_type text, quantity_changed integer, quantity_before integer, quantity_after integer, timestamp timestamptz, reverses_action_id uuid, purchase_unit_ils numeric, cost_snapshot_ils numeric);
    CREATE TABLE public.audit_logs (id uuid PRIMARY KEY, business_id uuid, target_id uuid, target_type text, action_type text, timestamp timestamptz, created_at timestamptz, details jsonb, user_id uuid);
    CREATE TABLE public.product_cost_events (id uuid PRIMARY KEY, business_id uuid, product_id uuid, previous_cost numeric, new_cost numeric, recorded_at timestamptz, evidence_kind text, source text);
    CREATE TABLE public.sale_lines (id uuid PRIMARY KEY, business_id uuid, product_id uuid, inventory_action_id uuid, quantity integer, unit_cost_ils numeric);
    CREATE TABLE public.purchase_receipt_lines (id uuid PRIMARY KEY, business_id uuid, product_id uuid, quantity integer);
    CREATE TABLE public.import_receipt_items (id uuid PRIMARY KEY, business_id uuid, product_id uuid, inventory_action_id uuid, received_quantity integer);
    ALTER TABLE public.businesses ENABLE ROW LEVEL SECURITY;
    ALTER TABLE public.business_users ENABLE ROW LEVEL SECURITY;
    ALTER TABLE public.products ENABLE ROW LEVEL SECURITY;
    ALTER TABLE public.inventory_actions ENABLE ROW LEVEL SECURITY;
    ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;
    ALTER TABLE public.product_cost_events ENABLE ROW LEVEL SECURITY;
    ALTER TABLE public.sale_lines ENABLE ROW LEVEL SECURITY;
    ALTER TABLE public.purchase_receipt_lines ENABLE ROW LEVEL SECURITY;
    ALTER TABLE public.import_receipt_items ENABLE ROW LEVEL SECURITY;
    CREATE POLICY businesses_owner_select ON public.businesses FOR SELECT USING (owner_id = auth.uid());
    CREATE POLICY business_users_select_policy ON public.business_users FOR SELECT TO authenticated
      USING (user_id = auth.uid() OR EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_id AND b.owner_id = auth.uid()));
    CREATE POLICY products_select_member ON public.products FOR SELECT TO authenticated USING (public.is_business_member(business_id));
    CREATE POLICY inventory_actions_select_member ON public.inventory_actions FOR SELECT TO authenticated USING (public.is_business_member(business_id));
    CREATE POLICY product_cost_events_select_member ON public.product_cost_events FOR SELECT TO authenticated USING (public.is_business_member(business_id, auth.uid()));
    CREATE POLICY audit_owner ON public.audit_logs FOR SELECT USING (business_id IN (SELECT id FROM public.businesses WHERE owner_id = auth.uid()));
    CREATE POLICY audit_admin ON public.audit_logs FOR SELECT USING (public.has_role_or_higher('admin'));
    CREATE POLICY sale_lines_member_read ON public.sale_lines FOR SELECT TO authenticated USING (public.is_business_member(business_id, auth.uid()));
    CREATE POLICY purchase_receipt_lines_read ON public.purchase_receipt_lines FOR SELECT TO authenticated USING (public.is_business_member(business_id, auth.uid()));
    CREATE POLICY import_view ON public.import_receipt_items FOR SELECT TO authenticated USING (public.can_manage_business_imports(business_id, auth.uid()));
    GRANT SELECT ON public.businesses, public.business_users, public.products, public.inventory_actions, public.audit_logs, public.product_cost_events, public.sale_lines, public.purchase_receipt_lines, public.import_receipt_items TO authenticated;
    INSERT INTO public.businesses VALUES ('${own}', 'Fixture', '${member}'), ('${other}', 'Other', '${outsider}');
    INSERT INTO public.user_businesses VALUES ('${member}', '${own}'), ('${revoked}', '${own}'), ('${noAnalytics}', '${own}'), ('${staff}', '${own}');
    INSERT INTO public.analytics_access VALUES ('${member}', '${own}'), ('${revoked}', '${own}'), ('${staff}', '${own}');
    INSERT INTO public.business_users VALUES
      ('${own}', '${member}', 'approved'), ('${own}', '${revoked}', 'revoked'),
      ('${own}', '${noAnalytics}', 'approved'), ('${own}', '${staff}', 'approved');
    INSERT INTO public.products VALUES
      ('${ownProduct}', '${own}', 'Fixture', NULL, 4, NULL, '2025-01-01 00:00:00+00', NULL),
      ('${secondProduct}', '${own}', 'Second', NULL, 2, 5, '2025-01-01 00:00:00+00', NULL),
      ('${otherProduct}', '${other}', 'Other product', NULL, 9, 5, '2025-01-01 00:00:00+00', NULL);
    INSERT INTO public.inventory_actions VALUES (
      'cccccccc-cccc-4ccc-8ccc-ccccccccccc1', '${own}', '${ownProduct}', 'adjust', 1, 3, 4, '2025-06-01 00:00:00+00', NULL, NULL, NULL
    );
    INSERT INTO public.audit_logs VALUES (
      'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1', '${own}', '${ownProduct}', 'product', 'product_updated',
      '2025-06-01 00:00:00+00', '2025-06-01 00:00:00+00',
      jsonb_build_object('secret_note', 'do-not-export', 'user_id', '${member}', 'new_values', jsonb_build_object('cost', 123456789012345.123456::numeric, 'quantity', 4)),
      '${member}'
    );
    INSERT INTO public.product_cost_events VALUES (
      'dddddddd-dddd-4ddd-8ddd-ddddddddddd1', '${own}', '${ownProduct}', NULL, 5, '2025-06-01 00:00:00+00', 'observed_change', 'fixture'
    );
    INSERT INTO public.sale_lines VALUES
      ('eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee1', '${own}', '${ownProduct}', NULL, 1, 5),
      ('eeeeeeee-eeee-4eee-8eee-eeeeeeeeeee2', '${other}', '${otherProduct}', NULL, 3, 9);
    INSERT INTO public.purchase_receipt_lines VALUES ('ffffffff-ffff-4fff-8fff-fffffffffff1', '${own}', '${ownProduct}', 2);
    INSERT INTO public.import_receipt_items VALUES ('99999999-9999-4999-8999-999999999991', '${own}', '${ownProduct}', NULL, 6);
  `, 'utf8');
  const asCaller = (uid: string, statement: string) => run(database, ['-t', '-A', '-c', `
    BEGIN;
    SELECT set_config('request.jwt.claim.sub', '${uid}', true);
    SET LOCAL ROLE ${caller};
    ${statement}
    COMMIT;
  `]);
  try {
    assert.equal(run('postgres', ['-c', `DROP DATABASE IF EXISTS ${database} WITH (FORCE)`]).status, 0);
    assert.equal(run('postgres', ['-c', `CREATE DATABASE ${database}`]).status, 0);
    const seeded = run(database, ['-f', path.join(directory, 'seed.sql')]);
    assert.equal(seeded.status, 0, seeded.stderr);
    const beforeVerify = jsonResult(run(database, ['-t', '-A', '-f', 'docs/v2/historical-inventory-report-verify.READONLY.sql']).stdout);
    assert.equal(beforeVerify.pass, false);
    const preflight = run(database, ['-t', '-A', '-f', 'docs/v2/historical-inventory-report-preflight.READONLY.sql']);
    assert.equal(preflight.status, 0, preflight.stderr);
    const preflightResult = jsonResult(preflight.stdout);
    assert.deepEqual(preflightResult.reasons, [], JSON.stringify(preflightResult.reasons));
    assert.equal(preflightResult.pass, true);
    assert.equal(preflightResult.evidence_function_absent, true);
    const applied = run(database, ['-f', 'docs/v2/historical-inventory-report.UNAPPLIED.sql']);
    assert.equal(applied.status, 0, applied.stderr);
    const duplicate = run(database, ['-f', 'docs/v2/historical-inventory-report.UNAPPLIED.sql']);
    assert.notEqual(duplicate.status, 0);
    assert.match(duplicate.stderr, /historical inventory report functions already exist/);
    const stillInstalled = run(database, ['-t', '-A', '-c', `SELECT count(*) FROM pg_proc WHERE proname LIKE 'historical_inventory_%'`]);
    assert.match(stillInstalled.stdout, /^3\s*$/);
    const verifiedRun = run(database, ['-t', '-A', '-f', 'docs/v2/historical-inventory-report-verify.READONLY.sql']);
    assert.equal(verifiedRun.status, 0, verifiedRun.stderr);
    const verified = jsonResult(verifiedRun.stdout);
    assert.deepEqual(verified.reasons, [], JSON.stringify(verified.reasons));
    assert.equal(verified.pass, true);
    assert.equal(verified.authenticated_execute, true);
    assert.equal(verified.anon_execute, false);
    assert.equal(verified.public_execute, false);
    assert.equal(verified.service_role_execute, false);
    for (const [key, value] of Object.entries(verified.checks as Record<string, boolean>)) assert.equal(value, true, key);
    const allowed = asCaller(member, `
      SELECT current_user || ' super=' || r.rolsuper || ' bypass=' || r.rolbypassrls || ' owner=' || (
        SELECT tableowner FROM pg_tables WHERE schemaname = 'public' AND tablename = 'products'
      ) FROM pg_roles r WHERE r.rolname = current_user;
      SELECT public.historical_inventory_evidence('${own}'::uuid);
    `);
    assert.equal(allowed.status, 0, allowed.stderr);
    assert.match(allowed.stdout, new RegExp(`${caller} super=false bypass=false owner=postgres`));
    const payload = jsonResult(allowed.stdout);
    assert.equal(payload.businessId, own);
    assert.equal(payload.businessName, 'Fixture');
    assert.equal(payload.products.length, 2);
    assert.equal(payload.products.find((row: { id: string }) => row.id === ownProduct).cost, null);
    assert.equal(payload.movements.length, 1);
    assert.equal(payload.audits.length, 1);
    assert.equal(payload.costEvents.length, 1);
    assert.equal(payload.saleLines.length, 1);
    assert.equal(payload.saleLines[0].businessId, own);
    assert.equal(payload.purchaseReceiptLines.length, 0);
    assert.equal(payload.importReceiptLines.length, 0);
    assert.equal(JSON.stringify(payload).includes('do-not-export'), false);
    assert.equal(JSON.stringify(payload).includes(member), false);
    assert.equal(JSON.stringify(payload).includes(otherProduct), false);
    assert.equal(JSON.stringify(payload).includes('ffffffff-ffff-4fff-8fff-fffffffffff1'), false);
    assert.equal(JSON.stringify(payload).includes('99999999-9999-4999-8999-999999999991'), false);
    assert.equal(payload.audits[0].details.new_values.cost, '123456789012345.123456');
    assert.ok(payload.limitations.includes('purchaseReceiptLines is unavailable because required columns are missing: actual_unit_cost. This source was not extracted.'));
    assert.ok(payload.limitations.includes('importReceiptLines was not extracted because row security does not expose the full business set.'));
    const helper = run(database, ['-t', '-A', '-c', `SET ROLE ${caller}; SELECT public.historical_inventory_audit_details('{"secret_note":"do-not-export","quantity":4}'::jsonb);`]);
    assert.equal(helper.status, 0, helper.stderr);
    assert.equal(helper.stdout.includes('do-not-export'), false);
    assert.match(helper.stdout, /quantity/);
    const directValue = run(database, ['-t', '-A', '-c', `SET ROLE ${caller}; SELECT public.historical_inventory_value_object('{"quantity":1,"secret_note":"x"}'::jsonb);`]);
    assert.equal(directValue.status, 0, directValue.stderr);
    assert.equal(directValue.stdout.includes('secret_note'), false);
    for (const [role, statement] of [
      ['anon', `SELECT public.historical_inventory_evidence('${own}'::uuid)`],
      ['anon', `SELECT public.historical_inventory_audit_details('{}'::jsonb)`],
      ['anon', `SELECT public.historical_inventory_value_object('{}'::jsonb)`],
      ['service_role', `SELECT public.historical_inventory_evidence('${own}'::uuid)`],
    ] as const) {
      const deniedRole = run(database, ['-c', `SET ROLE ${role}; ${statement};`]);
      assert.notEqual(deniedRole.status, 0, statement);
      assert.match(deniedRole.stderr, /permission denied/i);
    }
    const expectations = [
      [outsider, own, 'not_a_member'],
      [member, other, 'not_a_member'],
      [revoked, own, 'revoked_membership'],
      [noAnalytics, own, 'analytics_required'],
      [staff, own, 'evidence_rls_incomplete'],
    ] as const;
    for (const [uid, business, code] of expectations) {
      const denied = asCaller(uid, `SELECT public.historical_inventory_evidence('${business}'::uuid);`);
      assert.notEqual(denied.status, 0, code);
      assert.match(denied.stderr, new RegExp(code));
      assert.equal(denied.stdout.includes('businessId'), false, code);
    }
    const hidden = run(database, ['-c', `CREATE POLICY products_hide ON public.products AS RESTRICTIVE FOR SELECT TO authenticated USING (id <> '${ownProduct}'::uuid);`]);
    assert.equal(hidden.status, 0, hidden.stderr);
    const partial = asCaller(member, `SELECT public.historical_inventory_evidence('${own}'::uuid);`);
    assert.notEqual(partial.status, 0);
    assert.match(partial.stderr, /evidence_rls_incomplete/);
    assert.equal(partial.stdout.includes('businessId'), false);
    assert.equal(run(database, ['-c', `DROP POLICY products_hide ON public.products`]).status, 0);
    const restored = asCaller(member, `SELECT public.historical_inventory_evidence('${own}'::uuid);`);
    assert.equal(restored.status, 0, restored.stderr);
    assert.equal(jsonResult(restored.stdout).products.length, 2);
    const blocked = jsonResult(run(database, ['-t', '-A', '-f', 'docs/v2/historical-inventory-report-preflight.READONLY.sql']).stdout);
    assert.equal(blocked.pass, false);
    assert.equal(blocked.evidence_function_absent, false);
    const rolled = run(database, ['-f', 'docs/v2/historical-inventory-report-rollback.UNAPPLIED.sql']);
    assert.equal(rolled.status, 0, rolled.stderr);
    const after = run(database, ['-t', '-A', '-c', `SELECT count(*) FROM pg_proc WHERE proname LIKE 'historical_inventory_%'`]);
    assert.match(after.stdout, /^0\s*$/);
    const rows = run(database, ['-t', '-A', '-c', `SELECT count(*) FROM public.products`]);
    assert.match(rows.stdout, /^3\s*$/);
    const reopened = jsonResult(run(database, ['-t', '-A', '-f', 'docs/v2/historical-inventory-report-preflight.READONLY.sql']).stdout);
    assert.equal(reopened.pass, true);
  } finally {
    run('postgres', ['-c', `DROP DATABASE IF EXISTS ${database} WITH (FORCE)`]);
    run('postgres', ['-c', `DROP ROLE IF EXISTS ${caller}`]);
  }
});
