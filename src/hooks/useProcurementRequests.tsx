import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { supabase } from '@/integrations/supabase/client';
import { useBusinessAccess } from '@/hooks/useBusinessAccess';
import { useAuth } from '@/hooks/useAuth';
import { useToast } from '@/hooks/use-toast';
import { attachManagerQuotePrices } from '@/lib/v2/managerReads';

export interface ProcurementRequest {
  id: string;
  business_id: string;
  product_id: string;
  requested_quantity: number;
  trigger_type: 'out_of_stock' | 'below_threshold' | 'manual';
  urgency: 'low' | 'normal' | 'high';
  status: string;
  created_by: string | null;
  recommended_quote_id: string | null;
  notes: string | null;
  created_at: string;
  updated_at: string;
  supplier_a_id: string | null;
  supplier_b_id: string | null;
  pair_source: 'product' | 'category' | 'none';
  approval_status: 'pending' | 'approved' | 'rejected';
  products?: { name: string; barcode: string | null; quantity: number; product_category_id: string | null } | null;
  supplier_quotes?: { id: string }[];
  recommended_quote?: { supplier_id: string; price_per_unit: number; suppliers?: { name: string } | null } | null;
  product_threshold?: number | null;
  supplier_a_name?: string | null;
  supplier_b_name?: string | null;
}

export const useProcurementRequests = (statusFilter?: string, searchTerm?: string) => {
  const { businessContext } = useBusinessAccess();
  const { user } = useAuth();
  const { toast } = useToast();
  const queryClient = useQueryClient();
  const businessId = businessContext?.business_id;

  const { data: requests = [], isLoading, isError } = useQuery({
    queryKey: ['procurement-requests', businessId, statusFilter],
    queryFn: async () => {
      if (!businessId) return [];

      let query = supabase
        .from('procurement_requests')
        .select(`
          *,
          products(name, barcode, quantity, product_category_id),
          supplier_quotes!supplier_quotes_procurement_request_id_fkey(id)
        `)
        .eq('business_id', businessId)
        .order('created_at', { ascending: false });

      if (statusFilter === 'active') {
        query = query.in('status', ['draft', 'in_progress']);
      } else if (statusFilter && statusFilter !== 'all') {
        query = query.eq('status', statusFilter);
      }

      const { data, error } = await query;
      if (error) throw error;

      const rawData = data || [];

      // Fetch thresholds in batch
      const productIds = rawData.map((r: any) => r.product_id).filter(Boolean);
      const { data: thresholds } = productIds.length > 0
        ? await supabase
            .from('product_thresholds')
            .select('product_id, low_stock_threshold')
            .in('product_id', productIds)
        : { data: [] };

      const thresholdMap = new Map<string, number>();
      (thresholds || []).forEach((t: any) => thresholdMap.set(t.product_id, t.low_stock_threshold));

      // Fetch recommended quotes in batch
      const quoteIds = rawData
        .map((r: any) => r.recommended_quote_id)
        .filter(Boolean) as string[];

      let quoteMap = new Map<string, any>();
      if (quoteIds.length > 0) {
        const { data: quotesData } = await supabase
          .from('supplier_quotes')
          .select('id, supplier_id, suppliers(name)')
          .in('id', quoteIds);

        const priced = await attachManagerQuotePrices(businessId, quotesData || []);
        priced.forEach((q: any) => quoteMap.set(q.id, q));
      }

      // Fetch supplier names for pairs in batch
      const supplierIds = new Set<string>();
      rawData.forEach((r: any) => {
        if (r.supplier_a_id) supplierIds.add(r.supplier_a_id);
        if (r.supplier_b_id) supplierIds.add(r.supplier_b_id);
      });

      let supplierNameMap = new Map<string, string>();
      if (supplierIds.size > 0) {
        const { data: suppData } = await supabase
          .from('suppliers')
          .select('id, name')
          .in('id', Array.from(supplierIds));

        (suppData || []).forEach((s: any) => supplierNameMap.set(s.id, s.name));
      }

      return rawData.map((req: any) => ({
        ...req,
        supplier_quotes: Array.isArray(req.supplier_quotes) ? req.supplier_quotes.flat() : [],
        recommended_quote: req.recommended_quote_id ? (quoteMap.get(req.recommended_quote_id) || null) : null,
        product_threshold: thresholdMap.get(req.product_id) ?? null,
        supplier_a_name: req.supplier_a_id ? (supplierNameMap.get(req.supplier_a_id) || null) : null,
        supplier_b_name: req.supplier_b_id ? (supplierNameMap.get(req.supplier_b_id) || null) : null,
      })) as unknown as ProcurementRequest[];
    },
    enabled: !!businessId,
  });

  // Client-side search filtering
  const filteredRequests = searchTerm
    ? requests.filter(r => {
        const term = searchTerm.toLowerCase();
        const name = (r.products?.name ?? '').toLowerCase();
        const barcode = (r.products?.barcode ?? '').toLowerCase();
        return name.includes(term) || barcode.includes(term);
      })
    : requests;

  const createManualRequest = useMutation({
    mutationFn: async ({ productId, quantity, notes }: { productId: string; quantity: number; notes?: string }) => {
      if (!businessId || !user?.id) throw new Error('Missing business or user context');

      const { data, error } = await supabase
        .from('procurement_requests')
        .insert({
          business_id: businessId,
          product_id: productId,
          requested_quantity: quantity,
          trigger_type: 'manual' as const,
          urgency: 'normal' as const,
          status: 'draft',
          created_by: user.id,
          notes: notes || null,
        })
        .select()
        .single();

      if (error) throw error;
      return data;
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['procurement-requests'] });
      queryClient.invalidateQueries({ queryKey: ['low-stock-products'] });
      toast({ title: 'בקשת רכש נוצרה בהצלחה' });
    },
    onError: (error: Error) => {
      toast({ title: 'שגיאה ביצירת בקשת רכש', description: error.message, variant: 'destructive' });
    },
  });

  const cancelRequest = useMutation({
    mutationFn: async (requestId: string) => {
      const { error } = await supabase
        .from('procurement_requests')
        .update({ status: 'cancelled', updated_at: new Date().toISOString() })
        .eq('id', requestId);
      if (error) throw error;
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['procurement-requests'] });
      toast({ title: 'בקשת הרכש בוטלה' });
    },
    onError: (error: Error) => {
      toast({ title: 'שגיאה בביטול הבקשה', description: error.message, variant: 'destructive' });
    },
  });

  return {
    requests: filteredRequests,
    isLoading,
    isError,
    createManualRequest,
    cancelRequest,
  };
};
