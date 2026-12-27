CREATE OR REPLACE FUNCTION public.get_user_business_context(user_uuid uuid DEFAULT auth.uid())
 RETURNS TABLE(business_id uuid, business_name text, user_role text, is_owner boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT b.id, b.name, 'OWNER'::TEXT, true
  FROM public.businesses b
  WHERE b.owner_id = user_uuid
  
  UNION ALL
  
  SELECT b.id, b.name, bu.role, false
  FROM public.businesses b
  JOIN public.business_users bu ON b.id = bu.business_id
  WHERE bu.user_id = user_uuid AND bu.status = 'approved'
  
  LIMIT 1;
$function$
