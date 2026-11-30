-- UNAPPLIED. Requires initial managed stores migration and overrides table.
BEGIN;
DO $$ BEGIN
INSERT INTO private.bees_permission_migration_markers(name) VALUES('initial_individual_permissions') ON CONFLICT DO NOTHING;
IF FOUND THEN
INSERT INTO private.bees_staff_permission_overrides(staff_id,permission,enabled) SELECT a.id,k,true FROM public.staff_profiles a CROSS JOIN unnest(ARRAY['card.read','point.visit.award','checkout.execute']) k WHERE a.active AND a.retired_at IS NULL AND a.role IN ('staff','store_admin') ON CONFLICT(staff_id,permission) DO NOTHING;
INSERT INTO private.bees_staff_permission_overrides(staff_id,permission,enabled) SELECT a.id,k,true FROM public.staff_profiles a JOIN public.stores st ON st.id=a.default_store_id AND st.active CROSS JOIN unnest(ARRAY['card.memo.write','card.manage']) k WHERE a.active AND a.retired_at IS NULL AND a.role='store_admin' ON CONFLICT(staff_id,permission) DO NOTHING;
INSERT INTO private.bees_staff_permission_overrides(staff_id,permission,enabled) SELECT sp.id,v.permission,v.enabled FROM public.staff_profiles sp CROSS JOIN LATERAL (VALUES ('point.encounter.award',sp.encounter_points_enabled),('card.issue',CASE WHEN sp.role='store_admin' THEN NOT EXISTS(SELECT 1 FROM private.card_activation_admin_denials d WHERE d.staff_id=sp.id) WHEN sp.role='staff' THEN EXISTS(SELECT 1 FROM private.card_activation_grants g WHERE g.staff_id=sp.id AND g.store_id=sp.default_store_id) ELSE false END)) v(permission,enabled) WHERE sp.active AND sp.retired_at IS NULL AND sp.role IN ('staff','store_admin') ON CONFLICT(staff_id,permission) DO NOTHING;
INSERT INTO private.bees_staff_permission_overrides(staff_id,permission,enabled) SELECT a.id,v.k,(v.k='card.memo.read' AND a.role='store_admin' AND EXISTS(SELECT 1 FROM public.stores st WHERE st.id=a.default_store_id AND st.active)) FROM public.staff_profiles a CROSS JOIN unnest(ARRAY['card.memo.read','store.manage','staff.manage','staff.permission.grant']) v(k) WHERE a.active AND a.retired_at IS NULL AND a.role IN ('staff','store_admin') ON CONFLICT(staff_id,permission) DO NOTHING;
END IF;
END $$;
COMMIT;
