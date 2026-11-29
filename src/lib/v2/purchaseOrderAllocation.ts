import type { OrderLineInput, OrderStatus } from './purchaseOrder.ts';

const amountOf = (lines: Array<{ quantity: number; unitCost: number | null }>): number | null => {
  if (lines.some((line) => line.quantity > 0 && (line.unitCost === null || !Number.isFinite(line.unitCost) || line.unitCost < 0))) return null;
  return lines.reduce((sum, line) => sum + line.quantity * (line.unitCost ?? 0), 0);
};

/**
 * A purchase order header has one supplier.
 * A line keeps the supplier selected for that line.
 * Different suppliers become different orders. The header supplier never replaces a line supplier.
 */

export interface SupplierGroup<T> {
  supplierId: string;
  lines: T[];
}

export function assignedSupplier(lineSupplier: string | null | undefined, headerSupplier: string | null): string | null {
  if (lineSupplier) return lineSupplier;
  return headerSupplier;
}

export function groupBySupplier<T extends { supplierId?: string | null }>(
  lines: T[],
  headerSupplier: string | null,
): SupplierGroup<T>[] {
  const groups = new Map<string, T[]>();
  for (const line of lines) {
    const supplierId = assignedSupplier(line.supplierId, headerSupplier);
    if (!supplierId) continue;
    const bucket = groups.get(supplierId) ?? [];
    bucket.push(line);
    groups.set(supplierId, bucket);
  }
  return [...groups.entries()].map(([supplierId, grouped]) => ({ supplierId, lines: grouped }));
}

export function linesMissingSupplier<T extends { supplierId?: string | null }>(lines: T[], headerSupplier: string | null): number {
  return lines.filter((line) => !assignedSupplier(line.supplierId, headerSupplier)).length;
}

export interface EditableLine extends OrderLineInput {
  lineId: string | null;
  receivedQty: number;
}

export interface EditPlan {
  split: boolean;
  groups: SupplierGroup<EditableLine>[];
  outstandingUnits: number;
  amount: number | null;
}

export function planOrderEdit(input: {
  status: OrderStatus;
  orderSupplierId: string;
  lines: EditableLine[];
}): { ok: true; plan: EditPlan } | { ok: false; reason: string } {
  if (input.status === 'completed' || input.status === 'cancelled') {
    return { ok: false, reason: 'הזמנה שהושלמה או שבוטלה אינה נפתחת לעריכה.' };
  }
  if (input.lines.length === 0) return { ok: false, reason: 'אין שורות.' };
  const receivedKept = new Map<string, EditableLine>();
  for (const line of input.lines) {
    if (!Number.isInteger(line.quantity) || line.quantity <= 0) return { ok: false, reason: 'הכמות חייבת להיות מספר שלם וחיובי.' };
    if (line.receivedQty > 0 && line.quantity < line.receivedQty) {
      return { ok: false, reason: 'אי אפשר להקטין כמות מוזמנת מתחת לכמות שכבר נקלטה.' };
    }
    if (!line.supplierId) return { ok: false, reason: 'לשורה אין ספק.' };
    if (line.receivedQty > 0) {
      if (line.supplierId !== input.orderSupplierId) {
        return { ok: false, reason: 'אי אפשר להעביר קליטה היסטורית לספק אחר.' };
      }
      if (line.lineId) receivedKept.set(line.lineId, line);
    }
  }
  const groups = groupBySupplier(input.lines, input.orderSupplierId);
  if (groups.length === 0) return { ok: false, reason: 'לשורה אין ספק.' };
  const outstandingUnits = input.lines.reduce((sum, line) => sum + Math.max(0, line.quantity - line.receivedQty), 0);
  return {
    ok: true,
    plan: {
      split: groups.length > 1,
      groups,
      outstandingUnits,
      amount: amountOf(input.lines),
    },
  };
}

export function preservedReceiptCost(receivedQty: number, historicalCost: number | null, editedCost: number | null): number | null {
  if (receivedQty > 0) return historicalCost;
  return editedCost;
}

export function incomingStillCoversReservations(input: {
  physical: number;
  reserved: number;
  incomingAfter: number;
}): boolean {
  if (input.reserved <= 0) return true;
  return input.physical + input.incomingAfter >= input.reserved;
}

export function deletionBlock(input: {
  status: OrderStatus;
  receivedUnits: number;
  receipts: number;
  movements: number;
  financialLinks: number;
  reservationCovered: boolean;
}): string | null {
  if (input.status !== 'draft' && input.status !== 'awaiting_receipt') {
    return 'אפשר למחוק רק טיוטה או הזמנה שטרם נקלטה. הזמנה עם היסטוריה נשארת וניתן לבטל אותה.';
  }
  if (input.receivedUnits > 0 || input.receipts > 0) return 'ההזמנה כוללת קליטות מלאי ולכן אינה נמחקת.';
  if (input.movements > 0) return 'להזמנה יש תנועות מלאי ולכן אינה נמחקת.';
  if (input.financialLinks > 0) return 'להזמנה יש תלות כספית ולכן אינה נמחקת.';
  if (!input.reservationCovered) return 'מחיקה תקטין מלאי נכנס ששמור להקצאה. ההזמנה לא נמחקה וההקצאות לא שוחררו.';
  return null;
}

export interface AllocatedLine {
  id: string;
  productId: string | null;
  brand: string;
  model: string;
  sizeLabel: string;
  quantity: number;
  receivedQty: number;
  unitCost: number | null;
  supplierId: string;
}

export interface AllocatedOrder {
  id: string;
  businessId: string;
  number: string | null;
  status: OrderStatus;
  version: number;
  supplierId: string;
  idempotencyKey: string;
  lastRequestKey: string | null;
  splitFromOrderId: string | null;
  splitFromOrderNumber: string | null;
  notes: string | null;
  expectedOn: string | null;
  lines: AllocatedLine[];
}

export interface OrderAudit {
  action: 'batch' | 'revise' | 'split' | 'cancel' | 'delete';
  actorUserId: string;
  reason: string;
  orderId: string;
  orderNumber: string | null;
  idempotencyKey: string;
  snapshot: unknown;
}

export interface AllocationWorld {
  orders: AllocatedOrder[];
  audits: OrderAudit[];
  stock: Record<string, number>;
  reservations: Record<string, number>;
  receipts: Record<string, number>;
  movements: Record<string, number>;
  financialLinks: Record<string, number>;
  nextNumber: number;
  memberBusinessIds: string[];
  billingWritable: boolean;
  callerUserId: string | null;
  supplierIds: string[];
}

export interface BatchLine extends OrderLineInput {
  supplierId: string;
}

export interface BatchRequest {
  businessId: string;
  idempotencyKey: string;
  confirm: boolean;
  actorUserId: string;
  orderedOn: string;
  expectedOn: string | null;
  notes: string | null;
  lines: BatchLine[];
}

export type AllocationResult =
  | { ok: true; orders: AllocatedOrder[]; replayed: boolean; world: AllocationWorld }
  | { ok: false; reason: string; world: AllocationWorld };

const denied = (world: AllocationWorld): AllocationResult => ({ ok: false, reason: 'denied', world });

const allowed = (world: AllocationWorld, businessId: string): boolean =>
  world.callerUserId !== null && world.memberBusinessIds.includes(businessId) && world.billingWritable;

const childKey = (batchKey: string, supplierId: string) => `${batchKey}:${supplierId}`;

const clone = (world: AllocationWorld): AllocationWorld => ({
  ...world,
  orders: world.orders.map((order) => ({ ...order, lines: order.lines.map((line) => ({ ...line })) })),
  audits: [...world.audits],
  stock: { ...world.stock },
  reservations: { ...world.reservations },
  receipts: { ...world.receipts },
  movements: { ...world.movements },
  financialLinks: { ...world.financialLinks },
});

const numberFor = (world: AllocationWorld, confirm: boolean): string | null => {
  if (!confirm) return null;
  const number = `PO-${world.nextNumber}`;
  world.nextNumber += 1;
  return number;
};

export function applyPurchaseOrderBatch(world: AllocationWorld, request: BatchRequest): AllocationResult {
  const next = clone(world);
  if (!allowed(next, request.businessId)) return denied(world);
  const groups = groupBySupplier(request.lines, null);
  if (groups.length === 0 || linesMissingSupplier(request.lines, null) > 0) {
    return { ok: false, reason: 'invalid', world };
  }
  if (groups.some((group) => !next.supplierIds.includes(group.supplierId))) {
    return { ok: false, reason: 'invalid', world };
  }
  const keys = groups.map((group) => childKey(request.idempotencyKey, group.supplierId));
  const existing = keys.map((key) => next.orders.find((order) => order.businessId === request.businessId && order.idempotencyKey === key) ?? null);
  if (existing.every((order) => order)) {
    return { ok: true, orders: existing as AllocatedOrder[], replayed: true, world };
  }
  if (existing.some((order) => order)) return { ok: false, reason: 'conflict', world };
  const created = groups.map((group) => {
    const id = `order-${next.orders.length + 1}-${group.supplierId}`;
    const order: AllocatedOrder = {
      id,
      businessId: request.businessId,
      number: numberFor(next, request.confirm),
      status: request.confirm ? 'awaiting_receipt' : 'draft',
      version: 1,
      supplierId: group.supplierId,
      idempotencyKey: childKey(request.idempotencyKey, group.supplierId),
      lastRequestKey: request.idempotencyKey,
      splitFromOrderId: null,
      splitFromOrderNumber: null,
      notes: request.notes,
      expectedOn: request.expectedOn,
      lines: group.lines.map((line, index) => ({
        id: `${id}:${index}`,
        productId: line.productId,
        brand: line.brand,
        model: line.model,
        sizeLabel: line.sizeLabel,
        quantity: line.quantity,
        receivedQty: 0,
        unitCost: line.unitCost,
        supplierId: group.supplierId,
      })),
    };
    next.orders.push(order);
    next.audits.push({
      action: 'batch', actorUserId: request.actorUserId, reason: '', orderId: id,
      orderNumber: order.number, idempotencyKey: request.idempotencyKey, snapshot: { supplierId: group.supplierId, lines: order.lines },
    });
    return order;
  });
  return { ok: true, orders: created, replayed: false, world: next };
}

export interface ReviseRequest {
  businessId: string;
  orderId: string;
  expectedVersion: number;
  idempotencyKey: string;
  actorUserId: string;
  reason: string;
  expectedOn: string | null;
  notes: string | null;
  lines: EditableLine[];
}

const productIncoming = (orders: AllocatedOrder[], productId: string, skipOrderId?: string): number =>
  orders.reduce((sum, order) => {
    if (order.id === skipOrderId) return sum;
    if (order.status !== 'awaiting_receipt' && order.status !== 'partially_received') return sum;
    return sum + order.lines.reduce((lineSum, line) => lineSum + (line.productId === productId ? Math.max(0, line.quantity - line.receivedQty) : 0), 0);
  }, 0);

const covers = (world: AllocationWorld, productId: string, incomingAfter: number): boolean => incomingStillCoversReservations({
  physical: world.stock[productId] ?? 0,
  reserved: world.reservations[productId] ?? 0,
  incomingAfter,
});

/** A draft is not incoming. Block only a reduction that leaves reserved stock uncovered. */
const weakensReservedIncoming = (world: AllocationWorld, productId: string, incomingBefore: number, incomingAfter: number): boolean =>
  !covers(world, productId, incomingAfter) && incomingAfter < incomingBefore;

export function applyPurchaseOrderRevision(world: AllocationWorld, request: ReviseRequest): AllocationResult {
  const next = clone(world);
  if (!allowed(next, request.businessId)) return denied(world);
  if (!request.reason.trim()) return { ok: false, reason: 'reason required', world };
  const current = next.orders.find((order) => order.id === request.orderId && order.businessId === request.businessId);
  if (!current) return { ok: false, reason: 'missing', world };
  if (current.lastRequestKey === request.idempotencyKey) return { ok: true, orders: [current], replayed: true, world };
  if (current.version !== request.expectedVersion) return { ok: false, reason: 'conflict', world };
  const plan = planOrderEdit({ status: current.status, orderSupplierId: current.supplierId, lines: request.lines });
  if (plan.ok === false) return { ok: false, reason: plan.reason, world };
  for (const line of current.lines) {
    if (line.receivedQty <= 0) continue;
    const edited = request.lines.find((row) => row.lineId === line.id);
    if (!edited) return { ok: false, reason: 'received line cannot move', world };
    if (edited.unitCost !== line.unitCost) return { ok: false, reason: 'received cost is fixed', world };
    if (edited.receivedQty !== line.receivedQty) return { ok: false, reason: 'conflict', world };
  }
  const incomingStatus = current.status === 'awaiting_receipt' || current.status === 'partially_received';
  const productIds = new Set<string>();
  for (const line of current.lines) if (line.productId) productIds.add(line.productId);
  for (const line of request.lines) if (line.productId) productIds.add(line.productId);
  for (const productId of productIds) {
    const afterLines = incomingStatus
      ? request.lines.filter((line) => line.productId === productId).reduce((sum, line) => sum + Math.max(0, line.quantity - line.receivedQty), 0)
      : 0;
    const incomingBefore = productIncoming(next.orders, productId);
    const incomingAfter = productIncoming(next.orders, productId, current.id) + afterLines;
    if (weakensReservedIncoming(next, productId, incomingBefore, incomingAfter)) return { ok: false, reason: 'reservation would be invalidated', world };
  }
  const sourceStatus = current.status;
  const historicalCost = new Map(current.lines.map((line) => [line.id, line.unitCost]));
  const kept = plan.plan.groups.find((group) => group.supplierId === current.supplierId) ?? null;
  const moved = plan.plan.split ? plan.plan.groups.filter((group) => group.supplierId !== current.supplierId) : [];
  const single = plan.plan.groups.length === 1 ? plan.plan.groups[0] : null;
  if (current.lines.some((line) => line.receivedQty > 0) && single && single.supplierId !== current.supplierId) {
    return { ok: false, reason: 'received line cannot move', world };
  }
  if (current.lines.some((line) => line.receivedQty > 0) && !single && !kept) {
    return { ok: false, reason: 'received line cannot move', world };
  }
  const stockBefore = { ...next.stock };
  const staying = single ?? kept;
  if (!staying) {
    current.status = 'cancelled';
    current.lines = [];
  } else {
    current.supplierId = staying.supplierId;
    current.lines = staying.lines.map((line, index) => ({
      id: line.lineId ?? `${current.id}:new:${index}`,
      productId: line.productId,
      brand: line.brand,
      model: line.model,
      sizeLabel: line.sizeLabel,
      quantity: line.quantity,
      receivedQty: line.receivedQty,
      unitCost: preservedReceiptCost(line.receivedQty, line.lineId ? historicalCost.get(line.lineId) ?? line.unitCost : line.unitCost, line.unitCost),
      supplierId: staying.supplierId,
    }));
    if (sourceStatus !== 'draft') {
      const anyReceived = current.lines.some((line) => line.receivedQty > 0);
      const stillOpen = current.lines.some((line) => line.receivedQty < line.quantity);
      if (anyReceived && !stillOpen) current.status = 'completed';
      else if (anyReceived) current.status = 'partially_received';
      else current.status = 'awaiting_receipt';
    }
  }
  current.version += 1;
  current.lastRequestKey = request.idempotencyKey;
  current.notes = request.notes;
  current.expectedOn = request.expectedOn;
  const created: AllocatedOrder[] = [];
  for (const group of moved) {
    const id = `order-${next.orders.length + 1}-${group.supplierId}`;
    const order: AllocatedOrder = {
      id,
      businessId: request.businessId,
      number: numberFor(next, sourceStatus !== 'draft'),
      status: sourceStatus === 'draft' ? 'draft' : 'awaiting_receipt',
      version: 1,
      supplierId: group.supplierId,
      idempotencyKey: childKey(request.idempotencyKey, group.supplierId),
      lastRequestKey: request.idempotencyKey,
      splitFromOrderId: current.id,
      splitFromOrderNumber: current.number,
      notes: request.notes,
      expectedOn: request.expectedOn,
      lines: group.lines.map((line, index) => ({
        id: `${id}:${index}`,
        productId: line.productId,
        brand: line.brand,
        model: line.model,
        sizeLabel: line.sizeLabel,
        quantity: line.quantity,
        receivedQty: 0,
        unitCost: line.unitCost,
        supplierId: group.supplierId,
      })),
    };
    next.orders.push(order);
    created.push(order);
  }
  next.audits.push({
    action: created.length > 0 ? 'split' : 'revise',
    actorUserId: request.actorUserId,
    reason: request.reason.trim(),
    orderId: current.id,
    orderNumber: current.number,
    idempotencyKey: request.idempotencyKey,
    snapshot: { resulting: created.map((order) => order.id), lines: current.lines },
  });
  if (JSON.stringify(stockBefore) !== JSON.stringify(next.stock)) return { ok: false, reason: 'stock changed', world };
  return { ok: true, orders: [current, ...created], replayed: false, world: next };
}

export function applyPurchaseOrderCancellation(world: AllocationWorld, request: {
  businessId: string;
  orderId: string;
  expectedVersion: number;
  idempotencyKey: string;
  actorUserId: string;
  reason: string;
}): AllocationResult {
  const next = clone(world);
  if (!allowed(next, request.businessId)) return denied(world);
  if (!request.reason.trim()) return { ok: false, reason: 'reason required', world };
  const current = next.orders.find((order) => order.id === request.orderId && order.businessId === request.businessId);
  if (!current) return { ok: false, reason: 'missing', world };
  if (current.lastRequestKey === request.idempotencyKey) return { ok: true, orders: [current], replayed: true, world };
  if (current.status === 'completed') return { ok: false, reason: 'order cannot be edited', world };
  if (current.version !== request.expectedVersion) return { ok: false, reason: 'conflict', world };
  for (const line of current.lines) {
    if (!line.productId) continue;
    const incomingBefore = productIncoming(next.orders, line.productId);
    const incomingAfter = productIncoming(next.orders, line.productId, current.id);
    if (weakensReservedIncoming(next, line.productId, incomingBefore, incomingAfter)) return { ok: false, reason: 'reservation would be invalidated', world };
  }
  const stockBefore = { ...next.stock };
  current.status = 'cancelled';
  current.version += 1;
  current.lastRequestKey = request.idempotencyKey;
  next.audits.push({
    action: 'cancel', actorUserId: request.actorUserId, reason: request.reason.trim(),
    orderId: current.id, orderNumber: current.number, idempotencyKey: request.idempotencyKey,
    snapshot: { lines: current.lines, supplierId: current.supplierId },
  });
  if (JSON.stringify(stockBefore) !== JSON.stringify(next.stock)) return { ok: false, reason: 'stock changed', world };
  return { ok: true, orders: [current], replayed: false, world: next };
}

export function applyPurchaseOrderDeletion(world: AllocationWorld, request: {
  businessId: string;
  orderId: string;
  expectedVersion: number;
  idempotencyKey: string;
  actorUserId: string;
  reason: string;
}): AllocationResult {
  const next = clone(world);
  if (!allowed(next, request.businessId)) return denied(world);
  if (!request.reason.trim()) return { ok: false, reason: 'reason required', world };
  if (next.audits.some((audit) => audit.idempotencyKey === request.idempotencyKey && audit.action === 'delete')) {
    return { ok: true, orders: [], replayed: true, world };
  }
  const current = next.orders.find((order) => order.id === request.orderId && order.businessId === request.businessId);
  if (!current) return { ok: false, reason: 'missing', world };
  if (current.version !== request.expectedVersion) return { ok: false, reason: 'conflict', world };
  const receivedUnits = current.lines.reduce((sum, line) => sum + line.receivedQty, 0);
  const reservationCovered = current.lines.every((line) => {
    if (!line.productId) return true;
    const incomingBefore = productIncoming(next.orders, line.productId);
    const incomingAfter = productIncoming(next.orders, line.productId, current.id);
    return !weakensReservedIncoming(next, line.productId, incomingBefore, incomingAfter);
  });
  const block = deletionBlock({
    status: current.status,
    receivedUnits,
    receipts: next.receipts[current.id] ?? 0,
    movements: next.movements[current.id] ?? 0,
    financialLinks: next.financialLinks[current.id] ?? 0,
    reservationCovered,
  });
  if (block) return { ok: false, reason: block, world };
  next.audits.push({
    action: 'delete', actorUserId: request.actorUserId, reason: request.reason.trim(),
    orderId: current.id, orderNumber: current.number, idempotencyKey: request.idempotencyKey,
    snapshot: { supplierId: current.supplierId, lines: current.lines, notes: current.notes, expectedOn: current.expectedOn },
  });
  next.orders = next.orders.filter((order) => order.id !== current.id);
  return { ok: true, orders: [], replayed: false, world: next };
}
