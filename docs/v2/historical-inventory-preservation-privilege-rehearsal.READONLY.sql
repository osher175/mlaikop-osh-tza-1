-- READ ONLY. Do not apply. Do not edit.
-- The isolated fixture proof does not install these production function bodies.
-- Fingerprints already identify the bodies. This statement returns the privilege
-- metadata a later rehearsal would need: owner, whether the ACL is the default
-- NULL, and each grant's grantee, privilege, grant option, and grantor.
-- It does not return function source.

SELECT jsonb_pretty(jsonb_build_object(
  'purpose', 'privilege metadata only; function bodies are not returned',
  'audit_products_trigger', (
    SELECT pg_get_triggerdef(t.oid, true)
    FROM pg_trigger t
    JOIN pg_class c ON c.oid = t.tgrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relname = 'products'
      AND t.tgname = 'audit_products_trigger'
      AND NOT t.tgisinternal
  ),
  'functions', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'name', v.name,
      'signature', v.signature,
      'present', to_regprocedure(v.signature) IS NOT NULL,
      'fingerprint', CASE
        WHEN to_regprocedure(v.signature) IS NULL THEN NULL
        ELSE md5(pg_get_functiondef(to_regprocedure(v.signature)))
      END,
      'approved_fingerprint', v.approved,
      'fingerprint_matches_approved', CASE
        WHEN to_regprocedure(v.signature) IS NULL THEN false
        ELSE md5(pg_get_functiondef(to_regprocedure(v.signature))) = v.approved
      END,
      'owner', (
        SELECT pg_get_userbyid(p.proowner)
        FROM pg_proc p
        WHERE p.oid = to_regprocedure(v.signature)
      ),
      'acl_is_null', (
        SELECT p.proacl IS NULL
        FROM pg_proc p
        WHERE p.oid = to_regprocedure(v.signature)
      ),
      'acl', (
        SELECT CASE
          WHEN p.proacl IS NULL THEN NULL
          ELSE (
            SELECT jsonb_agg(jsonb_build_object(
              'grantee', CASE WHEN x.grantee = 0 THEN 'public' ELSE pg_get_userbyid(x.grantee) END,
              'privilege', x.privilege_type,
              'grantable', x.is_grantable,
              'grantor', pg_get_userbyid(x.grantor)
            ) ORDER BY x.grantee, x.privilege_type, x.grantor)
            FROM aclexplode(p.proacl) AS x
          )
        END
        FROM pg_proc p
        WHERE p.oid = to_regprocedure(v.signature)
      )
    ) ORDER BY v.name), '[]'::jsonb)
    FROM (VALUES
      ('complete_quick_sale', 'public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)', '11162807aa387af9beda604ef555a845'),
      ('reverse_quick_sale', 'public.reverse_quick_sale(uuid,uuid)', '2d00eb384d9b16308a72b0f2995e9fd5'),
      ('reverse_inventory_action', 'public.reverse_inventory_action(uuid)', '2b4e5aab781bbe494d95a642457dd676'),
      ('record_legacy_sale', 'public.record_legacy_sale(uuid,uuid,integer,numeric,uuid,text,uuid)', '682f36269b783c9470acef6fef278080'),
      ('record_customer_return', 'public.record_customer_return(uuid,uuid,integer,uuid,text,text)', '199f593c7f446d44cb1ae271581521ab'),
      ('execute_inventory_transaction', 'public.execute_inventory_transaction(uuid,uuid,uuid,text,integer,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,uuid,text,text,text,uuid,jsonb)', 'da6edad9116597c67eb67109bdfc6926'),
      ('post_purchase_receipt', 'public.post_purchase_receipt(uuid,uuid,uuid,uuid,jsonb,boolean)', '7ae2039aee31a9f7b148bc69dd752dd6'),
      ('inventory_products_page', 'public.inventory_products_page(uuid,text,text,integer,integer)', '640cb7c062f89dbc45af7a00bf43332b'),
      ('inventory_stock_counts', 'public.inventory_stock_counts(uuid)', '8150c682c12f18b0c4cdcba60480778f'),
      ('products_needing_notifications', 'public.products_needing_notifications(uuid,boolean,integer,boolean,integer,integer)', 'ecc1f6f2327ad9021e707ed1b6ab86a8'),
      ('search_products', 'public.search_products(text,uuid,integer)', '4a978e2d7be65bb44c1bae311438ce29'),
      ('get_product_autocomplete', 'public.get_product_autocomplete(text,uuid,integer)', '94b1e7e78878c9557d22590fcd0639c5'),
      ('audit_products_changes', 'public.audit_products_changes()', '19bbb40fa280112e2919da934c876af6')
    ) AS v(name, signature, approved)
  )
)) AS privilege_rehearsal;
