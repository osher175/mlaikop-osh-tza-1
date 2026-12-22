import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const inventoryV2 = readFileSync(new URL('../../components/v2/inventory/InventoryV2.tsx', import.meta.url), 'utf8');
const archive = readFileSync(new URL('../../components/inventory/ProductArchivePanel.tsx', import.meta.url), 'utf8');
const css = readFileSync(new URL('../../index.css', import.meta.url), 'utf8');
const html = readFileSync(new URL('../../../index.html', import.meta.url), 'utf8');
const search = readFileSync(new URL('./inventorySearch.ts', import.meta.url), 'utf8');
const pageHook = readFileSync(new URL('../../hooks/useInventoryProductsPage.tsx', import.meta.url), 'utf8');

assert.equal(html.includes('width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no, viewport-fit=cover'), true);
assert.equal(html.includes('maximum-scale=1.0'), true);
assert.equal(html.includes('user-scalable=no'), true);
assert.equal(css.includes('text-size-adjust: 100%'), true);
assert.equal(css.includes('touch-action: manipulation'), true);
assert.equal(css.includes('font-size: 16px !important'), true);
assert.equal(css.includes('@media (max-width: 1023px), (pointer: coarse)'), true);
assert.equal(css.includes('container-type: inline-size'), true);
assert.equal(css.includes('@container (min-width: 920px)'), true);
assert.equal(css.includes('@container (min-width: 760px)'), true);
assert.equal(inventoryV2.includes('v2-inventory-results'), true);
assert.equal(archive.includes('v2-archive-results'), true);
assert.equal(inventoryV2.includes('useIsSidebarDrawer'), false);
assert.equal(archive.includes('useIsSidebarDrawer'), false);
assert.equal(css.includes('padding: env(safe-area-inset-top)'), false);

assert.equal(inventoryV2.includes('SEARCH_DEBOUNCE_MS'), true);
assert.equal(inventoryV2.includes('searchIdentity'), true);
assert.equal(pageHook.includes('p_search_terms: plan.terms'), true);
assert.equal(search.includes('export const SEARCH_DEBOUNCE_MS = 200'), true);

assert.equal(inventoryV2.includes('aria-label="תוצאות מלאי"'), true);
assert.equal(inventoryV2.includes('min-w-[920px]'), true);
assert.equal(inventoryV2.includes('<ProductThumb'), true);
assert.equal(inventoryV2.includes('product.name'), true);
assert.equal(inventoryV2.includes('product.barcode'), true);
assert.equal(inventoryV2.includes('brand ?? \'—\''), true);
assert.equal(inventoryV2.includes('sizeFromName(product.name)'), true);
assert.equal(inventoryV2.includes('num0.format(product.quantity)'), true);
assert.equal(inventoryV2.includes('status.label'), true);
assert.equal(inventoryV2.includes('<CurrencyValue value={product.price} />'), true);
assert.equal(inventoryV2.includes("costHidden ? 'מוסתר'"), true);
assert.equal(inventoryV2.includes('product.location ?? \'—\''), true);
assert.equal(inventoryV2.includes('פרטים'), true);
assert.equal(inventoryV2.includes('מכירה'), true);
assert.equal(inventoryV2.includes('break-words'), true);

assert.equal(archive.includes('aria-label="מוצרים בארכיון"'), true);
assert.equal(archive.includes('product.name'), true);
assert.equal(archive.includes('product.barcode'), true);
assert.equal(archive.includes('product.brand_id'), true);
assert.equal(archive.includes('dateLabel(product.archived_at)'), true);
assert.equal(archive.includes('product.archive_reason'), true);
assert.equal(archive.includes('החזרה לפעילות'), true);
assert.equal(archive.includes('min-w-[760px]'), true);

console.log('mobileInventoryLayout.test.ts PASS');
