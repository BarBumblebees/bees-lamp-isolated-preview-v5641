-- Unapplied structural migration draft; production-shaped isolated testing only.
BEGIN;
CREATE TABLE private.bees_store_management_grants (
 staff_id uuid NOT NULL REFERENCES public.staff_profiles(id) ON DELETE CASCADE,
 store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE CASCADE,
 PRIMARY KEY(staff_id,store_id)
);
ALTER TABLE private.bees_store_management_grants ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.bees_store_management_grants FROM PUBLIC,anon,authenticated;
-- No direct client writes. Grant/revoke RPC and lifecycle invalidation required before release.
COMMIT;
