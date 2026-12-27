CREATE OR REPLACE FUNCTION public.is_business_member(_business_id uuid, _user_id uuid DEFAULT auth.uid())
 RETURNS boolean
 LANGUAGE sql
 STABLE STRICT SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.user_businesses
    WHERE user_id = _user_id AND business_id = _business_id
  ) OR EXISTS (
    -- TEMPORARY fallback during architectural transition.
    -- Remove after full backfill of owners into user_businesses.
    SELECT 1 FROM public.businesses
    WHERE id = _business_id AND owner_id = _user_id
  );
$function$
