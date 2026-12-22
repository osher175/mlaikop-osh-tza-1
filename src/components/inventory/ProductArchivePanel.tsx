import React, { useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { ArchiveRestore } from 'lucide-react';
import { supabase } from '@/integrations/supabase/client';
import { useToast } from '@/hooks/use-toast';
import { v2Button } from '@/components/v2/Controls';
import { Bidi } from '@/components/v2/Display';
import { EmptyState, ErrorState, LoadingSkeleton } from '@/components/v2/States';
import { archiveMigrationPending } from '@/lib/v2/archivedProduct';
import { isAbortError, sanitizeSearchTerm, searchIdentity, tireSizeSearchTerms } from '@/lib/v2/inventorySearch';
import {
  AlertDialog, AlertDialogCancel, AlertDialogContent, AlertDialogDescription,
  AlertDialogFooter, AlertDialogHeader, AlertDialogTitle,
} from '@/components/ui/alert-dialog';
import { Button } from '@/components/ui/button';

interface ArchivedProduct {
  id: string;
  name: string;
  barcode: string | null;
  brand_id: string | null;
  archived_at: string | null;
  archive_reason: string | null;
  quantity: number;
}

const dateLabel = (value: string | null) => {
  if (!value) return 'תאריך לא נשמר';
  const parsed = new Date(value);
  if (Number.isNaN(parsed.getTime())) return 'תאריך לא נשמר';
  return new Intl.DateTimeFormat('he-IL', { dateStyle: 'short', timeStyle: 'short' }).format(parsed);
};

export const ProductArchivePanel: React.FC<{
  businessId: string;
  search: string;
  pending?: boolean;
  canWrite: boolean;
  variant?: 'v2' | 'legacy';
}> = ({ businessId, search, pending = false, canWrite, variant = 'v2' }) => {
  const { toast } = useToast();
  const queryClient = useQueryClient();
  const [pendingId, setPendingId] = useState<string | null>(null);
  const [confirming, setConfirming] = useState<ArchivedProduct | null>(null);
  const term = sanitizeSearchTerm(search);
  const terms = tireSizeSearchTerms(search).map(sanitizeSearchTerm).filter(Boolean);

  const archived = useQuery({
    queryKey: ['product-archive', businessId, searchIdentity(search)],
    queryFn: async ({ signal }) => {
      let query = supabase
        .from('products')
        .select('id, name, barcode, brand_id, archived_at, archive_reason, quantity')
        .eq('business_id', businessId)
        .not('archived_at', 'is', null)
        .order('archived_at', { ascending: false })
        .limit(50);
      if (terms.length) query = query.or(terms.flatMap((value) => [`name.ilike.%${value}%`, `barcode.ilike.%${value}%`]).join(','));
      if (signal) query = query.abortSignal(signal);
      const { data, error } = await query;
      if (error) throw error;
      return (data ?? []) as ArchivedProduct[];
    },
  });
  const brands = useQuery({
    queryKey: ['v2-brands'],
    queryFn: async () => {
      const { data, error } = await supabase.from('brands').select('id, name');
      if (error) throw error;
      return new Map((data ?? []).map((brand) => [brand.id, brand.name]));
    },
    staleTime: 5 * 60 * 1000,
  });

  const reactivate = async (product: ArchivedProduct) => {
    setPendingId(product.id);
    try {
      const { error } = await supabase.rpc('reactivate_product', {
        p_product_id: product.id,
        p_reason: 'החזרה ידנית לפעילות',
      });
      if (error) throw error;
      toast({ title: 'המוצר חזר לפעילות', description: `המוצר "${product.name}" חזר למלאי הפעיל. הכמות וההיסטוריה נשמרו.` });
      setConfirming(null);
      await queryClient.invalidateQueries({ queryKey: ['product-archive', businessId] });
      await queryClient.invalidateQueries({ queryKey: ['products'] });
    } catch (error) {
      toast({
        title: 'ההחזרה לפעילות נכשלה',
        description: error instanceof Error ? error.message : 'המוצר נשאר בארכיון.',
        variant: 'destructive',
      });
    } finally {
      setPendingId(null);
    }
  };

  const shell = variant === 'v2'
    ? 'rounded-[18px] bg-v2-surface border border-v2-border shadow-[var(--v2-shadow)] overflow-hidden'
    : 'rounded-lg border bg-white overflow-hidden';

  return (
    <section className={`${shell} v2-archive-results`} aria-label="ארכיון מוצרים">
      {pending || archived.isLoading || isAbortError(archived.error) ? <LoadingSkeleton variant="panel" /> : archiveMigrationPending(archived.error) ? (
        <ErrorState
          title="ארכיון המוצרים עדיין לא זמין"
          description="עדכון מסד הנתונים שמוסיף את הארכיון עדיין לא הוחל. זו אינה רשימה ריקה. המלאי הפעיל נשאר זמין."
        />
      ) : archived.error ? (
        <ErrorState onRetry={() => { void archived.refetch(); }} />
      ) : (archived.data ?? []).length === 0 ? (
        <EmptyState title="אין מוצרים בארכיון" description={term ? 'לא נמצא מוצר בארכיון לפי החיפוש.' : 'מוצרים שהועברו לארכיון יופיעו כאן.'} />
      ) : (
        <>
          <ul className="v2-archive-compact divide-y divide-v2-border max-w-full min-w-0" aria-label="מוצרים בארכיון">
            {(archived.data ?? []).map((product) => (
              <li key={product.id} className="p-3 min-w-0">
                <p className="font-bold break-words">{product.name}</p>
                <p className="mt-1 text-sm">{product.barcode ? <Bidi>{product.barcode}</Bidi> : '—'}</p>
                <p className="text-sm break-words">{product.brand_id ? (brands.data?.get(product.brand_id) ?? '—') : '—'}</p>
                <p className="text-sm text-v2-muted">{dateLabel(product.archived_at)}</p>
                <p className="text-sm break-words">{product.archive_reason || 'לא נרשמה סיבה'}</p>
                <div className="mt-2">
                  {canWrite ? (
                    <button
                      type="button"
                      className={variant === 'v2' ? v2Button.secondary : 'inline-flex h-10 items-center gap-2 rounded-md border px-3 font-semibold'}
                      disabled={pendingId === product.id}
                      onClick={() => setConfirming(product)}
                    >
                      <ArchiveRestore className="h-4 w-4" aria-hidden />
                      {pendingId === product.id ? 'מחזיר…' : 'החזרה לפעילות'}
                    </button>
                  ) : 'אין הרשאת כתיבה'}
                </div>
              </li>
            ))}
          </ul>
        <div className="v2-archive-table overflow-x-auto">
          <table className="w-full min-w-[760px] text-sm">
            <thead className={variant === 'v2' ? 'bg-v2-table-head text-v2-muted' : 'bg-gray-50 text-gray-600'}>
              <tr>
                {['שם', 'ברקוד', 'מותג', 'תאריך ארכיון', 'סיבה', 'פעולה'].map((heading) => (
                  <th key={heading} className="px-3 py-3 text-right font-semibold">{heading}</th>
                ))}
              </tr>
            </thead>
            <tbody>
              {(archived.data ?? []).map((product) => (
                <tr key={product.id} className="border-t border-v2-border">
                  <td className="px-3 py-2.5 font-bold">{product.name}</td>
                  <td className="px-3 py-2.5">{product.barcode ? <Bidi>{product.barcode}</Bidi> : '—'}</td>
                  <td className="px-3 py-2.5">{product.brand_id ? (brands.data?.get(product.brand_id) ?? '—') : '—'}</td>
                  <td className="px-3 py-2.5">{dateLabel(product.archived_at)}</td>
                  <td className="px-3 py-2.5">{product.archive_reason || 'לא נרשמה סיבה'}</td>
                  <td className="px-3 py-2.5">
                    {canWrite ? (
                      <button
                        type="button"
                        className={variant === 'v2' ? v2Button.secondary : 'inline-flex h-10 items-center gap-2 rounded-md border px-3 font-semibold'}
                        disabled={pendingId === product.id}
                        onClick={() => setConfirming(product)}
                      >
                        <ArchiveRestore className="h-4 w-4" aria-hidden />
                        {pendingId === product.id ? 'מחזיר…' : 'החזרה לפעילות'}
                      </button>
                    ) : 'אין הרשאת כתיבה'}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
        </>
      )}

      <AlertDialog open={!!confirming} onOpenChange={(open) => { if (!open && !pendingId) setConfirming(null); }}>
        <AlertDialogContent dir="rtl">
          <AlertDialogHeader>
            <AlertDialogTitle>החזרה לפעילות</AlertDialogTitle>
            <AlertDialogDescription>
              להחזיר את "{confirming?.name}" לפעילות? הזהות, הברקוד, העלות, הספק והיסטוריית התנועות נשמרים. הכמות הרשומה לא תשתנה.
            </AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel disabled={!!pendingId}>ביטול</AlertDialogCancel>
            <Button
              disabled={!confirming || !!pendingId}
              onClick={() => { if (confirming) void reactivate(confirming); }}
            >
              {pendingId ? 'מחזיר…' : 'החזרה לפעילות'}
            </Button>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </section>
  );
};
