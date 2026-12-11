# S4.2B.3.3 production closeout

Status: the S4.2B.3.3 SQL package was manually applied in Mlaiko production and verified there. Do not run it again.

The five release files below are the installed package. Their bytes stay as verified. This closeout is a separate record and is not part of that hash set.

## Do not replay

`02-migration.UNAPPLIED.sql` is kept under its original name so the verified hash still identifies the installed text. It has already been applied. Running it again hits its transaction precondition that the registration functions must be absent, raises, and rolls the transaction back. Do not treat that file as a pending migration, and do not copy it into `supabase/migrations`. Deployment applies `supabase/migrations` only. This package is not in that directory, so a deploy will not replay it.

`04-rollback.UNAPPLIED.sql` remains the recovery package. Do not execute it unless a later incident requires the registration entry points to be removed.

## Installed package

| File | SHA256 |
| --- | --- |
| `01-preflight.READONLY.sql` | `aa1766d74f3dab6d729cda048e0a56c7825ab656e31bc48e8c02612e8fa7aba7` |
| `02-migration.UNAPPLIED.sql` | `c1ef3130c91c332ae5097a8eacff5a50ee44ba7ea53c38dffa3ae831286b8733` |
| `03-verify.READONLY.sql` | `d064bfd9d337fdfc3d394070118564c96481d6a37928ee48a3c4f826e30d3fdc` |
| `04-rollback.UNAPPLIED.sql` | `083e2b75ae0176f8af8fea063ae7a2056ad5f3f44d83b5bf4c7b1f5152b45558` |
| `README.md` | `ccc7a649860a5d68592ff9a35b7c0dccdbdb12299fce3fa259b5031d04ee82e9` |

The operator confirmed that all five hashes matched the files that were installed.

## Production results

Reported by the operator after installation. This closeout does not repeat those queries, and no production SQL was run while writing it.

- S4.2B.3.2 baseline was already installed and verified.
- Production preflight: PASS, 24/24. Failures: `[]`.
- Backup and migration execution were explicitly approved by the operator. The exact backup timestamp and restore capability were not independently verified.
- Migration execution: Success. No rows returned.
- Production verification: PASS, 27/27. Failures: `[]`.
- Rollback was not executed.

## Authorization installed

Authorized business managers can register a canonical manufacturer or tire model. Aliases are stored only when that call creates the identity. A resolved identity is returned as-is. An alias that already belongs to it is accepted. A new alias and a conflicting alias are rejected, and the call does not keep a partial write.

`catalog_shared_can_write()` is unchanged. It still reads the caller session through `auth.role()` and `auth.uid()`. Authenticated users received no direct write grant on `brands`, `brand_aliases`, `tire_models`, or `tire_model_aliases`.

`EXECUTE` on `create_brand_if_missing` was revoked from `authenticated`. `service_role` keeps its grant. The function body was not changed. Staff, business managers, and platform-admin sessions can no longer call it. Platform administrators continue to register and attach aliases through `register_brand_alias`, `register_tire_model`, and `register_tire_model_alias`.

## Tier C

A manufacturer created by the new registration function is stored as tier `C`. The caller does not choose a tier. Existing brands keep their tiers. Procurement comparison-supplier selection prefers tier A, then B, then C, so a supplier later linked to one of these manufacturers is considered after tiers A and B. Sale price, stock, and the billing gate are unchanged.

## Rollback limitations

Rollback drops `register_catalog_manufacturer`, `register_catalog_tire_model`, and `catalog_manager_may_register` only. It does not delete registered manufacturers, models, aliases, product associations, or `catalog_registration_events` rows. Those identities remain selectable. Managers cannot register further identities until the migration is applied again, and a second apply requires the provenance table to still have its expected shape.

Rollback restores `EXECUTE` on `create_brand_if_missing` to `authenticated` and `service_role`. That restores the previous legacy grant, including the path that any approved member could call with an explicit tier `A`, `B`, or `C`. It does not undo a product save made after a registered identity was selected. A second rollback fails because the registration functions are already absent.

## Remaining live UI acceptance

Local tests and the production SQL checks are complete. Authenticated use in the published application has not been exercised. After publication, confirm on a live business:

- A non-owner manager sees the real manufacturer list, with a visible loading, empty, or error state. A failed read stays an error and is not shown as an empty registry.
- Adding a manufacturer or a model selects the created or resolved identity, keeps the product draft, and does not save or verify the product by itself.
- Model registration stays disabled until a manufacturer is selected, and the new model stays on that manufacturer.
- Repeating an existing name resolves that identity. A new alias on an existing identity is rejected in the dialog and is not stored.
- Changing the manufacturer clears a model that belongs to the previous manufacturer.
- Ordinary staff do not get the registration actions.

The review route `/dev/s42b3` is compiled only when `import.meta.env.DEV` is true. The production build does not contain `s42b3`.
