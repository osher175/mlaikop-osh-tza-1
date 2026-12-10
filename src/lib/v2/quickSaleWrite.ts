import type { Json } from '@/integrations/supabase/types';
import { supabase } from '@/integrations/supabase/client';
import { requireActiveSalesperson } from '@/lib/v2/activeSalesperson';
import { QUICK_SALE_PERSISTENCE_READY } from '@/lib/v2/employeeAttribution';
import type { Axle, SaleDraft } from '@/lib/v2/saleDraft';
import { hebrewSaleError } from '@/lib/v2/saleErrors';
import { UNKNOWN_COST_SALE_MESSAGE } from '@/lib/v2/legacyInventoryWrite';
import { quoteDraft } from '@/lib/v2/saleQuote';
import { formatAgorot, moneyNumberToAgorot, resolveLineMoney } from '@/lib/v2/saleMoney';
import { readQuickSaleRpcResult, type QuickSaleRpcResult } from '@/lib/v2/upgradeContract';

export interface CompletedQuickSale {
  transactionId: string;
  replayed: boolean;
}

/**
 * Sends the current draft to complete_quick_sale.
 * Does not change product rows itself. Refuses to call the RPC while the activation gate is closed.
 * The same draft keeps its idempotency key, so a retry does not create a second sale.
 * line_total_gross is the amount paid. unit_price_gross is the rounded average kept for older rows.
 */
export interface QuickSaleLineInput {
  product_id: string;
  quantity: number;
  unit_price_gross: string;
  line_total_gross: string;
  list_unit_gross: string | null;
  axle: Axle;
}

export function quickSaleLinePayload(draft: SaleDraft): QuickSaleLineInput[] {
  return draft.lines.map((line) => {
    const money = resolveLineMoney(line);
    if (money.ok === false) throw new Error(money.message);
    const axle: Axle = line.axle;
    const listAgorot = line.listUnitGross === null ? null : moneyNumberToAgorot(line.listUnitGross);
    return {
      product_id: line.productId,
      quantity: line.quantity,
      unit_price_gross: money.storedUnitText,
      line_total_gross: money.totalText,
      list_unit_gross: listAgorot === null ? null : formatAgorot(listAgorot),
      axle,
    };
  });
}

/**
 * Sends the current draft to complete_quick_sale.
 * Does not change product rows itself. Refuses to call the RPC while the activation gate is closed.
 * The same draft keeps its idempotency key, so a retry does not create a second sale.
 */
export async function completeQuickSale(draft: SaleDraft): Promise<CompletedQuickSale> {
  if (!draft.salespersonEmployeeId) {
    throw new Error('יש לבחור איש מכירות לפני אישור העסקה');
  }
  if (!QUICK_SALE_PERSISTENCE_READY) {
    throw new Error('השמירה האטומית עדיין כבויה. הטיוטה לא נשלחה.');
  }
  if (draft.lines.length < 1 || draft.lines.length > 50) {
    throw new Error('עסקה צריכה להכיל בין שורה אחת ל-50 שורות.');
  }
  const p_lines = quickSaleLinePayload(draft) as unknown as Json;
  if (!quoteDraft(draft.lines).costComplete) {
    throw new Error(UNKNOWN_COST_SALE_MESSAGE);
  }
  await requireActiveSalesperson(draft.businessId, draft.salespersonEmployeeId);

  const { data, error } = await supabase.rpc('complete_quick_sale', {
    p_business_id: draft.businessId,
    p_idempotency_key: draft.idempotencyKey,
    p_salesperson_employee_id: draft.salespersonEmployeeId,
    p_notes: draft.notes.trim() ? draft.notes.trim() : null,
    p_lines,
  });
  if (error) throw new Error(hebrewSaleError(error));
  const parsed: QuickSaleRpcResult | null = readQuickSaleRpcResult(data);
  if (!parsed) throw new Error('הפעולה נכשלה. לא התקבל אישור מהשרת.');
  return { transactionId: parsed.transaction_id, replayed: parsed.replayed };
}
