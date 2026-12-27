/**
 * Browser-only quick-sale draft. It is not a sale.
 * Scoped to one business and never sent to the database while persistence is closed.
 * The last price field the cashier edits is authoritative. A line total is the amount paid.
 */
import { formatAgorot, formatAverageUnit, lineAgorotFromTotal, lineAgorotFromUnit, numberToDecimalText, type PriceBasis } from '@/lib/v2/saleMoney';

export type Axle = 'single' | 'front' | 'rear';

export interface DraftLine {
  key: string;
  productId: string;
  name: string;
  barcode: string | null;
  quantity: number;
  /** Stock observed when the line was added or last refreshed. Confirmation rechecks the server. */
  available: number;
  /** Catalog price treated as VAT-inclusive, matching sale_total_ils. Null when the product has no price. */
  unitPriceGross: number | null;
  /** Which price field was edited last. Absent drafts were saved before line totals existed and are unit prices. */
  priceBasis?: PriceBasis;
  /** Exact unit-price text when priceBasis is unit. */
  unitPriceInput?: string;
  /** Exact line-total text when priceBasis is total. */
  lineTotalInput?: string;
  /** Parsed line total in agorot. Null while the current text is empty or invalid. */
  lineTotalAgorot?: number | null;
  /** Catalog price at the moment the line was added. Editing the charged price does not change it. Null stays unknown. */
  listUnitGross: number | null;
  /** Product cost as stored. Null is unknown. Zero is kept as zero and is not rewritten to null. */
  unitCost: number | null;
  axle: Axle;
  image?: string | null;
  sizeLabel?: string | null;
}

export interface SaleDraft {
  businessId: string;
  idempotencyKey: string;
  notes: string;
  /** Null means no employee is selected. A new sale cannot be confirmed until one active employee is chosen. Never the signed-in user. */
  salespersonEmployeeId: string | null;
  lines: DraftLine[];
}

const memory = new Map<string, SaleDraft>();
const listeners = new Set<() => void>();

const storageKey = (businessId: string) => `mlaiko.v2.saleDraft.${businessId}`;

export const emptyDraft = (businessId: string): SaleDraft => ({
  businessId,
  idempotencyKey: crypto.randomUUID(),
  notes: '',
  salespersonEmployeeId: null,
  lines: [],
});

const emit = () => listeners.forEach((listener) => listener());

const persistableDraft = (draft: SaleDraft): SaleDraft => ({
  ...draft,
  lines: draft.lines.map((line) => ({ ...line, unitCost: null })),
});

const read = (businessId: string): SaleDraft => {
  const cached = memory.get(businessId);
  if (cached) return cached;
  try {
    const raw = localStorage.getItem(storageKey(businessId));
    if (raw) {
      const parsed = JSON.parse(raw) as SaleDraft;
      if (parsed?.businessId === businessId && Array.isArray(parsed.lines) && parsed.idempotencyKey) {
        const normalized = persistableDraft({ ...parsed, lines: parsed.lines.map(normalizeDraftLine) });
        memory.set(businessId, normalized);
        return normalized;
      }
    }
  } catch {
    // A damaged draft is discarded. It was never a completed sale.
  }
  const created = emptyDraft(businessId);
  memory.set(businessId, created);
  return created;
};

const write = (draft: SaleDraft) => {
  memory.set(draft.businessId, draft);
  try {
    localStorage.setItem(storageKey(draft.businessId), JSON.stringify(persistableDraft(draft)));
  } catch {
    // The in-memory draft still works for this tab.
  }
  emit();
};

const lineIsManagerPriced = (line: DraftLine) => {
  if (line.listUnitGross === null || line.unitPriceGross === null) return line.unitPriceGross !== line.listUnitGross;
  return line.unitPriceGross !== line.listUnitGross || (line.lineTotalAgorot != null && line.lineTotalAgorot !== Math.round(line.listUnitGross * line.quantity * 100));
};

/** Drop unfinished manager-priced sales and strip any stored cost. */
export const clearSensitiveSaleDrafts = () => {
  for (const [businessId, draft] of memory.entries()) {
    if (draft.lines.some(lineIsManagerPriced) || draft.lines.some((line) => line.unitCost !== null)) {
      memory.delete(businessId);
      try { localStorage.removeItem(storageKey(businessId)); } catch { /* ignore */ }
    } else {
      write(persistableDraft(draft));
    }
  }
  try {
    for (let index = 0; index < localStorage.length; index += 1) {
      const key = localStorage.key(index);
      if (!key?.startsWith('mlaiko.v2.saleDraft.')) continue;
      const raw = localStorage.getItem(key);
      if (!raw) continue;
      const parsed = JSON.parse(raw) as SaleDraft;
      if (parsed?.lines?.some(lineIsManagerPriced)) localStorage.removeItem(key);
    }
  } catch {
    // Storage may be unavailable.
  }
  emit();
};

export const getSaleDraft = (businessId: string | null): SaleDraft | null => (businessId ? read(businessId) : null);

export const subscribeSaleDraft = (listener: () => void) => {
  listeners.add(listener);
  return () => listeners.delete(listener);
};

/** The values sent to complete_quick_sale. The saved line total changes the key. */
const salePayload = (draft: SaleDraft) => JSON.stringify({
  notes: draft.notes,
  salespersonEmployeeId: draft.salespersonEmployeeId,
  lines: draft.lines.map((line) => [
    line.productId,
    line.quantity,
    line.priceBasis ?? 'unit',
    line.unitPriceInput ?? null,
    line.lineTotalInput ?? null,
    line.lineTotalAgorot ?? null,
    line.axle,
  ]),
});

export function normalizeDraftLine(line: DraftLine): DraftLine {
  if (line.priceBasis === 'unit' || line.priceBasis === 'total') return line;
  const input = line.unitPriceGross === null ? '' : (numberToDecimalText(line.unitPriceGross) ?? '');
  return {
    ...line,
    priceBasis: 'unit',
    unitPriceInput: input,
    lineTotalAgorot: input === '' ? null : numberOrNull(lineAgorotFromUnit(input, line.quantity)),
  };
}

const numberOrNull = (value: bigint | null) => (value === null ? null : Number(value));

export function repriceLine(line: DraftLine, quantity: number): DraftLine {
  if ((line.priceBasis ?? 'unit') === 'total') return { ...line, quantity };
  const input = line.unitPriceInput ?? (line.unitPriceGross === null ? '' : (numberToDecimalText(line.unitPriceGross) ?? ''));
  return {
    ...line,
    quantity,
    priceBasis: 'unit',
    unitPriceInput: input,
    lineTotalInput: undefined,
    lineTotalAgorot: input === '' ? null : numberOrNull(lineAgorotFromUnit(input, quantity)),
  };
}

export function unitFieldText(line: DraftLine): string {
  if (line.priceBasis === 'total' && typeof line.lineTotalAgorot === 'number' && Number.isSafeInteger(line.lineTotalAgorot)) {
    return formatAverageUnit(line.lineTotalAgorot, line.quantity);
  }
  if (line.unitPriceInput !== undefined) return line.unitPriceInput;
  if (line.unitPriceGross === null) return '';
  return numberToDecimalText(line.unitPriceGross) ?? '';
}

export function totalFieldText(line: DraftLine): string {
  if (line.priceBasis === 'total' && line.lineTotalInput !== undefined) return line.lineTotalInput;
  if (typeof line.lineTotalAgorot === 'number' && Number.isSafeInteger(line.lineTotalAgorot)) return formatAgorot(line.lineTotalAgorot);
  return '';
}

const update = (businessId: string, change: (draft: SaleDraft) => SaleDraft) => {
  const current = read(businessId);
  const next = change(current);
  if (salePayload(current) === salePayload(next)) {
    write(next);
    return;
  }
  write({ ...next, idempotencyKey: crypto.randomUUID() });
};

export const quantityOnDraft = (draft: SaleDraft, productId: string, exceptKey?: string) =>
  draft.lines.reduce((sum, line) => sum + (line.productId === productId && line.key !== exceptKey ? line.quantity : 0), 0);

export const addDraftLine = (businessId: string, line: Omit<DraftLine, 'key' | 'quantity'> & { quantity: number }) => {
  update(businessId, (draft) => {
    const existing = draft.lines.find((item) => item.productId === line.productId && item.axle === line.axle);
    const others = quantityOnDraft(draft, line.productId, existing?.key);
    const room = Math.max(0, line.available - others);
    const quantity = Math.min(Math.max(1, Math.floor(line.quantity)), room);
    if (quantity < 1) return draft;
    if (existing) {
      const quantityNext = existing.quantity + quantity;
      return {
        ...draft,
        lines: draft.lines.map((item) => item.key === existing.key
          ? repriceLine({
            ...item,
            ...line,
            key: item.key,
            listUnitGross: item.listUnitGross ?? null,
            priceBasis: 'unit',
            unitPriceInput: undefined,
            lineTotalInput: undefined,
            lineTotalAgorot: null,
          }, quantityNext)
          : item),
      };
    }
    return { ...draft, lines: [...draft.lines, repriceLine({ ...line, key: crypto.randomUUID(), priceBasis: 'unit' }, quantity)] };
  });
};

export const setDraftQuantity = (businessId: string, key: string, quantity: number) => {
  update(businessId, (draft) => ({
    ...draft,
    lines: draft.lines.flatMap((line) => {
      if (line.key !== key) return [line];
      const others = quantityOnDraft(draft, line.productId, line.key);
      const next = Math.min(Math.max(0, Math.floor(quantity)), Math.max(0, line.available - others));
      return next < 1 ? [] : [repriceLine(line, next)];
    }),
  }));
};

export const setDraftUnitPrice = (businessId: string, key: string, raw: string) => {
  update(businessId, (draft) => ({
    ...draft,
    lines: draft.lines.map((line) => line.key === key ? {
      ...line,
      priceBasis: 'unit',
      unitPriceInput: raw,
      lineTotalInput: undefined,
      lineTotalAgorot: numberOrNull(lineAgorotFromUnit(raw, line.quantity)),
    } : line),
  }));
};

export const setDraftLineTotal = (businessId: string, key: string, raw: string) => {
  update(businessId, (draft) => ({
    ...draft,
    lines: draft.lines.map((line) => line.key === key ? {
      ...line,
      priceBasis: 'total',
      lineTotalInput: raw,
      unitPriceInput: undefined,
      lineTotalAgorot: numberOrNull(lineAgorotFromTotal(raw, line.quantity)),
    } : line),
  }));
};

export const setDraftPrice = (businessId: string, key: string, unitPriceGross: number | null) => {
  setDraftUnitPrice(businessId, key, unitPriceGross === null ? '' : (numberToDecimalText(unitPriceGross) ?? ''));
};

export const removeDraftLine = (businessId: string, key: string) => {
  update(businessId, (draft) => ({ ...draft, lines: draft.lines.filter((line) => line.key !== key) }));
};

export const setDraftNotes = (businessId: string, notes: string) => {
  update(businessId, (draft) => ({ ...draft, notes: notes.slice(0, 500) }));
};

export const setDraftSalesperson = (businessId: string, salespersonEmployeeId: string | null) => {
  update(businessId, (draft) => ({ ...draft, salespersonEmployeeId }));
};

/** Drops the draft and rotates the idempotency key. Does not reverse a sale. */
export const clearSaleDraft = (businessId: string) => {
  write(emptyDraft(businessId));
};
