
import React from 'react';
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from '@/components/ui/alert-dialog';
import { useToast } from '@/hooks/use-toast';
import { useRequireCanWriteAction } from '@/hooks/useRequireCanWriteAction';
import { supabase } from '@/integrations/supabase/client';
import type { Database } from '@/integrations/supabase/types';

// Extended product type that matches what InventoryTable passes
type Product = Database['public']['Tables']['products']['Row'] & {
  product_categories?: { name: string } | null;
  product_thresholds?: { low_stock_threshold: number } | null;
};

interface DeleteProductDialogProps {
  product: Product | null;
  open: boolean;
  onOpenChange: (open: boolean) => void;
  onProductDeleted: () => void;
}

export const DeleteProductDialog: React.FC<DeleteProductDialogProps> = ({
  product,
  open,
  onOpenChange,
  onProductDeleted,
}) => {
  const { toast } = useToast();
  const { canWrite, blockedClick, tooltipMessage } = useRequireCanWriteAction();

  const handleDelete = async () => {
    if (!product) return;
    if (!canWrite) { blockedClick(); return; }

    try {
      const { error } = await supabase.rpc('archive_product', {
        p_product_id: product.id,
      });

      if (error) throw error;

      toast({
        title: "המוצר הועבר לארכיון",
        description: product.quantity > 0
          ? `המוצר "${product.name}" יצא מהמלאי הפעיל. ${product.quantity} יחידות נשארות רשומות על הכרטיס ואינן נמחקות.`
          : `המוצר "${product.name}" יצא מהמלאי הפעיל. היסטוריית התנועות נשמרת.`,
      });

      onProductDeleted();
      onOpenChange(false);
    } catch (error) {
      console.error('Error deleting product:', error);
      toast({
        title: "שגיאה במחיקת המוצר",
        description: "אנא נסה שוב",
        variant: "destructive",
      });
    }
  };

  return (
    <AlertDialog open={open} onOpenChange={onOpenChange}>
      <AlertDialogContent dir="rtl">
        <AlertDialogHeader>
          <AlertDialogTitle>האם אתה בטוח?</AlertDialogTitle>
          <AlertDialogDescription>
            המוצר "{product?.name}" יועבר לארכיון ולא יוצג במלאי הפעיל.
            היסטוריית התנועות נשמרת. כמות רשומה נשארת על הכרטיס ואינה נמחקת אוטומטית.
          </AlertDialogDescription>
        </AlertDialogHeader>
        <AlertDialogFooter>
          <AlertDialogCancel>ביטול</AlertDialogCancel>
          <AlertDialogAction
            onClick={handleDelete}
            disabled={!canWrite}
            title={!canWrite ? tooltipMessage : undefined}
            className="bg-red-600 hover:bg-red-700 disabled:opacity-50"
          >
            העבר לארכיון
          </AlertDialogAction>
        </AlertDialogFooter>
      </AlertDialogContent>
    </AlertDialog>
  );
};
