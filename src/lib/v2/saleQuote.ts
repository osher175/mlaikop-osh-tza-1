import { VAT_RATE } from '@/lib/financialConfig';
import type { DraftLine } from '@/lib/v2/saleDraft';
import {
  agorotToNumber, formatAgorot, lineDiscountAgorot, moneyNumberToAgorot, netAgorotFromGross, resolveLineMoney,
} from '@/lib/v2/saleMoney';

export interface SaleQuote {
  vatRate: number;
  units: number;
  /** VAT-inclusive. Null when any line has no sale price. */
  gross: number | null;
  grossText: string | null;
  net: number | null;
  netText: string | null;
  vat: number | null;
  vatText: string | null;
  /** Ex-VAT cost of lines whose cost is known, including a genuine zero. Null when every cost is unknown. */
  knownCost: number | null;
  /** Ex-VAT profit of the known-cost lines only. Null when no line has a known cost. */
  knownProfit: number | null;
  knownProfitText: string | null;
  /** Present only when every line has a price and a known cost. */
  marginPct: number | null;
  costComplete: boolean;
  unknownCostLines: number;
  missingPriceLines: number;
}

/**
 * Catalog `products.price` is the VAT-inclusive unit price, the same treatment as
 * `sale_total_ils`. The rate is the application financial configuration (Israel VAT),
 * snapshotted for the draft. There is no per-business tax table.
 * The line total is the amount paid. Net and VAT use half-away agorot rounding.
 * Unknown cost stays out of the profit figure.
 */
export function quoteDraft(lines: DraftLine[]): SaleQuote {
  let units = 0;
  let gross = 0n;
  let knownCost = 0n;
  let knownGross = 0n;
  let unknownCostLines = 0;
  let missingPriceLines = 0;
  let knownLines = 0;

  for (const line of lines) {
    units += Number.isFinite(line.quantity) ? line.quantity : 0;
    const money = resolveLineMoney(line);
    if (!money.ok) {
      missingPriceLines += 1;
      continue;
    }
    const lineGross = BigInt(money.totalAgorot);
    gross += lineGross;
    if (line.unitCost === null) {
      unknownCostLines += 1;
      continue;
    }
    const unitCost = moneyNumberToAgorot(line.unitCost);
    if (unitCost === null || unitCost < 0) {
      unknownCostLines += 1;
      continue;
    }
    knownLines += 1;
    knownCost += BigInt(unitCost) * BigInt(line.quantity);
    knownGross += lineGross;
  }

  const priced = missingPriceLines === 0 && lines.length > 0;
  const costComplete = priced && unknownCostLines === 0;
  const knownNet = netAgorotFromGross(knownGross);
  const knownProfit = knownLines > 0 ? knownNet - knownCost : null;
  const net = priced ? netAgorotFromGross(gross) : null;
  const vat = priced && net !== null ? gross - net : null;

  return {
    vatRate: VAT_RATE,
    units,
    gross: priced ? agorotToNumber(gross) : null,
    grossText: priced ? formatAgorot(Number(gross)) : null,
    net: net === null ? null : agorotToNumber(net),
    netText: net === null ? null : formatAgorot(Number(net)),
    vat: vat === null ? null : agorotToNumber(vat),
    vatText: vat === null ? null : formatAgorot(Number(vat)),
    knownCost: knownLines > 0 ? agorotToNumber(knownCost) : null,
    knownProfit: knownProfit === null ? null : agorotToNumber(knownProfit),
    knownProfitText: knownProfit === null ? null : formatAgorot(Number(knownProfit)),
    marginPct: costComplete && net !== null && net > 0n && knownProfit !== null
      ? (Number(knownProfit) / Number(net)) * 100
      : null,
    costComplete,
    unknownCostLines,
    missingPriceLines,
  };
}

export { lineDiscountAgorot };
