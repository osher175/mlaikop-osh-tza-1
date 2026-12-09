// HI.2 book reconstruction. This module does not write business data and does not
// call the database. Callers pass one consistent snapshot and an authorized actor.
// A reconstructed quantity is a book figure. It is not a physical inventory count.

export const RECONSTRUCTION_VERSION = 'hi2.4';
const TIME_ZONE = 'Asia/Jerusalem';
const SCALE = 6n;
const SCALE_BASE = 10n ** SCALE;

export type EvidenceClass = 'verified' | 'reconstructed' | 'estimated' | 'unknown' | 'conflicting';

export class ReconstructionRejected extends Error {
  constructor(readonly code: string) {
    super(code);
    this.name = 'ReconstructionRejected';
  }
}

export type ReconstructionActor = {
  userId: string;
  businessId: string;
  owner: boolean;
  approvedMember: boolean;
  revokedMember: boolean;
  analyticsAccess: boolean;
};

export type ReconstructionRequest = {
  businessId: string;
  businessDate: string;
  reconstructedAt: string;
};

export type ProductEvidence = {
  id: string;
  businessId: string;
  name: string | null;
  barcode: string | null;
  quantity: number | null;
  cost: string | number | null;
  createdAt: string | null;
  archivedAt: string | null;
};

export type MovementEvidence = {
  id: string;
  businessId: string;
  productId: string;
  actionType: string;
  quantityChanged: number | string;
  quantityBefore: number | string | null;
  quantityAfter: number | string | null;
  occurredAt: string | null;
  recordedAt: string | null;
  reversesActionId: string | null;
  purchaseUnitIls: string | number | null;
  costSnapshotIls: string | number | null;
};

export type AuditEvidence = {
  id: string;
  businessId: string;
  productId: string;
  actionType: string;
  occurredAt: string | null;
  recordedAt: string | null;
  details: Record<string, unknown> | null;
};

export type CostEventEvidence = {
  id: string;
  businessId: string;
  productId: string;
  previousCost: string | number | null;
  newCost: string | number | null;
  recordedAt: string | null;
  evidenceKind: 'migration_baseline' | 'observed_change' | string;
  source: string;
};

export type LinkedDocument = {
  id: string;
  businessId: string;
  productId: string;
  inventoryActionId: string | null;
  quantity: number | string | null;
  unitCostIls: string | number | null;
  occurredAt: string | null;
};

export type LotEvidence = {
  id: string;
  businessId: string;
  productId: string;
  remainingQuantity: number | string | null;
  unitCostIls: string | number | null;
};

export type CountEvidence = {
  id: string;
  businessId: string;
  productId: string;
  countedAt: string | null;
  quantity: number | string | null;
};

export type EvidenceSnapshot = {
  businessId: string;
  products: ProductEvidence[];
  movements: MovementEvidence[];
  audits: AuditEvidence[];
  costEvents: CostEventEvidence[];
  saleLines?: LinkedDocument[];
  purchaseReceiptLines?: LinkedDocument[];
  importReceiptLines?: LinkedDocument[];
  lots?: LotEvidence[];
  counts?: CountEvidence[];
  limitations?: string[];
};

export type EvidenceReference = {
  source: string;
  id: string;
  role: string;
};

export type QuantityOutcome =
  | 'supported_positive'
  | 'supported_zero'
  | 'supported_negative'
  | 'estimated'
  | 'conflicting'
  | 'unknown';

export type ReconstructionMethod =
  | 'movement_reconstruction'
  | 'audit_anchor'
  | 'direct_edit'
  | 'unresolved';

export type ValuationOutcome =
  | 'supported_nonzero'
  | 'supported_zero'
  | 'quantity_known_cost_unresolved'
  | 'cost_known_quantity_unresolved'
  | 'both_unresolved'
  | 'estimated';

export type ReconstructedProduct = {
  productId: string;
  identity: {
    historicalName: string | null;
    historicalBarcode: string | null;
    currentName: string | null;
    currentBarcode: string | null;
    name: string | null;
    barcode: string | null;
    nameIsCurrentMetadata: boolean;
    recoveredFrom: string;
  };
  existedAtCutoff: boolean;
  archivedAtSnapshot: boolean;
  quantity: string | null;
  quantityClass: EvidenceClass;
  quantityOutcome: QuantityOutcome;
  reconstructionMethod: ReconstructionMethod;
  recordedUnitCostExVat: string | null;
  costClass: EvidenceClass;
  inventoryValueExVat: string | null;
  valueClass: 'supported' | 'estimated' | 'unvalued';
  valuationOutcome: ValuationOutcome;
  physicalCount: 'absent' | 'agrees' | 'conflicts' | 'only_count';
  explanation: string;
  evidence: EvidenceReference[];
  warnings: string[];
};

export type ExcludedProduct = {
  productId: string;
  reason: 'created_after_cutoff' | 'deleted_before_cutoff';
  explanation: string;
  evidence: EvidenceReference[];
};

export type ReconstructionReport = {
  version: typeof RECONSTRUCTION_VERSION;
  kind: 'book_reconstruction';
  businessId: string;
  businessDate: string;
  timeZone: typeof TIME_ZONE;
  exclusiveCutoffUtc: string;
  reconstructedAt: string;
  method: {
    quantity: string;
    cost: string;
    valuation: string;
  };
  rows: ReconstructedProduct[];
  excluded: ExcludedProduct[];
  limitations: string[];
  summary: {
    identifiedHistoricalProducts: number;
    supportedQuantities: number;
    unknownQuantities: number;
    supportedCosts: number;
    unknownCosts: number;
    conflictingProducts: number;
    knownSubtotalExVat: string;
    knownSubtotalIsComplete: boolean;
    estimatedSubtotalExVat: string | null;
    unvaluedProducts: number;
    excludedProducts: number;
    distinctHistoricalProductIdentities: number;
    positiveSupportedQuantities: number;
    zeroSupportedQuantities: number;
    negativeOrConflictingQuantities: number;
    knownPositiveQuantityWithoutSupportedCost: string;
    unresolvedIdentities: number;
    quantityCoverage: { numerator: number; denominator: number; percent: string | null };
    valuationCoverage: { numerator: number; denominator: number; percent: string | null };
    valuation: 'complete' | 'partial' | 'empty';
    quantityClassification: Record<QuantityOutcome, number>;
    reconstructionMethods: Record<ReconstructionMethod, number>;
    valuationClassification: Record<ValuationOutcome, number>;
    supportedPositiveUnits: string;
  };
  warnings: string[];
};

type Qty = bigint | null;
type Money = bigint | null;

type Change = {
  id: string;
  source: 'movement' | 'audit';
  at: string;
  recordedAt: string | null;
  delta: bigint;
  before: Qty;
  after: Qty;
  actionType: string;
  reversesActionId: string | null;
  backdated: boolean;
};

type Observation = {
  at: string;
  qty: bigint;
  changeId: string | null;
  source: string;
  id: string;
};

const METHOD = {
  quantity: 'A product audit quantity is the quantity stored on the product row. The last integer quantity saved before the cutoff is the cutoff quantity when it equals the first integer old quantity at or after the cutoff. Movements between those saved states are not applied again. When no later quantity audit exists, that saved quantity is used when it equals the current quantity and every later movement is absent or is the single ledger echo of that save. When no integer quantity was saved before the cutoff, the first integer old quantity at or after the cutoff is used when no movement is timestamped between the cutoff and that audit. A quantity-changing audit with no equal movement is a direct edit. A product with no quantity audit keeps the movement reconstruction. An unmatched movement does not invalidate a supported saved quantity. Saved states that disagree, or a movement that cannot be attributed, stay unresolved. Stored movement signs are kept. Two movement walks reuse one ledger, so their agreement is reconstructed consistency. Verified requires an independent stored count.',
  cost: 'The recorded unit cost is the latest product-audit cost or product_cost_events new_cost before the cutoff. If none exists, the prior cost on the earliest post-cutoff recorded change can be used, except a migration baseline, which is never applied before its own timestamp. An explicit null is the cost that was stored, not an omitted field and not zero. A later numeric cost is not carried backward across that null. A missing cost key is not a cost observation and does not clear an earlier cost. Zero stays zero. Purchase prices, sale snapshots, lot costs, and the current product cost are not substitutes. Two records of the same cost are not independent corroboration.',
  valuation: 'Value is quantity times recorded unit cost when both are supported. A supported quantity of zero has value zero without a unit cost. Estimated value is separate. Unknown and conflicting rows are unvalued. The known subtotal is complete only when every historical product is valued.',
};

export function authorizeReconstruction(actor: ReconstructionActor, businessId: string): void {
  if (!actor.userId) throw new ReconstructionRejected('not_authenticated');
  if (actor.businessId !== businessId) throw new ReconstructionRejected('cross_business');
  if (actor.revokedMember) throw new ReconstructionRejected('revoked_membership');
  if (!actor.owner && !actor.approvedMember) throw new ReconstructionRejected('not_a_member');
  if (!actor.analyticsAccess) throw new ReconstructionRejected('analytics_required');
}

export function exclusiveCutoffUtc(businessDate: string): string {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(businessDate)) throw new ReconstructionRejected('invalid_business_date');
  const [year, month, day] = businessDate.split('-').map(Number);
  const probe = new Date(Date.UTC(year, month - 1, day));
  if (probe.getUTCFullYear() !== year || probe.getUTCMonth() !== month - 1 || probe.getUTCDate() !== day) {
    throw new ReconstructionRejected('invalid_business_date');
  }
  const next = new Date(Date.UTC(year, month - 1, day + 1));
  return zonedMidnightUtc(next.getUTCFullYear(), next.getUTCMonth() + 1, next.getUTCDate(), TIME_ZONE).toISOString();
}

export function reconstructHistoricalInventory(
  actor: ReconstructionActor,
  request: ReconstructionRequest,
  snapshot: EvidenceSnapshot,
): ReconstructionReport {
  authorizeReconstruction(actor, request.businessId);
  const cutoff = exclusiveCutoffUtc(request.businessDate);
  const asOf = parseInstant(request.reconstructedAt, 'invalid_reconstruction_timestamp');
  if (new Date(cutoff).getTime() > asOf.getTime()) throw new ReconstructionRejected('future_business_date');
  if (snapshot.businessId !== request.businessId) throw new ReconstructionRejected('snapshot_business_mismatch');
  assertSingleBusiness(snapshot, request.businessId);

  const context = buildContext(snapshot, cutoff, asOf.toISOString());
  const ids = new Set<string>([
    ...snapshot.products.map((product) => product.id),
    ...snapshot.movements.map((movement) => movement.productId),
    ...snapshot.audits.map((audit) => audit.productId),
    ...(snapshot.counts ?? []).map((count) => count.productId),
  ]);

  const rows: ReconstructedProduct[] = [];
  const excluded: ExcludedProduct[] = [];
  for (const productId of [...ids].sort()) {
    const outcome = reconstructOne(productId, context);
    if (outcome.kind === 'excluded') excluded.push(outcome.row);
    else rows.push(outcome.row);
  }

  const summary = { ...summarize(rows), excludedProducts: excluded.length };
  return {
    version: RECONSTRUCTION_VERSION,
    kind: 'book_reconstruction',
    businessId: request.businessId,
    businessDate: request.businessDate,
    timeZone: TIME_ZONE,
    exclusiveCutoffUtc: cutoff,
    reconstructedAt: asOf.toISOString(),
    method: METHOD,
    rows,
    excluded,
    limitations: reportLimitations(snapshot, rows, summary),
    summary,
    warnings: context.reportWarnings,
  };
}

type ProductContext = {
  cutoff: string;
  asOf: string;
  products: Map<string, ProductEvidence>;
  changes: Map<string, Change[]>;
  observations: Map<string, Observation[]>;
  costs: Map<string, CostPoint[]>;
  confirmations: Map<string, EvidenceReference[]>;
  warnings: Map<string, string[]>;
  evidence: Map<string, EvidenceReference[]>;
  saleLines: LinkedDocument[];
  receipts: LinkedDocument[];
  imports: LinkedDocument[];
  lots: LotEvidence[];
  counts: CountEvidence[];
  audits: AuditEvidence[];
  reportWarnings: string[];
  conflicts: Set<string>;
};

type CostPoint = {
  at: string;
  cost: Money;
  explicitNull: boolean;
  source: string;
  id: string;
  kind: string;
};

function buildContext(snapshot: EvidenceSnapshot, cutoff: string, asOf: string): ProductContext {
  const context: ProductContext = {
    cutoff,
    asOf,
    products: new Map(snapshot.products.map((product) => [product.id, product])),
    changes: new Map(),
    observations: new Map(),
    costs: new Map(),
    confirmations: new Map(),
    warnings: new Map(),
    evidence: new Map(),
    saleLines: snapshot.saleLines ?? [],
    receipts: snapshot.purchaseReceiptLines ?? [],
    imports: snapshot.importReceiptLines ?? [],
    lots: snapshot.lots ?? [],
    counts: snapshot.counts ?? [],
    audits: snapshot.audits,
    reportWarnings: [],
    conflicts: new Set(),
  };

  const movementsById = new Map(snapshot.movements.map((movement) => [movement.id, movement]));
  for (const movement of snapshot.movements) {
    const parsed = parseMovement(movement, cutoff);
    if (parsed.ok === false) {
      mark(context, movement.productId, parsed.warning, { source: 'inventory_actions', id: movement.id, role: parsed.warning });
      context.conflicts.add(movement.productId);
      continue;
    }
    pushChange(context, movement.productId, parsed.change);
    addRef(context, movement.productId, { source: 'inventory_actions', id: movement.id, role: 'movement' });
    if (movement.purchaseUnitIls !== null && movement.purchaseUnitIls !== undefined) {
      addRef(context, movement.productId, { source: 'inventory_actions', id: movement.id, role: 'acquisition_cost_not_recorded_cost' });
    }
    if (movement.costSnapshotIls !== null && movement.costSnapshotIls !== undefined) {
      addRef(context, movement.productId, { source: 'inventory_actions', id: movement.id, role: 'sale_cost_snapshot_not_recorded_cost' });
    }
    if (movement.occurredAt && movement.occurredAt > asOf) {
      mark(context, movement.productId, 'movement_after_snapshot', { source: 'inventory_actions', id: movement.id, role: 'movement_after_snapshot' });
      context.conflicts.add(movement.productId);
    }
  }

  for (const audit of snapshot.audits) {
    const parsed = parseAudit(audit);
    if (!parsed) {
      mark(context, audit.productId, 'audit_timestamp_missing', { source: 'audit_logs', id: audit.id, role: 'unordered_audit' });
      context.conflicts.add(audit.productId);
      continue;
    }
    addRef(context, audit.productId, { source: 'audit_logs', id: audit.id, role: parsed.actionType });
    const linked = parsed.movementId ? movementsById.get(parsed.movementId) : undefined;
    if (parsed.movementId && linked && linked.productId === audit.productId) {
      const movementDelta = integerOrNull(linked.quantityChanged);
      if (parsed.before !== null && parsed.after !== null && movementDelta !== null && parsed.after - parsed.before !== movementDelta) {
        mark(context, audit.productId, 'linked_audit_disagrees', { source: 'audit_logs', id: audit.id, role: 'conflicting_confirmation' });
        context.conflicts.add(audit.productId);
      } else {
        addRef(context, audit.productId, { source: 'audit_logs', id: audit.id, role: 'same_change_as_movement' });
      }
    } else if (parsed.movementId && !linked) {
      mark(context, audit.productId, 'audit_cites_missing_movement', { source: 'audit_logs', id: audit.id, role: 'missing_movement' });
      context.conflicts.add(audit.productId);
    } else if (parsed.kind === 'change' && parsed.before !== null && parsed.after !== null && parsed.after !== parsed.before) {
      const hasMovement = (context.changes.get(audit.productId) ?? []).some((change) => change.source === 'movement');
      if (hasMovement) {
        addRef(context, audit.productId, { source: 'audit_logs', id: audit.id, role: 'persisted_quantity_state' });
      } else {
        pushChange(context, audit.productId, {
          id: audit.id,
          source: 'audit',
          at: parsed.at,
          recordedAt: parsed.recordedAt,
          delta: parsed.after - parsed.before,
          before: parsed.before,
          after: parsed.after,
          actionType: parsed.actionType,
          reversesActionId: null,
          backdated: Boolean(parsed.recordedAt && parsed.at < cutoff && parsed.recordedAt >= cutoff),
        });
        addRef(context, audit.productId, { source: 'audit_logs', id: audit.id, role: 'direct_quantity_edit' });
      }
    }
    if (parsed.after !== null && parsed.kind !== 'change') {
      pushObservation(context, audit.productId, { at: parsed.at, qty: parsed.after, changeId: null, source: 'audit_logs', id: audit.id });
    }
    if (parsed.kind === 'change' && parsed.after !== null) {
      const stored = (context.changes.get(audit.productId) ?? []).some((change) => change.id === audit.id);
      if (stored) pushObservation(context, audit.productId, { at: parsed.at, qty: parsed.after, changeId: audit.id, source: 'audit_logs', id: audit.id });
    }
    if (parsed.costAfter !== 'absent' && parsed.at < cutoff) {
      pushCost(context, audit.productId, {
        at: parsed.at,
        cost: parsed.costAfter === 'null' ? null : parsed.costAfter,
        explicitNull: parsed.costAfter === 'null',
        source: 'audit_logs',
        id: audit.id,
        kind: 'audit_recorded_cost',
      });
    }
    if (parsed.costBefore !== 'absent' && parsed.at >= cutoff) {
      pushCost(context, audit.productId, {
        at: parsed.at,
        cost: parsed.costBefore === 'null' ? null : parsed.costBefore,
        explicitNull: parsed.costBefore === 'null',
        source: 'audit_logs',
        id: audit.id,
        kind: 'prior_on_later_change',
      });
      addRef(context, audit.productId, { source: 'audit_logs', id: audit.id, role: 'prior_cost_on_later_change' });
    }
  }

  for (const [productId, changes] of context.changes) {
    for (const item of changes) {
      if (item.after !== null) {
        pushObservation(context, productId, {
          at: item.at,
          qty: item.after,
          changeId: item.id,
          source: item.source === 'movement' ? 'inventory_actions' : 'audit_logs',
          id: item.id,
        });
      }
    }
  }

  for (const event of snapshot.costEvents) {
    if (!event.recordedAt) {
      mark(context, event.productId, 'cost_event_timestamp_missing', { source: 'product_cost_events', id: event.id, role: 'unordered_cost' });
      context.conflicts.add(event.productId);
      continue;
    }
    if (event.recordedAt >= cutoff) {
      addRef(context, event.productId, {
        source: 'product_cost_events',
        id: event.id,
        role: event.evidenceKind === 'migration_baseline' ? 'baseline_after_cutoff_ignored' : 'cost_event_after_cutoff_ignored',
      });
      if (event.evidenceKind !== 'migration_baseline') {
        pushCost(context, event.productId, {
          at: event.recordedAt,
          cost: event.previousCost === null ? null : parseMoney(event.previousCost),
          explicitNull: event.previousCost === null,
          source: 'product_cost_events',
          id: event.id,
          kind: 'prior_on_later_change',
        });
      }
      continue;
    }
    const cost = event.newCost === null ? null : parseMoney(event.newCost);
    pushCost(context, event.productId, {
      at: event.recordedAt,
      cost,
      explicitNull: event.newCost === null,
      source: 'product_cost_events',
      id: event.id,
      kind: event.evidenceKind,
    });
    addRef(context, event.productId, { source: 'product_cost_events', id: event.id, role: event.evidenceKind });
  }

  noteUnlinked(context, context.saleLines, 'sale_lines', 'sale_without_movement');
  noteAcquisition(context, context.receipts, 'purchase_receipt_lines');
  noteUnlinked(context, context.imports, 'import_receipt_items', 'import_receipt_without_movement');
  for (const lot of context.lots) {
    mark(context, lot.productId, 'current_lot_balance_not_used', { source: 'inventory_lots', id: lot.id, role: 'current_lot_not_historical' });
  }
  for (const count of context.counts) {
    const qty = count.quantity === null ? null : integerOrNull(count.quantity);
    if (!count.countedAt || qty === null) {
      mark(context, count.productId, 'count_not_usable', { source: 'inventory_counts', id: count.id, role: 'unusable_count' });
      continue;
    }
    if (count.countedAt < cutoff) {
      pushObservation(context, count.productId, { at: count.countedAt, qty, changeId: null, source: 'inventory_counts', id: count.id });
      addRef(context, count.productId, { source: 'inventory_counts', id: count.id, role: 'physical_count_record' });
    }
  }
  return context;
}

function reconstructOne(productId: string, context: ProductContext): { kind: 'row'; row: ReconstructedProduct } | { kind: 'excluded'; row: ExcludedProduct } {
  const product = context.products.get(productId) ?? null;
  const audits = context.audits.filter((audit) => audit.productId === productId);
  const createAudit = audits.find((audit) => audit.actionType === 'product_created');
  const deleteAudit = [...audits].reverse().find((audit) => audit.actionType === 'product_deleted') ?? audits.find((audit) => audit.actionType === 'product_deleted');
  const preCutoff = (context.changes.get(productId) ?? []).some((change) => change.at < context.cutoff)
    || (context.observations.get(productId) ?? []).some((item) => item.at < context.cutoff);
  const createMarks = [product?.createdAt, createAudit?.occurredAt].filter((value): value is string => Boolean(value));
  if (createMarks.length > 0 && createMarks.every((value) => value >= context.cutoff) && !preCutoff) {
    return { kind: 'excluded', row: {
      productId,
      reason: 'created_after_cutoff',
      explanation: 'Every creation timestamp is at or after the cutoff, and no earlier quantity evidence exists.',
      evidence: refs(context, productId),
    } };
  }
  const deleteAt = deleteAudit?.occurredAt ?? null;
  if (!product && deleteAt && deleteAt < context.cutoff && !evidenceAfter(context, productId, deleteAt)) {
    return { kind: 'excluded', row: {
      productId,
      reason: 'deleted_before_cutoff',
      explanation: 'The product was deleted before the cutoff and no later evidence shows it existed at the cutoff.',
      evidence: refs(context, productId),
    } };
  }

  const warnings = [...(context.warnings.get(productId) ?? [])];
  const identity = identityOf(product, audits, context.cutoff);
  const creationKnown = createMarks.length > 0 || Boolean(preCutoff);
  if (product && !creationKnown) warnings.push('creation_time_unknown');
  let quantity = creationKnown || !product
    ? quantityOf(productId, product, deleteAt, context, warnings)
    : { quantity: null, quantityClass: 'unknown' as EvidenceClass, explanation: 'The product row has no creation time and no evidence before the cutoff.' };
  const cost = costOf(productId, product, context, warnings);
  let quantityClass = quantity.quantityClass;
  const hardBlock = context.conflicts.has(productId) || unlinkedAffects(context, productId);
  if (context.conflicts.has(productId) && quantityClass !== 'conflicting') quantityClass = 'unknown';
  if (unlinkedAffects(context, productId)) {
    warnings.push('missing_movement_blocks_quantity');
    if (quantityClass !== 'conflicting') quantityClass = 'unknown';
  }
  let reconstructionMethod: ReconstructionMethod = quantityClass === 'unknown' || quantityClass === 'conflicting' || quantity.quantity === null
    ? 'unresolved'
    : 'movement_reconstruction';
  if (!hardBlock) {
    const anchor = persistedStateQuantity(productId, product, audits, context);
    const movementFirm = quantity.quantity !== null && (quantityClass === 'reconstructed' || quantityClass === 'verified');
    if (anchor.status === 'supported') {
      const anchored = formatScaled(anchor.quantity, 0n);
      if (movementFirm && quantity.quantity !== anchored) {
        quantity = { quantity: null, quantityClass: 'conflicting', explanation: 'The saved product quantity and the movement reconstruction disagree.' };
        quantityClass = 'conflicting';
        reconstructionMethod = 'unresolved';
      } else {
        quantity = { quantity: anchored, quantityClass: 'reconstructed', explanation: anchor.explanation };
        quantityClass = 'reconstructed';
        reconstructionMethod = anchor.method;
        if (anchor.chainBreak) warnings.push('later_audit_chain_discontinuous');
        for (const reference of anchor.evidence) addRef(context, productId, reference);
      }
    } else if (anchor.status === 'conflicting') {
      quantity = { quantity: null, quantityClass: 'conflicting', explanation: anchor.explanation };
      quantityClass = 'conflicting';
      reconstructionMethod = 'unresolved';
      for (const reference of anchor.evidence) addRef(context, productId, reference);
    } else if (anchor.status === 'unresolved') {
      quantity = { quantity: null, quantityClass: 'unknown', explanation: anchor.explanation };
      quantityClass = 'unknown';
      reconstructionMethod = 'unresolved';
      for (const reference of anchor.evidence) addRef(context, productId, reference);
    }
  }
  const reportedQuantity = quantityClass === 'unknown' || quantityClass === 'conflicting' ? null : quantity.quantity;
  const physical = physicalOf(productId, reportedQuantity, context);
  if (physical === 'agrees' && (quantityClass === 'reconstructed' || quantityClass === 'estimated')) {
    quantityClass = 'verified';
  }
  if (warnings.includes('backdated_event') && quantityClass === 'verified') quantityClass = 'reconstructed';
  if (physical === 'conflicts') {
    warnings.push('physical_count_disagrees');
    quantityClass = 'conflicting';
    reconstructionMethod = 'unresolved';
  }

  const supportedQty = quantity.quantity !== null && (quantityClass === 'verified' || quantityClass === 'reconstructed');
  const supportedCost = cost.cost !== null && (cost.costClass === 'verified' || cost.costClass === 'reconstructed');
  const estimatedQty = quantity.quantity !== null && quantityClass === 'estimated';
  let value: string | null = null;
  let valueClass: ReconstructedProduct['valueClass'] = 'unvalued';
  if (supportedQty && quantity.quantity === '0') {
    value = '0';
    valueClass = 'supported';
  } else if (supportedQty && supportedCost) {
    value = formatScaled(BigInt(quantity.quantity) * cost.scaled!);
    valueClass = 'supported';
  } else if (estimatedQty && supportedCost) {
    value = formatScaled(BigInt(quantity.quantity) * cost.scaled!);
    valueClass = 'estimated';
  }
  const reportedQuantityValue = quantityClass === 'unknown' || quantityClass === 'conflicting' ? null : quantity.quantity;
  const reportedCost = cost.costClass === 'unknown' || cost.costClass === 'conflicting' ? null : cost.cost;
  const quantityOutcome = quantityOutcomeOf(reportedQuantityValue, quantityClass);
  const valuationOutcome = valuationOutcomeOf(quantityOutcome, reportedCost, value, valueClass);

  return { kind: 'row', row: {
    productId,
    identity,
    existedAtCutoff: Boolean(preCutoff || createMarks.some((value) => value < context.cutoff)),
    archivedAtSnapshot: Boolean(product?.archivedAt),
    quantity: reportedQuantityValue,
    quantityClass,
    quantityOutcome,
    reconstructionMethod,
    recordedUnitCostExVat: reportedCost,
    costClass: cost.costClass,
    inventoryValueExVat: value,
    valueClass,
    valuationOutcome,
    physicalCount: physical,
    explanation: `${quantity.explanation} ${cost.explanation}${quantityClass === 'verified' ? ' An independent stored count matches the book quantity.' : ''} This row is book evidence, not a physical inventory count.`,
    evidence: dedupeRefs(refs(context, productId)),
    warnings: [...new Set(warnings)].sort(),
  } };
}

type PersistedObservation = {
  at: string;
  id: string;
  actionType: string;
  beforeKnown: boolean;
  afterKnown: boolean;
  before: Qty;
  after: Qty;
};

type AnchorResult =
  | { status: 'supported'; quantity: bigint; method: 'audit_anchor' | 'direct_edit'; explanation: string; chainBreak: boolean; evidence: EvidenceReference[] }
  | { status: 'conflicting' | 'unresolved'; explanation: string; evidence: EvidenceReference[] }
  | { status: 'not_applicable' };

function persistedStateQuantity(
  productId: string,
  product: ProductEvidence | null,
  audits: AuditEvidence[],
  context: ProductContext,
): AnchorResult {
  const states = audits.flatMap((audit) => persistedObservation(audit)).sort(byTime);
  if (states.length === 0) return { status: 'not_applicable' };
  const pre = states.filter((item) => item.at < context.cutoff && item.afterKnown);
  const post = states.filter((item) => item.at >= context.cutoff && item.beforeKnown);
  const preAgreement = agreedQuantity(pre, 'after', 'last');
  const postAgreement = agreedQuantity(post, 'before', 'first');
  if (preAgreement.status === 'ambiguous' || postAgreement.status === 'ambiguous') {
    return { status: 'conflicting', explanation: 'Two saved quantities at the same time disagree, so the cutoff quantity is unresolved.', evidence: [] };
  }
  const current = product && Number.isInteger(product.quantity) ? BigInt(product.quantity) : null;
  const movements = (context.changes.get(productId) ?? []).filter((change) => change.source === 'movement');
  if (preAgreement.status === 'agreed' && postAgreement.status === 'agreed') {
    if (preAgreement.value !== postAgreement.value) {
      return {
        status: 'conflicting',
        explanation: 'The last quantity saved before the cutoff does not match the first quantity saved at or after the cutoff.',
        evidence: [stateRef(preAgreement.item), stateRef(postAgreement.item)],
      };
    }
    return supportedAnchor(preAgreement.item, preAgreement.value, states, current, movements, context.cutoff, 'The last quantity saved before the cutoff matches the first quantity saved at or after the cutoff. Movements between those saved states are not applied again.');
  }
  if (preAgreement.status === 'agreed' && post.length === 0) {
    if (current === null || current !== preAgreement.value) return { status: 'not_applicable' };
    const later = movements.filter((movement) => movement.at > preAgreement.item.at);
    const echo = preAgreement.item.before === null ? null : preAgreement.value - preAgreement.item.before;
    const unambiguous = later.length === 0 || (later.length === 1 && echo !== null && later[0].delta === echo);
    if (!unambiguous) {
      return {
        status: 'unresolved',
        explanation: 'The saved quantity matches the current quantity, but later movements are not one identifiable ledger echo of that save.',
        evidence: [stateRef(preAgreement.item)],
      };
    }
    const echoText = later.length === 1
      ? ' The later movement is the ledger echo of that save and is not applied again.'
      : ' No later movement changes it.';
    return supportedAnchor(preAgreement.item, preAgreement.value, states, current, movements, context.cutoff, `The last quantity saved before the cutoff matches the current quantity.${echoText}`);
  }
  if (pre.length === 0 && postAgreement.status === 'agreed') {
    const crossing = movements.filter((movement) => movement.at >= context.cutoff && movement.at < postAgreement.item.at);
    if (crossing.length > 0) {
      return {
        status: 'unresolved',
        explanation: 'The first quantity saved after the cutoff has a movement recorded between the cutoff and that observation, so the cutoff quantity is unresolved.',
        evidence: [stateRef(postAgreement.item)],
      };
    }
    return supportedAnchor(postAgreement.item, postAgreement.value, states, current, movements, context.cutoff, 'No integer quantity was saved before the cutoff. The first quantity saved at or after the cutoff is the cutoff quantity because no movement is recorded between them.');
  }
  return { status: 'not_applicable' };
}

function supportedAnchor(
  item: PersistedObservation,
  quantity: bigint,
  states: PersistedObservation[],
  current: Qty,
  movements: Change[],
  cutoff: string,
  explanation: string,
): AnchorResult {
  const delta = item.before === null || item.after !== quantity ? null : quantity - item.before;
  const hasEqualMovement = delta !== null && movements.some((movement) => movement.delta === delta);
  const method = delta !== null && delta !== 0n && !hasEqualMovement ? 'direct_edit' : 'audit_anchor';
  const direct = method === 'direct_edit' ? ' The quantity change has no inventory movement, so it is a direct edit.' : '';
  return {
    status: 'supported',
    quantity,
    method,
    explanation: `${explanation}${direct}`,
    chainBreak: laterChainBreaks(states, cutoff, quantity, current),
    evidence: [stateRef(item), ...(method === 'direct_edit' ? [{ source: 'audit_logs', id: item.id, role: 'direct_quantity_edit' }] : [])],
  };
}

function laterChainBreaks(states: PersistedObservation[], cutoff: string, start: bigint, current: Qty): boolean {
  let running = start;
  for (const item of states.filter((state) => state.at >= cutoff)) {
    if (item.before === running && item.after === null) continue;
    if (item.before === null || item.after === null || item.before !== running) return true;
    running = item.after;
  }
  return current !== null && current !== running;
}

function agreedQuantity(items: PersistedObservation[], field: 'before' | 'after', edge: 'first' | 'last'):
  | { status: 'missing' }
  | { status: 'ambiguous' }
  | { status: 'agreed'; value: bigint; item: PersistedObservation } {
  if (items.length === 0) return { status: 'missing' };
  const edgeTime = edge === 'first' ? items[0].at : items[items.length - 1].at;
  const atTime = items.filter((item) => item.at === edgeTime && item[field] !== null);
  if (atTime.length === 0) return { status: 'missing' };
  const value = atTime[0][field] as bigint;
  if (atTime.some((item) => item[field] !== value)) return { status: 'ambiguous' };
  return { status: 'agreed', value, item: atTime[atTime.length - 1] };
}

function persistedObservation(audit: AuditEvidence): PersistedObservation[] {
  if (!audit.occurredAt) return [];
  const details = audit.details ?? {};
  const oldValues = asRecord(details.old_values);
  const newValues = asRecord(details.new_values);
  if (audit.actionType === 'product_created') {
    const opening = knownInteger(hasOwn(details, 'quantity') ? details : newValues, 'quantity');
    return opening.known ? [{ at: audit.occurredAt, id: audit.id, actionType: audit.actionType, beforeKnown: false, afterKnown: true, before: null, after: opening.value }] : [];
  }
  if (audit.actionType === 'product_deleted' || audit.actionType === 'product_archived') {
    const source = hasOwn(details, 'quantity') ? details : oldValues;
    const stored = knownInteger(source, 'quantity');
    return stored.known ? [{ at: audit.occurredAt, id: audit.id, actionType: audit.actionType, beforeKnown: true, afterKnown: false, before: stored.value, after: null }] : [];
  }
  if (audit.actionType === 'product_reactivated') {
    const stored = knownInteger(hasOwn(details, 'quantity') ? details : newValues, 'quantity');
    return stored.known ? [{ at: audit.occurredAt, id: audit.id, actionType: audit.actionType, beforeKnown: true, afterKnown: stored.value !== null, before: stored.value, after: stored.value }] : [];
  }
  const before = hasOwn(details, 'quantity_before') ? knownInteger(details, 'quantity_before') : knownInteger(oldValues, 'quantity');
  const after = hasOwn(details, 'quantity_after')
    ? knownInteger(details, 'quantity_after')
    : hasOwn(newValues, 'quantity') ? knownInteger(newValues, 'quantity') : knownInteger(details, 'quantity');
  if (!before.known && !after.known) return [];
  return [{
    at: audit.occurredAt,
    id: audit.id,
    actionType: audit.actionType,
    beforeKnown: before.known,
    afterKnown: after.known,
    before: before.known ? before.value : null,
    after: after.known ? after.value : null,
  }];
}

function knownInteger(record: Record<string, unknown> | null, key: string): { known: boolean; value: Qty } {
  if (!record || !Object.prototype.hasOwnProperty.call(record, key)) return { known: false, value: null };
  if (record[key] === null) return { known: true, value: null };
  return { known: true, value: integerOrNull(record[key] as number | string) };
}

function hasOwn(record: Record<string, unknown> | null, key: string): record is Record<string, unknown> {
  return !!record && Object.prototype.hasOwnProperty.call(record, key);
}

function stateRef(item: PersistedObservation): EvidenceReference {
  return { source: 'audit_logs', id: item.id, role: 'persisted_quantity_anchor' };
}

function quantityOutcomeOf(quantity: string | null, quantityClass: EvidenceClass): QuantityOutcome {
  if (quantityClass === 'conflicting') return 'conflicting';
  if (quantityClass === 'unknown' || quantity === null) return 'unknown';
  if (quantityClass === 'estimated') return 'estimated';
  const value = BigInt(quantity);
  if (value > 0n) return 'supported_positive';
  if (value < 0n) return 'supported_negative';
  return 'supported_zero';
}

function valuationOutcomeOf(quantityOutcome: QuantityOutcome, cost: string | null, value: string | null, valueClass: ReconstructedProduct['valueClass']): ValuationOutcome {
  if (valueClass === 'estimated') return 'estimated';
  if (valueClass === 'supported') return value !== null && value !== '0' ? 'supported_nonzero' : 'supported_zero';
  const quantitySupported = quantityOutcome === 'supported_positive' || quantityOutcome === 'supported_zero' || quantityOutcome === 'supported_negative';
  if (quantitySupported && cost === null) return 'quantity_known_cost_unresolved';
  if (!quantitySupported && cost !== null) return 'cost_known_quantity_unresolved';
  return 'both_unresolved';
}

function reportLimitations(snapshot: EvidenceSnapshot, rows: ReconstructedProduct[], summary: ReconstructionReport['summary']): string[] {
  const limitations = [...(snapshot.limitations ?? [])];
  if ((snapshot.counts ?? []).length === 0) {
    limitations.push('Physical inventory count unavailable. No independent count was supplied, so no quantity is verified.');
  }
  if (snapshot.movements.length === 0 || snapshot.movements.every((movement) => !movement.recordedAt)) {
    limitations.push('Backdated movement detection unavailable. Movement rows have no separate recording time.');
  }
  if (summary.valuation === 'partial') {
    limitations.push('Partial valuation. The known subtotal is not the complete historical inventory value.');
  }
  if (summary.valuationClassification.quantity_known_cost_unresolved > 0) {
    limitations.push('Historical cost gaps. Some supported quantities have no recorded historical cost.');
  }
  if (summary.reconstructionMethods.unresolved > 0) {
    limitations.push('Unresolved quantity attribution. Some products have a saved quantity or a movement that cannot be tied to one stock change.');
  }
  if (rows.some((row) => row.warnings.includes('later_audit_chain_discontinuous'))) {
    limitations.push('Later audit-chain discontinuities. A cutoff quantity is supported by the saved states around the cutoff, and a later audit does not continue to the current quantity.');
  }
  return limitations;
}

function quantityOf(
  productId: string,
  product: ProductEvidence | null,
  deleteAt: string | null,
  context: ProductContext,
  warnings: string[],
): { quantity: string | null; quantityClass: EvidenceClass; explanation: string } {
  const changes = [...(context.changes.get(productId) ?? [])].sort(byTime);
  for (const change of changes) {
    if (change.before !== null && change.after !== null && change.before + change.delta !== change.after) {
      return { quantity: null, quantityClass: 'conflicting', explanation: 'A stored quantity span does not equal before plus the stored signed change.' };
    }
    if (change.backdated) warnings.push('backdated_event');
    if (change.reversesActionId) {
      const original = changes.find((item) => item.id === change.reversesActionId);
      if (original && original.delta + change.delta !== 0n) warnings.push('reversal_does_not_offset');
    }
    if ((change.actionType === 'remove' || change.actionType === 'sale') && change.delta > 0n) warnings.push('stored_sign_kept');
  }
  const sameInstant = new Map<string, Change[]>();
  for (const change of changes) {
    const group = sameInstant.get(change.at) ?? [];
    group.push(change);
    sameInstant.set(change.at, group);
  }
  for (const group of sameInstant.values()) {
    if (group.length < 2) continue;
    const afters = group.map((change) => change.after).filter((value): value is bigint => value !== null);
    if (new Set(afters.map(String)).size > 1) {
      return { quantity: null, quantityClass: 'conflicting', explanation: 'Two quantity observations share a timestamp and disagree, so the order is ambiguous.' };
    }
    if (group.some((change) => change.before !== null || change.after !== null)) warnings.push('ambiguous_timestamp_order');
  }

  const backward = backwardQuantity(productId, product, deleteAt, changes, context);
  const forward = forwardQuantity(productId, changes, context);
  if (backward.conflict || forward.conflict) {
    return { quantity: null, quantityClass: 'conflicting', explanation: backward.explanation || forward.explanation };
  }
  if (backward.quantity !== null && forward.quantity !== null && backward.quantity !== forward.quantity) {
    return { quantity: null, quantityClass: 'conflicting', explanation: 'The snapshot walk and the earlier explicit quantity walk do not meet.' };
  }
  if (backward.quantity !== null && forward.quantity !== null) {
    return {
      quantity: formatScaled(backward.quantity, 0n),
      quantityClass: 'reconstructed',
      explanation: 'The backward and forward walks agree. They reuse the same movement evidence, so this is internal consistency, not independent corroboration.',
    };
  }
  const only = backward.quantity ?? forward.quantity;
  if (only === null) return { quantity: null, quantityClass: 'unknown', explanation: 'No complete quantity path reaches the cutoff.' };
  const spanConfirmed = backward.quantity !== null ? backward.spanConfirmed : forward.spanConfirmed;
  return {
    quantity: formatScaled(only, 0n),
    quantityClass: spanConfirmed ? 'reconstructed' : 'estimated',
    explanation: spanConfirmed
      ? 'One span-confirmed quantity path reaches the cutoff. No second path was available to compare.'
      : 'The signed arithmetic reaches a quantity, without a confirming span or a second path.',
  };
}

function backwardQuantity(productId: string, product: ProductEvidence | null, deleteAt: string | null, changes: Change[], context: ProductContext) {
  let end: bigint | null = null;
  let endAt = context.asOf;
  if (product) {
    if (product.quantity === null || !Number.isInteger(product.quantity)) {
      return { quantity: null, spanConfirmed: false, conflict: true, explanation: 'The snapshot quantity is missing or not an integer.' };
    }
    end = BigInt(product.quantity);
  } else if (deleteAt && deleteAt >= context.cutoff) {
    const deleteObs = (context.observations.get(productId) ?? []).find((item) => item.at === deleteAt && item.source === 'audit_logs');
    if (!deleteObs) return { quantity: null, spanConfirmed: false, conflict: false, explanation: '' };
    end = deleteObs.qty;
    endAt = deleteAt;
  } else {
    return { quantity: null, spanConfirmed: false, conflict: false, explanation: '' };
  }
  const relevant = changes.filter((change) => change.at >= context.cutoff && change.at < endAt);
  const spanConfirmed = relevant.length === 0 || relevant.every((change) => change.before !== null && change.after !== null);
  let qty = end;
  for (const change of [...relevant].sort(byTime).reverse()) {
    if (change.after !== null && change.after !== qty) {
      return { quantity: null, spanConfirmed: false, conflict: true, explanation: 'Walking back from the snapshot breaks a stored quantity span.' };
    }
    qty -= change.delta;
    if (change.before !== null && change.before !== qty) {
      return { quantity: null, spanConfirmed: false, conflict: true, explanation: 'Walking back from the snapshot breaks a stored quantity span.' };
    }
  }
  return { quantity: qty, spanConfirmed, conflict: false, explanation: '' };
}

function forwardQuantity(productId: string, changes: Change[], context: ProductContext) {
  const observations = (context.observations.get(productId) ?? []).filter((item) => item.at < context.cutoff);
  if (observations.length === 0) return { quantity: null, spanConfirmed: false, conflict: false, explanation: '' };
  observations.sort(byTime);
  const latestTime = observations[observations.length - 1].at;
  const latest = observations.filter((item) => item.at === latestTime);
  if (new Set(latest.map((item) => item.qty.toString())).size > 1) {
    return { quantity: null, spanConfirmed: false, conflict: true, explanation: 'Two explicit quantities at the last pre-cutoff instant disagree.' };
  }
  let qty = latest[0].qty;
  const later = changes.filter((change) => change.at > latestTime && change.at < context.cutoff);
  const spanConfirmed = later.every((change) => change.before !== null && change.after !== null) || later.length === 0;
  for (const change of later.sort(byTime)) {
    if (change.before !== null && change.before !== qty) {
      return { quantity: null, spanConfirmed: false, conflict: true, explanation: 'A pre-cutoff span does not continue from the previous quantity.' };
    }
    qty += change.delta;
    if (change.after !== null && change.after !== qty) {
      return { quantity: null, spanConfirmed: false, conflict: true, explanation: 'A pre-cutoff span does not continue from the previous quantity.' };
    }
  }
  return { quantity: qty, spanConfirmed, conflict: false, explanation: '' };
}

function costOf(productId: string, product: ProductEvidence | null, context: ProductContext, warnings: string[]) {
  if (product && product.cost !== null && product.cost !== undefined) {
    addRef(context, productId, { source: 'products', id: product.id, role: 'current_cost_not_used' });
    warnings.push('current_cost_not_used');
  }
  const points = [...(context.costs.get(productId) ?? [])].filter((point) => point.kind !== 'prior_on_later_change' && point.at < context.cutoff).sort(byTime);
  if (points.length === 0) {
    const priors = [...(context.costs.get(productId) ?? [])].filter((point) => point.kind === 'prior_on_later_change' && point.at >= context.cutoff).sort(byTime);
    if (priors.length === 0) {
      return { cost: null, scaled: null, costClass: 'unknown' as EvidenceClass, explanation: 'No recorded unit cost applies before the cutoff.' };
    }
    const earliest = priors[0].at;
    const chosenPriors = priors.filter((point) => point.at === earliest);
    const distinctPriors = new Set(chosenPriors.map((point) => point.explicitNull ? 'null' : point.cost?.toString() ?? 'null'));
    if (distinctPriors.size > 1) {
      return { cost: null, scaled: null, costClass: 'conflicting' as EvidenceClass, explanation: 'The earliest post-cutoff cost change does not agree on the prior recorded cost.' };
    }
    const prior = chosenPriors[0];
    if (prior.explicitNull || prior.cost === null) {
      return { cost: null, scaled: null, costClass: 'unknown' as EvidenceClass, explanation: 'The first recorded cost change after the cutoff has no prior cost. That missing cost is not zero, and a migration baseline is not used.' };
    }
    if (prior.cost === 0n) warnings.push('recorded_zero_cost');
    return {
      cost: formatScaled(prior.cost),
      scaled: prior.cost,
      costClass: 'reconstructed' as EvidenceClass,
      explanation: 'The prior cost on the first recorded change after the cutoff is the recorded cost at the cutoff. A migration baseline is not used.',
    };
  }
  const latestTime = points[points.length - 1].at;
  const latest = points.filter((point) => point.at === latestTime);
  const distinct = new Set(latest.map((point) => point.explicitNull ? 'null' : point.cost?.toString() ?? 'null'));
  if (distinct.size > 1) {
    return { cost: null, scaled: null, costClass: 'conflicting' as EvidenceClass, explanation: 'Recorded costs at the last pre-cutoff instant disagree.' };
  }
  const chosen = latest[0];
  if (chosen.explicitNull || chosen.cost === null) {
    return { cost: null, scaled: null, costClass: 'unknown' as EvidenceClass, explanation: 'The latest recorded cost before the cutoff is an explicit null. That stored null is missing, not zero, and a later numeric cost is not carried back across it.' };
  }
  if (chosen.cost === 0n) warnings.push('recorded_zero_cost');
  return {
    cost: formatScaled(chosen.cost),
    scaled: chosen.cost,
    costClass: 'reconstructed' as EvidenceClass,
    explanation: 'The latest recorded cost before the cutoff is used. Another record of that same cost is not independent corroboration.',
  };
}

function physicalOf(productId: string, quantity: string | null, context: ProductContext): ReconstructedProduct['physicalCount'] {
  const counts = context.counts.filter((count) => count.productId === productId && count.countedAt && count.countedAt < context.cutoff && count.quantity !== null);
  if (counts.length === 0) return 'absent';
  counts.sort((a, b) => String(a.countedAt).localeCompare(String(b.countedAt)));
  const latest = integerOrNull(counts[counts.length - 1].quantity!);
  if (latest === null || quantity === null) return 'only_count';
  return formatScaled(latest, 0n) === quantity ? 'agrees' : 'conflicts';
}

function summarize(rows: ReconstructedProduct[]): ReconstructionReport['summary'] {
  const supportedQty = (row: ReconstructedProduct) => row.quantity !== null && (row.quantityClass === 'verified' || row.quantityClass === 'reconstructed');
  const supportedCost = (row: ReconstructedProduct) => row.recordedUnitCostExVat !== null && (row.costClass === 'verified' || row.costClass === 'reconstructed');
  let known = 0n;
  let estimated = 0n;
  let estimatedRows = 0;
  for (const row of rows) {
    if (row.valueClass === 'supported' && row.inventoryValueExVat !== null) known += parseMoney(row.inventoryValueExVat)!;
    if (row.valueClass === 'estimated' && row.inventoryValueExVat !== null) {
      estimated += parseMoney(row.inventoryValueExVat)!;
      estimatedRows += 1;
    }
  }
  const unvalued = rows.filter((row) => row.valueClass === 'unvalued').length;
  const supportedQuantityRows = rows.filter(supportedQty);
  const valued = rows.filter((row) => row.valueClass === 'supported').length;
  const complete = unvalued === 0 && estimatedRows === 0 && rows.every((row) => row.valueClass === 'supported');
  let uncoveredPositive = 0n;
  let supportedPositiveUnits = 0n;
  for (const row of supportedQuantityRows) {
    if (row.quantity !== null && BigInt(row.quantity) > 0n) {
      supportedPositiveUnits += BigInt(row.quantity);
      if (!supportedCost(row)) uncoveredPositive += BigInt(row.quantity);
    }
  }
  const quantityClassification = emptyCounts<QuantityOutcome>(['supported_positive', 'supported_zero', 'supported_negative', 'estimated', 'conflicting', 'unknown']);
  const reconstructionMethods = emptyCounts<ReconstructionMethod>(['movement_reconstruction', 'audit_anchor', 'direct_edit', 'unresolved']);
  const valuationClassification = emptyCounts<ValuationOutcome>(['supported_nonzero', 'supported_zero', 'quantity_known_cost_unresolved', 'cost_known_quantity_unresolved', 'both_unresolved', 'estimated']);
  for (const row of rows) {
    quantityClassification[row.quantityOutcome] += 1;
    reconstructionMethods[row.reconstructionMethod] += 1;
    valuationClassification[row.valuationOutcome] += 1;
  }
  return {
    identifiedHistoricalProducts: rows.length,
    distinctHistoricalProductIdentities: rows.length,
    supportedQuantities: supportedQuantityRows.length,
    positiveSupportedQuantities: supportedQuantityRows.filter((row) => row.quantity !== null && BigInt(row.quantity) > 0n).length,
    zeroSupportedQuantities: supportedQuantityRows.filter((row) => row.quantity === '0').length,
    negativeOrConflictingQuantities: rows.filter((row) => row.quantityClass === 'conflicting' || (row.quantity !== null && BigInt(row.quantity) < 0n && supportedQty(row))).length,
    unknownQuantities: quantityClassification.unknown,
    supportedCosts: rows.filter(supportedCost).length,
    unknownCosts: rows.filter((row) => row.costClass === 'unknown' || row.recordedUnitCostExVat === null).length,
    conflictingProducts: rows.filter((row) => row.quantityClass === 'conflicting' || row.costClass === 'conflicting').length,
    knownSubtotalExVat: formatScaled(known),
    knownSubtotalIsComplete: complete,
    estimatedSubtotalExVat: estimatedRows > 0 ? formatScaled(estimated) : null,
    knownPositiveQuantityWithoutSupportedCost: formatScaled(uncoveredPositive, 0n),
    unvaluedProducts: unvalued,
    unresolvedIdentities: rows.filter((row) => row.identity.recoveredFrom === 'movement_only' || !row.existedAtCutoff).length,
    quantityCoverage: coverage(supportedQuantityRows.length, rows.length),
    valuationCoverage: coverage(valued, rows.length),
    valuation: rows.length === 0 ? 'empty' : complete ? 'complete' : 'partial',
    quantityClassification,
    reconstructionMethods,
    valuationClassification,
    supportedPositiveUnits: formatScaled(supportedPositiveUnits, 0n),
    excludedProducts: 0,
  };
}

function emptyCounts<T extends string>(keys: T[]): Record<T, number> {
  return Object.fromEntries(keys.map((key) => [key, 0])) as Record<T, number>;
}

function coverage(numerator: number, denominator: number) {
  if (denominator === 0) return { numerator, denominator, percent: null };
  return {
    numerator,
    denominator,
    percent: formatScaled((BigInt(numerator) * 1000000n) / BigInt(denominator), 4n),
  };
}

function identityOf(product: ProductEvidence | null, audits: AuditEvidence[], cutoff: string): ReconstructedProduct['identity'] {
  const named = audits.map((audit) => ({ at: audit.occurredAt, actionType: audit.actionType, ...readIdentity(audit.details) })).filter((item) => item.name || item.barcode);
  const before = named.find((item) => item.at && item.at < cutoff) ?? null;
  const deletion = named.find((item) => item.actionType === 'product_deleted') ?? null;
  const historical = before ?? deletion;
  return {
    historicalName: historical?.name ?? null,
    historicalBarcode: historical?.barcode ?? null,
    currentName: product?.name ?? null,
    currentBarcode: product?.barcode ?? null,
    name: historical?.name ?? null,
    barcode: historical?.barcode ?? null,
    nameIsCurrentMetadata: false,
    recoveredFrom: before ? 'audit_before_cutoff' : deletion ? 'audit_logs' : product ? 'products_current_only' : 'movement_only',
  };
}

function parseMovement(movement: MovementEvidence, cutoff: string): { ok: true; change: Change } | { ok: false; warning: string } {
  if (!movement.occurredAt) return { ok: false, warning: 'null_movement_timestamp' };
  const delta = integerOrNull(movement.quantityChanged);
  if (delta === null) return { ok: false, warning: 'non_integer_quantity' };
  const before = movement.quantityBefore === null ? null : integerOrNull(movement.quantityBefore);
  const after = movement.quantityAfter === null ? null : integerOrNull(movement.quantityAfter);
  if (movement.quantityBefore !== null && before === null) return { ok: false, warning: 'non_integer_quantity' };
  if (movement.quantityAfter !== null && after === null) return { ok: false, warning: 'non_integer_quantity' };
  return { ok: true, change: {
    id: movement.id,
    source: 'movement',
    at: movement.occurredAt,
    recordedAt: movement.recordedAt,
    delta,
    before,
    after,
    actionType: movement.actionType,
    reversesActionId: movement.reversesActionId,
    backdated: Boolean(movement.recordedAt && movement.occurredAt < cutoff && movement.recordedAt >= cutoff),
  } };
}

type ParsedAudit = {
  at: string;
  recordedAt: string | null;
  actionType: string;
  kind: 'change' | 'observation';
  before: Qty;
  after: Qty;
  costBefore: Money | 'null' | 'absent';
  costAfter: Money | 'null' | 'absent';
  movementId: string | null;
};

function parseAudit(audit: AuditEvidence): ParsedAudit | null {
  if (!audit.occurredAt) return null;
  const details = audit.details ?? {};
  const oldValues = asRecord(details.old_values);
  const newValues = asRecord(details.new_values);
  const before = firstQty(details.quantity_before, oldValues?.quantity);
  const after = firstQty(details.quantity_after, newValues?.quantity, details.quantity);
  const kind = audit.actionType === 'product_updated' ? 'change' : 'observation';
  return {
    at: audit.occurredAt,
    recordedAt: audit.recordedAt,
    actionType: audit.actionType,
    kind,
    before,
    after,
    costBefore: moneyField(oldValues, 'cost'),
    costAfter: moneyField(newValues, 'cost') !== 'absent' ? moneyField(newValues, 'cost') : moneyField(details, 'cost'),
    movementId: typeof details.inventory_action_id === 'string' ? details.inventory_action_id : null,
    ...readIdentity(details),
  };
}

function readIdentity(details: Record<string, unknown> | null): { name: string | null; barcode: string | null } {
  const source = details ?? {};
  const nested = asRecord(source.new_values) ?? source;
  return {
    name: typeof nested.name === 'string' ? nested.name : typeof source.product_name === 'string' ? source.product_name : null,
    barcode: typeof nested.barcode === 'string' ? nested.barcode : null,
  };
}

function noteAcquisition(context: ProductContext, documents: LinkedDocument[], source: string) {
  for (const document of documents) {
    addRef(context, document.productId, { source, id: document.id, role: 'acquisition_document_not_a_quantity' });
  }
}

function noteUnlinked(context: ProductContext, documents: LinkedDocument[], source: string, warning: string) {
  const movementIds = new Set<string>();
  for (const changes of context.changes.values()) for (const change of changes) if (change.source === 'movement') movementIds.add(change.id);
  for (const document of documents) {
    if (document.inventoryActionId && movementIds.has(document.inventoryActionId)) {
      addRef(context, document.productId, { source, id: document.id, role: 'linked_document_not_a_second_quantity' });
      continue;
    }
    mark(context, document.productId, warning, { source, id: document.id, role: 'missing_movement' });
  }
}

function unlinkedAffects(context: ProductContext, productId: string): boolean {
  const warnings = context.warnings.get(productId) ?? [];
  return warnings.some((warning) => warning.endsWith('without_movement'));
}

function evidenceAfter(context: ProductContext, productId: string, at: string): boolean {
  return (context.changes.get(productId) ?? []).some((change) => change.at > at)
    || (context.observations.get(productId) ?? []).some((item) => item.at > at && item.id !== productId);
}

function pushChange(context: ProductContext, productId: string, change: Change) {
  const list = context.changes.get(productId) ?? [];
  list.push(change);
  context.changes.set(productId, list);
}

function pushObservation(context: ProductContext, productId: string, observation: Observation) {
  const list = context.observations.get(productId) ?? [];
  if (!list.some((item) => item.id === observation.id && item.at === observation.at && item.qty === observation.qty)) list.push(observation);
  context.observations.set(productId, list);
}

function pushCost(context: ProductContext, productId: string, point: CostPoint) {
  const list = context.costs.get(productId) ?? [];
  list.push(point);
  context.costs.set(productId, list);
}

function mark(context: ProductContext, productId: string, warning: string, reference: EvidenceReference) {
  const warnings = context.warnings.get(productId) ?? [];
  warnings.push(warning);
  context.warnings.set(productId, warnings);
  addRef(context, productId, reference);
}

function addRef(context: ProductContext, productId: string, reference: EvidenceReference) {
  const list = context.evidence.get(productId) ?? [];
  list.push(reference);
  context.evidence.set(productId, list);
}

function refs(context: ProductContext, productId: string): EvidenceReference[] {
  return context.evidence.get(productId) ?? [];
}

function dedupeRefs(list: EvidenceReference[]): EvidenceReference[] {
  const seen = new Set<string>();
  return list.filter((item) => {
    const key = `${item.source}:${item.id}:${item.role}`;
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });
}

function assertSingleBusiness(snapshot: EvidenceSnapshot, businessId: string) {
  const rows = [
    ...snapshot.products,
    ...snapshot.movements,
    ...snapshot.audits,
    ...snapshot.costEvents,
    ...(snapshot.saleLines ?? []),
    ...(snapshot.purchaseReceiptLines ?? []),
    ...(snapshot.importReceiptLines ?? []),
    ...(snapshot.lots ?? []),
    ...(snapshot.counts ?? []),
  ];
  if (rows.some((row) => row.businessId !== businessId)) throw new ReconstructionRejected('cross_business_snapshot');
}

function byTime<T extends { at: string; id: string }>(a: T, b: T): number {
  return a.at === b.at ? a.id.localeCompare(b.id) : a.at < b.at ? -1 : 1;
}

function parseInstant(value: string, code: string): Date {
  const parsed = new Date(value);
  if (Number.isNaN(parsed.getTime())) throw new ReconstructionRejected(code);
  return parsed;
}

function integerOrNull(value: number | string | null): bigint | null {
  if (value === null) return null;
  const text = String(value).trim();
  if (!/^-?\d+$/.test(text)) return null;
  return BigInt(text);
}

function parseMoney(value: string | number): bigint | null {
  const text = String(value).trim();
  if (!/^-?\d+(\.\d+)?$/.test(text)) return null;
  const negative = text.startsWith('-');
  const [whole, fraction = ''] = text.replace('-', '').split('.');
  if (fraction.length > Number(SCALE)) return null;
  const scaled = BigInt(whole) * SCALE_BASE + BigInt((fraction + '000000').slice(0, Number(SCALE)));
  return negative ? -scaled : scaled;
}

function formatScaled(value: bigint, scale = SCALE): string {
  const negative = value < 0n;
  const abs = negative ? -value : value;
  const base = 10n ** scale;
  const whole = abs / base;
  const fraction = scale === 0n ? '' : (abs % base).toString().padStart(Number(scale), '0').replace(/0+$/, '');
  const body = fraction ? `${whole}.${fraction}` : `${whole}`;
  return negative ? `-${body}` : body;
}

function firstQty(...values: unknown[]): Qty {
  for (const value of values) {
    if (value === null || value === undefined) continue;
    return integerOrNull(value as number | string);
  }
  return null;
}

function moneyField(record: Record<string, unknown> | null, key: string): Money | 'null' | 'absent' {
  if (!record || !Object.prototype.hasOwnProperty.call(record, key)) return 'absent';
  const value = record[key];
  if (value === null) return 'null';
  const parsed = parseMoney(value as string | number);
  return parsed === null ? 'null' : parsed;
}

function asRecord(value: unknown): Record<string, unknown> | null {
  return value !== null && typeof value === 'object' && !Array.isArray(value) ? value as Record<string, unknown> : null;
}

function zonedMidnightUtc(year: number, month: number, day: number, timeZone: string): Date {
  let utc = Date.UTC(year, month - 1, day, 0, 0, 0);
  for (let attempt = 0; attempt < 4; attempt += 1) {
    utc = Date.UTC(year, month - 1, day, 0, 0, 0) - zoneOffsetMs(new Date(utc), timeZone);
  }
  return new Date(utc);
}

function zoneOffsetMs(instant: Date, timeZone: string): number {
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone,
    hourCycle: 'h23',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
  }).formatToParts(instant);
  const pick = (type: string) => Number(parts.find((part) => part.type === type)?.value);
  let hour = pick('hour');
  if (hour === 24) hour = 0;
  const zoned = Date.UTC(pick('year'), pick('month') - 1, pick('day'), hour, pick('minute'), pick('second'));
  return zoned - instant.getTime();
}
