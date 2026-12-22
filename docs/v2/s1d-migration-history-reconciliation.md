# S1-D migration-history reconciliation

S1-B.3 is already installed and structurally verified in production. The six-argument `public.inventory_products_page(uuid,text,text,integer,integer,text[])` overload was applied manually through the Supabase SQL Editor after backup. Do not execute the installation SQL again.

## Preserved documentation

The exact approved SQL and verification/rollback files remain outside `supabase/migrations`:

- `docs/v2/s1b1-inventory-search-terms.UNAPPLIED.sql`
- `docs/v2/s1b1-inventory-search-terms-preflight.READONLY.sql`
- `docs/v2/s1b1-inventory-search-terms-verify.READONLY.sql`
- `docs/v2/s1b1-inventory-search-terms-rollback.UNAPPLIED.sql`

The installation file still contains a guard that raises if the six-argument function is already present. Re-running it against production would fail and must not be attempted.

## Current repository history

Latest migration on `origin/main` at integration time:

`20260812121930_d26efe87-38de-4947-b52e-1f647f96f8c7.sql`

Repository history still records only the original five-argument `inventory_products_page` migration:

`supabase/migrations/20260809125450_f1511e49-7d5b-4f44-9c2d-4f44a3761cea.sql`

## Proposed migration version

`20261222183000`

Proposed filename, after explicit approval only:

`supabase/migrations/20261222183000_s1b3_inventory_products_page_search_terms.sql`

This file must not be added to the automatic deployment path until that approval is given.

## Proposed reconciliation commands

These commands are a plan only. Do not run them until production release and migration-history reconciliation are both approved.

1. Confirm production still has exactly two overloads and that the six-argument function matches the approved contract, using `docs/v2/s1b1-inventory-search-terms-verify.READONLY.sql`.
2. After approval, copy the approved installation text into the proposed migration filename above, keeping the already-installed guard so a later accidental execution cannot recreate the function.
3. Record the version as already applied, without executing SQL:

```
supabase migration list
supabase migration repair --status applied 20261222183000
supabase migration list
```

4. Do not run `supabase db push`, `supabase migration up`, or the installation SQL against production.

Remote migration history must stay unchanged until that approved repair step.
