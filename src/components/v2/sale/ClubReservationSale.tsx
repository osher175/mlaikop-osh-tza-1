import React, { useMemo, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { v2Button } from '@/components/v2/Controls';
import {
  formatAgorotIls,
  fulfillReadyClubAllocation,
  listReadyClubAllocations,
  specLabel,
  type ReadyClubAllocation,
} from '@/lib/v2/clubFulfillment';

const when = new Intl.DateTimeFormat('he-IL', {
  dateStyle: 'short',
  timeStyle: 'short',
  timeZone: 'Asia/Jerusalem',
});

export const ClubReservationSale: React.FC<{
  businessId: string;
  salespersonEmployeeId: string | null;
  onCompleted: (message: string) => void;
}> = ({ businessId, salespersonEmployeeId, onCompleted }) => {
  const [openId, setOpenId] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [idempotencyKey, setIdempotencyKey] = useState(() => crypto.randomUUID());
  const query = useQuery({
    queryKey: ['ready-club-allocations', businessId],
    queryFn: () => listReadyClubAllocations(businessId),
  });
  const rows = query.data ?? [];
  const selected = useMemo(
    () => rows.find((row) => row.allocationId === openId) ?? null,
    [rows, openId],
  );

  const confirm = async (allocation: ReadyClubAllocation) => {
    if (!salespersonEmployeeId) {
      setError('יש לבחור איש מכירות לפני אישור העסקה');
      return;
    }
    setSaving(true);
    setError(null);
    try {
      const result = await fulfillReadyClubAllocation({
        businessId,
        allocation,
        salespersonEmployeeId,
        idempotencyKey,
        balanceReceivedAgorot: allocation.remainingBalanceAgorot,
      });
      onCompleted(result.replayed ? 'השריון כבר מומש. לא נוצרה עסקה כפולה.' : 'השריון מומש והעסקה נרשמה.');
      setOpenId(null);
      setIdempotencyKey(crypto.randomUUID());
      await query.refetch();
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : 'המימוש נכשל. לא נוצרה עסקה.');
    } finally {
      setSaving(false);
    }
  };

  return (
    <section className="rounded-[18px] border border-v2-border bg-v2-surface shadow-[var(--v2-shadow)] p-4 space-y-3">
      <div className="flex items-center justify-between gap-3">
        <h2 className="font-extrabold">שריוני מועדון</h2>
        <button type="button" className={v2Button.secondary} onClick={() => { void query.refetch(); }}>רענון</button>
      </div>
      {query.isLoading && <p className="text-sm text-v2-muted">טוען שריונים מאושרים…</p>}
      {query.isError && <p className="text-sm text-v2-red">לא הצלחנו לטעון שריוני מועדון.</p>}
      {!query.isLoading && !query.isError && rows.length === 0 && (
        <p className="text-sm text-v2-muted">אין שריוני מועדון מוכנים למימוש.</p>
      )}
      <ul className="space-y-2">
        {rows.map((row) => (
          <li key={row.allocationId}>
            <button
              type="button"
              className={`w-full text-right rounded-2xl border px-3 py-3 ${openId === row.allocationId ? 'border-v2-primary bg-v2-table-head' : 'border-v2-border'}`}
              onClick={() => { setOpenId(row.allocationId); setError(null); }}
            >
              <span className="block font-bold">{row.customerDisplayName}</span>
              <span className="block text-sm text-v2-muted">{row.productName} · {row.quantity} יח׳ · יתרה {formatAgorotIls(row.remainingBalanceAgorot)}</span>
            </button>
          </li>
        ))}
      </ul>
      {selected && (
        <div className="rounded-2xl border border-v2-border p-3 space-y-2 text-sm">
          <p><span className="text-v2-muted">לקוח</span> · {selected.customerDisplayName}</p>
          <p><span className="text-v2-muted">רכב</span> · {selected.vehicleDisplay}</p>
          <p><span className="text-v2-muted">תור התקנה</span> · {when.format(new Date(selected.appointmentStartsAt))}</p>
          <p><span className="text-v2-muted">מוצר</span> · {selected.productName} {specLabel(selected.specSnapshot)}</p>
          <p><span className="text-v2-muted">כמות נעולה</span> · {selected.quantity}</p>
          <p><span className="text-v2-muted">סכום מוסכם</span> · {formatAgorotIls(selected.agreedPackageTotalAgorot)}</p>
          <p><span className="text-v2-muted">מקדמה שהתקבלה</span> · {formatAgorotIls(selected.depositReceivedAgorot)}</p>
          <p className="font-extrabold">יתרה לגבייה · {formatAgorotIls(selected.remainingBalanceAgorot)}</p>
          <p className="text-xs text-v2-muted">המחיר, הכמות והמקדמה נעולים לפי אישור המועדון. העסקה נרשמת בסכום המוסכם המלא.</p>
          {error && <p className="text-v2-red font-semibold">{error}</p>}
          <button
            type="button"
            className={`${v2Button.primary} w-full`}
            disabled={saving || !salespersonEmployeeId}
            onClick={() => { void confirm(selected); }}
          >
            {saving ? 'שומר…' : selected.remainingBalanceAgorot === 0 ? 'אישור מימוש ללא יתרה' : 'אישור גביית היתרה ומימוש השריון'}
          </button>
        </div>
      )}
    </section>
  );
};
