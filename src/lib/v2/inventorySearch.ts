/** Shared inventory and sales search identity. Literal text search stays available. */

export const SEARCH_DEBOUNCE_MS = 200;

export interface TireSizeIntent {
  width: number;
  aspect: number;
  rim: number;
}

export interface SearchableProduct {
  id: string;
  name: string;
  barcode: string | null;
  location?: string | null;
  created_at?: string | null;
}

const WIDTH_MIN = 125;
const WIDTH_MAX = 355;
const ASPECT_MIN = 25;
const ASPECT_MAX = 85;
const RIM_MIN = 12;
const RIM_MAX = 24;

const validSize = (width: number, aspect: number, rim: number) =>
  Number.isInteger(width) && width >= WIDTH_MIN && width <= WIDTH_MAX && width % 5 === 0
  && Number.isInteger(aspect) && aspect >= ASPECT_MIN && aspect <= ASPECT_MAX && aspect % 5 === 0
  && Number.isInteger(rim) && rim >= RIM_MIN && rim <= RIM_MAX;

const sizeOf = (width: string, aspect: string, rim: string): TireSizeIntent | null => {
  const intent = { width: Number(width), aspect: Number(aspect), rim: Number(rim) };
  return validSize(intent.width, intent.aspect, intent.rim) ? intent : null;
};

/** Recognize a complete passenger size. Other text, including longer barcodes, stays literal. */
export const parseCompleteTireSize = (input: string): TireSizeIntent | null => {
  const value = input.trim();
  if (!value) return null;
  const formatted = value.match(/^(\d{3})\s*\/\s*(\d{2})\s*R\s*(\d{2})$/i);
  if (formatted) return sizeOf(formatted[1], formatted[2], formatted[3]);
  const separated = value.match(/^(\d{3})[-\s]+(\d{2})[-\s]+(\d{2})$/);
  if (separated) return sizeOf(separated[1], separated[2], separated[3]);
  const compact = value.match(/^(\d{3})(\d{2})(\d{2})$/);
  if (compact) return sizeOf(compact[1], compact[2], compact[3]);
  return null;
};

export const formatTireSize = (size: TireSizeIntent) => `${size.width}/${size.aspect}R${size.rim}`;

export const compactTireSize = (size: TireSizeIntent) => `${size.width}${size.aspect}${size.rim}`;

/** Terms sent to the existing single-term search. Equivalent size spellings share one intent. */
export const tireSizeSearchTerms = (input: string): string[] => {
  const literal = input.trim();
  if (!literal) return [];
  const size = parseCompleteTireSize(literal);
  if (!size) return [literal];
  const terms: string[] = [];
  const seen = new Set<string>();
  for (const term of [
    literal,
    compactTireSize(size),
    formatTireSize(size),
    `${size.width}/${size.aspect} R${size.rim}`,
    `${size.width}-${size.aspect}-${size.rim}`,
    `${size.width} ${size.aspect} ${size.rim}`,
  ]) {
    const key = term.toLowerCase();
    if (!term || seen.has(key)) continue;
    seen.add(key);
    terms.push(term);
  }
  return terms;
};

/** Interactive inventory RPC search stays on the typed term until the API accepts equivalent terms. */
export const inventoryRpcSearchTerm = (input: string) => input.trim();

export const inventoryRpcSearchPlan = (input: string) => {
  const search = input.trim();
  if (!parseCompleteTireSize(search)) {
    return { mode: 'literal' as const, search, terms: search ? [search] : [] };
  }
  const terms = tireSizeSearchTerms(search);
  if (terms.length === 0 || terms.length > 8) {
    throw new Error('search terms are invalid');
  }
  return { mode: 'equivalent' as const, search, terms };
};

export const searchIdentity = (input: string) => {
  const size = parseCompleteTireSize(input);
  return size ? `size:${formatTireSize(size)}` : input.trim();
};

export const sanitizeSearchTerm = (term: string) => term.replace(/[%_,()]/g, '').trim();

const includesTerm = (product: SearchableProduct, term: string) => {
  const needle = term.trim().toLowerCase();
  if (!needle) return true;
  return [product.name, product.barcode, product.location].some((value) => (value ?? '').toLowerCase().includes(needle));
};

/** A complete size matches width, aspect and rim. Literal barcode and text matches stay valid. */
export const productMatchesSearch = (product: SearchableProduct, input: string) => {
  const terms = tireSizeSearchTerms(input);
  if (terms.length === 0) return true;
  if (terms.some((term) => includesTerm(product, term))) return true;
  const size = parseCompleteTireSize(input);
  if (!size) return false;
  const compact = compactTireSize(size);
  const nameDigits = product.name.replace(/\D/g, '');
  const barcodeDigits = (product.barcode ?? '').replace(/\D/g, '');
  return nameDigits.includes(compact) || barcodeDigits.includes(compact);
};

export const compareInventoryOrder = (left: SearchableProduct, right: SearchableProduct) => {
  if (left.created_at == null && right.created_at != null) return 1;
  if (left.created_at != null && right.created_at == null) return -1;
  const byDate = (right.created_at ?? '').localeCompare(left.created_at ?? '');
  return byDate || right.id.localeCompare(left.id);
};

export const mergeSearchPages = <T extends SearchableProduct>(pages: T[][]) => {
  const unique = new Map<string, T>();
  for (const page of pages) {
    for (const item of page) unique.set(item.id, item);
  }
  return [...unique.values()].sort(compareInventoryOrder);
};

export const pageMergedResults = <T>(items: T[], limit: number, offset: number) => ({
  items: items.slice(offset, offset + limit),
  total: items.length,
});

export const searchInputPending = (raw: string, debounced: string) => raw !== debounced;

export const canKeepPlaceholder = (
  previous: { search: string; stockFilter: string; pageSize: number } | undefined,
  next: { search: string; stockFilter: string; pageSize: number },
) => Boolean(
  previous
  && previous.search === next.search
  && previous.stockFilter === next.stockFilter
  && previous.pageSize === next.pageSize,
);

export const isAbortError = (error: unknown) => {
  if (!error || typeof error !== 'object') return false;
  const value = error as { name?: string; message?: string; code?: string };
  return value.name === 'AbortError' || value.code === 'ABORT_ERR' || /abort/i.test(value.message ?? '');
};

export const salesSearchView = (input: {
  raw: string;
  debounced: string;
  pending: boolean;
  failed: boolean;
  resultCount: number;
}) => {
  if (!input.raw.trim()) return 'prompt' as const;
  if (input.raw !== input.debounced || input.pending) return 'pending' as const;
  if (input.failed) return 'error' as const;
  if (input.resultCount === 0) return 'empty' as const;
  return 'results' as const;
};
