import React, { useMemo, useState } from 'react';
import { useMutation } from '@tanstack/react-query';
import { Download, History } from 'lucide-react';
import { supabase } from '@/integrations/supabase/client';
import { useActiveBusiness } from '@/hooks/useActiveBusiness';
import { useUserRole } from '@/hooks/useUserRole';
import { historicalInventoryWorkbookBytes } from '@/lib/v2/historicalInventoryWorkbook';
import { historicalReportSummary } from '@/lib/v2/historicalInventoryPresentation';
import type { HistoricalInventoryReportEnvelope } from '@/lib/v2/historicalInventoryReport';
import type { ReconstructedProduct } from '@/lib/v2/historicalInventoryReconstruction';
import { v2Button } from '@/components/v2/Controls';
import { EmptyState, ErrorState, LoadingSkeleton } from '@/components/v2/States';

type FilterId = 'all' | 'positive' | 'zero' | 'missing_cost' | 'unresolved' | 'conflicting';
type SortKey = 'name' | 'quantity' | 'cost' | 'value';

const FILTERS: { id: FilterId; label: string }[] = [
  { id: 'all', label: 'כל המוצרים' },
  { id: 'positive', label: 'מלאי חיובי' },
  { id: 'zero', label: 'מלאי אפס' },
  { id: 'missing_cost', label: 'עלות חסרה' },
  { id: 'unresolved', label: 'כמות לא פתורה' },
  { id: 'conflicting', label: 'ראיה סותרת' },
];

const QUANTITY_LABEL: Record<ReconstructedProduct['quantityOutcome'], string> = {
  supported_positive: 'כמות חיובית נתמכת',
  supported_zero: 'כמות אפס נתמכת',
  supported_negative: 'כמות שלילית נתמכת',
  estimated: 'הערכה',
  conflicting: 'סתירה',
  unknown: 'לא ידוע',
};

const METHOD_LABEL: Record<ReconstructedProduct['reconstructionMethod'], string> = {
  movement_reconstruction: 'שחזור מתנועות',
  audit_anchor: 'עוגן שמירה',
  direct_edit: 'עריכה ישירה',
  unresolved: 'לא יוחס',
};

const VALUE_LABEL: Record<ReconstructedProduct['valuationOutcome'], string> = {
  supported_nonzero: 'שווי נתמך',
  supported_zero: 'שווי אפס',
  quantity_known_cost_unresolved: 'כמות בלי עלות',
  cost_known_quantity_unresolved: 'עלות בלי כמות',
  both_unresolved: 'כמות ועלות חסרות',
  estimated: 'שווי משוער',
};

const ERROR_TEXT: Record<string, string> = {
  not_authenticated: 'נדרשת התחברות.',
  not_a_member: 'אין הרשאה לעסק הזה.',
  analytics_required: 'אין הרשאת דוחות לעסק הזה.',
  revoked_membership: 'החברות בעסק אינה פעילה.',
  required_source_missing: 'מקור ראיה חסר, והדוח לא הופק.',
  timeout: 'שליפת הראיות נמשכה זמן רב מדי.',
  cross_business: 'הבקשה חורגת מהעסק המורשה.',
  future_business_date: 'אי אפשר להפיק דוח לתאריך עתידי.',
};

export const HistoricalInventoryReport: React.FC = () => {
  const { permissions } = useUserRole();
  const { activeBusiness, activeBusinessId } = useActiveBusiness();
  const [businessDate, setBusinessDate] = useState('');
  const [envelope, setEnvelope] = useState<HistoricalInventoryReportEnvelope | null>(null);
  const preview = devEnvelope();
  const shown = preview ?? envelope;
  const requestReport = useMutation({
    mutationFn: async (date: string) => {
      if (!activeBusinessId) throw new Error('no_business');
      const { data, error } = await supabase.functions.invoke('historical-inventory-report', {
        body: { businessId: activeBusinessId, businessDate: date },
      });
      if (error) throw new Error(readError(error, data));
      if (!data || data.error) throw new Error(typeof data?.error === 'string' ? data.error : 'report_failed');
      return data as HistoricalInventoryReportEnvelope;
    },
    onSuccess: (next) => setEnvelope(next),
  });

  if (preview) {
    return (
      <HistoricalInventoryReportView
        businessName={preview.businessName}
        businessDate={preview.report.businessDate}
        dateValue={preview.report.businessDate}
        onDateChange={() => undefined}
        onGenerate={() => undefined}
        loading={false}
        error={null}
        incomplete={false}
        envelope={preview}
        onExport={() => downloadWorkbook(preview)}
      />
    );
  }
  if (!permissions.canViewReports) return <EmptyState title="אין הרשאה לדוחות" />;

  return (
    <HistoricalInventoryReportView
      businessName={shown?.businessName || activeBusiness?.business_name || ''}
      businessDate={shown?.report.businessDate ?? businessDate}
      dateValue={businessDate}
      onDateChange={setBusinessDate}
      onGenerate={() => {
        if (/^\d{4}-\d{2}-\d{2}$/.test(businessDate)) requestReport.mutate(businessDate);
      }}
      loading={requestReport.isPending}
      error={requestReport.error ? messageFor(requestReport.error) : null}
      incomplete={requestReport.error instanceof Error && requestReport.error.message === 'required_source_missing'}
      envelope={shown}
      onExport={shown ? () => downloadWorkbook(shown) : undefined}
    />
  );
};

export function HistoricalInventoryReportView({
  businessName, businessDate, dateValue, onDateChange, onGenerate, loading, error, incomplete, envelope, onExport,
}: {
  businessName: string;
  businessDate: string;
  dateValue: string;
  onDateChange: (value: string) => void;
  onGenerate: () => void;
  loading: boolean;
  error: string | null;
  incomplete: boolean;
  envelope: HistoricalInventoryReportEnvelope | null;
  onExport?: () => void;
}) {
  const [filter, setFilter] = useState<FilterId>('all');
  const [query, setQuery] = useState('');
  const [sort, setSort] = useState<SortKey>('name');
  const [page, setPage] = useState(0);
  const [selected, setSelected] = useState<string | null>(null);
  const summary = envelope ? historicalReportSummary(envelope.report) : null;
  const rows = useMemo(() => {
    if (!envelope) return [];
    const term = query.trim();
    const filtered = envelope.report.rows.filter((row) => matches(row, filter, term));
    filtered.sort((left, right) => compareRows(left, right, sort));
    return filtered;
  }, [envelope, filter, query, sort]);
  const pageRows = rows.slice(page * 25, page * 25 + 25);
  const selectedRow = envelope?.report.rows.find((row) => row.productId === selected) ?? null;

  return (
    <div dir="rtl" className="font-[Heebo] text-v2-text min-w-0 space-y-4">
      <div className="flex flex-col gap-3 lg:flex-row lg:items-end lg:justify-between">
        <div>
          <h1 className="text-[24px] font-bold text-v2-navy">מלאי היסטורי</h1>
          <p className="mt-1 text-[14px] text-v2-muted">שחזור ספרים לתאריך עסקי. זה אינו ספירת מלאי פיזית.</p>
        </div>
        <form className="flex flex-col gap-2 sm:flex-row sm:items-end" onSubmit={(event) => { event.preventDefault(); onGenerate(); }}>
          <label className="text-[13px] font-semibold">
            תאריך עסקי
            <input type="date" value={dateValue} onChange={(event) => onDateChange(event.target.value)} required className="mt-1 block h-11 rounded-[12px] border border-v2-border bg-v2-surface px-3" />
          </label>
          <button type="submit" className={v2Button.primary} disabled={loading || !/^\d{4}-\d{2}-\d{2}$/.test(dateValue)}>הפקת דוח</button>
          <button type="button" className={v2Button.secondary} disabled={!onExport} onClick={onExport}>
            <Download className="h-4 w-4" aria-hidden /> ייצוא לאקסל
          </button>
        </form>
      </div>

      {loading && <LoadingSkeleton variant="page" />}
      {!loading && incomplete && <ErrorState description="הראיות שנשמרו אינן שלמות, ולכן הדוח לא הופק." />}
      {!loading && error && !incomplete && <ErrorState description={error} />}
      {!loading && !error && !envelope && (
        <EmptyState title="עדיין אין דוח" description="בחרו תאריך עסקי והפיקו את הדוח. תאריך ריק אינו אפס." />
      )}

      {summary && envelope && (
        <>
          <p className="text-[13px] text-v2-muted">
            {businessName} · {businessDate} · הופק {envelope.report.reconstructedAt} · מנוע {envelope.report.version}
          </p>
          <div className="grid grid-cols-2 gap-3 xl:grid-cols-4">
            <Metric label="יחידות חיוביות נתמכות" value={summary.positiveUnits} />
            <Metric label="מוצרים היסטוריים" value={String(summary.historicalProducts)} />
            <Metric label="חיובי / אפס / לא פתור" value={`${summary.positiveProducts} / ${summary.zeroProducts} / ${summary.unresolvedQuantities}`} />
            <Metric label="סיכום ביניים ללא מע״מ" value={summary.knownSubtotalExVat} note={summary.partial ? 'חלקי' : 'מלא'} />
            <Metric label="כיסוי כמות" value={percent(summary.quantityCoverage.percent)} />
            <Metric label="כיסוי שווי" value={percent(summary.valuationCoverage.percent)} />
            <Metric label="סטטוס שווי" value={summary.partial ? 'שווי חלקי' : 'שווי מלא'} />
            <Metric label="חיוביים בלי עלות" value={`${summary.positiveProductsWithoutCost} מוצרים · ${summary.positiveUnitsWithoutCost} יחידות`} />
            <Metric label="זהויות וכמויות לא פתורות" value={`${summary.unresolvedIdentities} זהויות · ${summary.unresolvedQuantities} כמויות`} />
          </div>
          {summary.partial && (
            <div className="rounded-[14px] border border-[#f3d7a1] bg-[#fff8eb] p-4 text-[14px]">
              הסיכום הביניים חלקי ואינו שווי המלאי ההיסטורי המלא. עלות נוכחית אינה משלימה עלות חסרה.
            </div>
          )}
          <ul className="space-y-1 text-[13px] text-v2-muted">
            {envelope.report.limitations.map((item) => <li key={item}>{item}</li>)}
          </ul>
          <div className="flex flex-col gap-2 lg:flex-row lg:items-center">
            <input value={query} onChange={(event) => { setQuery(event.target.value); setPage(0); }} placeholder="חיפוש לפי שם או מזהה" className="h-11 flex-1 rounded-[12px] border border-v2-border bg-v2-surface px-3" />
            <label className="text-[13px] font-semibold">
              מיון
              <select value={sort} onChange={(event) => setSort(event.target.value as SortKey)} className="mr-2 h-11 rounded-[12px] border border-v2-border bg-v2-surface px-2">
                <option value="name">שם</option>
                <option value="quantity">כמות</option>
                <option value="cost">עלות</option>
                <option value="value">שווי</option>
              </select>
            </label>
          </div>
          <div className="flex flex-wrap gap-2">
            {FILTERS.map((item) => (
              <button key={item.id} type="button" onClick={() => { setFilter(item.id); setPage(0); }} className={filter === item.id ? v2Button.primary : v2Button.secondary}>
                {item.label}
              </button>
            ))}
          </div>
          <div className="overflow-x-auto rounded-[16px] border border-v2-border bg-v2-surface">
            <table className="w-full min-w-[760px] text-right text-[14px]">
              <thead className="bg-v2-table-head text-v2-navy">
                <tr className="h-11">
                  {['שם היסטורי', 'כמות', 'עלות ללא מע״מ', 'שווי ללא מע״מ', 'סיווג כמות', 'סיווג שווי', 'שיטה', 'אזהרות'].map((header) => (
                    <th key={header} className="px-3 font-semibold">{header}</th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {pageRows.map((row) => (
                  <tr key={row.productId} className="cursor-pointer border-t border-v2-border even:bg-v2-bg/60" onClick={() => setSelected(row.productId)}>
                    <td className="px-3 py-3">
                      <div className="font-semibold">{displayName(row)}</div>
                      <div className="text-[12px] text-v2-muted">{row.productId}</div>
                    </td>
                    <td className="px-3 py-3">{blankNumber(row.quantity)}</td>
                    <td className="px-3 py-3">{blankNumber(row.recordedUnitCostExVat)}{row.warnings.includes('recorded_zero_cost') ? ' · אפס שמור' : ''}</td>
                    <td className="px-3 py-3">{blankNumber(row.inventoryValueExVat)}</td>
                    <td className="px-3 py-3">{QUANTITY_LABEL[row.quantityOutcome]}</td>
                    <td className="px-3 py-3">{VALUE_LABEL[row.valuationOutcome]}</td>
                    <td className="px-3 py-3">{METHOD_LABEL[row.reconstructionMethod]}</td>
                    <td className="px-3 py-3">{row.warnings.length === 0 ? '—' : row.warnings.join(', ')}</td>
                  </tr>
                ))}
                {pageRows.length === 0 && (
                  <tr><td colSpan={8} className="px-3 py-8 text-center text-v2-muted">אין שורות במסנן הזה.</td></tr>
                )}
              </tbody>
            </table>
          </div>
          <div className="flex items-center justify-between text-[13px]">
            <span>{rows.length} שורות</span>
            <div className="flex gap-2">
              <button type="button" className={v2Button.secondary} disabled={page === 0} onClick={() => setPage((current) => current - 1)}>הקודם</button>
              <button type="button" className={v2Button.secondary} disabled={(page + 1) * 25 >= rows.length} onClick={() => setPage((current) => current + 1)}>הבא</button>
            </div>
          </div>
          {selectedRow && (
            <section className="rounded-[16px] border border-v2-border bg-v2-surface p-4">
              <div className="mb-2 flex items-center gap-2 text-v2-navy">
                <History className="h-4 w-4" aria-hidden />
                <h2 className="font-bold">{displayName(selectedRow)}</h2>
              </div>
              <p className="text-[14px]">{selectedRow.explanation}</p>
              <p className="mt-2 text-[13px] text-v2-muted">שיטה: {METHOD_LABEL[selectedRow.reconstructionMethod]}</p>
              <ul className="mt-2 space-y-1 text-[13px]">
                {selectedRow.evidence.map((item) => (
                  <li key={`${item.source}:${item.id}:${item.role}`}>{item.source} · {item.role}</li>
                ))}
              </ul>
            </section>
          )}
        </>
      )}
    </div>
  );
}

function Metric({ label, value, note }: { label: string; value: string; note?: string }) {
  return (
    <div className="rounded-[14px] border border-v2-border bg-v2-surface p-3">
      <div className="text-[12px] text-v2-muted">{label}</div>
      <div className="mt-1 text-[18px] font-bold text-v2-navy">{value}</div>
      {note ? <div className="text-[13px] font-semibold text-v2-navy">{note}</div> : null}
    </div>
  );
}

function matches(row: ReconstructedProduct, filter: FilterId, term: string): boolean {
  const name = displayName(row);
  if (term && !name.includes(term) && !row.productId.includes(term)) return false;
  if (filter === 'positive') return row.quantityOutcome === 'supported_positive';
  if (filter === 'zero') return row.quantityOutcome === 'supported_zero';
  if (filter === 'missing_cost') return row.costClass === 'unknown' || row.recordedUnitCostExVat === null;
  if (filter === 'unresolved') return row.quantityOutcome === 'unknown';
  if (filter === 'conflicting') return row.quantityOutcome === 'conflicting';
  return true;
}

function compareRows(left: ReconstructedProduct, right: ReconstructedProduct, sort: SortKey): number {
  if (sort === 'name') return displayName(left).localeCompare(displayName(right), 'he');
  const key = sort === 'quantity' ? 'quantity' : sort === 'cost' ? 'recordedUnitCostExVat' : 'inventoryValueExVat';
  const a = left[key];
  const b = right[key];
  if (a === null && b === null) return 0;
  if (a === null) return 1;
  if (b === null) return -1;
  return Number(a) - Number(b);
}

function displayName(row: ReconstructedProduct): string {
  return row.identity.historicalName ?? row.identity.name ?? 'זהות חסרה';
}

function blankNumber(value: string | null): string {
  return value === null ? '—' : value;
}

function percent(value: string | null): string {
  return value === null ? '—' : `${value}%`;
}

function messageFor(error: Error): string {
  return ERROR_TEXT[error.message] ?? 'הפקת הדוח נכשלה.';
}

function readError(error: { message?: string; context?: { json?: () => Promise<{ error?: string }> } }, data: { error?: string } | null): string {
  if (data?.error) return data.error;
  return error.message ?? 'report_failed';
}

async function downloadWorkbook(envelope: HistoricalInventoryReportEnvelope) {
  const bytes = await historicalInventoryWorkbookBytes(envelope);
  const blob = new Blob([bytes], { type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' });
  const url = URL.createObjectURL(blob);
  const link = document.createElement('a');
  link.href = url;
  link.download = `mlaiko-historical-inventory-${envelope.report.businessDate}.xlsx`;
  link.click();
  URL.revokeObjectURL(url);
}

function devEnvelope(): HistoricalInventoryReportEnvelope | null {
  if (!import.meta.env.DEV) return null;
  if (typeof window === 'undefined' || new URLSearchParams(window.location.search).get('fixture') !== '1') return null;
  const row = (patch: Partial<ReconstructedProduct> & Pick<ReconstructedProduct, 'productId' | 'quantity' | 'quantityOutcome' | 'reconstructionMethod' | 'valuationOutcome'>): ReconstructedProduct => ({
    identity: { historicalName: 'מוצר לדוגמה', historicalBarcode: null, currentName: null, currentBarcode: null, name: 'מוצר לדוגמה', barcode: null, nameIsCurrentMetadata: false, recoveredFrom: 'audit_before_cutoff' },
    existedAtCutoff: true,
    archivedAtSnapshot: false,
    quantityClass: 'reconstructed',
    recordedUnitCostExVat: '10.5',
    costClass: 'reconstructed',
    inventoryValueExVat: '21',
    valueClass: 'supported',
    physicalCount: 'absent',
    explanation: 'הדוגמה מציגה את מבנה הדוח בלבד.',
    evidence: [{ source: 'audit_logs', id: 'example', role: 'persisted_quantity_anchor' }],
    warnings: [],
    ...patch,
  });
  return {
    businessName: 'עסק לדוגמה',
    report: {
      version: 'hi2.4',
      kind: 'book_reconstruction',
      businessId: '11111111-1111-4111-8111-111111111111',
      businessDate: '2024-06-30',
      timeZone: 'Asia/Jerusalem',
      exclusiveCutoffUtc: '2024-06-30T21:00:00.000Z',
      reconstructedAt: '2024-07-01T00:00:00.000Z',
      method: { quantity: 'audit anchor', cost: 'recorded cost', valuation: 'supported only' },
      rows: [
        row({ productId: '11111111-1111-4111-8111-111111111112', quantity: '2', quantityOutcome: 'supported_positive', reconstructionMethod: 'audit_anchor', valuationOutcome: 'supported_nonzero' }),
        row({ productId: '11111111-1111-4111-8111-111111111113', quantity: '0', quantityOutcome: 'supported_zero', reconstructionMethod: 'movement_reconstruction', valuationOutcome: 'supported_zero', recordedUnitCostExVat: null, costClass: 'unknown', inventoryValueExVat: '0', valueClass: 'supported', identity: { historicalName: '=שם', historicalBarcode: null, currentName: null, currentBarcode: null, name: '=שם', barcode: null, nameIsCurrentMetadata: false, recoveredFrom: 'movement_only' } }),
        row({ productId: '11111111-1111-4111-8111-111111111114', quantity: null, quantityClass: 'unknown', quantityOutcome: 'unknown', reconstructionMethod: 'unresolved', valuationOutcome: 'both_unresolved', recordedUnitCostExVat: null, costClass: 'unknown', inventoryValueExVat: null, valueClass: 'unvalued' }),
      ],
      excluded: [],
      limitations: ['Physical inventory count unavailable. No independent count was supplied, so no quantity is verified.', 'Partial valuation. The known subtotal is not the complete historical inventory value.'],
      summary: {
        identifiedHistoricalProducts: 3,
        supportedQuantities: 2,
        unknownQuantities: 1,
        supportedCosts: 1,
        unknownCosts: 2,
        conflictingProducts: 0,
        knownSubtotalExVat: '21',
        knownSubtotalIsComplete: false,
        estimatedSubtotalExVat: null,
        unvaluedProducts: 1,
        excludedProducts: 0,
        distinctHistoricalProductIdentities: 3,
        positiveSupportedQuantities: 1,
        zeroSupportedQuantities: 1,
        negativeOrConflictingQuantities: 0,
        knownPositiveQuantityWithoutSupportedCost: '0',
        unresolvedIdentities: 1,
        quantityCoverage: { numerator: 2, denominator: 3, percent: '66.6666' },
        valuationCoverage: { numerator: 2, denominator: 3, percent: '66.6666' },
        valuation: 'partial',
        quantityClassification: { supported_positive: 1, supported_zero: 1, supported_negative: 0, estimated: 0, conflicting: 0, unknown: 1 },
        reconstructionMethods: { movement_reconstruction: 1, audit_anchor: 1, direct_edit: 0, unresolved: 1 },
        valuationClassification: { supported_nonzero: 1, supported_zero: 1, quantity_known_cost_unresolved: 0, cost_known_quantity_unresolved: 0, both_unresolved: 1, estimated: 0 },
        supportedPositiveUnits: '2',
      },
      warnings: [],
    },
  };
}
