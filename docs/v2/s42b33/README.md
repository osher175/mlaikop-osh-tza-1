# S4.2B.3.3 review package

Unapplied. Do not run `02-migration.UNAPPLIED.sql` or `04-rollback.UNAPPLIED.sql` against production from this package until the review is accepted.

Baseline: `09e7227f3036c5d2bbe14c4976644df4a6fbd5b2`, with the S4.2B.3.2 confirmation guards already installed.

This correction closes an authorization gap in the registration functions. It does not redesign the product editor, and it does not change the tier C default or the billing gate.

## Alias rule

A business manager may supply aliases only while creating a genuinely new manufacturer or tire model.

When the call resolves an existing canonical identity:

- The existing identity is returned.
- An alias that already belongs to that identity is accepted and is not inserted again.
- Text that is the canonical name itself is accepted and is not stored as a second alias.
- A new alias for that identity is rejected. The call raises `new alias cannot be attached to an existing identity` and stores nothing.
- A conflicting alias is rejected. The call raises and rolls back, including a manufacturer or model this same call had just inserted.
- A submitted alias is not silently discarded.

The same rule applies after a unique-violation race that resolves an identity created by another transaction. Platform administrators are subject to it on these two registration functions. Their existing alias path is unchanged: `register_brand_alias`, `register_tire_model`, and `register_tire_model_alias` still require `catalog_shared_can_write()`.

## Authorization

`catalog_manager_may_register` allows the call only when `auth.uid()` is present and either:

- `catalog_shared_can_write()` is true, or
- `can_manage_business_imports(business, uid)` and `can_business_write(business)` are both true.

That is the existing owner / approved business-admin predicate plus the existing billing gate. Ordinary staff, viewers, and anonymous callers are denied before any catalog lock or read. The helper itself is not executable by `authenticated`, `anon`, or `service_role`. Only the two registration functions are executable, and only by `authenticated`.

`catalog_shared_can_write()` reads `auth.role()` and `auth.uid()`, then `has_role_or_higher`. It does not read `current_user`. The new functions are `SECURITY DEFINER`, but ownership does not make an ordinary caller a platform administrator. An isolated probe owned by the migration role returns false for a business owner, a business manager, and ordinary staff, and true for a platform administrator.

Authenticated users do not gain direct writes on `brands`, `brand_aliases`, `tire_models`, or `tire_model_aliases`. Preflight and verification check table and column privileges on all four tables. `DELETE` is a table privilege, so it is checked on the table. Column checks cover `SELECT`, `INSERT`, and `UPDATE`.

## Tier C

A new manufacturer is stored with tier `C`. The caller does not choose a tier. Existing brands keep their tiers.

Tier C is the lowest of the existing procurement tiers A, B, and C. `procurement-select-suppliers` looks for a comparison supplier in that order. A supplier later linked to a manager-registered manufacturer is considered only after suppliers of tier A and tier B brands. This does not change sale price, stock, or the caller's supplier choice. This correction does not change that policy.

## Legacy `create_brand_if_missing`

The installed function is `SECURITY DEFINER` and was executable by `authenticated` and `service_role`. Its own check is `is_active_business_actor`: any approved member, with no manager check and no billing check. It looks up `lower(name)` with `LIMIT 1`, so it does not use `catalog_normalize_name` and does not reject the ambiguous Conti / CONTI pair. It inserts the caller-supplied tier, and the default is `'standard'`.

`'standard'` fails the `brands.tier` check (`A`, `B`, or `C`), so the default path cannot insert. An explicit tier `A`, `B`, or `C` can insert a new brand. The name guard still rejects an invalid name, a duplicate normalized name, and a name that collides with an alias. The function does not write aliases. The application client does not call it.

That authenticated grant bypasses the manager-only registration path and the tier C policy. This migration revokes `EXECUTE` from `authenticated` and leaves `service_role` in place. `service_role` remains a trusted backend and is still subject to the name guard. Staff, business managers, and platform-admin sessions can no longer call it. Platform administrators continue to register and attach aliases through the functions gated by `catalog_shared_can_write()`.

Rollback restores `EXECUTE` to `authenticated` and `service_role`. The function body is not changed. Its fingerprint is `88512c9bd635ab278663dc3614615938`.

## Provenance

`catalog_registration_events` records the acting user, originating business, timestamp, entity, and whether the identity was created or resolved. Row security is enabled and forced. The only policy is `SELECT` for `authenticated`:

`(is_business_member(business_id) OR ((actor_id = auth.uid()) AND can_manage_business_imports(business_id, auth.uid())))`

There is no insert, update, or delete grant for `authenticated`, `anon`, or `service_role`. Other businesses cannot read the rows. The shared manufacturer and model rows do not carry the originating business.

If the table already exists, installation checks that it has exactly these seven columns, a primary key, and the manufacturer/model and created/resolved checks. A different shape fails the transaction before any function is created. A matching table is kept, including its rows.

## Checks

Preflight and verification return `PASS` only when the check count is exact and every check is true. A missing function, a missing table, or a NULL privilege is a failure, not a pass.

Pinned fingerprints are `md5` of `pg_get_functiondef` after normalizing CRLF, measured on PostgreSQL 15 from the installed function source:

- `catalog_normalize_name(text)` `29b2071d91ac5f4387db923019474f36`
- `catalog_name_lock(text,text)` `28c0a9485bbf2aa29b09ee22a9d88f8e`
- `catalog_shared_can_write()` `0b5aa6ccb9dd3be7645bb48a8723e89b`
- `catalog_actor_can_write(uuid)` `3a45f601fc7fab169e771924a9254e3c`
- `can_manage_business_imports(uuid,uuid)` `9bcdfc44985b090d9ada68b399beaf0a`
- `can_business_write(uuid)` `b622e5ac18bf1e53bf89550d90b9d666`
- `register_brand_alias(uuid,uuid,text)` `a51cf81e5496a5948c3aa12a03efe401`
- `register_tire_model(uuid,uuid,text)` `dbbc2eea403ac16192746658feabe2b6`
- `register_tire_model_alias(uuid,uuid,text)` `5748cd343cc0881ce8ab88ca0aa81132`
- `brands_s42b2_name_guard()` `a63f49662fd1f616c5947a94ff568a6c`
- `tire_models_s42b2_name_guard()` `9eb8a19caf05612cb4d7c772efce370a`
- `brand_alias_before_write()` `459f18a8bb9b89235853dad8bf3cca33`
- `tire_model_alias_before_write()` `5f1206f8a5b71a875ff941322ca42c47`
- the three S4.2B.3.2 confirmation wrappers, unchanged
- `catalog_manager_may_register(uuid)` `29431994104c74a844939a8b90d77ef3`
- `register_catalog_manufacturer(uuid,text,text[])` `1a50c2016fde9b562c0426e8cdf08330`
- `register_catalog_tire_model(uuid,uuid,text,text[])` `811c0917d93fe09a8f3b2f1da01bf510`

## Files

1. `01-preflight.READONLY.sql` — baseline checks. Expect `"status": "PASS"` and `"checks": 24`.
2. `02-migration.UNAPPLIED.sql` — one transaction. Rejects a second run while the functions exist. Rejects a drifted provenance table.
3. `03-verify.READONLY.sql` — privilege, ownership, fingerprint, and policy checks. Expect `"status": "PASS"` and `"checks": 27`.
4. `04-rollback.UNAPPLIED.sql` — drops the three functions and restores the legacy brand grant.

## Rollback limits

Rollback does not delete registered manufacturers, models, aliases, product associations, or provenance rows. After real registrations, those identities remain selectable and products keep their associations. The registration functions are gone, so managers cannot register further identities until the migration is applied again. Applying it again is safe when the provenance table still has the expected shape. The table is not emptied. A second rollback fails because the functions are already absent.

Rollback does not restore a world in which those identities were never registered. It also does not reverse a product save the user made after selecting a registered identity. It does restore `EXECUTE` on `create_brand_if_missing` to `authenticated`.
