import { exclusiveCutoffUtc, type EvidenceSnapshot } from './historicalInventoryReconstruction.ts';

export const SNAPSHOT_EXPORT_VERSION = 'hi2.snapshot.1';

export class SnapshotRejected extends Error {
  constructor(readonly code: string) {
    super(code);
    this.name = 'SnapshotRejected';
  }
}

export type SnapshotMeta = {
  snapshotTimestamp: string;
  snapshotId: string;
  businessDate: string;
  exclusiveCutoffUtc: string;
  business: { id: string; name: string; deleted: boolean; isTest: boolean };
  schema: Record<string, unknown>;
  sourceCounts: Record<string, number | null>;
  metadata: Record<string, unknown>;
};

const SOURCES = [
  'products',
  'movements',
  'audits',
  'costEvents',
  'saleLines',
  'purchaseReceiptLines',
  'importReceiptLines',
  'lots',
] as const;

const REQUIRED_SOURCES = new Set<string>(['products', 'movements', 'audits', 'costEvents']);
const SOURCE_STATUS = new Set(['present', 'absent', 'unavailable']);

export function parseSnapshotExportText(text: string): unknown {
  const trimmed = text.replace(/^\uFEFF/, '').trim();
  if (!trimmed) throw new SnapshotRejected('empty_export');
  try {
    return JSON.parse(trimmed);
  } catch {
    // Supabase may download the same snapshot as CSV or as one object per line.
  }
  const lines = trimmed.split(/\r?\n/).map((line) => line.trim()).filter((line) => line.length > 0);
  if (lines.length > 0 && lines.every((line) => line.startsWith('{') || line.startsWith('['))) {
    return lines.map((line) => JSON.parse(line));
  }
  const records = csvRecords(trimmed);
  const body = records.length > 0 && !jsonText(records[0][0] ?? '') ? records.slice(1) : records;
  if (body.length === 0 || body.some((record) => !jsonText(record[0] ?? ''))) throw new SnapshotRejected('export_not_json');
  if (body.some((record) => record.length !== 1)) throw new SnapshotRejected('export_csv_columns');
  return body.map((record) => JSON.parse(record[0]));
}

export function loadSnapshotExport(parsed: unknown, expect: {
  businessId: string;
  businessName?: string;
  businessDate: string;
}): { snapshot: EvidenceSnapshot; meta: SnapshotMeta } {
  const chunks = normalizeChunks(parsed);
  if (chunks.length === 0) throw new SnapshotRejected('empty_export');
  const snapshotId = requiredString(chunks[0].snapshotId, 'snapshot_id');
  const snapshotTimestamp = requiredString(chunks[0].snapshotTimestamp, 'snapshot_timestamp');
  const business = businessOf(chunks[0]);
  if (business.id !== expect.businessId) throw new SnapshotRejected('business_id_mismatch');
  if (expect.businessName !== undefined && business.name !== expect.businessName) throw new SnapshotRejected('business_name_mismatch');
  if (business.deleted || business.isTest) throw new SnapshotRejected('business_not_active');
  if (chunks[0].businessDate !== expect.businessDate) throw new SnapshotRejected('business_date_mismatch');
  const cutoff = exclusiveCutoffUtc(expect.businessDate);
  if (chunks[0].exclusiveCutoffUtc !== cutoff) throw new SnapshotRejected('cutoff_mismatch');
  const chunkCount = requiredInteger(chunks[0].chunkCount, 'chunk_count');
  const indexes = new Set(chunks.map((chunk) => requiredInteger(chunk.chunkIndex, 'chunk_index')));
  if (indexes.size !== chunks.length || indexes.size !== chunkCount) throw new SnapshotRejected('incomplete_chunks');
  for (let index = 1; index <= chunkCount; index += 1) {
    if (!indexes.has(index)) throw new SnapshotRejected('incomplete_chunks');
  }

  const sourceStatus = statusOf(chunks[0]);
  const sourceCounts = countsOf(chunks[0], sourceStatus);
  const grouped = Object.fromEntries(SOURCES.map((source) => [source, [] as Record<string, unknown>[]])) as Record<string, Record<string, unknown>[]>;
  for (const chunk of chunks) {
    if (chunk.snapshotId !== snapshotId || chunk.snapshotTimestamp !== snapshotTimestamp) throw new SnapshotRejected('mixed_snapshot');
    if (businessOf(chunk).id !== business.id) throw new SnapshotRejected('mixed_snapshot');
    if (JSON.stringify(statusOf(chunk)) !== JSON.stringify(sourceStatus)) throw new SnapshotRejected('inconsistent_status');
    if (JSON.stringify(countsOf(chunk, sourceStatus)) !== JSON.stringify(sourceCounts)) throw new SnapshotRejected('inconsistent_counts');
    const source = requiredString(chunk.source, 'source');
    if (!SOURCES.includes(source as typeof SOURCES[number])) throw new SnapshotRejected('unknown_source');
    const rows = Array.isArray(chunk.rows) ? chunk.rows : null;
    if (!rows) throw new SnapshotRejected('rows_missing');
    for (const row of rows) {
      if (!row || typeof row !== 'object' || Array.isArray(row)) throw new SnapshotRejected('row_shape');
      const record = row as Record<string, unknown>;
      if (record.businessId !== business.id) throw new SnapshotRejected('cross_business_row');
      grouped[source].push(record);
    }
  }
  const metadata = asRecord(chunks[0].metadata) ?? {};
  if (metadata.truncated === true) throw new SnapshotRejected('truncated_export');
  const statedLimitations = Array.isArray(metadata.limitations)
    ? metadata.limitations.filter((item): item is string => typeof item === 'string')
    : [];
  const limitations: string[] = [];
  for (const source of SOURCES) {
    const status = sourceStatus[source];
    const count = sourceCounts[source];
    if (status === 'present') {
      if (grouped[source].length !== count) throw new SnapshotRejected('source_count_mismatch');
    } else if (grouped[source].length !== 0) {
      throw new SnapshotRejected('source_count_mismatch');
    }
    if (REQUIRED_SOURCES.has(source) && status !== 'present') {
      throw new SnapshotRejected(status === 'unavailable' ? 'required_source_unavailable' : 'required_source_missing');
    }
    if (!REQUIRED_SOURCES.has(source) && status !== 'present') {
      const stated = statedLimitations.find((item) => item.startsWith(`${source} is ${status}`));
      limitations.push(stated ?? `${source} is ${status}. This source was not extracted.`);
    }
  }

  const snapshot: EvidenceSnapshot = {
    businessId: business.id,
    products: grouped.products.map(productOf),
    movements: grouped.movements.map(movementOf),
    audits: grouped.audits.map(auditOf),
    costEvents: grouped.costEvents.map(costOf),
    saleLines: grouped.saleLines.map(documentOf),
    purchaseReceiptLines: grouped.purchaseReceiptLines.map(documentOf),
    importReceiptLines: grouped.importReceiptLines.map(documentOf),
    lots: grouped.lots.map(lotOf),
    counts: [],
    limitations,
  };
  return {
    snapshot,
    meta: {
      snapshotTimestamp: new Date(snapshotTimestamp).toISOString(),
      snapshotId,
      businessDate: expect.businessDate,
      exclusiveCutoffUtc: cutoff,
      business,
      schema: asRecord(chunks[0].schema) ?? {},
      sourceCounts,
      metadata,
    },
  };
}

function jsonText(value: string): boolean {
  const trimmed = value.trim();
  return trimmed.startsWith('{') || trimmed.startsWith('[');
}

function csvRecords(text: string): string[][] {
  const records: string[][] = [];
  let record: string[] = [];
  let field = '';
  let quoted = false;
  for (let index = 0; index < text.length; index += 1) {
    const char = text[index];
    if (quoted) {
      if (char === '"') {
        if (text[index + 1] === '"') {
          field += '"';
          index += 1;
        } else quoted = false;
      } else field += char;
      continue;
    }
    if (char === '"') quoted = true;
    else if (char === ',') {
      record.push(field);
      field = '';
    } else if (char === '\n' || char === '\r') {
      if (char === '\r' && text[index + 1] === '\n') index += 1;
      record.push(field);
      records.push(record);
      record = [];
      field = '';
    } else field += char;
  }
  if (quoted) throw new SnapshotRejected('export_csv_unbalanced');
  if (field.length > 0 || record.length > 0) {
    record.push(field);
    records.push(record);
  }
  return records.filter((item) => item.some((value) => value.length > 0));
}

function normalizeChunks(parsed: unknown): Record<string, unknown>[] {
  const value = unwrap(parsed);
  const list = Array.isArray(value) ? value : [value];
  return list.map((item) => {
    const record = asRecord(unwrap(item));
    if (!record || record.exportVersion !== SNAPSHOT_EXPORT_VERSION) throw new SnapshotRejected('export_version');
    if (record.resolution === 'NOT_VALIDATED') throw new SnapshotRejected('not_validated');
    return record;
  });
}

function unwrap(value: unknown): unknown {
  if (typeof value === 'string') {
    try {
      return JSON.parse(value);
    } catch {
      throw new SnapshotRejected('export_not_json');
    }
  }
  const record = asRecord(value);
  if (record && 'hi2_evidence_snapshot' in record) return unwrap(record.hi2_evidence_snapshot);
  return value;
}

function businessOf(chunk: Record<string, unknown>) {
  const business = asRecord(chunk.business);
  if (!business) throw new SnapshotRejected('business_missing');
  return {
    id: requiredString(business.id, 'business_id'),
    name: requiredString(business.name, 'business_name'),
    deleted: business.deleted === true,
    isTest: business.isTest === true,
  };
}

function statusOf(chunk: Record<string, unknown>): Record<string, string> {
  const status = asRecord(chunk.sourceStatus);
  if (!status) throw new SnapshotRejected('source_status_missing');
  const result: Record<string, string> = {};
  for (const source of SOURCES) {
    const value = status[source];
    if (typeof value !== 'string' || !SOURCE_STATUS.has(value)) throw new SnapshotRejected('source_status');
    result[source] = value;
  }
  return result;
}

function countsOf(chunk: Record<string, unknown>, status: Record<string, string>): Record<string, number | null> {
  const counts = asRecord(chunk.sourceCounts);
  if (!counts) throw new SnapshotRejected('source_counts_missing');
  const result: Record<string, number | null> = {};
  for (const source of SOURCES) {
    if (status[source] === 'present') result[source] = requiredInteger(counts[source], 'source_count');
    else if (counts[source] !== null) throw new SnapshotRejected('source_count');
    else result[source] = null;
  }
  return result;
}

function productOf(row: Record<string, unknown>) {
  return {
    id: requiredString(row.id, 'product_id'),
    businessId: requiredString(row.businessId, 'business_id'),
    name: textOrNull(row.name),
    barcode: textOrNull(row.barcode),
    quantity: numberOrNull(row.quantity),
    cost: textOrNull(row.cost),
    createdAt: instantOrNull(row.createdAt),
    archivedAt: instantOrNull(row.archivedAt),
  };
}

function movementOf(row: Record<string, unknown>) {
  return {
    id: requiredString(row.id, 'movement_id'),
    businessId: requiredString(row.businessId, 'business_id'),
    productId: requiredString(row.productId, 'product_id'),
    actionType: requiredString(row.actionType, 'action_type'),
    quantityChanged: row.quantityChanged as number | string,
    quantityBefore: row.quantityBefore as number | string | null,
    quantityAfter: row.quantityAfter as number | string | null,
    occurredAt: instantOrNull(row.occurredAt),
    recordedAt: instantOrNull(row.recordedAt),
    reversesActionId: textOrNull(row.reversesActionId),
    purchaseUnitIls: textOrNull(row.purchaseUnitIls),
    costSnapshotIls: textOrNull(row.costSnapshotIls),
  };
}

function auditOf(row: Record<string, unknown>) {
  return {
    id: requiredString(row.id, 'audit_id'),
    businessId: requiredString(row.businessId, 'business_id'),
    productId: requiredString(row.productId, 'product_id'),
    actionType: requiredString(row.actionType, 'action_type'),
    occurredAt: instantOrNull(row.occurredAt),
    recordedAt: instantOrNull(row.recordedAt),
    details: auditDetails(row.details),
  };
}

function costOf(row: Record<string, unknown>) {
  return {
    id: requiredString(row.id, 'cost_event_id'),
    businessId: requiredString(row.businessId, 'business_id'),
    productId: requiredString(row.productId, 'product_id'),
    previousCost: textOrNull(row.previousCost),
    newCost: textOrNull(row.newCost),
    recordedAt: instantOrNull(row.recordedAt),
    evidenceKind: requiredString(row.evidenceKind, 'evidence_kind'),
    source: textOrNull(row.source) ?? 'snapshot',
  };
}

function documentOf(row: Record<string, unknown>) {
  return {
    id: requiredString(row.id, 'document_id'),
    businessId: requiredString(row.businessId, 'business_id'),
    productId: requiredString(row.productId, 'product_id'),
    inventoryActionId: textOrNull(row.inventoryActionId),
    quantity: row.quantity as number | string | null,
    unitCostIls: textOrNull(row.unitCostIls),
    occurredAt: instantOrNull(row.occurredAt),
  };
}

function lotOf(row: Record<string, unknown>) {
  return {
    id: requiredString(row.id, 'lot_id'),
    businessId: requiredString(row.businessId, 'business_id'),
    productId: requiredString(row.productId, 'product_id'),
    remainingQuantity: row.remainingQuantity as number | string | null,
    unitCostIls: textOrNull(row.unitCostIls),
    receivedAt: instantOrNull(row.receivedAt),
    originalQuantity: row.originalQuantity as number | string | null,
    sourceType: textOrNull(row.sourceType),
  };
}

function auditDetails(value: unknown): Record<string, unknown> | null {
  const details = asRecord(value);
  if (!details) return null;
  assertExactCost(details);
  if ('old_values' in details) assertExactCost(asRecord(details.old_values));
  if ('new_values' in details) assertExactCost(asRecord(details.new_values));
  return details;
}

function assertExactCost(record: Record<string, unknown> | null): void {
  if (!record || !Object.prototype.hasOwnProperty.call(record, 'cost')) return;
  const cost = record.cost;
  if (cost === null || typeof cost === 'string') return;
  if (typeof cost === 'number' && Number.isSafeInteger(cost)) return;
  throw new SnapshotRejected('cost_not_exact_text');
}

function asRecord(value: unknown): Record<string, unknown> | null {
  return value !== null && typeof value === 'object' && !Array.isArray(value) ? value as Record<string, unknown> : null;
}

function requiredString(value: unknown, code: string): string {
  if (typeof value !== 'string' || value.length === 0) throw new SnapshotRejected(code);
  return value;
}

function requiredInteger(value: unknown, code: string): number {
  if (typeof value !== 'number' || !Number.isInteger(value) || value < 0) throw new SnapshotRejected(code);
  return value;
}

function instantOrNull(value: unknown): string | null {
  if (value === null || value === undefined) return null;
  const parsed = new Date(String(value));
  if (Number.isNaN(parsed.getTime())) throw new SnapshotRejected('timestamp');
  return parsed.toISOString();
}

function textOrNull(value: unknown): string | null {
  if (value === null || value === undefined) return null;
  return String(value);
}

function numberOrNull(value: unknown): number | null {
  if (value === null || value === undefined) return null;
  const parsed = typeof value === 'number' ? value : Number(value);
  return Number.isInteger(parsed) ? parsed : null;
}
