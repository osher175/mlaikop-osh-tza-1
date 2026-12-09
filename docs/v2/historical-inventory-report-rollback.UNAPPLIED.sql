-- HI.3 rollback. One transaction. Drops only the three historical report functions,
-- in dependency order. It does not change product, movement, audit, or cost rows,
-- source-table privileges, row security policies, or HI.1.

BEGIN;

DROP FUNCTION IF EXISTS public.historical_inventory_evidence(uuid);
DROP FUNCTION IF EXISTS public.historical_inventory_audit_details(jsonb);
DROP FUNCTION IF EXISTS public.historical_inventory_value_object(jsonb);

COMMIT;
