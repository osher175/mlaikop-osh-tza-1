import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { profitChangeRule, lowMarginRule } from '@/features/reports/businessInsights/rules';
import { formatCurrency } from '@/lib/formatCurrency';
import { reportProfitExport, reportProfitText } from '@/lib/reportProfitLabel';
import { isReportsData, type ReportsData } from '@/types/reports';
import { summarize, type SaleRow } from '@/lib/v2/dashboardMetrics';
import { presentLiveOverview } from '@/lib/v2/reportMetrics';
import { agorotToNumber, saleProfitAgorot } from '@/lib/v2/saleMoney';

const report = (patch: Partial<ReportsData>): ReportsData => ({
  total_added: 0,
  total_removed: 0,
  total_value: 100,
  gross_profit: 10,
  net_profit: 10,
  top_product: null,
  suppliers_breakdown: [],
  timeline_breakdown: [],
  top_products_list: [],
  purchases_breakdown: [],
  ...patch,
});

const sale = (patch: Partial<SaleRow>): SaleRow => ({
  timestamp: '2026-12-10T08:00:00.000Z',
  product_id: 'product',
  quantity_changed: -1,
  sale_total_ils: 0,
  cost_snapshot_ils: null,
  ...patch,
});

assert.equal(isReportsData(report({ gross_profit: null, net_profit: null })), true);
assert.equal(isReportsData(report({ gross_profit: 0, net_profit: 0 })), true);
assert.equal(isReportsData({ gross_profit: null, net_profit: null }), false);

assert.equal(reportProfitText(null), 'לא זמין');
assert.equal(reportProfitExport(null), 'לא זמין');
assert.notEqual(reportProfitText(null), formatCurrency(null));
assert.notEqual(reportProfitText(0), 'לא זמין');
assert.equal(reportProfitExport(0), 0);
assert.equal(reportProfitExport(310.85), 310.85);

assert.equal(profitChangeRule(report({ net_profit: null }), report({ net_profit: 10 })), null);
assert.equal(profitChangeRule(report({ net_profit: 10 }), report({ net_profit: null })), null);
assert.equal(lowMarginRule(report({ gross_profit: null, total_value: 100 })), null);

const shown = presentLiveOverview({
  timeline_breakdown: [{ date: '2026-12-10', sales_amount: 650 }],
  total_added: 0,
  gross_profit: 310.85,
  net_profit: 310.85,
  total_value: 0,
}, false);
assert.equal(shown.revenueGross, 650);
assert.equal(shown.grossProfit, null);
assert.equal(shown.marginPct, null);
assert.equal(shown.verifiedDiscount, null);

const legacyProfit = saleProfitAgorot(118, 40, -1);
const quickProfit = saleProfitAgorot(650, 100, -3);
assert.equal(legacyProfit, 6000);
assert.equal(quickProfit, 25085);
const combinedProfit = agorotToNumber(BigInt(legacyProfit!) + BigInt(quickProfit!));
assert.equal(combinedProfit, 310.85);

const legacy: SaleRow = sale({
  product_id: 'legacy',
  quantity_changed: -1,
  sale_total_ils: 118,
  cost_snapshot_ils: 40,
  cost_known: true,
});
const quick: SaleRow = sale({
  timestamp: '2026-12-10T10:00:00.000Z',
  product_id: 'quick',
  quantity_changed: -3,
  sale_total_ils: 650,
  cost_snapshot_ils: 100,
  cost_known: true,
});
const reconciled = summarize([legacy, quick]);
assert.equal(reconciled.revenueGross, 768);
assert.equal(reconciled.grossProfit, 310.85);

const explicitZero = summarize([sale({
  sale_total_ils: 20,
  cost_snapshot_ils: 0,
  cost_known: true,
})]);
assert.equal(explicitZero.revenueGross, 20);
assert.equal(explicitZero.grossProfit, agorotToNumber(BigInt(saleProfitAgorot(20, 0, -1)!)));

const olderZero = summarize([sale({
  sale_total_ils: 30,
  cost_snapshot_ils: 0,
  cost_known: false,
})]);
assert.equal(olderZero.revenueGross, 30);
assert.equal(olderZero.grossProfit, null);

const migration = readFileSync('docs/v2/reports-revenue-integrity.UNAPPLIED.sql', 'utf8');
assert.equal(migration.includes('line_revenue_gross_ils'), true);
assert.equal(migration.includes("reference_type IS DISTINCT FROM 'sale_transaction'"), true);
assert.equal(migration.includes('563bbcc31a57cc74902e8c46c69afbc2'), true);
assert.equal(migration.includes('replacement reports_aggregate fingerprint mismatch raw'), true);
assert.equal(migration.includes("md5(replace(pg_get_functiondef('public.reports_aggregate(uuid,timestamptz,timestamptz)'::regprocedure), E'\\r\\n', E'\\n'))"), true);
assert.equal(migration.includes('sale_cost_known'), true);
assert.equal(migration.includes('2c867130122b97baa6d4e99a10249f3e'), false);
assert.equal(migration.includes('71a45104f7ce4599b418f00cad042749'), true);
assert.equal(migration.includes('unit_price_gross_ils'), false);
assert.equal(migration.includes('DROP TABLE IF EXISTS report_integrity_guard'), false);
assert.equal(migration.includes('ON COMMIT DROP'), true);
assert.equal(migration.includes('IS DISTINCT FROM true'), true);
assert.equal(migration.includes('5ba1130c8313cc676d9c2dd061d4e851'), true);
const reconcile = readFileSync('docs/v2/reports-revenue-integrity-reconcile.READONLY.sql', 'utf8');
assert.equal(reconcile.includes('0ed7a81d-cd0b-45fe-9ed7-6961412a7f5f'), true);
assert.equal(reconcile.includes('reports_aggregate('), true);
assert.equal(reconcile.includes('timeline_breakdown'), true);
assert.equal(reconcile.includes('NOT_VERIFIED'), true);
assert.equal(reconcile.includes("position('line_revenue_gross_ils'"), false);
assert.equal(readFileSync('src/components/v2/reports/ReportsV2.tsx', 'utf8').includes('מחליף עלות חסרה ב-0'), false);
assert.equal(readFileSync('src/components/reports/ReportsSummaryCards.tsx', 'utf8').includes('רווח נטו (לאחר מע״מ)'), false);
