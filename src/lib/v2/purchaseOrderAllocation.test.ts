import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  applyPurchaseOrderBatch, applyPurchaseOrderCancellation, applyPurchaseOrderDeletion, applyPurchaseOrderRevision,
  assignedSupplier, deletionBlock, groupBySupplier, incomingStillCoversReservations, planOrderEdit, preservedReceiptCost,
  type AllocationWorld, type BatchLine, type EditableLine,
} from './purchaseOrderAllocation.ts';

const alliance = 'alliance';
const autolux = 'autolux';
const line = (patch: Partial<BatchLine> & Pick<BatchLine, 'supplierId' | 'model' | 'quantity'>): BatchLine => ({
  key: patch.model, productId: patch.productId ?? patch.model, brand: patch.brand ?? patch.model, model: patch.model,
  sizeLabel: '205/65R15', loadIndex: '91', speedRating: 'V', unitCost: 100, supplierSku: null, ...patch,
});

assert.equal(assignedSupplier(autolux, alliance), autolux);
assert.equal(assignedSupplier(null, alliance), alliance);
const po4 = [
  line({ model: 'Cooper 265/70R17', supplierId: alliance, quantity: 1, sizeLabel: '265/70R17' }),
  line({ model: 'Falken 195/65R15 91V', supplierId: autolux, quantity: 50, sizeLabel: '195/65R15' }),
  line({ model: 'RoadX 205/65R15', supplierId: alliance, quantity: 12 }),
];
const collapsed = groupBySupplier(po4.map((row) => ({ ...row, supplierId: null })), alliance);
assert.equal(collapsed.length, 1);
assert.equal(collapsed[0].supplierId, alliance);
assert.equal(collapsed[0].lines.length, 3);
const grouped = groupBySupplier(po4, alliance);
assert.equal(grouped.length, 2);
assert.deepEqual(grouped.find((group) => group.supplierId === alliance)?.lines.map((row) => row.model), ['Cooper 265/70R17', 'RoadX 205/65R15']);
assert.equal(grouped.find((group) => group.supplierId === autolux)?.lines[0].quantity, 50);

const world = (): AllocationWorld => ({
  orders: [], audits: [], stock: { Cooper: 4, Falken: 0, RoadX: 2 }, reservations: {}, receipts: {}, movements: {},
  financialLinks: {}, nextNumber: 4, memberBusinessIds: ['b'], billingWritable: true, callerUserId: 'owner',
  supplierIds: [alliance, autolux],
});

const created = applyPurchaseOrderBatch(world(), {
  businessId: 'b', idempotencyKey: 'batch-1', confirm: true, actorUserId: 'owner', orderedOn: '2026-11-29',
  expectedOn: '2026-12-01', notes: 'הערה', lines: po4,
});
assert.equal(created.ok, true);
if (!created.ok) throw new Error('batch');
assert.equal(created.replayed, false);
assert.equal(created.orders.length, 2);
assert.equal(created.orders[0].number, 'PO-4');
assert.equal(created.orders[1].number, 'PO-5');
assert.equal(created.orders.find((order) => order.supplierId === alliance)?.lines.length, 2);
assert.equal(created.orders.find((order) => order.supplierId === autolux)?.lines[0].model, 'Falken 195/65R15 91V');
assert.equal(created.world.stock.Cooper, 4);
const retry = applyPurchaseOrderBatch(created.world, {
  businessId: 'b', idempotencyKey: 'batch-1', confirm: true, actorUserId: 'owner', orderedOn: '2026-11-29',
  expectedOn: null, notes: 'שונה', lines: po4,
});
assert.equal(retry.ok && retry.replayed, true);
assert.equal(retry.ok && retry.world.orders.length, 2);
assert.equal(retry.ok && retry.orders[0].notes, 'הערה');

assert.equal(created.world.audits[0]?.actorUserId, 'owner');
const closedBilling = applyPurchaseOrderBatch({ ...world(), billingWritable: false }, {
  businessId: 'b', idempotencyKey: 'x', confirm: true, actorUserId: 'owner', orderedOn: '2026-11-29',
  expectedOn: null, notes: null, lines: po4,
});
assert.equal(closedBilling.ok, false);
assert.equal(closedBilling.world.orders.length, 0);
const outsider = applyPurchaseOrderBatch({ ...world(), callerUserId: 'stranger', memberBusinessIds: ['other'] }, {
  businessId: 'b', idempotencyKey: 'x', confirm: true, actorUserId: 'stranger', orderedOn: '2026-11-29',
  expectedOn: null, notes: null, lines: [po4[0]],
});
assert.equal(outsider.ok, false);
assert.equal(outsider.world.orders.length, 0);

const single = applyPurchaseOrderBatch(world(), {
  businessId: 'b', idempotencyKey: 'one', confirm: true, actorUserId: 'owner', orderedOn: '2026-11-29',
  expectedOn: '2026-12-02', notes: null, lines: [po4[0]],
});
assert.equal(single.ok && single.orders.length, 1);
assert.equal(single.ok && single.orders[0].supplierId, alliance);
assert.equal(single.ok && single.orders[0].lines[0].quantity, 1);

const editable = (patch: Partial<EditableLine> = {}): EditableLine => ({
  ...po4[0], lineId: 'l1', receivedQty: 0, supplierId: alliance, ...patch,
});
const unreceived = planOrderEdit({
  status: 'awaiting_receipt', orderSupplierId: alliance,
  lines: [editable({ quantity: 3, unitCost: 80 }), editable({ key: '2', lineId: 'l2', model: 'Falken', supplierId: autolux, quantity: 4, unitCost: 90 })],
});
assert.equal(unreceived.ok && unreceived.plan.split, true);
assert.equal(unreceived.ok && unreceived.plan.groups.length, 2);
assert.equal(unreceived.ok && unreceived.plan.amount, 600);

const base = single.ok ? single.world : world();
const order = base.orders[0];
const revised = applyPurchaseOrderRevision(base, {
  businessId: 'b', orderId: order.id, expectedVersion: 1, idempotencyKey: 'edit-1', actorUserId: 'owner', reason: 'תיקון כמות',
  expectedOn: '2026-12-03', notes: 'עודכן',
  lines: [{ ...editable({ lineId: order.lines[0].id, quantity: 3, unitCost: 80 }) }],
});
assert.equal(revised.ok, true);
if (!revised.ok) throw new Error('revise');
assert.equal(revised.orders[0].lines[0].quantity, 3);
assert.equal(revised.orders[0].lines[0].unitCost, 80);
assert.equal(revised.world.stock.Cooper, 4);
assert.equal(revised.world.audits.at(-1)?.actorUserId, 'owner');
assert.equal(revised.world.audits.at(-1)?.reason, 'תיקון כמות');
const editRetry = applyPurchaseOrderRevision(revised.world, {
  businessId: 'b', orderId: order.id, expectedVersion: 1, idempotencyKey: 'edit-1', actorUserId: 'owner', reason: 'תיקון כמות',
  expectedOn: null, notes: null, lines: [{ ...editable({ lineId: order.lines[0].id, quantity: 9 }) }],
});
assert.equal(editRetry.ok && editRetry.replayed, true);
assert.equal(editRetry.ok && editRetry.world.orders[0].lines[0].quantity, 3);

const split = applyPurchaseOrderRevision(revised.world, {
  businessId: 'b', orderId: order.id, expectedVersion: 2, idempotencyKey: 'split-1', actorUserId: 'owner', reason: 'פיצול ספק',
  expectedOn: '2026-12-03', notes: 'עודכן',
  lines: [
    { ...editable({ lineId: order.lines[0].id, quantity: 3, unitCost: 80 }) },
    { ...editable({ key: 'falken', lineId: null, model: 'Falken', productId: 'Falken', supplierId: autolux, quantity: 50, unitCost: 70 }) },
  ],
});
assert.equal(split.ok, true);
if (!split.ok) throw new Error('split');
assert.equal(split.orders.length, 2);
assert.equal(split.orders[1].splitFromOrderId, order.id);
assert.equal(split.orders[1].supplierId, autolux);
assert.equal(split.orders[0].lines.length, 1);
assert.equal(split.world.stock.Falken, 0);

const receivedWorld = split.world;
const receivedOrder = receivedWorld.orders[0];
receivedOrder.lines[0].receivedQty = 1;
receivedOrder.status = 'partially_received';
receivedWorld.receipts[receivedOrder.id] = 1;
const partial = applyPurchaseOrderRevision(receivedWorld, {
  businessId: 'b', orderId: receivedOrder.id, expectedVersion: receivedOrder.version, idempotencyKey: 'partial-1',
  actorUserId: 'owner', reason: 'יתרה', expectedOn: null, notes: null,
  lines: [{ ...editable({ lineId: receivedOrder.lines[0].id, quantity: 4, unitCost: 80, receivedQty: 1 }) }],
});
assert.equal(partial.ok, true);
if (!partial.ok) throw new Error('partial');
assert.equal(partial.orders[0].lines[0].receivedQty, 1);
assert.equal(partial.orders[0].lines[0].unitCost, 80);
assert.equal(partial.orders[0].status, 'partially_received');
assert.equal(preservedReceiptCost(1, 80, 10), 80);
const below = applyPurchaseOrderRevision(partial.world, {
  businessId: 'b', orderId: receivedOrder.id, expectedVersion: partial.orders[0].version, idempotencyKey: 'below',
  actorUserId: 'owner', reason: 'יתרה', expectedOn: null, notes: null,
  lines: [{ ...editable({ lineId: receivedOrder.lines[0].id, quantity: 0, receivedQty: 1 }) }],
});
assert.equal(below.ok, false);
const moveReceipt = applyPurchaseOrderRevision(partial.world, {
  businessId: 'b', orderId: receivedOrder.id, expectedVersion: partial.orders[0].version, idempotencyKey: 'move',
  actorUserId: 'owner', reason: 'העברה', expectedOn: null, notes: null,
  lines: [{ ...editable({ lineId: receivedOrder.lines[0].id, supplierId: autolux, quantity: 4, unitCost: 80, receivedQty: 1 }) }],
});
assert.equal(moveReceipt.ok, false);
const costChange = applyPurchaseOrderRevision(partial.world, {
  businessId: 'b', orderId: receivedOrder.id, expectedVersion: partial.orders[0].version, idempotencyKey: 'cost',
  actorUserId: 'owner', reason: 'עלות', expectedOn: null, notes: null,
  lines: [{ ...editable({ lineId: receivedOrder.lines[0].id, quantity: 4, unitCost: 10, receivedQty: 1 }) }],
});
assert.equal(costChange.ok, false);
assert.equal(partial.world.stock.Cooper, 4);

const reserved = partial.world;
const reservedProduct = receivedOrder.lines[0].productId ?? '';
reserved.reservations[reservedProduct] = 6;
reserved.stock[reservedProduct] = 4;
const blockedReserve = applyPurchaseOrderRevision(reserved, {
  businessId: 'b', orderId: receivedOrder.id, expectedVersion: partial.orders[0].version, idempotencyKey: 'reserve',
  actorUserId: 'owner', reason: 'הקטנה', expectedOn: null, notes: null,
  lines: [{ ...editable({ lineId: receivedOrder.lines[0].id, quantity: 1, unitCost: 80, receivedQty: 1 }) }],
});
assert.equal(blockedReserve.ok, false);
assert.equal(incomingStillCoversReservations({ physical: 4, reserved: 6, incomingAfter: 0 }), false);
assert.equal(blockedReserve.world.orders.find((row) => row.id === receivedOrder.id)?.lines[0].quantity, 4);

const covering = applyPurchaseOrderBatch(world(), {
  businessId: 'b', idempotencyKey: 'cover', confirm: true, actorUserId: 'owner', orderedOn: '2026-11-29',
  expectedOn: null, notes: null,
  lines: [
    line({ model: 'Cover', supplierId: alliance, quantity: 10, productId: 'cover-product' }),
    line({ model: 'Other', supplierId: alliance, quantity: 1, productId: 'other-product' }),
  ],
});
if (!covering.ok) throw new Error('cover');
covering.world.reservations['cover-product'] = 6;
covering.world.stock['cover-product'] = 0;
const droppedCover = applyPurchaseOrderRevision(covering.world, {
  businessId: 'b', orderId: covering.orders[0].id, expectedVersion: 1, idempotencyKey: 'drop-cover',
  actorUserId: 'owner', reason: 'הסרת מוצר', expectedOn: null, notes: null,
  lines: [{ ...editable({ lineId: covering.orders[0].lines[1].id, model: 'Other', productId: 'other-product', quantity: 1 }) }],
});
assert.equal(droppedCover.ok, false);
assert.equal(droppedCover.world.orders[0].lines.find((row) => row.productId === 'cover-product')?.quantity, 10);
const blockedCoverDelete = applyPurchaseOrderDeletion(covering.world, {
  businessId: 'b', orderId: covering.orders[0].id, expectedVersion: 1, idempotencyKey: 'del-cover',
  actorUserId: 'owner', reason: 'מחיקה',
});
assert.equal(blockedCoverDelete.ok, false);
assert.equal(blockedCoverDelete.world.orders.some((order) => order.id === covering.orders[0].id), true);

const shared = applyPurchaseOrderBatch(world(), {
  businessId: 'b', idempotencyKey: 'shared', confirm: true, actorUserId: 'owner', orderedOn: '2026-11-29',
  expectedOn: null, notes: null,
  lines: [
    line({ model: 'Half A', supplierId: alliance, quantity: 3, productId: 'same-product' }),
    line({ model: 'Half B', supplierId: alliance, quantity: 3, productId: 'same-product' }),
  ],
});
if (!shared.ok) throw new Error('shared');
shared.world.reservations['same-product'] = 6;
shared.world.stock['same-product'] = 0;
const keptTogether = applyPurchaseOrderRevision(shared.world, {
  businessId: 'b', orderId: shared.orders[0].id, expectedVersion: 1, idempotencyKey: 'keep-shared',
  actorUserId: 'owner', reason: 'שמירת כיסוי', expectedOn: null, notes: null,
  lines: shared.orders[0].lines.map((row) => editable({ lineId: row.id, model: row.model, productId: 'same-product', quantity: 3 })),
});
assert.equal(keptTogether.ok, true);

const draftOnly = applyPurchaseOrderBatch(world(), {
  businessId: 'b', idempotencyKey: 'draft-cover', confirm: false, actorUserId: 'owner', orderedOn: '2026-11-29',
  expectedOn: null, notes: null, lines: [line({ model: 'Draft', supplierId: alliance, quantity: 10, productId: 'draft-product' })],
});
if (!draftOnly.ok) throw new Error('draft');
draftOnly.world.reservations['draft-product'] = 6;
draftOnly.world.stock['draft-product'] = 0;
const draftEdit = applyPurchaseOrderRevision(draftOnly.world, {
  businessId: 'b', orderId: draftOnly.orders[0].id, expectedVersion: 1, idempotencyKey: 'draft-edit',
  actorUserId: 'owner', reason: 'טיוטה', expectedOn: null, notes: null,
  lines: [{ ...editable({ lineId: draftOnly.orders[0].lines[0].id, model: 'Draft', productId: 'draft-product', quantity: 1 }) }],
});
assert.equal(draftEdit.ok, true);
if (!draftEdit.ok) throw new Error('draft edit');
assert.equal(draftEdit.orders[0].status, 'draft');
assert.equal(draftEdit.orders[0].lines[0].quantity, 1);

const open = applyPurchaseOrderBatch(world(), {
  businessId: 'b', idempotencyKey: 'del', confirm: true, actorUserId: 'owner', orderedOn: '2026-11-29',
  expectedOn: null, notes: null, lines: [po4[2]],
});
if (!open.ok) throw new Error('open');
const removed = applyPurchaseOrderDeletion(open.world, {
  businessId: 'b', orderId: open.orders[0].id, expectedVersion: 1, idempotencyKey: 'del-1', actorUserId: 'owner', reason: 'טעות',
});
assert.equal(removed.ok, true);
if (!removed.ok) throw new Error('delete');
assert.equal(removed.world.orders.length, 0);
assert.equal(removed.world.audits.at(-1)?.action, 'delete');
assert.equal(removed.world.stock.RoadX, 2);
const deleteRetry = applyPurchaseOrderDeletion(removed.world, {
  businessId: 'b', orderId: open.orders[0].id, expectedVersion: 1, idempotencyKey: 'del-1', actorUserId: 'owner', reason: 'טעות',
});
assert.equal(deleteRetry.ok && deleteRetry.replayed, true);
const blockedDelete = applyPurchaseOrderDeletion(partial.world, {
  businessId: 'b', orderId: receivedOrder.id, expectedVersion: partial.orders[0].version, idempotencyKey: 'del-received',
  actorUserId: 'owner', reason: 'מחיקה',
});
assert.equal(blockedDelete.ok, false);
assert.equal(blockedDelete.world.orders.some((order) => order.id === receivedOrder.id), true);
assert.equal(deletionBlock({ status: 'partially_received', receivedUnits: 1, receipts: 1, movements: 0, financialLinks: 0, reservationCovered: true }) !== null, true);

const cancelled = applyPurchaseOrderCancellation(revised.world, {
  businessId: 'b', orderId: order.id, expectedVersion: revised.orders[0].version, idempotencyKey: 'cancel-1',
  actorUserId: 'owner', reason: 'הספק ביטל',
});
assert.equal(cancelled.ok && cancelled.orders[0].status, 'cancelled');
assert.equal(cancelled.ok && cancelled.world.stock.Cooper, 4);
assert.equal(cancelled.ok && cancelled.world.audits.at(-1)?.action, 'cancel');

const sql = readFileSync(new URL('../../../docs/v2/purchase-order-allocation.UNAPPLIED.sql', import.meta.url), 'utf8').replace(/\r\n/g, '\n');
assert.equal(sql.includes('UPDATE public.products'), false);
assert.equal(sql.includes('INSERT INTO public.inventory_actions'), false);
assert.equal(sql.includes('DELETE FROM public.purchase_receipts'), false);
assert.equal(sql.includes('quantity below received'), true);
assert.equal(sql.includes('received cost is fixed'), true);
assert.equal(sql.includes('received line cannot move'), true);
assert.equal(sql.includes('reservation would be invalidated'), true);
assert.equal(sql.includes('reservation infrastructure is incomplete'), true);
assert.equal(sql.includes('EXECUTE \'SELECT coalesce(sum(remaining_quantity), 0)::int FROM public.inventory_reservations'), true);
const preflight = readFileSync(new URL('../../../docs/v2/purchase-order-allocation-preflight.READONLY.sql', import.meta.url), 'utf8');
const verify = readFileSync(new URL('../../../docs/v2/purchase-order-allocation-verify.READONLY.sql', import.meta.url), 'utf8');
assert.equal(preflight.includes('FROM public.inventory_reservations'), false);
assert.equal(preflight.includes('FROM public.inventory_reservation_operations'), false);
assert.equal(verify.includes('FROM public.inventory_reservations'), false);
assert.equal(verify.includes('FROM public.inventory_reservation_operations'), false);
assert.equal(sql.includes('order has receipts'), true);
assert.equal(sql.includes('order has goods receipts'), true);
assert.equal(sql.includes('DELETE FROM public.goods_receipts'), false);
assert.equal(sql.includes('DROP CONSTRAINT'), false);
assert.equal(sql.includes('order has inventory movements'), true);
assert.equal(sql.includes('split_from_order_id'), true);
assert.equal(sql.includes('purchase_order_audit'), true);
assert.equal(sql.includes("RAISE EXCEPTION 'access denied'"), true);
assert.equal(sql.includes('GRANT INSERT'), false);
assert.equal(sql.includes('GRANT UPDATE'), false);
assert.equal(sql.includes('GRANT DELETE'), false);
