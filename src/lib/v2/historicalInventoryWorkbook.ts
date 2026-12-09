// Excel export of one already reconstructed HI.2 report. It does not reconstruct again.

import type { HistoricalInventoryReportEnvelope } from './historicalInventoryReport.ts';
import type { ReconstructedProduct } from './historicalInventoryReconstruction.ts';

const INVENTORY_HEADERS = [
  'שם מוצר היסטורי',
  'מזהה מוצר',
  'כמות',
  'עלות ליחידה ללא מע״מ',
  'שווי מלאי ללא מע״מ',
  'סיווג כמות',
  'סיווג עלות',
  'שיטת שחזור',
  'אזהרות',
];

export async function historicalInventoryWorkbookBytes(envelope: HistoricalInventoryReportEnvelope): Promise<Uint8Array> {
  const XLSX = await import('xlsx');
  const report = envelope.report;
  const summary = report.summary;
  const partial = summary.valuation !== 'complete';
  const inventory = XLSX.utils.aoa_to_sheet([
    INVENTORY_HEADERS,
    ...report.rows.map((row) => inventoryLine(row)),
  ]);
  applyNumbers(inventory, report.rows);
  inventory['!cols'] = [28, 38, 12, 24, 24, 22, 18, 22, 40].map((wch) => ({ wch }));
  inventory['!sheetViews'] = [{ rightToLeft: true }];

  const summaryRows: Array<Array<string | number | null>> = [
    ['שם העסק', safeText(envelope.businessName)],
    ['תאריך היסטורי', report.businessDate],
    ['גבול חיתוך', report.exclusiveCutoffUtc],
    ['מועד הפקה', report.reconstructedAt],
    ['גרסת מנוע', report.version],
    ['מוצרים היסטוריים', summary.distinctHistoricalProductIdentities],
    ['כמויות נתמכות', summary.supportedQuantities],
    ['מוצרים בכמות חיובית', summary.quantityClassification.supported_positive],
    ['יחידות חיוביות נתמכות', excelNumber(summary.supportedPositiveUnits)],
    ['מוצרים בכמות אפס', summary.quantityClassification.supported_zero],
    ['כמויות לא פתורות', summary.quantityClassification.unknown],
    ['כיסוי כמות', coverageText(summary.quantityCoverage)],
    ['כיסוי שווי', coverageText(summary.valuationCoverage)],
    ['סיכום ביניים ידוע ללא מע״מ', excelNumber(summary.knownSubtotalExVat)],
    ['סטטוס שווי', partial ? 'חלקי' : 'מלא'],
    ['הערה', partial ? 'הסיכום הביניים חלקי ואינו שווי המלאי המלא' : 'כל המוצרים ההיסטוריים משוערכים'],
    ['ספירת מלאי פיזית', 'לא סופקה. זהו שחזור ספרים, לא ספירת מלאי.'],
    ['מגבלות', safeText(report.limitations.join(' | '))],
  ];
  const summarySheet = XLSX.utils.aoa_to_sheet(summaryRows);
  summarySheet['!cols'] = [{ wch: 36 }, { wch: 48 }];
  summarySheet['!sheetViews'] = [{ rightToLeft: true }];

  const unresolved = XLSX.utils.aoa_to_sheet([
    ['סוג פער', 'מזהה מוצר', 'שם מוצר היסטורי', 'כמות', 'עלות ליחידה ללא מע״מ', 'סיבה'],
    ...unresolvedLines(report.rows),
  ]);
  unresolved['!cols'] = [28, 38, 28, 12, 24, 64].map((wch) => ({ wch }));
  unresolved['!sheetViews'] = [{ rightToLeft: true }];

  const book = XLSX.utils.book_new();
  XLSX.utils.book_append_sheet(book, inventory, 'מלאי היסטורי');
  XLSX.utils.book_append_sheet(book, summarySheet, 'סיכום');
  XLSX.utils.book_append_sheet(book, unresolved, 'פערים');
  return XLSX.write(book, { bookType: 'xlsx', type: 'array' }) as Uint8Array;
}

export function safeText(value: string | null | undefined): string {
  const text = value ?? '';
  return /^[=+\-@\t\r]/.test(text) ? `'${text}` : text;
}

function inventoryLine(row: ReconstructedProduct): Array<string | number | null> {
  return [
    safeText(row.identity.historicalName),
    safeText(row.productId),
    excelNumber(row.quantity),
    excelNumber(row.recordedUnitCostExVat),
    excelNumber(row.inventoryValueExVat),
    row.quantityOutcome,
    row.costClass,
    row.reconstructionMethod,
    safeText(row.warnings.join(', ')),
  ];
}

function unresolvedLines(rows: ReconstructedProduct[]): Array<Array<string | number | null>> {
  const lines: Array<Array<string | number | null>> = [];
  for (const row of rows) {
    const reasons: string[] = [];
    if (row.quantityOutcome === 'unknown' || row.quantityOutcome === 'conflicting') reasons.push(row.quantityOutcome === 'conflicting' ? 'ראיה סותרת' : 'כמות לא פתורה');
    if (row.valuationOutcome === 'quantity_known_cost_unresolved' && row.quantityOutcome === 'supported_positive') reasons.push('כמות חיובית בלי עלות היסטורית');
    if (row.identity.recoveredFrom === 'movement_only' || !row.existedAtCutoff) reasons.push('זהות לא פתורה');
    if (reasons.length === 0) continue;
    lines.push([
      reasons.join(' | '),
      safeText(row.productId),
      safeText(row.identity.historicalName),
      excelNumber(row.quantity),
      excelNumber(row.recordedUnitCostExVat),
      safeText(row.explanation),
    ]);
  }
  return lines;
}

export function excelNumber(value: string | null): number | string | null {
  if (value === null) return null;
  if (!/^-?\d+(\.\d+)?$/.test(value)) return null;
  const parsed = Number(value);
  const places = value.split('.')[1]?.length ?? 0;
  if (!Number.isFinite(parsed) || parsed.toFixed(places) !== value) return value;
  return parsed;
}

function applyNumbers(sheet: Record<string, { t?: string; v?: unknown; z?: string }>, rows: ReconstructedProduct[]) {
  rows.forEach((row, index) => {
    setNumeric(sheet, index + 1, 2, row.quantity);
    setNumeric(sheet, index + 1, 3, row.recordedUnitCostExVat);
    setNumeric(sheet, index + 1, 4, row.inventoryValueExVat);
  });
}

function setNumeric(sheet: Record<string, { t?: string; v?: unknown; z?: string }>, rowIndex: number, column: number, value: string | null) {
  if (value === null) return;
  const address = encodeCell(rowIndex, column);
  const cell = sheet[address];
  if (!cell) return;
  const parsed = excelNumber(value);
  if (typeof parsed !== 'number') return;
  cell.t = 'n';
  cell.v = parsed;
  cell.z = value.includes('.') ? '0.000000' : '0';
}

function encodeCell(row: number, column: number): string {
  return `${String.fromCharCode(65 + column)}${row + 1}`;
}

function coverageText(coverage: { numerator: number; denominator: number; percent: string | null }): string {
  if (coverage.percent === null) return `${coverage.numerator}/${coverage.denominator}`;
  return `${coverage.numerator}/${coverage.denominator} (${coverage.percent}%)`;
}
