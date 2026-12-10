import { readFileSync, writeFileSync } from 'node:fs';

const source = readFileSync('docs/v2/historical-inventory-preservation.UNAPPLIED.sql', 'utf8').replace(/\r\n/g, '\n');
const start = source.indexOf('CREATE OR REPLACE FUNCTION public.complete_quick_sale(');
const end = source.indexOf('CREATE OR REPLACE FUNCTION public.record_legacy_sale(', start);
if (start < 0 || end < 0) throw new Error('complete_quick_sale bounds were not found');
const original = source.slice(start, end).trimEnd() + '\n';

const priceBlock = `    v_product := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    v_price := (v_item->>'unit_price_gross')::numeric;
    v_axle := COALESCE(v_item->>'axle', 'single');
    IF v_product IS NULL
       OR v_qty IS NULL OR v_qty < 1 OR v_qty > 10000
       OR v_price IS NULL OR v_price < 0 OR v_price > 9999999.99
       OR v_price <> round(v_price, 2)
       OR v_axle NOT IN ('single', 'front', 'rear') THEN
      RAISE EXCEPTION 'invalid sale line';
    END IF;`;

const priceReplacement = `    v_product := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    v_axle := COALESCE(v_item->>'axle', 'single');
    IF v_product IS NULL
       OR v_qty IS NULL OR v_qty < 1 OR v_qty > 10000
       OR v_axle NOT IN ('single', 'front', 'rear') THEN
      RAISE EXCEPTION 'invalid sale line';
    END IF;
    BEGIN
      v_line_total := NULLIF(v_item->>'line_total_gross', '')::numeric;
    EXCEPTION
      WHEN invalid_text_representation OR numeric_value_out_of_range THEN
        RAISE EXCEPTION 'invalid sale line total';
    END;
    IF v_line_total IS NOT NULL THEN
      IF v_line_total <> v_line_total
         OR v_line_total < 0
         OR v_line_total <> round(v_line_total, 2)
         OR v_line_total > round(9999999.99 * v_qty, 2) THEN
        RAISE EXCEPTION 'invalid sale line total';
      END IF;
      v_line_gross := v_line_total;
      v_price := round(v_line_total / v_qty, 2);
      IF v_price <> v_price OR v_price < 0 OR v_price > 9999999.99 THEN
        RAISE EXCEPTION 'invalid sale line total';
      END IF;
    ELSE
      BEGIN
        v_price := NULLIF(v_item->>'unit_price_gross', '')::numeric;
      EXCEPTION
        WHEN invalid_text_representation OR numeric_value_out_of_range THEN
          RAISE EXCEPTION 'invalid sale line';
      END;
      IF v_price IS NULL OR v_price <> v_price OR v_price < 0 OR v_price > 9999999.99
         OR v_price <> round(v_price, 2) THEN
        RAISE EXCEPTION 'invalid sale line';
      END IF;
      v_line_gross := round(v_price * v_qty, 2);
    END IF;`;

if (!original.includes(priceBlock)) throw new Error('price validation block was not found');
if (!original.includes('    v_line_gross := round(v_price * v_qty, 2);\n')) throw new Error('line gross assignment was not found');
if (!original.includes('  v_price numeric;\n')) throw new Error('price declaration was not found');

let next = original.replace('  v_price numeric;\n', '  v_price numeric;\n  v_line_total numeric;\n');
const assignment = '    v_line_gross := round(v_price * v_qty, 2);\n';
if (next.split(assignment).length !== 2) throw new Error('expected one line gross assignment');
next = next.replace(assignment, '');
next = next.replace(priceBlock, priceReplacement);

const constraint = `ALTER TABLE public.sale_lines DROP CONSTRAINT sale_lines_money_check;
ALTER TABLE public.sale_lines ADD CONSTRAINT sale_lines_money_check CHECK (
  (
    line_revenue_gross_ils = round(unit_price_gross_ils * quantity, 2)
    OR (
      quantity <> 0
      AND unit_price_gross_ils = round(line_revenue_gross_ils / NULLIF(quantity, 0), 2)
    )
  )
  AND line_revenue_net_ils = round(line_revenue_gross_ils / (1 + vat_rate), 2)
  AND line_vat_ils = line_revenue_gross_ils - line_revenue_net_ils
  AND (
    (unit_cost_ils IS NULL AND line_cost_ex_vat_ils IS NULL)
    OR (
      unit_cost_ils IS NOT NULL
      AND line_cost_ex_vat_ils = round(unit_cost_ils * quantity, 2)
    )
  )
);`;

const oldConstraint = `ALTER TABLE public.sale_lines DROP CONSTRAINT sale_lines_money_check;
ALTER TABLE public.sale_lines ADD CONSTRAINT sale_lines_money_check CHECK (
  line_revenue_gross_ils = round(unit_price_gross_ils * quantity, 2)
  AND line_revenue_net_ils = round(line_revenue_gross_ils / (1 + vat_rate), 2)
  AND line_vat_ils = line_revenue_gross_ils - line_revenue_net_ils
  AND (
    (unit_cost_ils IS NULL AND line_cost_ex_vat_ils IS NULL)
    OR (
      unit_cost_ils IS NOT NULL
      AND line_cost_ex_vat_ils = round(unit_cost_ils * quantity, 2)
    )
  )
);`;

const header = `-- UNAPPLIED. Do not copy into supabase/migrations and do not run on production without a separate approval.
-- Exact sale line totals. line_total_gross is the amount paid. The stored unit price is the rounded average.
-- Existing rows still satisfy line = round(unit * quantity, 2). New rows may instead satisfy unit = round(line / quantity, 2).
-- Sale prices stay VAT-inclusive. Purchase costs stay ex-VAT. Membership, stock, salesperson and list-price checks are unchanged.

BEGIN;

${constraint}

${next}
COMMIT;
`;

writeFileSync('docs/v2/exact-sale-line-total.UNAPPLIED.sql', header.replace(/\r\n/g, '\n'));

const rollback = `-- UNAPPLIED rollback for exact sale line totals. Do not run while a stored line total differs from round(unit * quantity, 2).
BEGIN;

DO $exact_sale_rollback$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM public.sale_lines
    WHERE line_revenue_gross_ils IS DISTINCT FROM round(unit_price_gross_ils * quantity, 2)
  ) THEN
    RAISE EXCEPTION 'exact line totals are stored; rollback would reject them';
  END IF;
END;
$exact_sale_rollback$;

${oldConstraint}

${original}
COMMIT;
`;

writeFileSync('docs/v2/exact-sale-line-total-rollback.UNAPPLIED.sql', rollback.replace(/\r\n/g, '\n'));
console.log('wrote exact sale line total sql');
