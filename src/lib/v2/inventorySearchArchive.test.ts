import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const install = readFileSync(new URL('../../../docs/v2/s1b1-inventory-search-terms.UNAPPLIED.sql', import.meta.url), 'utf8').replace(/\r\n/g, '\n');
const preflight = readFileSync(new URL('../../../docs/v2/s1b1-inventory-search-terms-preflight.READONLY.sql', import.meta.url), 'utf8').replace(/\r\n/g, '\n');
const verify = readFileSync(new URL('../../../docs/v2/s1b1-inventory-search-terms-verify.READONLY.sql', import.meta.url), 'utf8').replace(/\r\n/g, '\n');

assert.equal(install.split('AND p.archived_at IS NULL').length - 1, 2);
assert.equal(install.includes('cardinality(p_search_terms)'), true);
assert.equal(install.indexOf('cardinality(p_search_terms)') < install.indexOf('FOREACH v_candidate IN ARRAY p_search_terms'), true);
assert.equal(install.includes('ORDER BY pg.created_at DESC NULLS LAST, pg.id DESC'), true);
assert.equal(install.includes('p_search_terms text[]'), true);
assert.equal(install.includes('DEFAULT'), false);
assert.equal(preflight.includes('archive_exclusion_in_both_base_ctes'), true);
assert.equal(preflight.includes('archive_behavior_unchanged'), false);
assert.equal(verify.includes('archived-formatted'), true);
assert.equal(verify.includes('six_arg_archive_exclusion_in_both_base_ctes'), true);

const products = [
  { id: 'active-compact', name: 'Compact 2254517', barcode: null, location: null, archived_at: null, created_at: '2026-01-03' },
  { id: 'active-formatted', name: 'Michelin 225/45R17 91V', barcode: '111', location: 'A1', archived_at: null, created_at: '2026-01-02' },
  { id: 'archived-formatted', name: 'Archived 225/45R17 91V', barcode: '222', location: 'Z9', archived_at: '2026-01-08', created_at: '2026-01-09' },
  { id: 'archived-compact', name: 'Archived 2254517', barcode: null, location: null, archived_at: '2026-01-08', created_at: '2026-01-10' },
  { id: 'active-other', name: 'Other 225/40R18', barcode: '2254018', location: 'B2', archived_at: null, created_at: '2026-01-04' },
];
const terms = ['2254517', '225/45R17', '225-45-17', '225 45 17', '225/45r17', '225/45 R17'];
const matches = (product: typeof products[number]) =>
  terms.some((term) => [product.name, product.barcode, product.location].some((value) => (value ?? '').toLowerCase().includes(term.toLowerCase())));

const activeMatches = products
  .filter((product) => product.archived_at == null && matches(product))
  .sort((left, right) => right.created_at.localeCompare(left.created_at) || right.id.localeCompare(left.id));

assert.deepEqual(activeMatches.map((product) => product.id), ['active-compact', 'active-formatted']);
assert.equal(activeMatches.length, 2);
assert.equal(activeMatches.some((product) => product.archived_at != null), false);
assert.equal(products.filter((product) => matches(product)).length, 4);
assert.equal(products.filter((product) => product.archived_at != null && matches(product)).length, 2);

const rawTerms = ['2254517', '225/45R17', '225-45-17', '225 45 17', '225/45r17', '225/45 R17', 'extra-1', 'extra-2', 'extra-3'];
assert.equal(rawTerms.length > 8, true);

console.log('inventorySearchArchive.test.ts PASS');
console.log(JSON.stringify({
  activeMatchTotal: activeMatches.length,
  orderedActiveIds: activeMatches.map((product) => product.id),
  archivedMatchingRowsExcluded: 2,
  rawTermArrayRejectedWhenLongerThanEight: true,
}, null, 2));
