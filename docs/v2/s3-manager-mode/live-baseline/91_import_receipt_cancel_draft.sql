CREATE OR REPLACE FUNCTION public.import_receipt_cancel_draft(p_receipt_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_receipt public.import_receipts; v_caller uuid := auth.uid();
BEGIN
  IF v_caller IS NULL THEN RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501'; END IF;
  SELECT * INTO v_receipt FROM public.import_receipts WHERE id = p_receipt_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Receipt not found'; END IF;
  IF NOT public.can_manage_business_imports(v_receipt.business_id, v_caller) THEN
    RAISE EXCEPTION 'Access denied' USING ERRCODE = '42501';
  END IF;
  IF v_receipt.status <> 'draft' THEN RAISE EXCEPTION 'Only drafts can be cancelled'; END IF;
  UPDATE public.import_receipts SET status = 'cancelled', updated_at = now() WHERE id = p_receipt_id;
END;
$function$
;
