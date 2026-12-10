import { formatCurrency } from '@/lib/formatCurrency';

/** A withheld profit stays unlabelled as zero. A recorded zero is still shown as zero. */
export function reportProfitText(amount: number | null): string {
  return amount === null ? 'לא זמין' : formatCurrency(amount);
}

/** Spreadsheet cells keep an exact profit amount. An incomplete profit is text. */
export function reportProfitExport(amount: number | null): number | string {
  return amount === null ? 'לא זמין' : amount;
}
