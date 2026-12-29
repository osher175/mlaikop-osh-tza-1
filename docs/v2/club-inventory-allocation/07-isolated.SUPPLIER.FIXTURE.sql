-- Disposable supplier-return tables for club allocation coexistence. Never run on production.
CREATE TABLE public.suppliers (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id)
);
CREATE TABLE public.inventory_actions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL,
  user_id uuid,
  product_id uuid,
  action_type text,
  quantity_changed integer,
  currency text,
  cost_snapshot_ils numeric,
  notes text,
  timestamp timestamptz,
  source text,
  reference_type text,
  reference_id uuid,
  is_reversal boolean,
  reference_meta jsonb
);
INSERT INTO public.suppliers (id, business_id)
VALUES ('77777777-7777-7777-7777-777777777777', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
