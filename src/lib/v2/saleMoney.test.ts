import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { hebrewSaleError } from '@/lib/v2/saleErrors';
import {
  addDraftLine, clearSaleDraft, getSaleDraft, normalizeDraftLine, setDraftLineTotal, setDraftQuantity, setDraftUnitPrice, type DraftLine,
} from '@/lib/v2/saleDraft';
import { quoteDraft } from '@/lib/v2/saleQuote';
import { quickSaleLinePayload } from '@/lib/v2/quickSaleWrite';
import {
  formatAverageUnit, netAgorotFromGross, resolveLineMoney, SALE_MONEY_MESSAGES, vatAgorotFromGross,
} from '@/lib/v2/saleMoney';

const businessId = 'exact-sale-line-total';

const paid = (line: DraftLine) => {
  const money = resolveLineMoney(line);
  if (money.ok === false) assert.fail(money.message);
  return money.totalText;
};

const blank = (patch: Partial<DraftLine>): DraftLine => ({
  key: 'line',
  productId: 'product',
  name: 'צמיג',
  barcode: null,
  quantity: 1,
  available: 20,
  unitPriceGross: null,
  listUnitGross: null,
  unitCost: 100,
  axle: 'single',
  ...patch,
});

clearSaleDraft(businessId);

const add = (patch: Partial<DraftLine> & { quantity: number }) => {
  addDraftLine(businessId, {
    productId: patch.productId ?? 'product',
    name: 'צמיג',
    barcode: null,
    available: patch.available ?? 20,
    unitPriceGross: patch.unitPriceGross ?? null,
    listUnitGross: patch.listUnitGross ?? null,
    unitCost: patch.unitCost === undefined ? 100 : patch.unitCost,
    axle: patch.axle ?? 'single',
    quantity: patch.quantity,
  });
  const draft = getSaleDraft(businessId);
  assert.ok(draft);
  return draft.lines[draft.lines.length - 1];
};

clearSaleDraft(businessId);
const produced = add({ quantity: 3, unitPriceGross: 0, unitCost: 100, listUnitGross: 800 });
setDraftUnitPrice(businessId, produced.key, '216.666');
const producedDraft = getSaleDraft(businessId);
assert.ok(producedDraft);
const producedLine = producedDraft.lines[0];
const producedMoney = resolveLineMoney(producedLine);
assert.equal(producedMoney.ok, true);
if (producedMoney.ok) {
  assert.equal(producedMoney.totalText, '650.00');
  assert.equal(producedMoney.storedUnitText, '216.67');
  assert.equal(producedMoney.netText, '550.85');
  assert.equal(producedMoney.vatText, '99.15');
}
assert.equal(quoteDraft(producedDraft.lines).grossText, '650.00');
assert.equal(quoteDraft(producedDraft.lines).netText, '550.85');
assert.equal(quoteDraft(producedDraft.lines).vatText, '99.15');
assert.equal(quoteDraft(producedDraft.lines).knownProfitText, '250.85');
const producedPayload = quickSaleLinePayload({ ...producedDraft, salespersonEmployeeId: 'seller' });
assert.equal(producedPayload[0].line_total_gross, '650.00');
assert.equal(producedPayload[0].unit_price_gross, '216.67');

clearSaleDraft(businessId);
const total650 = add({ quantity: 3, unitPriceGross: 0, unitCost: 80 });
setDraftLineTotal(businessId, total650.key, '650.00');
assert.equal(paid(getSaleDraft(businessId)!.lines[0]), '650.00');
assert.equal(formatAverageUnit(65000, 3), '216.666667');

clearSaleDraft(businessId);
const total100 = add({ quantity: 3, unitPriceGross: 0, unitCost: 10 });
setDraftLineTotal(businessId, total100.key, '100.00');
assert.equal(paid(getSaleDraft(businessId)!.lines[0]), '100.00');

clearSaleDraft(businessId);
const total1500 = add({ quantity: 4, unitPriceGross: 0, unitCost: 100 });
setDraftLineTotal(businessId, total1500.key, '1,500.00');
assert.equal(paid(getSaleDraft(businessId)!.lines[0]), '1500.00');

clearSaleDraft(businessId);
const unit720 = add({ quantity: 2, unitPriceGross: 0, unitCost: 100 });
setDraftUnitPrice(businessId, unit720.key, '720.00');
assert.equal(paid(getSaleDraft(businessId)!.lines[0]), '1440.00');

clearSaleDraft(businessId);
const unit380 = add({ quantity: 1, unitPriceGross: 0, unitCost: 100 });
setDraftUnitPrice(businessId, unit380.key, '380.00');
assert.equal(paid(getSaleDraft(businessId)!.lines[0]), '380.00');

clearSaleDraft(businessId);
add({ quantity: 3, productId: 'a', unitPriceGross: 0, unitCost: 100, axle: 'front' });
add({ quantity: 2, productId: 'b', unitPriceGross: 0, unitCost: 50, axle: 'rear' });
add({ quantity: 1, productId: 'c', unitPriceGross: 0, unitCost: 0, axle: 'single' });
const mixed = getSaleDraft(businessId)!;
setDraftLineTotal(businessId, mixed.lines[0].key, '650.00');
setDraftUnitPrice(businessId, mixed.lines[1].key, '720.00');
setDraftUnitPrice(businessId, mixed.lines[2].key, '380');
const mixedDraft = getSaleDraft(businessId)!;
const mixedQuote = quoteDraft(mixedDraft.lines);
assert.equal(mixedQuote.grossText, '2470.00');
assert.equal(mixedQuote.units, 6);
assert.equal(mixedQuote.costComplete, true);
const mixedPayload = quickSaleLinePayload(mixedDraft);
assert.deepEqual(mixedPayload.map((line) => line.line_total_gross), ['650.00', '1440.00', '380.00']);

clearSaleDraft(businessId);
const kept = add({ quantity: 3, unitPriceGross: 200, unitCost: 10 });
const keyBefore = getSaleDraft(businessId)!.idempotencyKey;
setDraftLineTotal(businessId, kept.key, '100.00');
setDraftQuantity(businessId, kept.key, 4);
const keptDraft = getSaleDraft(businessId)!;
assert.notEqual(keptDraft.idempotencyKey, keyBefore);
assert.equal(keptDraft.lines[0].quantity, 4);
assert.equal(keptDraft.lines[0].priceBasis, 'total');
assert.equal(paid(keptDraft.lines[0]), '100.00');

const oldDraft = normalizeDraftLine(blank({ quantity: 3, unitPriceGross: 216.666, unitCost: 100 }));
assert.equal(oldDraft.priceBasis, 'unit');
assert.equal(paid(oldDraft), '650.00');

assert.equal(paid(blank({ quantity: 2, priceBasis: 'unit', unitPriceInput: '0', unitPriceGross: 0, unitCost: 15 })), '0.00');
assert.equal(quoteDraft([blank({ quantity: 2, priceBasis: 'unit', unitPriceInput: '0', unitPriceGross: 0, unitCost: 15 })]).costComplete, true);

const rejected = [
  ['-1', 'unit', SALE_MONEY_MESSAGES.unitNegative],
  ['Infinity', 'unit', SALE_MONEY_MESSAGES.unitNotNumber],
  ['NaN', 'unit', SALE_MONEY_MESSAGES.unitNotNumber],
  ['abc', 'total', SALE_MONEY_MESSAGES.totalNotNumber],
  ['-5', 'total', SALE_MONEY_MESSAGES.totalNegative],
  ['650.001', 'total', SALE_MONEY_MESSAGES.totalScale],
] as const;
for (const [raw, basis, message] of rejected) {
  const line = basis === 'unit'
    ? blank({ quantity: 3, priceBasis: 'unit', unitPriceInput: raw, unitPriceGross: null })
    : blank({ quantity: 3, priceBasis: 'total', lineTotalInput: raw, unitPriceGross: null });
  const result = resolveLineMoney(line);
  assert.equal(result.ok, false);
  if (result.ok === false) assert.equal(result.message, message);
}
assert.equal(resolveLineMoney(blank({ quantity: 0, priceBasis: 'unit', unitPriceInput: '10' })).ok, false);
const badQuantity = resolveLineMoney(blank({ quantity: 1.5, priceBasis: 'unit', unitPriceInput: '10' }));
assert.equal(badQuantity.ok, false);
if (badQuantity.ok === false) assert.equal(badQuantity.message, SALE_MONEY_MESSAGES.quantity);

assert.equal(netAgorotFromGross(65000n), 55085n);
assert.equal(vatAgorotFromGross(65000n), 9915n);
assert.equal(hebrewSaleError({ message: 'invalid sale line total' }), 'סכום השורה אינו תקין. העסקה לא נשמרה.');
assert.equal(hebrewSaleError({ message: 'insufficient stock' }), 'אין מספיק מלאי לאחד המוצרים. העסקה לא נשמרה והמלאי לא השתנה.');

const reverseSql = readFileSync('docs/v2/historical-inventory-preservation.UNAPPLIED.sql', 'utf8');
const reverseAt = reverseSql.indexOf('CREATE OR REPLACE FUNCTION public.reverse_quick_sale');
const reverseBody = reverseSql.slice(reverseAt, reverseSql.indexOf('REVOKE ALL ON FUNCTION public.reverse_quick_sale', reverseAt));
assert.equal(reverseBody.includes('line_revenue_gross_ils'), false);
assert.equal(reverseBody.includes('UPDATE public.sale_lines'), false);

console.log('exact sale line total assertions passed');
