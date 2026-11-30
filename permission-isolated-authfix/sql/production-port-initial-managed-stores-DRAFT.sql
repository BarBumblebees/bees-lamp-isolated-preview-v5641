-- UNAPPLIED production initial scope migration. Run after grants and overrides tables exist.
BEGIN;
CREATE TABLE private.bees_permission_migration_markers(name text PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE private.bees_permission_migration_markers ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.bees_permission_migration_markers FROM PUBLIC,anon,authenticated;
DO $$
BEGIN
 INSERT INTO private.bees_permission_migration_markers(name) VALUES('initial_managed_stores') ON CONFLICT DO NOTHING;
 IF FOUND THEN
 INSERT INTO private.bees_store_management_grants(staff_id,store_id)
 SELECT p.id,p.default_store_id FROM public.staff_profiles p JOIN public.stores s ON s.id=p.default_store_id
 WHERE p.role='store_admin' AND p.active AND p.retired_at IS NULL AND s.active
 ON CONFLICT DO NOTHING;
 END IF;
END $$;
COMMIT;
