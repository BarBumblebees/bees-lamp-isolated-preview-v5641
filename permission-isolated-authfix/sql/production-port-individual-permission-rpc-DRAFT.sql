-- UNAPPLIED production draft; existing legacy endpoint integration separate.
BEGIN;
CREATE OR REPLACE FUNCTION private.bees_can_delegate(p_target uuid, p_permission text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ SELECT public.is_shop_staff() AND coalesce((SELECT a.id<>t.id AND ((a.role='super_admin' AND t.role IN ('staff','store_admin') AND NOT(t.role='staff' AND p_permission='staff.permission.grant')) OR (a.role='store_admin' AND t.role='staff' AND p_permission<>'staff.permission.grant' AND EXISTS(SELECT 1 FROM private.bees_store_management_grants g JOIN public.stores st ON st.id=g.store_id AND st.active WHERE g.staff_id=a.id AND g.store_id=t.default_store_id) AND EXISTS(SELECT 1 FROM private.bees_staff_permission_overrides o WHERE o.staff_id=a.id AND o.permission='staff.permission.grant' AND o.enabled) AND EXISTS(SELECT 1 FROM private.bees_staff_permission_overrides o WHERE o.staff_id=a.id AND o.permission=p_permission AND o.enabled))) FROM public.staff_profiles a CROSS JOIN public.staff_profiles t WHERE a.id=auth.uid() AND t.id=p_target AND a.active AND t.active AND a.retired_at IS NULL AND t.retired_at IS NULL),false) AND coalesce(p_permission IN ('card.read','point.visit.award','point.encounter.award','checkout.execute','card.memo.read','card.memo.write','card.issue','card.manage','store.manage','staff.manage','staff.permission.grant'),false) $function$
;
CREATE OR REPLACE FUNCTION public.bees_set_permission(p_staff_id uuid, p_permission text, p_enabled boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ BEGIN
IF p_staff_id IS NULL OR p_enabled IS NULL OR p_permission IS NULL OR p_permission NOT IN ('card.read','point.visit.award','point.encounter.award','checkout.execute','card.memo.read','card.memo.write','card.issue','card.manage','store.manage','staff.manage','staff.permission.grant') THEN RAISE EXCEPTION 'invalid input' USING ERRCODE='22023'; END IF;
IF public.is_shop_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
PERFORM 1 FROM public.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
PERFORM 1 FROM public.stores WHERE id=(SELECT default_store_id FROM public.staff_profiles WHERE id=p_staff_id) FOR SHARE;
IF private.bees_can_delegate(p_staff_id,p_permission) IS DISTINCT FROM true THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
INSERT INTO private.bees_staff_permission_overrides VALUES(p_staff_id,p_permission,p_enabled) ON CONFLICT(staff_id,permission) DO UPDATE SET enabled=excluded.enabled;
IF p_permission='point.encounter.award' THEN UPDATE public.staff_profiles SET encounter_points_enabled=p_enabled WHERE id=p_staff_id; END IF; IF p_permission='card.issue' THEN IF EXISTS(SELECT 1 FROM public.staff_profiles WHERE id=p_staff_id AND role='staff') THEN IF p_enabled THEN INSERT INTO private.card_activation_grants(staff_id,store_id,granted_by) SELECT id,default_store_id,auth.uid() FROM public.staff_profiles WHERE id=p_staff_id AND EXISTS(SELECT 1 FROM public.stores WHERE id=default_store_id AND active) ON CONFLICT DO NOTHING; IF NOT FOUND AND NOT EXISTS(SELECT 1 FROM private.card_activation_grants g JOIN public.staff_profiles sp ON sp.id=g.staff_id AND sp.default_store_id=g.store_id JOIN public.stores st ON st.id=g.store_id AND st.active WHERE g.staff_id=p_staff_id) THEN RAISE EXCEPTION 'invalid store' USING ERRCODE='42501'; END IF; ELSE DELETE FROM private.card_activation_grants WHERE staff_id=p_staff_id AND store_id=(SELECT default_store_id FROM public.staff_profiles WHERE id=p_staff_id); END IF; ELSIF p_enabled THEN DELETE FROM private.card_activation_admin_denials WHERE staff_id=p_staff_id; ELSE INSERT INTO private.card_activation_admin_denials VALUES(p_staff_id) ON CONFLICT DO NOTHING; END IF; END IF; RETURN true; END $function$
;
CREATE OR REPLACE FUNCTION private.bees_set_legacy_permission(p_staff_id uuid, p_permission text, p_enabled boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ BEGIN IF p_permission IS NULL OR p_permission NOT IN ('card_registration','encounter_points') THEN RAISE EXCEPTION 'invalid legacy permission' USING ERRCODE='22023'; END IF; RETURN public.bees_set_permission(p_staff_id,CASE p_permission WHEN 'card_registration' THEN 'card.issue' ELSE 'point.encounter.award' END,p_enabled); END $function$
;
REVOKE ALL ON FUNCTION private.bees_can_delegate(uuid,text),public.bees_set_permission(uuid,text,boolean),private.bees_set_legacy_permission(uuid,text,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_set_permission(uuid,text,boolean) TO authenticated;
COMMIT;
