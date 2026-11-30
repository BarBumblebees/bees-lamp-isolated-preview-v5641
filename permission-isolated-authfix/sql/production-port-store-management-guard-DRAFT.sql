-- UNAPPLIED production draft. Requires bees_store_management_grants.
BEGIN;
CREATE TABLE private.bees_staff_permission_overrides (
 staff_id uuid NOT NULL REFERENCES public.staff_profiles(id) ON DELETE CASCADE,
 permission text NOT NULL CHECK (permission IN ('card.read','point.visit.award','point.encounter.award','checkout.execute','card.memo.read','card.memo.write','card.issue','card.manage','store.manage','staff.manage','staff.permission.grant')),
 enabled boolean NOT NULL, PRIMARY KEY(staff_id,permission)
);
ALTER TABLE private.bees_staff_permission_overrides ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.bees_staff_permission_overrides FROM PUBLIC,anon,authenticated;
CREATE FUNCTION private.bees_require_store_management(p_store_id uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE a public.staff_profiles%ROWTYPE;
BEGIN
 IF public.is_shop_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 SELECT * INTO a FROM public.staff_profiles WHERE id=auth.uid() AND active AND retired_at IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM public.stores WHERE id=p_store_id AND (active OR a.role='super_admin') FOR NO KEY UPDATE;
 IF NOT FOUND OR public.is_shop_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 IF a.role='super_admin' THEN RETURN; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.bees_staff_permission_overrides WHERE staff_id=a.id AND permission='store.manage' AND enabled) OR NOT ((a.role='staff' AND a.default_store_id=p_store_id) OR (a.role='store_admin' AND EXISTS(SELECT 1 FROM private.bees_store_management_grants WHERE staff_id=a.id AND store_id=p_store_id))) IS TRUE THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
END $$;
REVOKE ALL ON FUNCTION private.bees_require_store_management(uuid) FROM PUBLIC,anon,authenticated;
COMMIT;
