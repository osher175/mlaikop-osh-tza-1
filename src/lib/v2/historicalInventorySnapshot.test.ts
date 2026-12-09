import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { test } from 'node:test';
import { reconstructHistoricalInventory } from './historicalInventoryReconstruction.ts';
import { loadSnapshotExport, parseSnapshotExportText, SnapshotRejected } from './historicalInventorySnapshot.ts';

const businessId = '11111111-1111-4111-8111-111111111111';
const businessDate = '2025-12-31';
const cutoff = '2025-12-31T22:00:00.000Z';
const snapshotTimestamp = '2026-12-09T12:00:00.000Z';

test('a complete chunked export reconstructs, and a truncated export is rejected', () => {
  const counts = countsWith({ products: 1, movements: 1 });
  const loaded = loadSnapshotExport([
    chunk('products', [product('p1', 2)], 1, 2, counts),
    chunk('movements', [movement('m1', 'p1')], 2, 2, counts),
  ], { businessId, businessDate });
  assert.equal(loaded.snapshot.products.length, 1);
  assert.equal(loaded.snapshot.movements.length, 1);
  assert.throws(() => loadSnapshotExport([
    chunk('products', [product('p1', 2)], 1, 2, counts),
  ], { businessId, businessDate }), (error: unknown) => error instanceof SnapshotRejected && error.message === 'incomplete_chunks');
});

test('wrong counts, another business, and decimal cost text are handled', () => {
  const badCount = [chunk('products', [product('p1', 2), product('p2', 1)], 1, 1, countsWith({ products: 1 }))];
  assert.throws(() => loadSnapshotExport(badCount, { businessId, businessDate }), (error: unknown) => error instanceof SnapshotRejected && error.message === 'source_count_mismatch');

  const foreign = [chunk('products', [{ ...product('p1', 1), businessId: '22222222-2222-4222-8222-222222222222' }], 1, 1, countsWith({ products: 1 }))];
  assert.throws(() => loadSnapshotExport(foreign, { businessId, businessDate }), (error: unknown) => error instanceof SnapshotRejected && error.message === 'cross_business_row');

  const counts = countsWith({ products: 1, movements: 1, costEvents: 1 });
  const loaded = loadSnapshotExport([
    chunk('products', [product('p1', 2)], 1, 3, counts),
    chunk('movements', [movement('m1', 'p1')], 2, 3, counts),
    chunk('costEvents', [{
      id: 'c1', businessId, productId: 'p1', previousCost: null, newCost: '0.10',
      recordedAt: '2025-12-01T00:00:00.000Z', evidenceKind: 'observed_change', source: 'edit',
    }], 3, 3, counts),
  ], { businessId, businessDate });
  assert.equal(loaded.snapshot.costEvents[0].newCost, '0.10');
});

test('the runner writes outside the repository and refuses a repo output directory', () => {
  const directory = mkdtempSync(path.join(tmpdir(), 'hi2-export-'));
  const snapshotPath = path.join(directory, 'snapshot.json');
  const outDir = path.join(directory, 'out');
  writeFileSync(snapshotPath, JSON.stringify([
    chunk('products', [{ ...product('p1', 0), cost: null }], 1, 1, countsWith({ products: 1 })),
  ]), 'utf8');
  const ran = spawnSync(process.execPath, [
    '--experimental-transform-types',
    'scripts/run-hi2-reconstruction.mjs',
    '--snapshot', snapshotPath,
    '--out', outDir,
    '--expect-business', businessId,
    '--business-date', businessDate,
  ], { cwd: path.resolve('D:/MLAIKO/mlaiko-hi1'), encoding: 'utf8' });
  assert.equal(ran.status, 0, ran.stderr);
  const report = JSON.parse(readFileSync(path.join(outDir, 'hi2-reconstruction-report.json'), 'utf8'));
  assert.equal(report.rows[0].inventoryValueExVat, '0');
  assert.equal(report.summary.valuation, 'complete');
  const refused = spawnSync(process.execPath, [
    '--experimental-transform-types',
    'scripts/run-hi2-reconstruction.mjs',
    '--snapshot', snapshotPath,
    '--out', path.resolve('D:/MLAIKO/mlaiko-hi1'),
    '--expect-business', businessId,
  ], { cwd: path.resolve('D:/MLAIKO/mlaiko-hi1'), encoding: 'utf8' });
  assert.equal(refused.status, 1);
});

test('a one-column CSV download keeps nulls and exact decimal text', () => {
  const item = stocked('p1');
  item.product.cost = null;
  const counts = countsWith({ products: 1, movements: 1, audits: 1 });
  const chunks = [
    chunk('products', [item.product], 1, 3, counts),
    chunk('movements', [item.movement], 2, 3, counts),
    chunk('audits', [auditRow('p1', '2025-06-01T00:00:00.000Z', { old_values: null, new_values: { cost: '123456789012345.123456' } })], 3, 3, counts),
  ];
  const csv = `hi2_evidence_snapshot\r\n${chunks.map((row) => `"${JSON.stringify(row).split('"').join('""')}"`).join('\r\n')}\r\n`;
  const loaded = loadSnapshotExport(parseSnapshotExportText(csv), { businessId, businessDate });
  assert.equal(loaded.snapshot.products[0].cost, null);
  assert.equal(loaded.snapshot.audits[0].details?.old_values, null);
  assert.equal((loaded.snapshot.audits[0].details?.new_values as { cost: string }).cost, '123456789012345.123456');
  const directory = mkdtempSync(path.join(tmpdir(), 'hi2-csv-'));
  const snapshotPath = path.join(directory, 'snapshot.csv');
  const outDir = path.join(directory, 'out');
  writeFileSync(snapshotPath, csv, 'utf8');
  const ran = spawnSync(process.execPath, [
    '--experimental-transform-types',
    'scripts/run-hi2-reconstruction.mjs',
    '--snapshot', snapshotPath,
    '--out', outDir,
    '--expect-business', businessId,
    '--business-date', businessDate,
  ], { cwd: path.resolve('D:/MLAIKO/mlaiko-hi1'), encoding: 'utf8' });
  assert.equal(ran.status, 0, ran.stderr);
  const report = JSON.parse(readFileSync(path.join(outDir, 'hi2-reconstruction-report.json'), 'utf8'));
  assert.equal(report.rows[0].recordedUnitCostExVat, '123456789012345.123456');
  assert.equal(report.rows[0].inventoryValueExVat, '123456789012345.123456');
  assert.throws(() => parseSnapshotExportText('hi2_evidence_snapshot\r\n"{}","extra"\r\n'), (error: unknown) => error instanceof SnapshotRejected && error.message === 'export_csv_columns');
});

test('explicit null, absent cost, zero, decimal text, and source completeness reach the runner', () => {
  const status = presentStatus({ saleLines: 'absent', purchaseReceiptLines: 'unavailable' });
  const limitations = [
    'saleLines is absent. This source was not extracted.',
    'purchaseReceiptLines is unavailable because required columns are missing: actual_unit_cost. This source was not extracted.',
  ];
  const products = [
    stocked('explicit-null'),
    stocked('absent-keeps'),
    stocked('zero-cost'),
    stocked('cleared'),
    stocked('filled'),
    stocked('prior-number'),
    stocked('prior-null'),
    stocked('decimal-cost'),
    stocked('no-cost'),
  ];
  const audits = [
    auditRow('explicit-null', '2025-06-01T00:00:00.000Z', { old_values: null, new_values: { cost: null }, secret_note: 'do-not-export-secret' }),
    auditRow('absent-keeps', '2025-06-01T00:00:00.000Z', { new_values: { cost: '10' } }),
    auditRow('absent-keeps', '2025-07-01T00:00:00.000Z', { new_values: { name: 'Historical' } }),
    auditRow('zero-cost', '2025-06-01T00:00:00.000Z', { new_values: { cost: '0' } }),
    auditRow('cleared', '2025-06-01T00:00:00.000Z', { new_values: { cost: '8' } }),
    auditRow('cleared', '2025-08-01T00:00:00.000Z', { old_values: { cost: '8' }, new_values: { cost: null } }),
    auditRow('filled', '2025-06-01T00:00:00.000Z', { new_values: { cost: null } }),
    auditRow('filled', '2025-08-01T00:00:00.000Z', { old_values: { cost: null }, new_values: { cost: '4' } }),
    auditRow('prior-number', '2026-02-01T00:00:00.000Z', { old_values: { cost: '12.5' }, new_values: { cost: null } }),
    auditRow('prior-null', '2026-02-01T00:00:00.000Z', { old_values: { cost: null }, new_values: { cost: '9' } }),
    auditRow('decimal-cost', '2025-06-01T00:00:00.000Z', { new_values: { cost: '123456789012345.123456' } }),
  ];
  const counts = countsWith({ products: products.length, movements: products.length, audits: audits.length });
  counts.saleLines = null;
  counts.purchaseReceiptLines = null;
  const exported = [
    chunk('products', products.map((item) => item.product), 1, 3, counts, status, limitations),
    chunk('movements', products.map((item) => item.movement), 2, 3, counts, status, limitations),
    chunk('audits', audits, 3, 3, counts, status, limitations),
  ];
  const loaded = loadSnapshotExport(exported, { businessId, businessDate });
  const explicit = loaded.snapshot.audits.find((row) => row.productId === 'explicit-null');
  const kept = loaded.snapshot.audits.find((row) => row.id === 'absent-keeps-2025-07-01T00:00:00.000Z');
  assert.equal(explicit?.details?.old_values, null);
  assert.equal(Object.prototype.hasOwnProperty.call(explicit?.details?.new_values as object, 'cost'), true);
  assert.equal((explicit?.details?.new_values as { cost: unknown }).cost, null);
  assert.equal(Object.prototype.hasOwnProperty.call(kept?.details?.new_values as object, 'cost'), false);
  assert.equal(loaded.snapshot.costEvents.length, 0);
  assert.equal(loaded.meta.sourceCounts.costEvents, 0);
  assert.equal(loaded.meta.sourceCounts.saleLines, null);
  assert.deepEqual(loaded.snapshot.limitations, limitations);

  const report = reconstructHistoricalInventory(actor(), {
    businessId, businessDate, reconstructedAt: snapshotTimestamp,
  }, loaded.snapshot);
  const row = (id: string) => report.rows.find((item) => item.productId === id);
  assert.equal(row('explicit-null')?.recordedUnitCostExVat, null);
  assert.match(row('explicit-null')?.explanation ?? '', /missing, not zero/);
  assert.equal(row('absent-keeps')?.recordedUnitCostExVat, '10');
  assert.equal(row('absent-keeps')?.identity.historicalName, 'Historical');
  assert.equal(row('zero-cost')?.recordedUnitCostExVat, '0');
  assert.equal(row('zero-cost')?.inventoryValueExVat, '0');
  assert.equal(row('cleared')?.recordedUnitCostExVat, null);
  assert.match(row('cleared')?.explanation ?? '', /missing, not zero/);
  assert.equal(row('filled')?.recordedUnitCostExVat, '4');
  assert.equal(row('prior-number')?.recordedUnitCostExVat, '12.5');
  assert.equal(row('prior-null')?.recordedUnitCostExVat, null);
  assert.match(row('prior-null')?.explanation ?? '', /not zero/);
  assert.equal(row('decimal-cost')?.recordedUnitCostExVat, '123456789012345.123456');
  assert.equal(row('decimal-cost')?.inventoryValueExVat, '123456789012345.123456');
  assert.match(row('no-cost')?.explanation ?? '', /No recorded unit cost/);
  assert.deepEqual(report.limitations.slice(0, limitations.length), limitations);
  assert.equal(report.limitations.some((item) => item.startsWith('Physical inventory count unavailable')), true);
  assert.equal(report.limitations.some((item) => item.startsWith('Backdated movement detection unavailable')), true);

  const floatCounts = countsWith({ products: 1, audits: 1 });
  assert.throws(() => loadSnapshotExport([
    chunk('products', [stocked('float-cost').product], 1, 2, floatCounts),
    chunk('audits', [auditRow('float-cost', '2025-06-01T00:00:00.000Z', { new_values: { cost: 10.5 } })], 2, 2, floatCounts),
  ], { businessId, businessDate }), (error: unknown) => error instanceof SnapshotRejected && error.message === 'cost_not_exact_text');

  const absentStatus = presentStatus({ products: 'absent' });
  const absentCounts = countsWith({});
  absentCounts.products = null;
  assert.throws(() => loadSnapshotExport([
    chunk('products', [], 1, 1, absentCounts, absentStatus),
  ], { businessId, businessDate }), (error: unknown) => error instanceof SnapshotRejected && error.message === 'required_source_missing');

  const unavailableStatus = presentStatus({ audits: 'unavailable' });
  const unavailableCounts = countsWith({});
  unavailableCounts.audits = null;
  assert.throws(() => loadSnapshotExport([
    chunk('audits', [], 1, 1, unavailableCounts, unavailableStatus),
  ], { businessId, businessDate }), (error: unknown) => error instanceof SnapshotRejected && error.message === 'required_source_unavailable');

  const emptyCounts = countsWith({});
  const empty = loadSnapshotExport([
    chunk('products', [], 1, 1, emptyCounts),
  ], { businessId, businessDate });
  assert.equal(empty.snapshot.products.length, 0);
  assert.equal(empty.snapshot.limitations.length, 0);
  const emptyReport = reconstructHistoricalInventory(actor(), {
    businessId, businessDate, reconstructedAt: snapshotTimestamp,
  }, empty.snapshot);
  assert.equal(emptyReport.rows.length, 0);
  assert.equal(emptyReport.summary.valuation, 'empty');

  const directory = mkdtempSync(path.join(tmpdir(), 'hi2-cost-'));
  const snapshotPath = path.join(directory, 'snapshot.json');
  const outDir = path.join(directory, 'out');
  writeFileSync(snapshotPath, JSON.stringify(exported), 'utf8');
  const ran = spawnSync(process.execPath, [
    '--experimental-transform-types',
    'scripts/run-hi2-reconstruction.mjs',
    '--snapshot', snapshotPath,
    '--out', outDir,
    '--expect-business', businessId,
    '--business-date', businessDate,
  ], { cwd: path.resolve('D:/MLAIKO/mlaiko-hi1'), encoding: 'utf8' });
  assert.equal(ran.status, 0, ran.stderr);
  const written = JSON.parse(readFileSync(path.join(outDir, 'hi2-reconstruction-report.json'), 'utf8'));
  const summary = readFileSync(path.join(outDir, 'hi2-reconstruction-summary.txt'), 'utf8');
  assert.equal(written.rows.find((item: { productId: string }) => item.productId === 'decimal-cost').inventoryValueExVat, '123456789012345.123456');
  assert.equal(written.rows.find((item: { productId: string }) => item.productId === 'zero-cost').recordedUnitCostExVat, '0');
  assert.equal(written.rows.find((item: { productId: string }) => item.productId === 'explicit-null').recordedUnitCostExVat, null);
  assert.match(summary, /saleLines is absent/);
  assert.match(summary, /actual_unit_cost/);
});

function countsWith(overrides: Record<string, number | null> = {}) {
  return {
    products: 0, movements: 0, audits: 0, costEvents: 0, saleLines: 0,
    purchaseReceiptLines: 0, importReceiptLines: 0, lots: 0, ...overrides,
  } as Record<string, number | null>;
}

function actor() {
  return {
    userId: 'owner-export',
    businessId,
    owner: true,
    approvedMember: false,
    revokedMember: false,
    analyticsAccess: true,
  };
}

function stocked(id: string) {
  return {
    product: { ...product(id, 1), name: 'Current', cost: '999' },
    movement: { ...movement(`m-${id}`, id), quantityChanged: 1, quantityBefore: 0, quantityAfter: 1 },
  };
}

function auditRow(productId: string, occurredAt: string, details: Record<string, unknown>) {
  return {
    id: `${productId}-${occurredAt}`,
    businessId,
    productId,
    actionType: 'product_updated',
    occurredAt,
    recordedAt: occurredAt,
    details,
  };
}

function chunk(
  source: string,
  rows: Record<string, unknown>[],
  chunkIndex: number,
  chunkCount: number,
  sourceCounts: Record<string, number | null>,
  sourceStatus: Record<string, string> = presentStatus(),
  limitations: string[] = [],
) {
  return {
    exportVersion: 'hi2.snapshot.1',
    snapshotTimestamp,
    snapshotId: 'snapshot-1',
    chunkIndex,
    chunkCount,
    businessDate,
    exclusiveCutoffUtc: cutoff,
    business: { id: businessId, name: 'Fixture', deleted: false, isTest: false },
    schema: {
      movementCreatedAtPresent: false,
      auditCreatedAtPresent: true,
      purchaseReceiptActualUnitCostPresent: true,
      inventoryLotsPresent: true,
      lotsRole: 'current_balance_not_historical_recorded_cost',
    },
    sourceStatus,
    sourceCounts,
    metadata: { distinctDeletedProductIds: 0, truncated: false, limitations },
    source,
    rows,
  };
}

function presentStatus(overrides: Record<string, string> = {}) {
  return {
    products: 'present', movements: 'present', audits: 'present', costEvents: 'present',
    saleLines: 'present', purchaseReceiptLines: 'present', importReceiptLines: 'present', lots: 'present',
    ...overrides,
  };
}

function product(id: string, quantity: number) {
  return {
    id, businessId, name: 'Fixture', barcode: null, quantity, cost: null,
    createdAt: '2025-01-01T00:00:00.000Z', archivedAt: null,
  };
}

function movement(id: string, productId: string) {
  return {
    id, businessId, productId, actionType: 'purchase', quantityChanged: 2, quantityBefore: 0, quantityAfter: 2,
    occurredAt: '2025-12-01T00:00:00.000Z', recordedAt: null, reversesActionId: null, purchaseUnitIls: null, costSnapshotIls: null,
  };
}

test('the extraction SQL preserves audit nulls and blocks a required source that cannot be read', () => {
  const secretPath = path.join(process.env.LOCALAPPDATA ?? '', 'mlaiko-tire-spec-local', 'secret.txt');
  const password = readFileSync(secretPath, 'utf8').trim();
  const psqlExe = 'C:\\Program Files\\PostgreSQL\\15\\bin\\psql.exe';
  const database = 'hi2_snapshot_semantics';
  const target = '0ed7a81d-cd0b-45fe-9ed7-6961412a7f5f';
  const env = { ...process.env, PGPASSWORD: password, PGCLIENTENCODING: 'UTF8' };
  const run = (db: string, args: string[]) => spawnSync(psqlExe, [
    '-h', '127.0.0.1', '-U', 'postgres', '-d', db, '-v', 'ON_ERROR_STOP=1', ...args,
  ], { encoding: 'utf8', env });
  const directory = mkdtempSync(path.join(tmpdir(), 'hi2-sql-'));
  const seedPath = path.join(directory, 'seed.sql');
  writeFileSync(seedPath, extractionSeed(target), 'utf8');
  const sqlPath = 'C:\\Users\\oshri\\Desktop\\Mlaiko-HI1-Review\\08-hi2-evidence-snapshot.READONLY.sql';
  try {
    assert.equal(run('postgres', ['-c', `DROP DATABASE IF EXISTS ${database} WITH (FORCE)`]).status, 0);
    assert.equal(run('postgres', ['-c', `CREATE DATABASE ${database}`]).status, 0);
    const seeded = run(database, ['-f', seedPath]);
    assert.equal(seeded.status, 0, seeded.stderr);
    const extracted = run(database, ['-q', '-t', '-A', '-f', sqlPath]);
    assert.equal(extracted.status, 0, extracted.stderr);
    assert.equal(extracted.stdout.includes('do-not-export-secret'), false);
    assert.equal(extracted.stdout.includes('"extra"'), false);
    assert.match(extracted.stdout, /"123456789012345\.123456"/);
    const chunks = extracted.stdout.trim().split(/\r?\n/).filter((line) => line.startsWith('{')).map((line) => JSON.parse(line));
    assert.equal(chunks[0].sourceStatus.products, 'present');
    assert.equal(chunks[0].sourceStatus.costEvents, 'present');
    assert.equal(chunks[0].sourceStatus.saleLines, 'absent');
    assert.equal(chunks[0].sourceStatus.purchaseReceiptLines, 'unavailable');
    assert.equal(chunks[0].sourceCounts.products, 8);
    assert.equal(chunks[0].sourceCounts.costEvents, 0);
    assert.equal(chunks[0].sourceCounts.saleLines, null);
    assert.equal(chunks[0].sourceCounts.purchaseReceiptLines, null);
    assert.equal(chunks[0].sourceStatus.lots, 'present');
    assert.equal(chunks[0].sourceCounts.lots, 1);
    const lot = chunks.filter((chunk) => chunk.source === 'lots').flatMap((chunk) => chunk.rows)[0];
    assert.equal(Object.prototype.hasOwnProperty.call(lot, 'remainingQuantity'), true);
    assert.equal(lot.remainingQuantity, null);
    assert.equal(typeof lot.unitCostIls, 'string');
    assert.match(lot.unitCostIls, /^12\.50$/);
    assert.equal(chunks[0].schema.auditCreatedAtPresent, true);
    assert.equal(chunks[0].schema.purchaseReceiptActualUnitCostPresent, false);
    assert.equal(chunks[0].schema.movementCreatedAtPresent, false);
    const limitations = chunks[0].metadata.limitations as string[];
    assert.equal(limitations.some((item) => item.startsWith('saleLines is absent')), true);
    assert.equal(limitations.some((item) => item.includes('actual_unit_cost')), true);
    assert.equal(limitations.some((item) => item.startsWith('costEvents')), false);
    assert.equal(limitations.some((item) => item.startsWith('lots')), false);
    const audits = chunks.filter((chunk) => chunk.source === 'audits').flatMap((chunk) => chunk.rows as Array<{ productId: string; details: Record<string, unknown> }>);
    const details = (suffix: string) => audits.find((row) => row.productId.endsWith(suffix))?.details;
    const explicit = details('01');
    assert.equal(explicit?.old_values, null);
    assert.equal(Object.prototype.hasOwnProperty.call(explicit?.new_values as object, 'cost'), true);
    assert.equal((explicit?.new_values as { cost: unknown }).cost, null);
    const renamed = audits.find((row) => (row.details.new_values as { name?: string } | undefined)?.name === 'Historical')?.details;
    assert.equal(Object.prototype.hasOwnProperty.call(renamed?.new_values as object, 'cost'), false);
    const zero = details('03');
    assert.equal((zero?.new_values as { cost: unknown }).cost, '0');
    const decimal = details('08');
    assert.equal((decimal?.new_values as { cost: unknown }).cost, '123456789012345.123456');

    const snapshotPath = path.join(directory, 'snapshot.json');
    const outDir = path.join(directory, 'out');
    writeFileSync(snapshotPath, JSON.stringify(chunks), 'utf8');
    const ran = spawnSync(process.execPath, [
      '--experimental-transform-types',
      'scripts/run-hi2-reconstruction.mjs',
      '--snapshot', snapshotPath,
      '--out', outDir,
      '--expect-business', target,
      '--expect-name', 'צמיגי פאר',
      '--business-date', businessDate,
    ], { cwd: path.resolve('D:/MLAIKO/mlaiko-hi1'), encoding: 'utf8' });
    assert.equal(ran.status, 0, ran.stderr);
    const report = JSON.parse(readFileSync(path.join(outDir, 'hi2-reconstruction-report.json'), 'utf8'));
    const found = (suffix: string) => report.rows.find((row: { productId: string }) => row.productId.endsWith(suffix));
    assert.equal(found('01').recordedUnitCostExVat, null);
    assert.match(found('01').explanation, /missing, not zero/);
    assert.equal(found('02').recordedUnitCostExVat, '10');
    assert.equal(found('03').recordedUnitCostExVat, '0');
    assert.equal(found('03').inventoryValueExVat, '0');
    assert.equal(found('04').recordedUnitCostExVat, null);
    assert.equal(found('05').recordedUnitCostExVat, '4');
    assert.equal(found('06').recordedUnitCostExVat, '12.5');
    assert.equal(found('07').recordedUnitCostExVat, null);
    assert.match(found('07').explanation, /not zero/);
    assert.equal(found('08').recordedUnitCostExVat, '123456789012345.123456');
    assert.equal(found('08').inventoryValueExVat, '123456789012345.123456');
    assert.match(readFileSync(path.join(outDir, 'hi2-reconstruction-summary.txt'), 'utf8'), /saleLines is absent/);

    const blockedAudit = run(database, ['-c', 'ALTER TABLE public.audit_logs DROP COLUMN created_at']);
    assert.equal(blockedAudit.status, 0, blockedAudit.stderr);
    const unavailable = run(database, ['-q', '-t', '-A', '-f', sqlPath]);
    assert.equal(unavailable.status, 0, unavailable.stderr);
    const unavailableRow = JSON.parse(unavailable.stdout.trim());
    assert.equal(unavailableRow.resolution, 'NOT_VALIDATED');
    assert.equal(unavailableRow.sourceStatus.audits, 'unavailable');
    assert.equal(unavailableRow.schema.auditCreatedAtPresent, false);
    assert.equal(unavailableRow.limitations.some((item: string) => item.includes('created_at')), true);
    assert.equal(unavailable.stdout.includes('123456789012345.123456'), false);

    const blockedProducts = run(database, ['-c', 'DROP TABLE public.products']);
    assert.equal(blockedProducts.status, 0, blockedProducts.stderr);
    const absent = run(database, ['-q', '-t', '-A', '-f', sqlPath]);
    assert.equal(absent.status, 0, absent.stderr);
    const absentRow = JSON.parse(absent.stdout.trim());
    assert.equal(absentRow.resolution, 'NOT_VALIDATED');
    assert.equal(absentRow.sourceStatus.products, 'absent');
    assert.equal(absentRow.limitations.some((item: string) => item.startsWith('products is absent')), true);
  } finally {
    run('postgres', ['-c', `DROP DATABASE IF EXISTS ${database} WITH (FORCE)`]);
  }
});

function extractionSeed(target: string) {
  const product = (suffix: string) => `11111111-1111-4111-8111-1111111111${suffix}`;
  const movement = (suffix: string) => `22222222-2222-4222-8222-2222222222${suffix}`;
  return `
CREATE TABLE public.businesses (
  id uuid PRIMARY KEY,
  name text NOT NULL,
  deleted_at timestamptz,
  is_test boolean
);
INSERT INTO public.businesses (id, name, deleted_at, is_test)
VALUES ('${target}', 'צמיגי פאר', NULL, false);

CREATE TABLE public.products (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL,
  name text,
  barcode text,
  quantity integer,
  cost numeric,
  created_at timestamptz,
  archived_at timestamptz
);
CREATE TABLE public.inventory_actions (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL,
  product_id uuid NOT NULL,
  action_type text NOT NULL,
  quantity_changed integer,
  quantity_before integer,
  quantity_after integer,
  timestamp timestamptz,
  reverses_action_id uuid,
  purchase_unit_ils numeric,
  cost_snapshot_ils numeric
);
CREATE TABLE public.audit_logs (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL,
  target_id uuid,
  target_type text,
  action_type text,
  timestamp timestamptz,
  created_at timestamptz,
  details jsonb
);
CREATE TABLE public.product_cost_events (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL,
  product_id uuid NOT NULL,
  previous_cost numeric,
  new_cost numeric,
  recorded_at timestamptz,
  evidence_kind text,
  source text
);
CREATE TABLE public.inventory_lots (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL,
  product_id uuid NOT NULL,
  remaining_quantity integer,
  original_quantity integer,
  unit_cost_ils numeric,
  received_at timestamptz,
  source_type text
);
INSERT INTO public.inventory_lots (
  id, business_id, product_id, remaining_quantity, original_quantity, unit_cost_ils, received_at, source_type
) VALUES (
  'cccccccc-cccc-4ccc-8ccc-ccccccccccc1', '${target}', '${product('01')}', NULL, 2, 12.50, '2026-03-01 00:00:00+00', 'purchase_receipt'
);

CREATE TABLE public.purchase_receipt_lines (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL,
  product_id uuid,
  quantity integer
);
INSERT INTO public.purchase_receipt_lines (id, business_id, product_id, quantity)
VALUES ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1', '${target}', '${product('01')}', 1);

INSERT INTO public.products (id, business_id, name, barcode, quantity, cost, created_at, archived_at)
SELECT id::uuid, '${target}', 'Current', NULL, 1, 999, '2025-01-01 00:00:00+00', NULL
FROM (VALUES
  ('${product('01')}'), ('${product('02')}'), ('${product('03')}'), ('${product('04')}'),
  ('${product('05')}'), ('${product('06')}'), ('${product('07')}'), ('${product('08')}')
) AS seeded(id);

INSERT INTO public.inventory_actions (
  id, business_id, product_id, action_type, quantity_changed, quantity_before, quantity_after, timestamp
)
SELECT id::uuid, '${target}', product_id::uuid, 'purchase', 1, 0, 1, '2025-03-01 00:00:00+00'
FROM (VALUES
  ('${movement('01')}', '${product('01')}'), ('${movement('02')}', '${product('02')}'),
  ('${movement('03')}', '${product('03')}'), ('${movement('04')}', '${product('04')}'),
  ('${movement('05')}', '${product('05')}'), ('${movement('06')}', '${product('06')}'),
  ('${movement('07')}', '${product('07')}'), ('${movement('08')}', '${product('08')}')
) AS seeded(id, product_id);

INSERT INTO public.audit_logs (id, business_id, target_id, target_type, action_type, timestamp, created_at, details)
VALUES
  ('33333333-3333-4333-8333-333333333301', '${target}', '${product('01')}', 'product', 'product_updated', '2025-06-01 00:00:00+00', '2025-06-01 00:00:00+00',
    jsonb_build_object('secret_note', 'do-not-export-secret', 'old_values', 'null'::jsonb, 'new_values', jsonb_build_object('cost', 'null'::jsonb, 'extra', 'hidden'))),
  ('33333333-3333-4333-8333-333333333302', '${target}', '${product('02')}', 'product', 'product_updated', '2025-06-01 00:00:00+00', '2025-06-01 00:00:00+00',
    jsonb_build_object('new_values', jsonb_build_object('cost', 10::numeric))),
  ('33333333-3333-4333-8333-333333333303', '${target}', '${product('02')}', 'product', 'product_updated', '2025-07-01 00:00:00+00', '2025-07-01 00:00:00+00',
    jsonb_build_object('new_values', jsonb_build_object('name', 'Historical'))),
  ('33333333-3333-4333-8333-333333333304', '${target}', '${product('03')}', 'product', 'product_updated', '2025-06-01 00:00:00+00', '2025-06-01 00:00:00+00',
    jsonb_build_object('new_values', jsonb_build_object('cost', 0::numeric))),
  ('33333333-3333-4333-8333-333333333305', '${target}', '${product('04')}', 'product', 'product_updated', '2025-06-01 00:00:00+00', '2025-06-01 00:00:00+00',
    jsonb_build_object('new_values', jsonb_build_object('cost', 8::numeric))),
  ('33333333-3333-4333-8333-333333333306', '${target}', '${product('04')}', 'product', 'product_updated', '2025-08-01 00:00:00+00', '2025-08-01 00:00:00+00',
    jsonb_build_object('old_values', jsonb_build_object('cost', 8::numeric), 'new_values', jsonb_build_object('cost', 'null'::jsonb))),
  ('33333333-3333-4333-8333-333333333307', '${target}', '${product('05')}', 'product', 'product_updated', '2025-06-01 00:00:00+00', '2025-06-01 00:00:00+00',
    jsonb_build_object('new_values', jsonb_build_object('cost', 'null'::jsonb))),
  ('33333333-3333-4333-8333-333333333308', '${target}', '${product('05')}', 'product', 'product_updated', '2025-08-01 00:00:00+00', '2025-08-01 00:00:00+00',
    jsonb_build_object('old_values', jsonb_build_object('cost', 'null'::jsonb), 'new_values', jsonb_build_object('cost', 4::numeric))),
  ('33333333-3333-4333-8333-333333333309', '${target}', '${product('06')}', 'product', 'product_updated', '2026-02-01 00:00:00+00', '2026-02-01 00:00:00+00',
    jsonb_build_object('old_values', jsonb_build_object('cost', 12.5::numeric), 'new_values', jsonb_build_object('cost', 'null'::jsonb))),
  ('33333333-3333-4333-8333-333333333310', '${target}', '${product('07')}', 'product', 'product_updated', '2026-02-01 00:00:00+00', '2026-02-01 00:00:00+00',
    jsonb_build_object('old_values', jsonb_build_object('cost', 'null'::jsonb), 'new_values', jsonb_build_object('cost', 9::numeric))),
  ('33333333-3333-4333-8333-333333333311', '${target}', '${product('08')}', 'product', 'product_updated', '2025-06-01 00:00:00+00', '2025-06-01 00:00:00+00',
    jsonb_build_object('new_values', jsonb_build_object('cost', 123456789012345.123456::numeric)));
`;
}
