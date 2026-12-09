import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import {
  exclusiveCutoffUtc,
  reconstructHistoricalInventory,
  ReconstructionRejected,
  type EvidenceSnapshot,
  type ReconstructionActor,
} from './historicalInventoryReconstruction.ts';
import { assertSnapshotQueriesAreReadOnly, RECONSTRUCTION_SNAPSHOT_QUERIES } from './historicalInventoryReconstructionLoad.ts';

const businessId = '11111111-1111-4111-8111-111111111111';
const otherBusiness = '22222222-2222-4222-8222-222222222222';
const actor: ReconstructionActor = {
  userId: '33333333-3333-4333-8333-333333333333',
  businessId,
  owner: true,
  approvedMember: false,
  revokedMember: false,
  analyticsAccess: true,
};
const reconstructedAt = '2026-12-09T12:00:00.000Z';
const request = { businessId, businessDate: '2025-12-31', reconstructedAt };
const before = '2025-12-20T10:00:00.000Z';
const after = '2026-02-01T10:00:00.000Z';

const run = (snapshot: EvidenceSnapshot, override = request) => reconstructHistoricalInventory(actor, override, snapshot);

const empty = (patch: Partial<EvidenceSnapshot>): EvidenceSnapshot => ({
  businessId,
  products: [],
  movements: [],
  audits: [],
  costEvents: [],
  ...patch,
});

test('Jerusalem end of 31 December 2025 is 22:00 UTC, and a summer date uses the DST offset', () => {
  assert.equal(exclusiveCutoffUtc('2025-12-31'), '2025-12-31T22:00:00.000Z');
  assert.equal(exclusiveCutoffUtc('2025-07-31'), '2025-07-31T21:00:00.000Z');
  assert.throws(() => exclusiveCutoffUtc('2025-02-31'), ReconstructionRejected);
  assert.throws(() => run(empty({}), { ...request, businessDate: '2026-12-31' }), (error: unknown) => error instanceof ReconstructionRejected && error.message === 'future_business_date');
});

test('complete span evidence agrees and a later baseline is not the historical cost', () => {
  const report = run(empty({
    products: [{ id: 'p1', businessId, name: 'Tire', barcode: '123', quantity: 4, cost: '99', createdAt: '2025-01-01T00:00:00.000Z', archivedAt: null }],
    movements: [
      movement('m1', 'p1', 'purchase', 10, 0, 10, '2025-12-01T10:00:00.000Z'),
      movement('m2', 'p1', 'sale', -3, 10, 7, before),
      movement('m3', 'p1', 'sale', -3, 7, 4, after),
    ],
    audits: [audit('a1', 'p1', 'product_updated', '2025-12-21T10:00:00.000Z', { old_values: { quantity: 7, cost: 10 }, new_values: { quantity: 7, cost: 10 } })],
    costEvents: [
      { id: 'c1', businessId, productId: 'p1', previousCost: null, newCost: '10', recordedAt: '2025-12-21T10:00:00.000Z', evidenceKind: 'observed_change', source: 'edit' },
      { id: 'base', businessId, productId: 'p1', previousCost: null, newCost: '99', recordedAt: '2026-12-09T08:00:00.000Z', evidenceKind: 'migration_baseline', source: 'migration_baseline' },
    ],
  }));
  const row = report.rows[0];
  assert.equal(report.exclusiveCutoffUtc, '2025-12-31T22:00:00.000Z');
  assert.equal(report.kind, 'book_reconstruction');
  assert.equal(row.quantity, '7');
  assert.equal(row.quantityClass, 'reconstructed');
  assert.equal(row.recordedUnitCostExVat, '10');
  assert.equal(row.costClass, 'reconstructed');
  assert.equal(row.inventoryValueExVat, '70');
  assert.equal(row.valueClass, 'supported');
  assert.equal(report.summary.knownSubtotalExVat, '70');
  assert.equal(report.summary.knownSubtotalIsComplete, true);
  assert.equal(report.summary.estimatedSubtotalExVat, null);
  assert.equal(row.evidence.some((item) => item.role === 'baseline_after_cutoff_ignored'), true);
  assert.equal(row.evidence.some((item) => item.role === 'current_cost_not_used'), true);
  assert.match(row.explanation, /not a physical inventory count/);
});

test('the same snapshot is deterministic when its rows are reordered', () => {
  const snapshot = empty({
    products: [product('p1', 4), product('p2', 1)],
    movements: [movement('m2', 'p2', 'adjust', 1, 0, 1, before), movement('m1', 'p1', 'sale', -1, 5, 4, after)],
    costEvents: [
      cost('c2', 'p2', '3', before),
      cost('c1', 'p1', '8', before),
    ],
  });
  const reversed = empty({
    products: [...snapshot.products].reverse(),
    movements: [...snapshot.movements].reverse(),
    costEvents: [...snapshot.costEvents].reverse(),
  });
  assert.deepEqual(run(snapshot), run(reversed));
});

test('a missing movement timestamp and a broken span stay unresolved', () => {
  const missing = run(empty({
    products: [product('p1', 4)],
    movements: [{ ...movement('m1', 'p1', 'sale', -1, 5, 4, after), occurredAt: null }],
  }));
  assert.equal(missing.rows[0].quantityClass, 'unknown');
  assert.equal(missing.rows[0].quantity, null);

  const broken = run(empty({
    products: [product('p1', 4)],
    movements: [movement('m1', 'p1', 'sale', -1, 9, 4, after)],
  }));
  assert.equal(broken.rows[0].quantityClass, 'conflicting');
  assert.equal(broken.rows[0].quantity, null);
  assert.equal(broken.summary.conflictingProducts, 1);
});

test('null cost stays unknown and a recorded zero stays zero', () => {
  const missingCost = run(empty({
    products: [{ ...product('p1', 2), cost: null }],
    movements: [movement('m1', 'p1', 'purchase', 2, 0, 2, before)],
    costEvents: [cost('c1', 'p1', null, before)],
  }));
  assert.equal(missingCost.rows[0].costClass, 'unknown');
  assert.equal(missingCost.rows[0].recordedUnitCostExVat, null);
  assert.equal(missingCost.rows[0].inventoryValueExVat, null);
  assert.equal(missingCost.summary.knownSubtotalIsComplete, false);

  const zero = run(empty({
    products: [{ ...product('p1', 2), cost: null }],
    movements: [movement('m1', 'p1', 'purchase', 2, 0, 2, before)],
    costEvents: [cost('c1', 'p1', '0', before)],
  }));
  assert.equal(zero.rows[0].recordedUnitCostExVat, '0');
  assert.equal(zero.rows[0].inventoryValueExVat, '0');
});

test('a product created after the cutoff is excluded, and a pre-cutoff movement keeps it', () => {
  const createdLater = run(empty({
    products: [{ ...product('p1', 5), createdAt: '2026-03-01T00:00:00.000Z' }],
    audits: [audit('a1', 'p1', 'product_created', '2026-03-01T00:00:00.000Z', { quantity: 5, name: 'New' })],
  }));
  assert.equal(createdLater.rows.length, 0);
  assert.equal(createdLater.excluded[0].reason, 'created_after_cutoff');
  assert.equal(createdLater.summary.excludedProducts, 1);

  const earlierMovement = run(empty({
    products: [{ ...product('p1', 5), createdAt: '2026-03-01T00:00:00.000Z' }],
    audits: [audit('a1', 'p1', 'product_created', '2026-03-01T00:00:00.000Z', { quantity: 5 })],
    movements: [movement('m1', 'p1', 'purchase', 5, 0, 5, before)],
  }));
  assert.equal(earlierMovement.rows.length, 1);
  assert.equal(earlierMovement.rows[0].existedAtCutoff, true);
});

test('a deleted product is recovered, and one deleted earlier is excluded', () => {
  const recovered = run(empty({
    audits: [audit('d1', 'gone', 'product_deleted', after, { quantity: 3, product_name: 'Old tire', barcode: '999' })],
    costEvents: [cost('c1', 'gone', '4', before)],
  }));
  assert.equal(recovered.rows[0].productId, 'gone');
  assert.equal(recovered.rows[0].identity.recoveredFrom, 'audit_logs');
  assert.equal(recovered.rows[0].identity.name, 'Old tire');
  assert.equal(recovered.rows[0].quantity, '3');
  assert.equal(recovered.rows[0].quantityClass, 'reconstructed');

  const gone = run(empty({
    audits: [audit('d1', 'gone', 'product_deleted', '2025-06-01T00:00:00.000Z', { quantity: 3, product_name: 'Old tire' })],
  }));
  assert.equal(gone.excluded[0].reason, 'deleted_before_cutoff');
});

test('archive and reactivation do not change quantity', () => {
  const report = run(empty({
    products: [{ ...product('p1', 0), archivedAt: '2026-04-01T00:00:00.000Z' }],
    movements: [movement('m1', 'p1', 'adjust', -2, 2, 0, before)],
    audits: [
      audit('a1', 'p1', 'product_archived', '2026-04-01T00:00:00.000Z', { quantity: 0 }),
      audit('a2', 'p1', 'product_reactivated', '2026-05-01T00:00:00.000Z', { quantity: 0 }),
    ],
    costEvents: [cost('c1', 'p1', '6', before)],
  }));
  assert.equal(report.rows[0].quantity, '0');
  assert.equal(report.rows[0].archivedAtSnapshot, true);
  assert.equal(report.rows[0].inventoryValueExVat, '0');
});

test('several movements, a linked audit, a return, and a reversal are counted once each', () => {
  const report = run(empty({
    products: [product('p1', 9)],
    movements: [
      movement('m1', 'p1', 'purchase', 10, 0, 10, '2025-12-01T10:00:00.000Z'),
      movement('m2', 'p1', 'sale', -2, 10, 8, '2025-12-10T10:00:00.000Z'),
      movement('m3', 'p1', 'return', 1, 8, 9, '2025-12-11T10:00:00.000Z'),
      { ...movement('m4', 'p1', 'sale', -1, 9, 8, '2025-12-12T10:00:00.000Z'), reversesActionId: null },
      { ...movement('m5', 'p1', 'reversal', 1, 8, 9, before), reversesActionId: 'm4' },
    ],
    audits: [audit('a1', 'p1', 'product_updated', '2025-12-10T10:00:00.000Z', {
      inventory_action_id: 'm2', quantity_before: 10, quantity_after: 8,
    })],
    saleLines: [{ id: 's1', businessId, productId: 'p1', inventoryActionId: 'm2', quantity: 2, unitCostIls: '15', occurredAt: '2025-12-10T10:00:00.000Z' }],
    costEvents: [cost('c1', 'p1', '5', '2025-12-01T10:00:00.000Z')],
  }));
  assert.equal(report.rows[0].quantity, '9');
  assert.equal(report.rows[0].quantityClass, 'reconstructed');
  assert.equal(report.rows[0].evidence.filter((item) => item.role === 'movement').length, 5);
  assert.equal(report.rows[0].evidence.some((item) => item.role === 'same_change_as_movement'), true);
  assert.equal(report.rows[0].evidence.some((item) => item.role === 'linked_document_not_a_second_quantity'), true);
});

test('an unlinked audit with the same delta is not applied twice, and a cited audit that disagrees stays unresolved', () => {
  const once = run(empty({
    products: [product('p1', 8)],
    movements: [movement('m2', 'p1', 'sale', -2, 10, 8, before)],
    audits: [audit('a1', 'p1', 'product_updated', before, { old_values: { quantity: 10 }, new_values: { quantity: 8 } })],
    costEvents: [cost('c1', 'p1', '5', before)],
  }));
  assert.equal(once.rows[0].quantity, '8');
  assert.equal(once.rows[0].quantityClass, 'reconstructed');
  assert.equal(once.rows[0].reconstructionMethod, 'audit_anchor');
  assert.equal(once.rows[0].inventoryValueExVat, '40');

  const clash = run(empty({
    products: [product('p1', 8)],
    movements: [movement('m2', 'p1', 'sale', -2, 10, 8, before)],
    audits: [audit('a1', 'p1', 'product_updated', before, { inventory_action_id: 'm2', quantity_before: 10, quantity_after: 7 })],
  }));
  assert.equal(clash.rows[0].quantityClass, 'unknown');
  assert.equal(clash.rows[0].reconstructionMethod, 'unresolved');
});

test('a positive historical remove keeps its stored sign', () => {
  const report = run(empty({
    products: [product('p1', 5)],
    movements: [movement('m1', 'p1', 'remove', 4, 1, 5, before)],
    costEvents: [cost('c1', 'p1', '2', before)],
  }));
  assert.equal(report.rows[0].quantity, '5');
  assert.equal(report.rows[0].warnings.includes('stored_sign_kept'), true);
});

test('a backdated movement is included and cannot be verified, and equal timestamps that disagree conflict', () => {
  const backdated = run(empty({
    products: [product('p1', 7)],
    movements: [{ ...movement('m1', 'p1', 'purchase', 7, 0, 7, before), recordedAt: after }],
    costEvents: [cost('c1', 'p1', '2', before)],
  }));
  assert.equal(backdated.rows[0].quantity, '7');
  assert.equal(backdated.rows[0].quantityClass, 'reconstructed');
  assert.equal(backdated.rows[0].warnings.includes('backdated_event'), true);

  const ambiguous = run(empty({
    products: [product('p1', 5)],
    movements: [
      movement('m1', 'p1', 'adjust', 1, 3, 4, before),
      movement('m2', 'p1', 'adjust', 1, 4, 6, before),
    ],
  }));
  assert.equal(ambiguous.rows[0].quantityClass, 'conflicting');
});

test('an event at the cutoff is excluded and an event one second earlier is included', () => {
  const onCutoff = run(empty({
    products: [product('p1', 4)],
    movements: [
      movement('m1', 'p1', 'purchase', 5, 0, 5, '2025-12-01T00:00:00.000Z'),
      movement('m2', 'p1', 'sale', -1, 5, 4, '2025-12-31T22:00:00.000Z'),
    ],
  }));
  assert.equal(onCutoff.rows[0].quantity, '5');

  const justInside = run(empty({
    products: [product('p1', 4)],
    movements: [
      movement('m1', 'p1', 'purchase', 5, 0, 5, '2025-12-01T00:00:00.000Z'),
      movement('m2', 'p1', 'sale', -1, 5, 4, '2025-12-31T21:59:59.000Z'),
    ],
  }));
  assert.equal(justInside.rows[0].quantity, '4');
});

test('a sale without a movement blocks the quantity, and a partial valuation is not called complete', () => {
  const blocked = run(empty({
    products: [product('p1', 5)],
    saleLines: [{ id: 's1', businessId, productId: 'p1', inventoryActionId: null, quantity: 1, unitCostIls: '15', occurredAt: before }],
    costEvents: [cost('c1', 'p1', '4', before)],
  }));
  assert.equal(blocked.rows[0].quantityClass, 'unknown');
  assert.equal(blocked.rows[0].inventoryValueExVat, null);

  const partial = run(empty({
    products: [product('p1', 2), { ...product('p2', 3), cost: null }],
    movements: [
      movement('m1', 'p1', 'purchase', 2, 0, 2, before),
      movement('m2', 'p2', 'purchase', 3, 0, 3, before),
    ],
    costEvents: [cost('c1', 'p1', '10', before)],
  }));
  assert.equal(partial.summary.knownSubtotalExVat, '20');
  assert.equal(partial.summary.knownSubtotalIsComplete, false);
  assert.equal(partial.summary.supportedQuantities, 2);
  assert.equal(partial.summary.unknownCosts, 1);
  assert.equal(partial.summary.unvaluedProducts, 1);
});

test('an estimated arithmetic path stays out of the known subtotal', () => {
  const report = run(empty({
    products: [product('p1', 4)],
    movements: [movement('m1', 'p1', 'sale', -3, null, null, after)],
    costEvents: [cost('c1', 'p1', '10', before)],
  }));
  assert.equal(report.rows[0].quantityClass, 'estimated');
  assert.equal(report.rows[0].quantity, '7');
  assert.equal(report.rows[0].valueClass, 'estimated');
  assert.equal(report.summary.knownSubtotalExVat, '0');
  assert.equal(report.summary.estimatedSubtotalExVat, '70');
  assert.equal(report.summary.knownSubtotalIsComplete, false);
});

test('purchase and sale cost fields do not become the recorded historical cost', () => {
  const report = run(empty({
    products: [{ ...product('p1', 4), cost: '50' }],
    movements: [{ ...movement('m1', 'p1', 'purchase', 4, 0, 4, before), purchaseUnitIls: '20', costSnapshotIls: '15' }],
  }));
  assert.equal(report.rows[0].costClass, 'unknown');
  assert.equal(report.rows[0].recordedUnitCostExVat, null);
  assert.equal(report.rows[0].evidence.some((item) => item.role === 'acquisition_cost_not_recorded_cost'), true);
  assert.equal(report.rows[0].evidence.some((item) => item.role === 'sale_cost_snapshot_not_recorded_cost'), true);
});

test('authorization rejects another business, a revoked member, and a mixed snapshot', () => {
  assert.throws(() => reconstructHistoricalInventory({ ...actor, businessId: otherBusiness }, request, empty({})), (error: unknown) => error instanceof ReconstructionRejected && error.message === 'cross_business');
  assert.throws(() => reconstructHistoricalInventory({ ...actor, revokedMember: true }, request, empty({})), (error: unknown) => error instanceof ReconstructionRejected && error.message === 'revoked_membership');
  assert.throws(() => reconstructHistoricalInventory({ ...actor, owner: false, approvedMember: false }, request, empty({})), (error: unknown) => error instanceof ReconstructionRejected && error.message === 'not_a_member');
  assert.throws(() => reconstructHistoricalInventory({ ...actor, analyticsAccess: false }, request, empty({})), (error: unknown) => error instanceof ReconstructionRejected && error.message === 'analytics_required');
  assert.throws(() => run(empty({ products: [{ ...product('p1', 1), businessId: otherBusiness }] })), (error: unknown) => error instanceof ReconstructionRejected && error.message === 'cross_business_snapshot');
});

test('an independent count can verify a book quantity, and a supported zero needs no unit cost', () => {
  const verified = run(empty({
    products: [product('p1', 4)],
    movements: [movement('m1', 'p1', 'sale', -1, 5, 4, after)],
    counts: [{ id: 'count-1', businessId, productId: 'p1', countedAt: before, quantity: 5 }],
    costEvents: [cost('c1', 'p1', '10', before)],
  }));
  assert.equal(verified.rows[0].quantity, '5');
  assert.equal(verified.rows[0].quantityClass, 'verified');
  assert.equal(verified.rows[0].physicalCount, 'agrees');
  assert.match(verified.rows[0].explanation, /not a physical inventory count/);

  const zero = run(empty({
    products: [{ ...product('p1', 0), cost: null }],
  }));
  assert.equal(zero.rows[0].quantity, '0');
  assert.equal(zero.rows[0].quantityClass, 'reconstructed');
  assert.equal(zero.rows[0].costClass, 'unknown');
  assert.equal(zero.rows[0].inventoryValueExVat, '0');
  assert.equal(zero.rows[0].valueClass, 'supported');
  assert.equal(zero.summary.valuation, 'complete');
  assert.equal(zero.summary.zeroSupportedQuantities, 1);
});

test('current names stay current, repeated deletions are one identity, and a later baseline is not a prior cost', () => {
  const named = run(empty({
    products: [{ ...product('p1', 4), name: 'Current name' }],
    movements: [movement('m1', 'p1', 'purchase', 4, 0, 4, before)],
    audits: [audit('a1', 'p1', 'product_created', '2025-01-02T00:00:00.000Z', { name: 'Historical name', quantity: 0 })],
  }));
  assert.equal(named.rows[0].identity.name, 'Historical name');
  assert.equal(named.rows[0].identity.currentName, 'Current name');
  assert.equal(named.rows[0].identity.nameIsCurrentMetadata, false);

  const deleted = run(empty({
    audits: [
      audit('d1', 'gone', 'product_deleted', after, { quantity: 2, product_name: 'Removed' }),
      audit('d2', 'gone', 'product_deleted', '2026-03-01T00:00:00.000Z', { quantity: 2, product_name: 'Removed' }),
      audit('d3', 'other', 'product_deleted', after, { quantity: 1, product_name: 'Other' }),
    ],
  }));
  assert.deepEqual(deleted.rows.map((row) => row.productId), ['gone', 'other']);
  assert.equal(deleted.summary.distinctHistoricalProductIdentities, 2);

  const baseline = run(empty({
    products: [product('p1', 4)],
    movements: [movement('m1', 'p1', 'purchase', 4, 0, 4, before)],
    costEvents: [{ id: 'base', businessId, productId: 'p1', previousCost: '5', newCost: '99', recordedAt: after, evidenceKind: 'migration_baseline', source: 'migration_baseline' }],
  }));
  assert.equal(baseline.rows[0].costClass, 'unknown');
  assert.equal(baseline.rows[0].recordedUnitCostExVat, null);

  const prior = run(empty({
    products: [{ ...product('p1', 4), cost: '99' }],
    movements: [movement('m1', 'p1', 'purchase', 4, 0, 4, before)],
    audits: [audit('a1', 'p1', 'product_updated', after, { old_values: { cost: '12.50', quantity: 4 }, new_values: { cost: '99', quantity: 4 } })],
  }));
  assert.equal(prior.rows[0].recordedUnitCostExVat, '12.5');
  assert.equal(prior.rows[0].costClass, 'reconstructed');
  assert.equal(prior.rows[0].quantityClass, 'reconstructed');
  assert.equal(prior.rows[0].inventoryValueExVat, '50');
});

test('saved quantities on both sides of the cutoff agree, and a disagreeing pair conflicts', () => {
  const matched = run(empty({
    products: [product('p1', 6)],
    movements: [
      movement('m1', 'p1', 'sale', -2, null, null, '2025-12-28T10:00:00.000Z'),
      movement('m2', 'p1', 'sale', -1, null, null, after),
    ],
    audits: [
      audit('a1', 'p1', 'product_updated', '2025-12-28T09:00:00.000Z', { old_values: { quantity: 9 }, new_values: { quantity: 7 } }),
      audit('a2', 'p1', 'product_updated', after, { old_values: { quantity: 7 }, new_values: { quantity: 6 } }),
    ],
    costEvents: [cost('c1', 'p1', '4', before)],
  }));
  assert.equal(matched.rows[0].quantity, '7');
  assert.equal(matched.rows[0].reconstructionMethod, 'audit_anchor');
  assert.equal(matched.rows[0].quantityOutcome, 'supported_positive');
  assert.equal(matched.rows[0].inventoryValueExVat, '28');
  assert.equal(matched.rows[0].evidence.some((item) => item.role === 'persisted_quantity_anchor'), true);

  const conflict = run(empty({
    products: [product('p1', 6)],
    audits: [
      audit('a1', 'p1', 'product_updated', before, { old_values: { quantity: 9 }, new_values: { quantity: 7 } }),
      audit('a2', 'p1', 'product_updated', after, { old_values: { quantity: 4 }, new_values: { quantity: 6 } }),
    ],
  }));
  assert.equal(conflict.rows[0].quantityOutcome, 'conflicting');
  assert.equal(conflict.rows[0].quantity, null);
  assert.equal(conflict.rows[0].reconstructionMethod, 'unresolved');
});

test('a direct edit and a failed ledger insert keep the saved quantity, and an independent movement timestamp is not counted twice', () => {
  const edited = run(empty({
    products: [product('p1', 8)],
    audits: [
      audit('a1', 'p1', 'product_updated', before, { old_values: { quantity: 5 }, new_values: { quantity: 8 } }),
      audit('a2', 'p1', 'product_updated', after, { old_values: { quantity: 8 }, new_values: { quantity: 8 } }),
    ],
  }));
  assert.equal(edited.rows[0].quantity, '8');
  assert.equal(edited.rows[0].reconstructionMethod, 'direct_edit');
  assert.match(edited.rows[0].explanation, /direct edit/);

  const lateLedger = run(empty({
    products: [product('p1', 8)],
    movements: [movement('m1', 'p1', 'add', 3, null, null, '2025-12-20T10:00:05.000Z')],
    audits: [audit('a1', 'p1', 'product_updated', before, { old_values: { quantity: 5 }, new_values: { quantity: 8 } })],
  }));
  assert.equal(lateLedger.rows[0].quantity, '8');
  assert.equal(lateLedger.rows[0].reconstructionMethod, 'audit_anchor');
  assert.notEqual(lateLedger.rows[0].quantity, '11');
});

test('one ledger echo is the same save, and two later movements stay unresolved', () => {
  const echo = run(empty({
    products: [product('p1', 8)],
    movements: [movement('m1', 'p1', 'add', 3, null, null, '2025-12-20T10:00:05.000Z')],
    audits: [audit('a1', 'p1', 'product_updated', before, { old_values: { quantity: 5 }, new_values: { quantity: 8 } })],
  }));
  assert.equal(echo.rows[0].quantity, '8');
  assert.equal(echo.rows[0].reconstructionMethod, 'audit_anchor');

  const ambiguous = run(empty({
    products: [product('p1', 8)],
    movements: [
      movement('m1', 'p1', 'add', 3, null, null, '2025-12-20T10:00:05.000Z'),
      movement('m2', 'p1', 'remove', -3, null, null, '2025-12-21T10:00:00.000Z'),
    ],
    audits: [audit('a1', 'p1', 'product_updated', before, { old_values: { quantity: 5 }, new_values: { quantity: 8 } })],
  }));
  assert.equal(ambiguous.rows[0].quantityOutcome, 'unknown');
  assert.equal(ambiguous.rows[0].reconstructionMethod, 'unresolved');
  assert.match(ambiguous.rows[0].explanation, /ledger echo/);
});

test('creation without a movement is the opening quantity, and the first post-cutoff old quantity stands alone only when nothing is recorded in between', () => {
  const opened = run(empty({
    products: [product('p1', 4)],
    audits: [audit('a1', 'p1', 'product_created', '2025-06-01T00:00:00.000Z', { quantity: 4, name: 'Opened' })],
  }));
  assert.equal(opened.rows[0].quantity, '4');
  assert.equal(opened.rows[0].reconstructionMethod, 'audit_anchor');

  const postOnly = run(empty({
    products: [product('p1', 2)],
    audits: [audit('a1', 'p1', 'product_updated', after, { old_values: { quantity: 6 }, new_values: { quantity: 2 } })],
    movements: [movement('m1', 'p1', 'sale', -4, null, null, '2026-02-01T10:00:05.000Z')],
  }));
  assert.equal(postOnly.rows[0].quantity, '6');
  assert.equal(postOnly.rows[0].reconstructionMethod, 'audit_anchor');

  const blocked = run(empty({
    products: [product('p1', 2)],
    audits: [audit('a1', 'p1', 'product_updated', after, { old_values: { quantity: 6 }, new_values: { quantity: 2 } })],
    movements: [movement('m1', 'p1', 'sale', -4, null, null, '2026-01-15T00:00:00.000Z')],
  }));
  assert.equal(blocked.rows[0].quantityOutcome, 'unknown');
  assert.match(blocked.rows[0].explanation, /between the cutoff/);
});

test('an explicit null cost stays null when a later audit records a number, and a stored zero stays zero', () => {
  const nulled = run(empty({
    products: [{ ...product('p1', 3), cost: '40' }],
    audits: [
      audit('a1', 'p1', 'product_updated', before, { old_values: { quantity: 3, cost: null }, new_values: { quantity: 3, cost: null } }),
      audit('a2', 'p1', 'product_updated', after, { old_values: { quantity: 3, cost: null }, new_values: { quantity: 3, cost: '40' } }),
      audit('a3', 'p1', 'product_updated', '2026-03-01T00:00:00.000Z', { old_values: { quantity: 3, cost: '40' }, new_values: { quantity: 3, cost: '40' } }),
    ],
  }));
  assert.equal(nulled.rows[0].quantity, '3');
  assert.equal(nulled.rows[0].costClass, 'unknown');
  assert.equal(nulled.rows[0].recordedUnitCostExVat, null);
  assert.equal(nulled.rows[0].valuationOutcome, 'quantity_known_cost_unresolved');

  const zero = run(empty({
    products: [product('p1', 2)],
    audits: [audit('a1', 'p1', 'product_updated', before, { old_values: { quantity: 2, cost: '0' }, new_values: { quantity: 2, cost: '0' } })],
  }));
  assert.equal(zero.rows[0].recordedUnitCostExVat, '0');
  assert.equal(zero.rows[0].warnings.includes('recorded_zero_cost'), true);
  assert.equal(zero.rows[0].valuationOutcome, 'supported_zero');
});

test('quantity, valuation, and method classifications are exclusive and sum to the population', () => {
  const report = run(empty({
    products: [product('p1', 4), { ...product('p2', 0), cost: null }, { ...product('p3', 1), cost: null }],
    movements: [movement('m1', 'p1', 'purchase', 4, 0, 4, before)],
    costEvents: [cost('c1', 'p1', '10.123456', before)],
  }));
  const quantityTotal = Object.values(report.summary.quantityClassification).reduce((sum, count) => sum + count, 0);
  const methodTotal = Object.values(report.summary.reconstructionMethods).reduce((sum, count) => sum + count, 0);
  const valueTotal = Object.values(report.summary.valuationClassification).reduce((sum, count) => sum + count, 0);
  assert.equal(quantityTotal, report.rows.length);
  assert.equal(methodTotal, report.rows.length);
  assert.equal(valueTotal, report.rows.length);
  assert.equal(report.rows[0].inventoryValueExVat, '40.493824');
  assert.equal(report.summary.valuation, 'partial');
  assert.equal(report.limitations.some((item) => item.startsWith('Physical inventory count unavailable')), true);
  assert.equal(report.limitations.some((item) => item.startsWith('Backdated movement detection unavailable')), true);
  assert.equal(report.limitations.some((item) => item.startsWith('Partial valuation')), true);
  assert.equal(report.limitations.includes('none'), false);
});

test('a deleted identity keeps its saved quantity, and another business cannot read it', () => {
  const deleted = run(empty({
    audits: [audit('d1', 'gone', 'product_deleted', after, { quantity: 3, product_name: 'Removed' })],
    costEvents: [cost('c1', 'gone', '2', before)],
  }));
  assert.equal(deleted.rows[0].quantity, '3');
  assert.equal(deleted.rows[0].reconstructionMethod, 'audit_anchor');
  assert.equal(deleted.rows[0].inventoryValueExVat, '6');
  assert.throws(() => run(empty({ products: [{ ...product('p9', 1), businessId: otherBusiness }] })), (error: unknown) => error instanceof ReconstructionRejected && error.message === 'cross_business_snapshot');
});

test('decimal quantities of money stay exact', () => {
  const report = run(empty({
    products: [product('p1', 3)],
    movements: [movement('m1', 'p1', 'purchase', 3, 0, 3, before)],
    costEvents: [cost('c1', 'p1', '10.123456', before)],
  }));
  assert.equal(report.rows[0].inventoryValueExVat, '30.370368');
  assert.equal(report.summary.knownSubtotalExVat, '30.370368');
});

test('the loader is business-scoped and read-only, and the engine is not tied to one business', () => {
  assertSnapshotQueriesAreReadOnly();
  assert.match(RECONSTRUCTION_SNAPSHOT_QUERIES.movements, /timestamp/);
  assert.match(RECONSTRUCTION_SNAPSHOT_QUERIES.purchaseReceiptLines, /actual_unit_cost/);
  const source = readFileSync(new URL('./historicalInventoryReconstruction.ts', import.meta.url), 'utf8');
  assert.equal(source.includes('0ed7a81d-cd0b-45fe-9ed7-6961412a7f5f'), false);
  assert.equal(source.includes('1696'), false);
  assert.equal(source.includes('66223'), false);
});

function product(id: string, quantity: number) {
  return { id, businessId, name: id, barcode: null, quantity, cost: '99', createdAt: '2025-01-01T00:00:00.000Z', archivedAt: null };
}

function movement(id: string, productId: string, actionType: string, quantityChanged: number, quantityBefore: number | null, quantityAfter: number | null, occurredAt: string) {
  return {
    id, businessId, productId, actionType, quantityChanged, quantityBefore, quantityAfter, occurredAt,
    recordedAt: null, reversesActionId: null, purchaseUnitIls: null, costSnapshotIls: null,
  };
}

function audit(id: string, productId: string, actionType: string, occurredAt: string, details: Record<string, unknown>) {
  return { id, businessId, productId, actionType, occurredAt, recordedAt: occurredAt, details };
}

function cost(id: string, productId: string, newCost: string | null, recordedAt: string) {
  return { id, businessId, productId, previousCost: null, newCost, recordedAt, evidenceKind: 'observed_change', source: 'test' };
}
