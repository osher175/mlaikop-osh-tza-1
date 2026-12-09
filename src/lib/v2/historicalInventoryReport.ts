// Server-side report assembly. The browser calls the edge function and never
// runs reconstructHistoricalInventory. This module maps one evidence payload
// into the hi2.4 report.

import {
  reconstructHistoricalInventory,
  ReconstructionRejected,
  type EvidenceSnapshot,
  type ReconstructionActor,
  type ReconstructionReport,
  type ReconstructionRequest,
} from './historicalInventoryReconstruction.ts';

export class HistoricalInventoryReportError extends Error {
  constructor(readonly code: string) {
    super(code);
    this.name = 'HistoricalInventoryReportError';
  }
}

export type HistoricalInventoryEvidencePayload = {
  error?: string;
  source?: string;
  businessId?: string;
  businessName?: string | null;
  snapshotTimestamp?: string;
  limitations?: string[];
  products?: unknown[];
  movements?: unknown[];
  audits?: unknown[];
  costEvents?: unknown[];
  saleLines?: unknown[];
  purchaseReceiptLines?: unknown[];
  importReceiptLines?: unknown[];
};

export type HistoricalInventoryReportEnvelope = {
  businessName: string;
  report: ReconstructionReport;
};

type Row = Record<string, unknown>;

export function actorForAuthorizedMember(userId: string, businessId: string): ReconstructionActor {
  return {
    userId,
    businessId,
    owner: false,
    approvedMember: true,
    revokedMember: false,
    analyticsAccess: true,
  };
}

export function reconstructFromEvidence(
  actor: ReconstructionActor,
  request: ReconstructionRequest,
  payload: HistoricalInventoryEvidencePayload,
): HistoricalInventoryReportEnvelope {
  if (payload.error) throw new HistoricalInventoryReportError(payload.error);
  if (!payload.businessId || payload.businessId !== request.businessId) {
    throw new HistoricalInventoryReportError('snapshot_business_mismatch');
  }
  const snapshot = evidenceSnapshot(payload, request.businessId);
  try {
    const report = reconstructHistoricalInventory(actor, {
      ...request,
      reconstructedAt: payload.snapshotTimestamp ?? request.reconstructedAt,
    }, snapshot);
    return { businessName: payload.businessName ?? '', report };
  } catch (error) {
    if (error instanceof ReconstructionRejected) throw new HistoricalInventoryReportError(error.message);
    throw error;
  }
}

function evidenceSnapshot(payload: HistoricalInventoryEvidencePayload, businessId: string): EvidenceSnapshot {
  return {
    businessId,
    products: (payload.products ?? []).map((row) => productRow(asRow(row), businessId)),
    movements: (payload.movements ?? []).map((row) => movementRow(asRow(row), businessId)),
    audits: (payload.audits ?? []).map((row) => auditRow(asRow(row), businessId)),
    costEvents: (payload.costEvents ?? []).map((row) => costRow(asRow(row), businessId)),
    saleLines: (payload.saleLines ?? []).map((row) => documentRow(asRow(row), businessId)),
    purchaseReceiptLines: (payload.purchaseReceiptLines ?? []).map((row) => documentRow(asRow(row), businessId)),
    importReceiptLines: (payload.importReceiptLines ?? []).map((row) => documentRow(asRow(row), businessId)),
    limitations: (payload.limitations ?? []).filter((item): item is string => typeof item === 'string'),
  };
}

function productRow(row: Row, businessId: string) {
  sameBusiness(row, businessId);
  return {
    id: requiredText(row.id),
    businessId,
    name: textOrNull(row.name),
    barcode: textOrNull(row.barcode),
    quantity: row.quantity === null || row.quantity === undefined ? null : Number(row.quantity),
    cost: scalar(row.cost),
    createdAt: textOrNull(row.createdAt),
    archivedAt: textOrNull(row.archivedAt),
  };
}

function movementRow(row: Row, businessId: string) {
  sameBusiness(row, businessId);
  return {
    id: requiredText(row.id),
    businessId,
    productId: requiredText(row.productId),
    actionType: requiredText(row.actionType),
    quantityChanged: scalar(row.quantityChanged) ?? '',
    quantityBefore: scalar(row.quantityBefore),
    quantityAfter: scalar(row.quantityAfter),
    occurredAt: textOrNull(row.occurredAt),
    recordedAt: null,
    reversesActionId: textOrNull(row.reversesActionId),
    purchaseUnitIls: scalar(row.purchaseUnitIls),
    costSnapshotIls: scalar(row.costSnapshotIls),
  };
}

function auditRow(row: Row, businessId: string) {
  sameBusiness(row, businessId);
  const details = row.details;
  return {
    id: requiredText(row.id),
    businessId,
    productId: requiredText(row.productId),
    actionType: requiredText(row.actionType),
    occurredAt: textOrNull(row.occurredAt),
    recordedAt: textOrNull(row.recordedAt),
    details: details && typeof details === 'object' && !Array.isArray(details) ? details as Record<string, unknown> : null,
  };
}

function costRow(row: Row, businessId: string) {
  sameBusiness(row, businessId);
  return {
    id: requiredText(row.id),
    businessId,
    productId: requiredText(row.productId),
    previousCost: scalar(row.previousCost),
    newCost: scalar(row.newCost),
    recordedAt: textOrNull(row.recordedAt),
    evidenceKind: textOrNull(row.evidenceKind) ?? 'observed_change',
    source: textOrNull(row.source) ?? 'product_cost_events',
  };
}

function documentRow(row: Row, businessId: string) {
  sameBusiness(row, businessId);
  return {
    id: requiredText(row.id),
    businessId,
    productId: requiredText(row.productId),
    inventoryActionId: textOrNull(row.inventoryActionId),
    quantity: scalar(row.quantity),
    unitCostIls: scalar(row.unitCostIls),
    occurredAt: textOrNull(row.occurredAt),
  };
}

function sameBusiness(row: Row, businessId: string) {
  if (row.businessId !== businessId) throw new HistoricalInventoryReportError('cross_business_snapshot');
}

function asRow(value: unknown): Row {
  if (!value || typeof value !== 'object' || Array.isArray(value)) throw new HistoricalInventoryReportError('evidence_row_invalid');
  return value as Row;
}

function requiredText(value: unknown): string {
  if (typeof value !== 'string' || value.length === 0) throw new HistoricalInventoryReportError('evidence_row_invalid');
  return value;
}

function textOrNull(value: unknown): string | null {
  return typeof value === 'string' ? value : null;
}

function scalar(value: unknown): string | number | null {
  if (value === null || value === undefined) return null;
  if (typeof value === 'string' || typeof value === 'number') return value;
  return null;
}
