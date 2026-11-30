-- UNAPPLIED
BEGIN;
CREATE OR REPLACE FUNCTION private.bees_has_permission(p_permission text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ SELECT coalesce(p_permission IN ('card.read','point.visit.award','point.encounter.award','checkout.execute','card.memo.read','card.memo.write','card.issue','card.manage','store.manage','staff.manage','staff.permission.grant'),false) AND public.is_shop_staff() AND EXISTS(SELECT 1 FROM public.staff_profiles a WHERE a.id=auth.uid() AND a.active AND a.retired_at IS NULL AND (a.role='super_admin' OR (a.role IN ('staff','store_admin') AND NOT(a.role='staff' AND p_permission='staff.permission.grant') AND EXISTS(SELECT 1 FROM private.bees_staff_permission_overrides o WHERE o.staff_id=a.id AND o.permission=p_permission AND o.enabled)))) $function$;
CREATE OR REPLACE FUNCTION private.bees_can_operate_store(p_store_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ SELECT public.is_shop_staff() AND EXISTS(SELECT 1 FROM public.staff_profiles a JOIN public.stores st ON st.id=p_store_id AND st.active WHERE a.id=auth.uid() AND a.active AND a.retired_at IS NULL AND (a.role='super_admin' OR (a.role='staff' AND a.default_store_id=st.id) OR (a.role='store_admin' AND EXISTS(SELECT 1 FROM private.bees_store_management_grants g WHERE g.staff_id=a.id AND g.store_id=st.id)))) $function$;
CREATE OR REPLACE FUNCTION private.bees_can_execute_store_permission(p_store_id uuid, p_permission text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ SELECT private.bees_can_operate_store(p_store_id) AND private.bees_has_permission(p_permission) $function$;
CREATE OR REPLACE FUNCTION private.bees_require_store_permission(p_store_id uuid, p_permission text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ BEGIN IF private.bees_can_execute_store_permission(p_store_id,p_permission) IS DISTINCT FROM true THEN RAISE EXCEPTION '店舗または操作権限がありません' USING ERRCODE='42501'; END IF; END $function$;
CREATE OR REPLACE FUNCTION private.bees_require_permission(p_permission text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ BEGIN IF private.bees_has_permission(p_permission) IS DISTINCT FROM true THEN RAISE EXCEPTION '操作権限がありません' USING ERRCODE='42501'; END IF; END $function$;
CREATE OR REPLACE FUNCTION private.bees_require_card_management(p_store_id uuid, p_action text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ BEGIN IF p_action IS NULL OR p_action NOT IN ('rename','revoke','reissue','delete') THEN RAISE EXCEPTION '操作を確認してください' USING ERRCODE='22023'; END IF; PERFORM private.bees_require_store_permission(p_store_id,'card.manage'); IF p_action='delete' AND NOT EXISTS(SELECT 1 FROM public.staff_profiles WHERE id=auth.uid() AND role='super_admin' AND active AND retired_at IS NULL) THEN RAISE EXCEPTION '最高管理責任者のみ完全削除できます' USING ERRCODE='42501'; END IF; END $function$;
REVOKE ALL ON FUNCTION private.bees_has_permission(text) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION private.bees_can_operate_store(uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION private.bees_can_execute_store_permission(uuid,text) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION private.bees_require_store_permission(uuid,text) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION private.bees_require_permission(text) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION private.bees_require_card_management(uuid,text) FROM PUBLIC,anon,authenticated;
COMMIT;
