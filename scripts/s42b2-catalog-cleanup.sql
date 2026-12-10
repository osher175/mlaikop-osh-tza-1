-- Catalog audit history is append-only, including for service_role.
-- Deleting specification rows would only append another event, so this file
-- does not clear catalog data. The isolated proof rolls an empty second
-- database back instead of deleting rows from a database that already has history.
SELECT 'catalog cleanup is not a rollback path' AS note;
