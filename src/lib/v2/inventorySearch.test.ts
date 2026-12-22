import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  SEARCH_DEBOUNCE_MS,
  canKeepPlaceholder,
  compactTireSize,
  formatTireSize,
  isAbortError,
  mergeSearchPages,
  pageMergedResults,
  inventoryRpcSearchPlan,
  inventoryRpcSearchTerm,
  parseCompleteTireSize,
  productMatchesSearch,
  salesSearchView,
  searchIdentity,
  searchInputPending,
  tireSizeSearchTerms,
} from './inventorySearch.ts';

const size = { width: 225, aspect: 45, rim: 17 };
const forms = ['2254517', '225/45R17', '225/45r17', '225-45-17', '225 45 17', '225/45 R17'];

for (const form of forms) {
  assert.deepEqual(parseCompleteTireSize(form), size, form);
  assert.equal(searchIdentity(form), 'size:225/45R17', form);
}

assert.deepEqual(parseCompleteTireSize('195/65R15'), { width: 195, aspect: 65, rim: 15 });
assert.deepEqual(parseCompleteTireSize('2055516'), { width: 205, aspect: 55, rim: 16 });
assert.equal(parseCompleteTireSize('4019238055887'), null);
assert.equal(parseCompleteTireSize('1234567'), null);
assert.equal(parseCompleteTireSize('225'), null);
assert.equal(parseCompleteTireSize('22545'), null);
assert.equal(parseCompleteTireSize('Michelin'), null);
assert.equal(parseCompleteTireSize('315/80R22.5'), null);
assert.equal(parseCompleteTireSize('385/65R22.5'), null);
assert.equal(parseCompleteTireSize('11R22.5'), null);
assert.equal(parseCompleteTireSize('33x12.50R15'), null);
assert.equal(inventoryRpcSearchTerm('2254517'), '2254517');
assert.equal(inventoryRpcSearchTerm('  225/45R17  '), '225/45R17');
assert.equal(inventoryRpcSearchPlan('225').mode, 'literal');
assert.equal(inventoryRpcSearchPlan('2254517').mode, 'equivalent');
assert.equal(inventoryRpcSearchPlan('225/45R17').mode, 'equivalent');
assert.deepEqual(
  [...inventoryRpcSearchPlan('2254517').terms].map((term) => term.toLowerCase()).sort(),
  [...inventoryRpcSearchPlan('225/45R17').terms].map((term) => term.toLowerCase()).sort(),
);
assert.equal(inventoryRpcSearchPlan('2254517').terms.length <= 8, true);
assert.equal(inventoryRpcSearchPlan('2254517').terms[0], '2254517');
assert.equal(searchIdentity('2254517'), searchIdentity('225/45 R17'));
assert.equal(inventoryRpcSearchPlan('315/80R22.5').mode, 'literal');
assert.equal(inventoryRpcSearchPlan('').mode, 'literal');
assert.deepEqual(tireSizeSearchTerms('315/80R22.5'), ['315/80R22.5']);
assert.deepEqual(tireSizeSearchTerms('11R22.5'), ['11R22.5']);
assert.deepEqual(tireSizeSearchTerms('33x12.50R15'), ['33x12.50R15']);
assert.deepEqual(tireSizeSearchTerms('4019238055887'), ['4019238055887']);
assert.equal(searchIdentity('  Michelin  '), 'Michelin');
assert.equal(SEARCH_DEBOUNCE_MS, 200);

const formatted = { id: 'a', name: 'Michelin 225/45R17 91V', barcode: '111', location: 'A1', created_at: '2026-01-02' };
const compact = { id: 'b', name: 'Compact 2254517', barcode: null, location: null, created_at: '2026-01-03' };
const spaced = { id: 'f', name: 'Stored 225 45 17', barcode: null, location: null, created_at: '2026-01-06' };
const hyphenated = { id: 'g', name: 'Stored 225-45-17', barcode: null, location: null, created_at: '2026-01-07' };
const other = { id: 'c', name: 'Other 225/40R18', barcode: '2254018', location: 'B2', created_at: '2026-01-04' };
const barcode = { id: 'd', name: 'שמן 5W30', barcode: '4019238055887', location: 'מדף שמן', created_at: '2026-01-01' };
const brand = { id: 'e', name: 'Continental Eco Contact', barcode: null, location: 'C3', created_at: '2026-01-05' };

for (const form of forms) {
  assert.equal(productMatchesSearch(formatted, form), true, form);
  assert.equal(productMatchesSearch(compact, form), true, form);
  assert.equal(productMatchesSearch(spaced, form), true, form);
  assert.equal(productMatchesSearch(hyphenated, form), true, form);
  assert.equal(productMatchesSearch(other, form), false, form);
}
assert.equal(productMatchesSearch(barcode, '4019238055887'), true);
assert.equal(productMatchesSearch(formatted, '4019238055887'), false);
assert.equal(productMatchesSearch(brand, 'Continental'), true);
assert.equal(productMatchesSearch(brand, 'Eco Contact'), true);
assert.equal(productMatchesSearch(barcode, 'מדף שמן'), true);
assert.equal(productMatchesSearch(formatted, '225'), true);
assert.equal(productMatchesSearch(other, '225'), true);
assert.equal(productMatchesSearch(formatted, ''), true);
assert.equal(productMatchesSearch({ id: 'h', name: 'Width 225', barcode: '4517', location: null }, '2254517'), false);
assert.equal(productMatchesSearch({ id: 'i', name: 'Other 225/40R18', barcode: '992254517001', location: 'B2' }, '2254517'), true);
assert.equal(productMatchesSearch({ id: 'j', name: 'Other 225/40R18', barcode: '2254018', location: '2254517' }, '2254517'), true);
assert.equal(productMatchesSearch(barcode, '4019238055887'), true);
assert.deepEqual(tireSizeSearchTerms('2254517').sort(), ['225 45 17', '225-45-17', '225/45 R17', '225/45R17', '2254517'].sort());
assert.deepEqual(tireSizeSearchTerms('225/45R17').sort(), ['225 45 17', '225-45-17', '225/45 R17', '225/45R17', '2254517'].sort());
assert.deepEqual(tireSizeSearchTerms('225/45r17').sort(), ['225 45 17', '225-45-17', '225/45 R17', '225/45r17', '2254517'].sort());
assert.equal(formatTireSize(size), '225/45R17');
assert.equal(compactTireSize(size), '2254517');

const merged = mergeSearchPages([
  [formatted, other],
  [compact, formatted],
]);
assert.deepEqual(merged.map((row) => row.id), ['c', 'b', 'a']);
assert.deepEqual(pageMergedResults(merged, 2, 0), { items: [other, compact], total: 3 });
assert.deepEqual(pageMergedResults(merged, 2, 2), { items: [formatted], total: 3 });

assert.equal(searchInputPending('2254', '225'), true);
assert.equal(searchInputPending('2254517', '2254517'), false);
assert.equal(canKeepPlaceholder(
  { search: 'size:225/45R17', stockFilter: 'all', pageSize: 20 },
  { search: 'size:225/45R17', stockFilter: 'all', pageSize: 20 },
), true);
assert.equal(canKeepPlaceholder(
  { search: '225', stockFilter: 'all', pageSize: 20 },
  { search: '2254517', stockFilter: 'all', pageSize: 20 },
), false);
assert.equal(canKeepPlaceholder(
  { search: 'size:225/45R17', stockFilter: 'all', pageSize: 20 },
  { search: 'size:225/45R17', stockFilter: 'inStock', pageSize: 20 },
), false);

assert.equal(salesSearchView({ raw: '', debounced: '225', pending: true, failed: false, resultCount: 3 }), 'prompt');
assert.equal(salesSearchView({ raw: '2254', debounced: '225', pending: false, failed: false, resultCount: 3 }), 'pending');
assert.equal(salesSearchView({ raw: '2254517', debounced: '2254517', pending: true, failed: false, resultCount: 0 }), 'pending');
assert.equal(salesSearchView({ raw: '2254517', debounced: '2254517', pending: false, failed: true, resultCount: 0 }), 'error');
assert.equal(salesSearchView({ raw: '2254517', debounced: '2254517', pending: true, failed: false, resultCount: 0 }), 'pending');
assert.equal(salesSearchView({ raw: '2254517', debounced: '2254517', pending: false, failed: false, resultCount: 2 }), 'results');
assert.equal(salesSearchView({ raw: '2254517', debounced: '2254517', pending: false, failed: false, resultCount: 0 }), 'empty');

const schedule = (steps: Array<{ at: number; value: string }>, delay: number) => {
  let committed = '';
  let timer: { at: number; value: string } | null = null;
  const seen: string[] = [];
  for (const step of steps) {
    if (timer && step.at >= timer.at) {
      committed = timer.value;
      seen.push(committed);
      timer = null;
    }
    timer = { at: step.at + delay, value: step.value };
  }
  if (timer) {
    committed = timer.value;
    seen.push(committed);
  }
  return seen;
};

assert.deepEqual(schedule([
  { at: 0, value: '2' },
  { at: 40, value: '22' },
  { at: 80, value: '225' },
  { at: 120, value: '2254' },
  { at: 160, value: '22545' },
  { at: 200, value: '225451' },
  { at: 240, value: '2254517' },
], SEARCH_DEBOUNCE_MS), ['2254517']);

assert.deepEqual(schedule([
  { at: 0, value: '225' },
  { at: 250, value: '2254' },
  { at: 290, value: '22545' },
  { at: 330, value: '225451' },
  { at: 370, value: '2254517' },
], SEARCH_DEBOUNCE_MS), ['225', '2254517']);

const applyLatest = (responses: Array<{ id: number; search: string; delay: number }>, active: string) => {
  const ordered = [...responses].sort((left, right) => left.delay - right.delay);
  let shown: string | null = null;
  for (const response of ordered) {
    if (response.search === active) shown = response.search;
  }
  return shown;
};
assert.equal(applyLatest([
  { id: 1, search: '225', delay: 400 },
  { id: 2, search: '2254517', delay: 80 },
], '2254517'), '2254517');

assert.equal(isAbortError({ name: 'AbortError', message: 'Aborted' }), true);
assert.equal(isAbortError({ message: 'network down' }), false);

const saleRow = { quantity: 2, onDraft: 2 };
assert.equal(saleRow.quantity - saleRow.onDraft < 1, true);

const completion = readFileSync(new URL('../../hooks/useCatalogCompletion.tsx', import.meta.url), 'utf8');
const pageHook = readFileSync(new URL('../../hooks/useInventoryProductsPage.tsx', import.meta.url), 'utf8');
const inventoryV2 = readFileSync(new URL('../../components/v2/inventory/InventoryV2.tsx', import.meta.url), 'utf8');
const saleV2 = readFileSync(new URL('../../components/v2/sale/QuickSaleV2.tsx', import.meta.url), 'utf8');
assert.equal(completion.includes('productMatchesSearch(product, search)'), true);
assert.equal(completion.includes('stockMatches(product.quantity, threshold, stock)'), true);
assert.equal(productMatchesSearch(formatted, '2254517') && formatted.name.includes('225/45R17'), true);
assert.equal(pageHook.includes('fetchAllForTerm'), false);
assert.equal(pageHook.includes('inventoryRpcSearchPlan'), true);
assert.equal(pageHook.includes('p_search_terms: plan.terms'), true);
assert.equal(pageHook.includes("queryKey: ['inventory-products-page', businessId, searchKey, stockFilter, page, pageSize]"), true);
assert.equal(pageHook.includes('searchIdentity(search)'), true);
assert.equal(pageHook.includes('abortSignal(signal)'), true);
assert.equal(pageHook.includes('catch'), false);
assert.equal(inventoryV2.includes('SEARCH_DEBOUNCE_MS'), true);
assert.equal(inventoryV2.includes('searchPending'), true);
assert.equal(saleV2.includes('SEARCH_DEBOUNCE_MS'), true);
assert.equal(saleV2.includes("searchView === 'results'"), true);

const pageSize = 20;
const fixtureCatalog = Array.from({ length: 45 }, (_, index) => ({
  id: String(index),
  name: index < 25 ? `Compact 2254517 ${index}` : `Michelin 225/45R17 ${index}`,
  barcode: null,
  location: null,
}));
const literalPage = fixtureCatalog.filter((product) => (product.name ?? '').includes(inventoryRpcSearchTerm('2254517'))).slice(0, pageSize);
assert.equal(literalPage.length, 20);
assert.equal(fixtureCatalog.filter((product) => product.name.includes('2254517')).length > pageSize, true);
assert.equal(fixtureCatalog.some((product) => product.name.includes('225/45R17') && !product.name.includes('2254517')), true);

console.log('inventorySearch.test.ts PASS');
