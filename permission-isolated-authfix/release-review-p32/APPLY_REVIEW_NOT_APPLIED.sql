-- REVIEW ONLY; UNAPPLIED. Pinned source 39f068c03bb49b723b84fde793f2d687be6811d1
BEGIN;
-- MODULE production-port-management-grants-DRAFT.sql
-- Unapplied structural migration draft; production-shaped isolated testing only.

CREATE TABLE private.bees_store_management_grants (
 staff_id uuid NOT NULL REFERENCES public.staff_profiles(id) ON DELETE CASCADE,
 store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE CASCADE,
 PRIMARY KEY(staff_id,store_id)
);
ALTER TABLE private.bees_store_management_grants ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.bees_store_management_grants FROM PUBLIC,anon,authenticated;
-- No direct client writes. Grant/revoke RPC and lifecycle invalidation required before release.
-- MODULE production-port-store-management-guard-DRAFT.sql
-- UNAPPLIED production draft. Requires bees_store_management_grants.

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
-- MODULE production-port-initial-managed-stores-DRAFT.sql
-- UNAPPLIED production initial scope migration. Run after grants and overrides tables exist.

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
-- MODULE production-port-operation-guards-DRAFT.sql
-- UNAPPLIED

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
-- MODULE production-port-individual-permission-rpc-DRAFT.sql
-- UNAPPLIED production draft; existing legacy endpoint integration separate.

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
-- MODULE production-port-managed-store-rpc-DRAFT.sql
-- UNAPPLIED draft; requires management-grants draft.

CREATE FUNCTION public.bees_set_managed_store(p_staff_id uuid,p_store_id uuid,p_enabled boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
BEGIN
 IF p_staff_id IS NULL OR p_store_id IS NULL OR p_enabled IS NULL THEN RAISE EXCEPTION 'invalid input' USING ERRCODE='22023'; END IF;
 IF public.can_manage_store_directory() IS DISTINCT FROM true THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM public.staff_profiles WHERE id IN (auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 IF public.can_manage_store_directory() IS DISTINCT FROM true OR NOT EXISTS (SELECT 1 FROM public.staff_profiles WHERE id=auth.uid() AND retired_at IS NULL AND active AND role='super_admin') THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 IF p_enabled THEN
  IF NOT EXISTS (SELECT 1 FROM public.staff_profiles WHERE id=p_staff_id AND role='store_admin' AND active AND retired_at IS NULL) THEN RAISE EXCEPTION 'invalid target' USING ERRCODE='42501'; END IF;
  PERFORM 1 FROM public.stores WHERE id=p_store_id AND active FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'invalid store' USING ERRCODE='42501'; END IF;
  INSERT INTO private.bees_store_management_grants(staff_id,store_id) VALUES(p_staff_id,p_store_id) ON CONFLICT DO NOTHING;
 ELSE
  DELETE FROM private.bees_store_management_grants WHERE staff_id=p_staff_id AND store_id=p_store_id;
 END IF;
 RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION public.bees_set_managed_store(uuid,uuid,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_set_managed_store(uuid,uuid,boolean) TO authenticated;
-- MODULE production-port-staff-editors-DRAFT.sql
-- UNAPPLIED production single-profile staff-information/editor APIs.

CREATE FUNCTION private.bees_super_admin_current()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT public.is_shop_staff() AND EXISTS(SELECT 1 FROM public.staff_profiles WHERE id=auth.uid() AND role='super_admin' AND active AND retired_at IS NULL);
$$;
CREATE FUNCTION private.bees_can_manage_staff_information(p_target uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT private.bees_has_permission('staff.manage') AND EXISTS(
 SELECT 1 FROM public.staff_profiles a CROSS JOIN public.staff_profiles t
 WHERE a.id=auth.uid() AND t.id=p_target AND a.active AND t.active AND a.retired_at IS NULL AND t.retired_at IS NULL
 AND (a.role='super_admin' OR (a.role IN('store_admin','staff') AND t.role='staff' AND private.bees_can_operate_store(t.default_store_id))));
$$;
CREATE FUNCTION private.bees_can_view_staff_permissions(p_target uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT public.is_shop_staff() AND EXISTS(
 SELECT 1 FROM public.staff_profiles a CROSS JOIN public.staff_profiles t
 WHERE a.id=auth.uid() AND t.id=p_target AND a.id<>t.id AND a.active AND t.active AND a.retired_at IS NULL AND t.retired_at IS NULL
 AND ((a.role='super_admin' AND t.role IN('store_admin','staff')) OR
 (a.role='store_admin' AND t.role='staff' AND private.bees_has_permission('staff.permission.grant') AND private.bees_can_operate_store(t.default_store_id))));
$$;
CREATE FUNCTION public.bees_permission_effective_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF public.is_shop_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'current staff session required' USING ERRCODE='42501'; END IF;
 RETURN (SELECT jsonb_object_agg(k,private.bees_has_permission(k)) FROM unnest(ARRAY['card.read','point.visit.award','point.encounter.award','checkout.execute','card.memo.read','card.memo.write','card.issue','card.manage','store.manage','staff.manage','staff.permission.grant']) k);
END; $$;
CREATE FUNCTION public.bees_permission_self_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE a public.staff_profiles%ROWTYPE;
BEGIN
 IF public.is_shop_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'current staff session required' USING ERRCODE='42501'; END IF;
 SELECT * INTO a FROM public.staff_profiles WHERE id=auth.uid() AND active AND retired_at IS NULL;
 IF a.id IS NULL THEN RAISE EXCEPTION 'inactive staff' USING ERRCODE='42501'; END IF;
 RETURN jsonb_build_object('role',a.role,'permissions',public.bees_permission_effective_v1());
END; $$;
CREATE FUNCTION public.bees_permission_staff_list_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF private.bees_super_admin_current() IS DISTINCT FROM true AND private.bees_has_permission('staff.permission.grant') IS DISTINCT FROM true THEN RAISE EXCEPTION 'permission list denied' USING ERRCODE='42501'; END IF;
 RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',t.id,'display_name',t.display_name,'role',t.role,'store_id',t.default_store_id,'store_name',s.name) ORDER BY t.id),'[]'::jsonb)
 FROM public.staff_profiles t LEFT JOIN public.stores s ON s.id=t.default_store_id WHERE private.bees_can_view_staff_permissions(t.id));
END; $$;
CREATE FUNCTION public.bees_permission_list_v1(p_staff_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF private.bees_can_view_staff_permissions(p_staff_id) IS DISTINCT FROM true THEN RAISE EXCEPTION 'permission list denied' USING ERRCODE='42501'; END IF;
 RETURN (SELECT coalesce(jsonb_object_agg(permission,enabled),'{}'::jsonb) FROM private.bees_staff_permission_overrides WHERE staff_id=p_staff_id);
END; $$;
CREATE FUNCTION public.bees_managed_store_list(p_staff_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF private.bees_super_admin_current() IS DISTINCT FROM true OR NOT EXISTS(SELECT 1 FROM public.staff_profiles WHERE id=p_staff_id AND role='store_admin' AND active AND retired_at IS NULL) THEN RAISE EXCEPTION 'manager scope list denied' USING ERRCODE='42501'; END IF;
 RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'enabled',g.staff_id IS NOT NULL) ORDER BY s.name,s.id),'[]'::jsonb)
 FROM public.stores s LEFT JOIN private.bees_store_management_grants g ON g.store_id=s.id AND g.staff_id=p_staff_id WHERE s.active);
END; $$;
CREATE FUNCTION public.bees_staff_information_list_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF private.bees_has_permission('staff.manage') IS DISTINCT FROM true THEN RAISE EXCEPTION 'staff.manage required' USING ERRCODE='42501'; END IF;
 RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',t.id,'role',t.role,'store_id',t.default_store_id,'store_name',coalesce(s.name,''),'display_name',t.display_name,'encounter_public_name',coalesce(t.encounter_public_name,'')) ORDER BY t.id),'[]'::jsonb)
 FROM public.staff_profiles t LEFT JOIN public.stores s ON s.id=t.default_store_id WHERE private.bees_can_manage_staff_information(t.id));
END; $$;
CREATE FUNCTION public.bees_update_staff_information_v1(p_staff_id uuid,p_patch jsonb,p_expected jsonb)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE t public.staff_profiles%ROWTYPE;k text;
BEGIN
 IF private.bees_has_permission('staff.manage') IS DISTINCT FROM true THEN RAISE EXCEPTION 'staff.manage required' USING ERRCODE='42501'; END IF;
 IF p_staff_id IS NULL OR jsonb_typeof(p_patch) IS DISTINCT FROM 'object' OR jsonb_typeof(p_expected) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'invalid information fields' USING ERRCODE='22023'; END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p_patch))<>2 OR (SELECT count(*) FROM jsonb_object_keys(p_expected))<>2 OR NOT(p_patch ?& ARRAY['display_name','encounter_public_name']) OR NOT(p_expected ?& ARRAY['display_name','encounter_public_name']) THEN RAISE EXCEPTION 'only name fields accepted' USING ERRCODE='22023'; END IF;
 FOREACH k IN ARRAY ARRAY['display_name','encounter_public_name'] LOOP
 IF jsonb_typeof(p_patch->k) IS DISTINCT FROM 'string' OR jsonb_typeof(p_expected->k) IS DISTINCT FROM 'string' THEN RAISE EXCEPTION 'names must be text' USING ERRCODE='22023'; END IF;
 END LOOP;
 IF length(btrim(p_patch->>'display_name')) NOT BETWEEN 1 AND 100 OR length(btrim(p_patch->>'encounter_public_name'))>24 OR p_patch->>'display_name' ~ '[[:cntrl:]]' OR p_patch->>'encounter_public_name' ~ '[[:cntrl:]]' THEN RAISE EXCEPTION 'invalid name length or characters' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM public.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 SELECT * INTO t FROM public.staff_profiles WHERE id=p_staff_id;
 PERFORM 1 FROM public.stores WHERE id=t.default_store_id FOR SHARE;
 IF private.bees_can_manage_staff_information(p_staff_id) IS DISTINCT FROM true THEN RAISE EXCEPTION 'staff outside scope' USING ERRCODE='42501'; END IF;
 IF jsonb_build_object('display_name',t.display_name,'encounter_public_name',coalesce(t.encounter_public_name,'')) IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'staff information changed; reload' USING ERRCODE='PT409'; END IF;
 UPDATE public.staff_profiles SET display_name=btrim(p_patch->>'display_name'),encounter_public_name=nullif(btrim(p_patch->>'encounter_public_name'),'') WHERE id=p_staff_id;
 RETURN true;
END; $$;
CREATE FUNCTION private.bees_staff_security_snapshot_v1(p_staff_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path='' AS $$
DECLARE result jsonb;
BEGIN
 SELECT jsonb_build_object('id',id,'role',role,'store_id',default_store_id,'active',active,'display_name',display_name) INTO result FROM public.staff_profiles WHERE id=p_staff_id AND role IN('staff','store_admin') AND retired_at IS NULL;
 IF result IS NULL THEN RAISE EXCEPTION 'staff missing' USING ERRCODE='42501'; END IF;
 RETURN result;
END; $$;
CREATE FUNCTION public.bees_staff_access_editor_list_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF private.bees_super_admin_current() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin required' USING ERRCODE='42501'; END IF;
 RETURN jsonb_build_object('actor_role','super_admin','staff',(SELECT coalesce(jsonb_agg(private.bees_staff_security_snapshot_v1(id) ORDER BY id),'[]'::jsonb) FROM public.staff_profiles WHERE id<>auth.uid() AND role IN('staff','store_admin') AND retired_at IS NULL),
 'stores',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'active',active) ORDER BY name,id),'[]'::jsonb) FROM public.stores));
END; $$;
CREATE FUNCTION public.bees_save_staff_access_editor_v1(p_staff_id uuid,p_role text,p_store_id uuid,p_active boolean,p_expected jsonb)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF private.bees_super_admin_current() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin required' USING ERRCODE='42501'; END IF;
 IF p_staff_id IS NULL OR p_staff_id=auth.uid() THEN RAISE EXCEPTION 'invalid target' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM public.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 IF private.bees_super_admin_current() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin required' USING ERRCODE='42501'; END IF;
 IF private.bees_staff_security_snapshot_v1(p_staff_id) IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'staff access changed; reload' USING ERRCODE='PT409'; END IF;
 RETURN public.admin_update_staff_access(p_staff_id,p_active,p_role,p_store_id);
END; $$;
REVOKE ALL ON FUNCTION private.bees_super_admin_current() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION private.bees_can_manage_staff_information(uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION private.bees_can_view_staff_permissions(uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.bees_permission_effective_v1() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_permission_effective_v1() TO authenticated;
REVOKE ALL ON FUNCTION public.bees_permission_self_v1() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_permission_self_v1() TO authenticated;
REVOKE ALL ON FUNCTION public.bees_permission_staff_list_v1() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_permission_staff_list_v1() TO authenticated;
REVOKE ALL ON FUNCTION public.bees_permission_list_v1(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_permission_list_v1(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.bees_managed_store_list(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_managed_store_list(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.bees_staff_information_list_v1() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_staff_information_list_v1() TO authenticated;
REVOKE ALL ON FUNCTION public.bees_update_staff_information_v1(uuid,jsonb,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_update_staff_information_v1(uuid,jsonb,jsonb) TO authenticated;
REVOKE ALL ON FUNCTION private.bees_staff_security_snapshot_v1(uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.bees_staff_access_editor_list_v1() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_staff_access_editor_list_v1() TO authenticated;
REVOKE ALL ON FUNCTION public.bees_save_staff_access_editor_v1(uuid,text,uuid,boolean,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_save_staff_access_editor_v1(uuid,text,uuid,boolean,jsonb) TO authenticated;
-- MODULE production-port-card-mutation-locks-DRAFT.sql
-- UNAPPLIED; preserve super-admin management of inactive/unassigned historical cards.

CREATE FUNCTION private.bees_lock_card_permission(p_store_id uuid,p_permission text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR SHARE;
 IF p_store_id IS NOT NULL THEN PERFORM 1 FROM public.stores WHERE id=p_store_id FOR SHARE; END IF;
 PERFORM private.bees_require_permission(p_permission);
 IF private.bees_super_admin_current() IS DISTINCT FROM true AND private.bees_can_operate_store(p_store_id) IS DISTINCT FROM true THEN RAISE EXCEPTION 'card outside managed scope' USING ERRCODE='42501'; END IF;
END; $$;
CREATE OR REPLACE FUNCTION private.bees_require_card_management(p_store_id uuid,p_action text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF p_action IS NULL OR p_action NOT IN('rename','revoke','reissue','delete') THEN RAISE EXCEPTION 'invalid card operation' USING ERRCODE='22023'; END IF;
 PERFORM private.bees_lock_card_permission(p_store_id,'card.manage');
 IF p_action='delete' AND private.bees_super_admin_current() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin deletion only' USING ERRCODE='42501'; END IF;
END; $$;
REVOKE ALL ON FUNCTION private.bees_lock_card_permission(uuid,text),private.bees_require_card_management(uuid,text) FROM PUBLIC,anon,authenticated;
-- MODULE production-port-card-management-DRAFT.sql
-- UNAPPLIED

CREATE OR REPLACE FUNCTION private.manage_registered_card_v1(p_card_id uuid, p_action text, p_value text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_member uuid;
  v_issued_store uuid;
  v_card private.member_card_credentials%ROWTYPE;
  v_name text;
  v_hash bytea;
  v_new uuid;
BEGIN
  PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR SHARE;
  PERFORM private.bees_require_permission('card.manage');
  IF p_action IS NULL OR p_action NOT IN ('rename', 'revoke', 'reissue', 'delete') THEN
    RAISE EXCEPTION '操作を確認してください' USING ERRCODE = '22023';
  END IF;
  IF p_action = 'delete' THEN
    IF NOT EXISTS (SELECT 1 FROM public.staff_profiles WHERE id=auth.uid() AND role='super_admin' AND active AND retired_at IS NULL) THEN
      RAISE EXCEPTION 'カードの完全削除は最高管理責任者のみ行えます' USING ERRCODE = '42501';
    END IF;
    IF p_value IS DISTINCT FROM 'confirm_permanent_deletion' THEN
      RAISE EXCEPTION '完全削除の確認が必要です' USING ERRCODE = '22023';
    END IF;
  ELSIF p_action = 'rename' THEN
    v_name := regexp_replace(p_value, '^[[:space:]　]+|[[:space:]　]+$', '', 'g');
    IF v_name IS NULL OR char_length(v_name) NOT BETWEEN 1 AND 8 OR v_name ~ '[[:cntrl:]]' THEN
      RAISE EXCEPTION 'お客様のお名前は改行なしの1〜8文字で入力してください' USING ERRCODE = '22023';
    END IF;
  ELSIF p_action = 'reissue' THEN
    IF p_value IS NULL OR p_value !~ '^[A-Za-z0-9_-]{43}$' THEN
      RAISE EXCEPTION '新しいカード専用URLを確認してください' USING ERRCODE = '22023';
    END IF;
    v_hash := extensions.digest(p_value, 'sha256');
  END IF;

  SELECT c.member_id,c.issued_store_id INTO v_member,v_issued_store
  FROM private.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id IS NOT NULL
    AND (private.bees_super_admin_current() OR private.bees_can_operate_store(c.issued_store_id));
  IF NOT FOUND THEN
    RAISE EXCEPTION '操作できるカードが見つかりません' USING ERRCODE = '42501';
  END IF;

  PERFORM private.bees_lock_card_permission(v_issued_store,'card.manage');

  -- Use the same member-first lock order as point operations.
  PERFORM 1 FROM public.members m WHERE m.id = v_member FOR UPDATE;
  SELECT c.* INTO v_card
  FROM private.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id = v_member
    AND (private.bees_super_admin_current() OR private.bees_can_operate_store(c.issued_store_id))
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION '操作できるカードが見つかりません' USING ERRCODE = '42501';
  END IF;

  PERFORM private.bees_require_card_management(v_card.issued_store_id,p_action);

  IF v_card.replaced_by IS NOT NULL THEN
    IF p_action = 'reissue' AND EXISTS (
      SELECT 1 FROM private.member_card_credentials c
      WHERE c.id = v_card.replaced_by AND c.token_hash = v_hash AND c.revoked_at IS NULL
    ) THEN
      RETURN jsonb_build_object('status','reissued','replayed',true);
    END IF;
    RAISE EXCEPTION 'このカードは再発行済みです。一覧を更新して最新のカードを確認してください' USING ERRCODE = '22023';
  END IF;

  IF p_action = 'rename' THEN
    UPDATE public.members SET display_name = v_name WHERE id = v_member;
    RETURN jsonb_build_object('status','renamed','display_name',v_name);
  END IF;

  IF p_action = 'revoke' THEN
    UPDATE private.member_card_credentials
    SET revoked_at = now() WHERE id = v_card.id AND revoked_at IS NULL;
    RETURN jsonb_build_object('status','revoked');
  END IF;

  IF EXISTS (SELECT 1 FROM private.member_card_credentials c
             WHERE c.member_id = v_member AND c.id <> v_card.id AND c.revoked_at IS NULL) THEN
    RAISE EXCEPTION 'この会員には別の有効なカードがあります。一覧を更新してください' USING ERRCODE = '22023';
  END IF;
  IF p_action = 'delete' THEN
    -- The member foreign keys cascade to credentials (including replaced cards) and notes.
    DELETE FROM public.checkout_requests WHERE member_id = v_member;
    DELETE FROM public.point_transactions WHERE member_id = v_member;
    DELETE FROM public.members WHERE id = v_member;
    RETURN jsonb_build_object('status','deleted', 'member_id', v_member);
  END IF;
  IF EXISTS (SELECT 1 FROM private.member_card_credentials c WHERE c.token_hash = v_hash) THEN
    RAISE EXCEPTION 'このURLは使用済みです。新しいURLを作成してください' USING ERRCODE = '22023';
  END IF;

  -- Transfer the unique number atomically and keep the original issuance metadata.
  UPDATE private.member_card_credentials
    SET revoked_at = coalesce(revoked_at, now()), card_number = NULL
    WHERE id = v_card.id;
  INSERT INTO private.member_card_credentials
    (member_id, token_hash, created_by, activated_at, card_number, issued_store_id, issued_by, issued_at)
  VALUES
    (v_member, v_hash, auth.uid(), now(), v_card.card_number, v_card.issued_store_id, v_card.issued_by, v_card.issued_at)
  RETURNING id INTO v_new;
  UPDATE private.member_card_credentials SET replaced_by = v_new WHERE id = v_card.id;
  RETURN jsonb_build_object('status','reissued','replayed',false);
END;
$function$;
-- MODULE production-port-card-issuance-DRAFT.sql
-- UNAPPLIED production draft. Requires operation guards; isolated port validation pending.

CREATE FUNCTION private.bees_lock_store_permission(p_store_id uuid,p_permission text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
BEGIN
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR SHARE;
 PERFORM 1 FROM public.stores WHERE id=p_store_id FOR SHARE;
 PERFORM private.bees_require_store_permission(p_store_id,p_permission);
END;
$function$;
REVOKE ALL ON FUNCTION private.bees_lock_store_permission(uuid,text) FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION private.allowed_card_activation_stores()
RETURNS SETOF public.stores LANGUAGE sql STABLE SET search_path='' AS $function$
 SELECT s.* FROM public.stores s WHERE private.bees_can_execute_store_permission(s.id,'card.issue') IS TRUE;
$function$;;
CREATE OR REPLACE FUNCTION private.card_activation_is_allowed(p_staff_id uuid,p_role text,p_store_id uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $function$
 SELECT EXISTS(SELECT 1 FROM public.staff_profiles t JOIN public.stores s ON s.id=p_store_id AND s.active
 WHERE t.id=p_staff_id AND t.role=p_role AND t.active AND t.retired_at IS NULL
 AND (t.role='super_admin' OR (EXISTS(SELECT 1 FROM private.bees_staff_permission_overrides o WHERE o.staff_id=t.id AND o.permission='card.issue' AND o.enabled)
 AND ((t.role='staff' AND t.default_store_id=s.id) OR (t.role='store_admin' AND EXISTS(SELECT 1 FROM private.bees_store_management_grants g WHERE g.staff_id=t.id AND g.store_id=s.id))))));
$function$;;
CREATE OR REPLACE FUNCTION public.activate_prepared_card_v3(p_card_token text, p_display_name text, p_store_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_card_id uuid;
  v_number integer;
  v_member_id uuid;
  v_name text := btrim(p_display_name);
  v_store_name text;
BEGIN
  PERFORM private.bees_lock_store_permission(p_store_id,'card.issue');
  SELECT s.name INTO v_store_name FROM private.allowed_card_activation_stores() s WHERE s.id = p_store_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'この店舗でカードを有効化する権限がありません' USING ERRCODE = '42501';
  END IF;
  IF v_name IS NULL OR char_length(v_name) NOT BETWEEN 1 AND 8 OR v_name ~ '^[[:space:]　]+$' THEN
    RAISE EXCEPTION 'ニックネームは1〜8文字で入力してください';
  END IF;
  IF p_card_token IS NULL OR p_card_token !~ '^[a-zA-Z0-9_-]{43}$' THEN
    RAISE EXCEPTION '正しいNFCカードを読み取ってください';
  END IF;

  SELECT c.id, c.card_number INTO v_card_id, v_number
  FROM private.member_card_credentials c
  WHERE c.token_hash = extensions.digest(p_card_token, 'sha256')
    AND c.card_number IS NOT NULL AND c.member_id IS NULL AND c.revoked_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION '未登録の準備済みカードを読み取ってください。登録済みの場合は照会し直してください';
  END IF;
  -- Recheck access after waiting for a competing operation on this card.
  IF NOT EXISTS (SELECT 1 FROM private.allowed_card_activation_stores() s WHERE s.id = p_store_id) THEN
    RAISE EXCEPTION 'この店舗でカードを有効化する権限がありません' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.members(display_name) VALUES (v_name) RETURNING id INTO v_member_id;
  UPDATE private.member_card_credentials
  SET member_id = v_member_id, activated_at = now(),
      issued_store_id = p_store_id, issued_by = auth.uid(), issued_at = now()
  WHERE id = v_card_id;
  RETURN jsonb_build_object(
    'status', 'active', 'card_id', v_card_id, 'member_id', v_member_id,
    'display_name', v_name, 'balance', 0, 'card_number', lpad(v_number::text, 6, '0'),
    'issued_store_name', v_store_name, 'issued_at', now()
  );
END;
$function$
;
CREATE OR REPLACE FUNCTION private.activate_card_with_qr_v1(p_card_token text, p_display_name text, p_store_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_activation jsonb;
BEGIN
  PERFORM private.bees_lock_store_permission(p_store_id,'card.issue');
  v_activation := public.activate_prepared_card_v3(p_card_token, p_display_name, p_store_id);
  IF v_activation->>'status' = 'active' THEN
    PERFORM private.store_card_qr_token_v1((v_activation->>'card_id')::uuid, p_card_token);
  END IF;
  RETURN v_activation;
END;
$function$
;
CREATE OR REPLACE FUNCTION private.reissue_card_with_qr_v1(p_card_id uuid, p_card_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_reissue jsonb;
  v_replacement uuid;
BEGIN
  PERFORM private.bees_require_permission('card.manage');
  v_reissue := private.manage_registered_card_v1(p_card_id, 'reissue', p_card_token);
  IF v_reissue->>'status' = 'reissued' THEN
    SELECT c.replaced_by INTO v_replacement FROM private.member_card_credentials c WHERE c.id = p_card_id;
    PERFORM private.store_card_qr_token_v1(v_replacement, p_card_token);
    DELETE FROM private.card_qr_tokens_v1 WHERE card_id = p_card_id;
  END IF;
  RETURN v_reissue;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.prepare_member_cards_v3(p_count integer, p_reserved_number integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_token text;
  v_id uuid;
  v_number integer;
  v_cards jsonb := '[]'::jsonb;
BEGIN
  PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR SHARE;
  PERFORM private.bees_require_permission('card.issue');
  IF NOT public.is_shop_staff() OR NOT EXISTS (
    SELECT 1 FROM public.staff_profiles WHERE id = auth.uid() AND active AND role = 'super_admin'
  ) THEN
    RAISE EXCEPTION '最高管理責任者のみカードを事前準備できます' USING ERRCODE = '42501';
  END IF;
  IF p_count IS NULL OR p_count NOT BETWEEN 1 AND 30 THEN
    RAISE EXCEPTION '準備枚数は1〜30枚です';
  END IF;
  IF p_reserved_number IS NOT NULL AND (p_count <> 1 OR p_reserved_number NOT BETWEEN 1 AND 100) THEN
    RAISE EXCEPTION '関係者用は1〜100の番号を1枚ずつ指定してください';
  END IF;

  FOR i IN 1..p_count LOOP
    v_number := coalesce(p_reserved_number, nextval('private.member_card_number_seq')::integer);
    v_token := translate(rtrim(encode(extensions.gen_random_bytes(32), 'base64'), '='), '+/', '-_');
    INSERT INTO private.member_card_credentials (member_id, token_hash, created_by, card_number)
    VALUES (NULL, extensions.digest(v_token, 'sha256'), auth.uid(), v_number)
    ON CONFLICT (card_number) DO NOTHING
    RETURNING id INTO v_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'カード番号 No.% は使用済みです', lpad(v_number::text, 6, '0');
    END IF;
    v_cards := v_cards || jsonb_build_array(jsonb_build_object(
      'card_id', v_id, 'card_token', v_token, 'card_number', lpad(v_number::text, 6, '0')
    ));
  END LOOP;
  RETURN jsonb_build_object('count', p_count, 'cards', v_cards);
END;
$function$
;
CREATE OR REPLACE FUNCTION public.staff_card_stock_stores()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_stores jsonb;
BEGIN
  IF auth.uid() IS NULL
    OR NOT public.is_shop_staff()
    OR NOT private.is_staff_business_session_current() THEN
    RAISE EXCEPTION 'スタッフとして当営業日に再ログインしてください';
  END IF;

  SELECT COALESCE(
    pg_catalog.jsonb_agg(
      pg_catalog.jsonb_build_object('id',s.id,'name',s.name)
      ORDER BY s.name
    ), '[]'::jsonb
  )
  INTO v_stores
  FROM public.stores AS s
  WHERE s.active IS TRUE AND private.bees_can_operate_store(s.id)
 AND (private.bees_has_permission('card.read') OR private.bees_has_permission('card.issue') OR private.bees_has_permission('point.visit.award') OR private.bees_has_permission('checkout.execute'));

  RETURN v_stores;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.staff_prepared_card_status(p_card_token text)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_status text;
BEGIN
 IF private.bees_has_permission('card.read') IS DISTINCT FROM true AND private.bees_has_permission('card.issue') IS DISTINCT FROM true THEN RAISE EXCEPTION 'card read or issue permission required' USING ERRCODE='42501'; END IF;
  IF auth.uid() IS NULL
    OR NOT public.is_shop_staff()
    OR NOT private.is_staff_business_session_current() THEN
    RAISE EXCEPTION 'スタッフとして当営業日に再ログインしてください';
  END IF;

  IF p_card_token IS NULL OR p_card_token !~ '^[a-zA-Z0-9_-]{43}$' THEN
    RETURN 'unknown';
  END IF;

  SELECT CASE
    WHEN c.revoked_at IS NOT NULL THEN 'revoked'
    WHEN c.member_id IS NULL THEN 'prepared'
    ELSE 'active'
  END
  INTO v_status
  FROM private.member_card_credentials c
  WHERE c.token_hash = extensions.digest(p_card_token, 'sha256');

  RETURN COALESCE(v_status, 'unknown');
END;
$function$
;
-- MODULE production-port-visit-checkout-DRAFT.sql
-- UNAPPLIED

CREATE OR REPLACE FUNCTION private.award_visit_point_checked_v2(p_member_id uuid, p_store_id uuid, p_card_token text, p_directory_card_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_staff_id uuid := auth.uid();
  v_visit_date date :=
    (
      (now() AT TIME ZONE 'Asia/Tokyo')
      - INTERVAL '8 hours'
    )::date;
  v_visit_points integer;
  v_transaction_id uuid;
BEGIN
  IF v_staff_id IS NULL
     OR NOT public.is_shop_staff() THEN
    RAISE EXCEPTION 'スタッフ権限がありません';
  END IF;

  IF NOT private.is_staff_business_session_current() THEN
    RAISE EXCEPTION '営業日が切り替わったため再ログインしてください';
  END IF;

  PERFORM private.bees_lock_store_permission(p_store_id, 'point.visit.award');

  -- 有効な店舗の付与ポイントを取得
  SELECT visit_points
  INTO v_visit_points
  FROM public.stores
  WHERE id = p_store_id
    AND active = true;

  IF NOT FOUND THEN
    RAISE EXCEPTION '有効な店舗ではありません';
  END IF;

  IF v_visit_points IS NULL
     OR v_visit_points <= 0 THEN
    RAISE EXCEPTION '店舗のポイント設定が不正です';
  END IF;

  -- 同一会員の処理を直列化
  PERFORM 1
  FROM public.members
  WHERE id = p_member_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION '会員が見つかりません' USING ERRCODE = 'BC001';
  END IF;

  IF p_directory_card_id IS NULL THEN
    PERFORM private.require_current_point_card(p_member_id, p_card_token);
  ELSE
    PERFORM private.require_directory_point_card(p_directory_card_id, p_member_id);
  END IF;

  -- 同一店舗・同一営業日の二重付与を防止
  IF EXISTS (
    SELECT 1
    FROM public.point_transactions
    WHERE member_id = p_member_id
      AND store_id = p_store_id
      AND kind = 'visit'
      AND visit_date = v_visit_date
  ) THEN
    RAISE EXCEPTION
      'この営業日の来店ポイントは付与済みです';
  END IF;

  INSERT INTO public.point_transactions (
    member_id,
    store_id,
    staff_id,
    kind,
    delta,
    visit_date
  )
  VALUES (
    p_member_id,
    p_store_id,
    v_staff_id,
    'visit',
    v_visit_points,
    v_visit_date
  )
  RETURNING id INTO v_transaction_id;

  RETURN v_transaction_id;
END;
$function$;

CREATE OR REPLACE FUNCTION private.process_checkout_once_checked_v2(p_request_id uuid, p_member_id uuid, p_store_id uuid, p_total_yen integer, p_redeem_points integer, p_card_token text, p_directory_card_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_staff_id uuid := auth.uid();
  v_old public.checkout_requests%ROWTYPE;
  v_balance bigint;
  v_paid bigint;
  v_earned integer;
BEGIN
  IF v_staff_id IS NULL
     OR NOT public.is_shop_staff() THEN
    RAISE EXCEPTION 'スタッフ権限がありません';
  END IF;

  IF NOT private.is_staff_business_session_current() THEN
    RAISE EXCEPTION '営業日が切り替わったため再ログインしてください';
  END IF;

  IF p_request_id IS NULL
     OR p_member_id IS NULL
     OR p_store_id IS NULL
     OR p_total_yen IS NULL
     OR p_redeem_points IS NULL
     OR p_total_yen < 0
     OR p_redeem_points < 0
     OR p_redeem_points > p_total_yen
     OR p_redeem_points % 10 <> 0 THEN
    RAISE EXCEPTION '会計データが不正です';
  END IF;

  -- Lock the authorization rows before member locks, without changing replay semantics.
  PERFORM 1 FROM public.staff_profiles WHERE id=v_staff_id FOR SHARE;
  PERFORM 1 FROM public.stores WHERE id=p_store_id FOR SHARE;
  IF public.is_shop_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'staff session no longer current' USING ERRCODE='42501'; END IF;

  -- 同じ受付IDの同時実行を防止
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(
      p_request_id::text, 0
    )
  );

  -- 同一会員の会計を直列化
  PERFORM 1
  FROM public.members
  WHERE id = p_member_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION '会員が見つかりません' USING ERRCODE = 'BC002';
  END IF;

  -- すでに処理した会計か確認
  SELECT *
  INTO v_old
  FROM public.checkout_requests
  WHERE request_id = p_request_id;

  IF FOUND THEN
    IF v_old.member_id IS DISTINCT FROM p_member_id
       OR v_old.store_id IS DISTINCT FROM p_store_id
       OR v_old.staff_id IS DISTINCT FROM v_staff_id
       OR v_old.total_yen IS DISTINCT FROM p_total_yen
       OR v_old.redeemed_points IS DISTINCT FROM p_redeem_points THEN
      RAISE EXCEPTION '受付IDが別の会計で使用されています';
    END IF;

    RETURN jsonb_build_object(
      'replayed', true,
      'paid_yen',
        v_old.total_yen - v_old.redeemed_points,
      'redeemed_points', v_old.redeemed_points,
      'earned_points', v_old.earned_points,
      'balance_after', v_old.balance_after
    );
  END IF;

  PERFORM private.bees_lock_store_permission(p_store_id, 'checkout.execute');

  IF NOT EXISTS (
    SELECT 1
    FROM public.stores
    WHERE id = p_store_id
      AND active = true
  ) THEN
    RAISE EXCEPTION '有効な店舗ではありません';
  END IF;

  IF p_directory_card_id IS NULL THEN
    PERFORM private.require_current_point_card(p_member_id, p_card_token);
  ELSE
    PERFORM private.require_directory_point_card(p_directory_card_id, p_member_id);
  END IF;

  SELECT COALESCE(SUM(delta), 0)
  INTO v_balance
  FROM public.point_transactions
  WHERE member_id = p_member_id;

  IF p_redeem_points > v_balance THEN
    RAISE EXCEPTION 'ポイント残高が不足しています';
  END IF;

  -- 支払100円ごとに5ポイント付与
  v_paid := p_total_yen::bigint - p_redeem_points;
  v_earned := ((v_paid / 100) * 5)::integer;

  IF p_redeem_points > 0 THEN
    INSERT INTO public.point_transactions (
      member_id, store_id, staff_id,
      kind, delta
    )
    VALUES (
      p_member_id, p_store_id, v_staff_id,
      'redeem', -p_redeem_points
    );
  END IF;

  IF v_earned > 0 THEN
    INSERT INTO public.point_transactions (
      member_id, store_id, staff_id,
      kind, delta
    )
    VALUES (
      p_member_id, p_store_id, v_staff_id,
      'earn', v_earned
    );
  END IF;

  -- 受付IDと処理結果を保存
  INSERT INTO public.checkout_requests (
    request_id, member_id, store_id,
    staff_id, total_yen,
    redeemed_points, earned_points,
    balance_after
  )
  VALUES (
    p_request_id, p_member_id, p_store_id,
    v_staff_id, p_total_yen,
    p_redeem_points, v_earned,
    v_balance - p_redeem_points + v_earned
  );

  RETURN jsonb_build_object(
    'replayed', false,
    'paid_yen', v_paid,
    'redeemed_points', p_redeem_points,
    'earned_points', v_earned,
    'balance_after',
      v_balance - p_redeem_points + v_earned
  );
END;
$function$;
-- MODULE production-port-encounter-DRAFT.sql
-- UNAPPLIED

CREATE OR REPLACE FUNCTION private.award_encounter_point_checked_v2(p_card_token text, p_directory_card_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_staff_id uuid := auth.uid();
  v_staff_name text;
  v_member_id uuid;
  v_business_day date := ((pg_catalog.now() AT TIME ZONE 'Asia/Tokyo') - INTERVAL '8 hours')::date;
  v_tx_id uuid;
BEGIN
  IF v_staff_id IS NULL THEN
    RAISE EXCEPTION 'スタッフとしてログインしてください' USING ERRCODE='42501';
  END IF;

  PERFORM private.bees_require_permission('point.encounter.award');

  -- Consult current DB permission on EVERY award, including after an admin revokes it.
  SELECT COALESCE(sp.encounter_public_name,sp.display_name) INTO v_staff_name
  FROM public.staff_profiles sp
  WHERE sp.id = v_staff_id AND sp.active IS TRUE AND sp.retired_at IS NULL
  FOR SHARE;

  IF NOT FOUND OR private.bees_has_permission('point.encounter.award') IS DISTINCT FROM true THEN
    RAISE EXCEPTION '遭遇ポイント付与権限がありません' USING ERRCODE='42501';
  END IF;

  IF NOT private.is_staff_business_session_current() THEN
    RAISE EXCEPTION '営業日が切り替わりました。再ログインしてください' USING ERRCODE='42501';
  END IF;

  IF p_directory_card_id IS NULL AND (p_card_token IS NULL OR p_card_token !~ '^[a-zA-Z0-9_-]{43}$') THEN
    RAISE EXCEPTION 'カード情報を確認してください' USING ERRCODE='22023';
  END IF;

  -- Serialize operations for the same member after resolving the card.
  SELECT m.id INTO v_member_id
  FROM private.member_card_credentials c
  JOIN public.members m ON m.id = c.member_id
  WHERE (CASE WHEN p_directory_card_id IS NULL
      THEN c.token_hash = extensions.digest(p_card_token,'sha256')
      ELSE c.id = p_directory_card_id AND c.replaced_by IS NULL
    END)
    AND c.revoked_at IS NULL
  FOR UPDATE OF m;

  IF NOT FOUND THEN
    RAISE EXCEPTION '有効な会員カードが見つかりません' USING ERRCODE='22023';
  END IF;

  IF p_directory_card_id IS NULL THEN
    PERFORM private.require_current_point_card(v_member_id, p_card_token);
  ELSE
    PERFORM private.require_directory_point_card(p_directory_card_id, v_member_id);
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.point_transactions t
    WHERE t.member_id = v_member_id
      AND t.staff_id = v_staff_id
      AND t.kind = 'encounter'
      AND t.encounter_business_date = v_business_day
  ) THEN
    RAISE EXCEPTION 'このスタッフからの遭遇ポイントは当営業日に付与済みです'
      USING ERRCODE='23505';
  END IF;

  INSERT INTO public.point_transactions
    (member_id, store_id, staff_id, kind, delta,
     encounter_business_date, encounter_staff_name)
  VALUES
    (v_member_id, NULL, v_staff_id, 'encounter', 1,
     v_business_day, v_staff_name)
  RETURNING id INTO v_tx_id;

  RETURN v_tx_id;
END;
$function$;
-- MODULE production-port-card-read-DRAFT.sql
-- UNAPPLIED

CREATE OR REPLACE FUNCTION public.staff_card_details_v3(p_card_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_card record;
  v_snapshot jsonb;
BEGIN
  PERFORM private.bees_require_permission('card.read');
  IF NOT public.is_shop_staff() THEN
    RAISE EXCEPTION 'スタッフとして当営業日にログインしてください' USING ERRCODE = '42501';
  END IF;
  IF p_card_token IS NULL OR p_card_token !~ '^[a-zA-Z0-9_-]{43}$' THEN RETURN NULL; END IF;
  SELECT c.member_id, c.revoked_at, lpad(c.card_number::text, 6, '0') AS number,
         c.issued_at, s.name AS store_name, sp.display_name AS staff_name
  INTO v_card
  FROM private.member_card_credentials c
  LEFT JOIN public.stores s ON s.id = c.issued_store_id
  LEFT JOIN public.staff_profiles sp ON sp.id = c.issued_by
  WHERE c.token_hash = extensions.digest(p_card_token, 'sha256');
  IF NOT FOUND THEN RETURN NULL; END IF;
  IF v_card.revoked_at IS NOT NULL THEN RETURN jsonb_build_object('status', 'revoked'); END IF;
  IF v_card.member_id IS NULL THEN
    RETURN jsonb_build_object('status', 'prepared', 'card_number', v_card.number);
  END IF;
  v_snapshot := public.customer_card_snapshot(p_card_token);
  IF v_snapshot IS NULL THEN RETURN NULL; END IF;
  RETURN jsonb_build_object(
    'status', 'active', 'member_id', v_card.member_id,
    'display_name', v_snapshot -> 'display_name', 'balance', v_snapshot -> 'balance',
    'card_number', v_card.number, 'issued_store_name', v_card.store_name,
    'issued_staff_name', v_card.staff_name, 'issued_at', v_card.issued_at,
    'history', (
      SELECT coalesce(jsonb_agg(h.entry || jsonb_build_object('encounter_staff_name', h.entry -> 'staff_name') ORDER BY h.pos), '[]'::jsonb)
      FROM jsonb_array_elements(v_snapshot -> 'history') WITH ORDINALITY h(entry, pos)
    )
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.staff_member_by_card(p_card_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_member_id uuid;
  v_name text;
  v_balance bigint;
BEGIN
  PERFORM private.bees_require_permission('card.read');
  IF auth.uid() IS NULL
    OR NOT public.is_shop_staff()
    OR NOT private.is_staff_business_session_current()
  THEN
    RAISE EXCEPTION 'スタッフとして当営業日に再ログインしてください';
  END IF;

  IF p_card_token IS NULL OR p_card_token !~ '^[a-zA-Z0-9_-]{43}$'
  THEN RETURN NULL;
  END IF;

  SELECT c.member_id, m.display_name
  INTO v_member_id, v_name
  FROM private.member_card_credentials AS c
  JOIN public.members AS m ON m.id = c.member_id
  WHERE c.token_hash = extensions.digest(p_card_token, 'sha256')
    AND c.revoked_at IS NULL;

  IF NOT FOUND THEN RETURN NULL; END IF;

  SELECT COALESCE(pg_catalog.sum(t.delta), 0)
  INTO v_balance
  FROM public.point_transactions AS t
  WHERE t.member_id = v_member_id;

  RETURN pg_catalog.jsonb_build_object(
    'member_id', v_member_id,
    'display_name', v_name,
    'balance', v_balance
  );
END;
$function$;
-- MODULE production-port-card-list-v1-DRAFT.sql
-- UNAPPLIED

CREATE OR REPLACE FUNCTION public.list_registered_cards_v1(p_query text, p_kind text, p_offset integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_store uuid;
  v_query text := lower(btrim(coalesce(p_query, '')));
  v_number integer;
  v_result jsonb;
BEGIN
  PERFORM private.bees_require_permission('card.read');
  SELECT CASE WHEN role='staff' THEN default_store_id ELSE NULL END INTO v_store FROM public.staff_profiles WHERE id=auth.uid();
  IF char_length(v_query) > 80 OR p_kind IS NULL OR
     p_kind NOT IN ('all', 'reserved', 'general', 'legacy') OR p_offset IS NULL OR p_offset < 0 THEN
    RAISE EXCEPTION '検索条件を確認してください' USING ERRCODE = '22023';
  END IF;
  IF v_query ~ '^(no[.] ?)?[0-9]{1,6}$' THEN
    v_number := regexp_replace(v_query, '[^0-9]', '', 'g')::integer;
  END IF;
  WITH page AS (
    SELECT c.id, c.member_id, c.card_number, c.issued_at, c.issued_store_id, c.issued_by, m.display_name
    FROM private.member_card_credentials c
    JOIN public.members m ON m.id = c.member_id
    WHERE c.revoked_at IS NULL
      AND (EXISTS (SELECT 1 FROM public.staff_profiles actor WHERE actor.id=auth.uid() AND actor.role='super_admin' AND actor.active AND actor.retired_at IS NULL) OR private.bees_can_operate_store(c.issued_store_id))
      AND (p_kind = 'all'
        OR (p_kind = 'reserved' AND c.card_number BETWEEN 1 AND 100)
        OR (p_kind = 'general' AND c.card_number >= 101)
        OR (p_kind = 'legacy' AND c.card_number IS NULL))
      AND (v_query = '' OR c.card_number = v_number OR strpos(lower(m.display_name), v_query) > 0)
    ORDER BY c.card_number ASC NULLS LAST, c.id
    LIMIT 31 OFFSET p_offset
  )
  SELECT jsonb_build_object(
    'scope_store_name', (SELECT name FROM public.stores WHERE id = v_store),
    'has_more', (SELECT count(*) > 30 FROM page),
    'cards', coalesce(jsonb_agg(jsonb_build_object(
      'id', c.id, 'card_number', lpad(c.card_number::text, 6, '0'),
      'display_name', c.display_name, 'issued_at', c.issued_at,
      'store_name', s.name, 'staff_name', sp.display_name,
      'customer_note', CASE WHEN private.bees_has_permission('card.memo.read') THEN coalesce(note.note, '') ELSE NULL END,
      'balance', (SELECT coalesce(sum(t.delta), 0) FROM public.point_transactions t WHERE t.member_id = c.member_id)
    ) ORDER BY c.card_number ASC NULLS LAST, c.id), '[]'::jsonb))
  INTO v_result
  FROM (SELECT * FROM page ORDER BY card_number ASC NULLS LAST, id LIMIT 30) c
  LEFT JOIN public.stores s ON s.id = c.issued_store_id
  LEFT JOIN public.staff_profiles sp ON sp.id = c.issued_by
  LEFT JOIN private.member_customer_notes note ON note.member_id = c.member_id;
  RETURN v_result;
END;
$function$;
-- MODULE production-port-card-list-memo-read-DRAFT.sql
-- UNAPPLIED

CREATE OR REPLACE FUNCTION private.list_registered_cards_v2(p_query text, p_kind text, p_offset integer, p_status text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_store uuid;
  v_query text := lower(btrim(coalesce(p_query, '')));
  v_number integer;
  v_result jsonb;
BEGIN
  PERFORM private.bees_require_permission('card.read');
  SELECT CASE WHEN role='staff' THEN default_store_id ELSE NULL END INTO v_store FROM public.staff_profiles WHERE id=auth.uid();
  IF char_length(v_query) > 80 OR p_kind IS NULL OR
     p_kind NOT IN ('all', 'reserved', 'general', 'legacy') OR
     p_status IS NULL OR p_status NOT IN ('active','revoked') OR p_offset IS NULL OR p_offset < 0 THEN
    RAISE EXCEPTION '検索条件を確認してください' USING ERRCODE = '22023';
  END IF;
  IF v_query ~ '^(no[.] ?)?[0-9]{1,6}$' THEN
    v_number := regexp_replace(v_query, '[^0-9]', '', 'g')::integer;
  END IF;
  WITH page AS (
    SELECT c.id, c.member_id, c.card_number, c.issued_at, c.issued_store_id, c.issued_by, c.revoked_at, m.display_name
    FROM private.member_card_credentials c
    JOIN public.members m ON m.id = c.member_id
    WHERE c.replaced_by IS NULL
      AND ((c.revoked_at IS NULL) = (p_status = 'active'))
      AND (EXISTS (SELECT 1 FROM public.staff_profiles actor WHERE actor.id=auth.uid() AND actor.role='super_admin' AND actor.active AND actor.retired_at IS NULL) OR private.bees_can_operate_store(c.issued_store_id))
      AND (p_kind = 'all'
        OR (p_kind = 'reserved' AND c.card_number BETWEEN 1 AND 100)
        OR (p_kind = 'general' AND c.card_number >= 101)
        OR (p_kind = 'legacy' AND c.card_number IS NULL))
      AND (v_query = '' OR c.card_number = v_number OR strpos(lower(m.display_name), v_query) > 0)
    ORDER BY c.card_number ASC NULLS LAST, c.id
    LIMIT 31 OFFSET p_offset
  )
  SELECT jsonb_build_object(
    'scope_store_name', (SELECT name FROM public.stores WHERE id = v_store),
    'has_more', (SELECT count(*) > 30 FROM page),
    'cards', coalesce(jsonb_agg(jsonb_build_object(
      'id', c.id, 'card_number', lpad(c.card_number::text, 6, '0'),
      'display_name', c.display_name, 'issued_at', c.issued_at, 'revoked_at', c.revoked_at,
      'store_name', s.name, 'staff_name', sp.display_name,
      'customer_note', CASE WHEN private.bees_has_permission('card.memo.read') THEN coalesce(note.note, '') ELSE NULL END,
      'balance', (SELECT coalesce(sum(t.delta), 0) FROM public.point_transactions t WHERE t.member_id = c.member_id)
    ) ORDER BY c.card_number ASC NULLS LAST, c.id), '[]'::jsonb))
  INTO v_result
  FROM (SELECT * FROM page ORDER BY card_number ASC NULLS LAST, id LIMIT 30) c
  LEFT JOIN public.stores s ON s.id = c.issued_store_id
  LEFT JOIN public.staff_profiles sp ON sp.id = c.issued_by
  LEFT JOIN private.member_customer_notes note ON note.member_id = c.member_id;
  RETURN v_result;
END;
$function$;
-- MODULE production-port-card-activity-v1-DRAFT.sql
-- UNAPPLIED

CREATE OR REPLACE FUNCTION public.registered_card_activity_v1(p_card_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_super boolean;
  v_member uuid;
BEGIN
  PERFORM private.bees_require_permission('card.read');
  SELECT role='super_admin' INTO v_super FROM public.staff_profiles WHERE id=auth.uid();
  SELECT c.member_id INTO v_member
  FROM private.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id IS NOT NULL AND c.revoked_at IS NULL
    AND (v_super OR private.bees_can_operate_store(c.issued_store_id));
  IF NOT FOUND THEN
    RAISE EXCEPTION '表示できる登録済みカードが見つかりません' USING ERRCODE = '42501';
  END IF;

  RETURN jsonb_build_object(
    'visits', (
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'store_name', visit.store_name, 'count', visit.total, 'last_at', visit.last_at
      ) ORDER BY visit.store_name, visit.store_id), '[]'::jsonb)
      FROM (
        SELECT t.store_id, s.name as store_name, count(*) AS total, max(t.created_at) AS last_at
        FROM public.point_transactions t LEFT JOIN public.stores s ON s.id = t.store_id
        WHERE t.member_id = v_member AND t.kind = 'visit' AND (v_super OR private.bees_can_operate_store(t.store_id))
        GROUP BY t.store_id, s.name
      ) visit
    ),
    'encounter_count', CASE WHEN v_super THEN (
      SELECT count(*) FROM public.point_transactions t WHERE t.member_id = v_member AND t.kind = 'encounter'
    ) END,
    'history', (
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'kind', h.kind, 'delta', h.delta, 'created_at', h.created_at,
        'store_name', s.name, 'encounter_staff_name', h.encounter_staff_name
      ) ORDER BY h.created_at DESC, h.id DESC), '[]'::jsonb)
      FROM (
        SELECT t.id, t.kind, t.delta, t.created_at, t.store_id, t.encounter_staff_name
        FROM public.point_transactions t
        WHERE t.member_id = v_member AND (v_super OR (private.bees_can_operate_store(t.store_id) AND t.kind <> 'encounter'))
        ORDER BY t.created_at DESC, t.id DESC LIMIT 20
      ) h LEFT JOIN public.stores s ON s.id = h.store_id
    )
  );
END;
$function$;
-- MODULE production-port-card-activity-DRAFT.sql
-- UNAPPLIED

CREATE OR REPLACE FUNCTION private.registered_card_activity_v2(p_card_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_super boolean;
  v_member uuid;
BEGIN
  PERFORM private.bees_require_permission('card.read');
  SELECT role='super_admin' INTO v_super FROM public.staff_profiles WHERE id=auth.uid();
  SELECT c.member_id INTO v_member
  FROM private.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id IS NOT NULL AND c.replaced_by IS NULL
    AND (v_super OR private.bees_can_operate_store(c.issued_store_id));
  IF NOT FOUND THEN
    RAISE EXCEPTION '表示できる登録済みカードが見つかりません' USING ERRCODE = '42501';
  END IF;

  RETURN jsonb_build_object(
    'visits', (
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'store_name', visit.store_name, 'count', visit.total, 'last_at', visit.last_at
      ) ORDER BY visit.store_name, visit.store_id), '[]'::jsonb)
      FROM (
        SELECT t.store_id, s.name as store_name, count(*) AS total, max(t.created_at) AS last_at
        FROM public.point_transactions t LEFT JOIN public.stores s ON s.id = t.store_id
        WHERE t.member_id = v_member AND t.kind = 'visit' AND (v_super OR private.bees_can_operate_store(t.store_id))
        GROUP BY t.store_id, s.name
      ) visit
    ),
    'encounter_count', CASE WHEN v_super THEN (
      SELECT count(*) FROM public.point_transactions t WHERE t.member_id = v_member AND t.kind = 'encounter'
    ) END,
    'history', (
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'kind', h.kind, 'delta', h.delta, 'created_at', h.created_at,
        'store_name', s.name, 'encounter_staff_name', h.encounter_staff_name
      ) ORDER BY h.created_at DESC, h.id DESC), '[]'::jsonb)
      FROM (
        SELECT t.id, t.kind, t.delta, t.created_at, t.store_id, t.encounter_staff_name
        FROM public.point_transactions t
        WHERE t.member_id = v_member AND (v_super OR (private.bees_can_operate_store(t.store_id) AND t.kind <> 'encounter'))
        ORDER BY t.created_at DESC, t.id DESC LIMIT 20
      ) h LEFT JOIN public.stores s ON s.id = h.store_id
    )
  );
END;
$function$;
-- MODULE production-port-card-memo-write-DRAFT.sql
-- UNAPPLIED; actor/store/member/card lock order matches other card mutations.

CREATE OR REPLACE FUNCTION public.save_registered_card_note_v1(p_card_id uuid,p_note text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v_store uuid;v_member uuid;v_note text:=btrim(coalesce(p_note,''));
BEGIN
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR SHARE;
 PERFORM private.bees_require_permission('card.memo.write');
 SELECT c.member_id,c.issued_store_id INTO v_member,v_store FROM private.member_card_credentials c
 WHERE c.id=p_card_id AND c.member_id IS NOT NULL AND c.revoked_at IS NULL AND c.replaced_by IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'active registered card not found' USING ERRCODE='42501'; END IF;
 PERFORM private.bees_lock_card_permission(v_store,'card.memo.write');
 PERFORM 1 FROM public.members WHERE id=v_member FOR UPDATE;
 PERFORM 1 FROM private.member_card_credentials c WHERE c.id=p_card_id AND c.member_id=v_member
 AND c.issued_store_id IS NOT DISTINCT FROM v_store AND c.revoked_at IS NULL AND c.replaced_by IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'card changed; reload' USING ERRCODE='42501'; END IF;
 IF char_length(v_note)>60 OR v_note ~ '[[:cntrl:]]' THEN RAISE EXCEPTION 'memo must be within 60 characters without control characters' USING ERRCODE='22023'; END IF;
 IF v_note='' THEN DELETE FROM private.member_customer_notes WHERE member_id=v_member;
 ELSE INSERT INTO private.member_customer_notes(member_id,note) VALUES(v_member,v_note) ON CONFLICT(member_id) DO UPDATE SET note=excluded.note; END IF;
 RETURN v_note;
END; $$;
-- MODULE production-port-card-qr-read-DRAFT.sql
-- UNAPPLIED; public wrapper and encryption format unchanged.

CREATE OR REPLACE FUNCTION private.registered_card_qr_v1(p_card_id uuid, p_card_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_hash bytea;
  v_saved text;
BEGIN
  PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR SHARE;
  PERFORM private.bees_require_permission('card.read');
  SELECT c.token_hash INTO v_hash FROM private.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id IS NOT NULL AND c.revoked_at IS NULL
    AND c.replaced_by IS NULL AND (private.bees_super_admin_current() OR private.bees_can_operate_store(c.issued_store_id))
  FOR SHARE OF c;
  IF NOT FOUND THEN
    RAISE EXCEPTION '表示できる有効なカードが見つかりません' USING ERRCODE = '42501';
  END IF;

  IF p_card_token IS NOT NULL THEN
    PERFORM private.store_card_qr_token_v1(p_card_id, p_card_token);
    RETURN jsonb_build_object('status', 'ready', 'card_token', p_card_token);
  END IF;

  SELECT extensions.pgp_sym_decrypt(q.ciphertext, private.card_qr_key_v1()) INTO v_saved
  FROM private.card_qr_tokens_v1 q WHERE q.card_id = p_card_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'needs_url');
  END IF;
  IF v_saved IS NULL OR v_saved !~ '^[A-Za-z0-9_-]{43}$'
     OR extensions.digest(v_saved, 'sha256') IS DISTINCT FROM v_hash THEN
    RAISE EXCEPTION '保存されたQR情報を確認できません' USING ERRCODE = '22000';
  END IF;
  RETURN jsonb_build_object('status', 'ready', 'card_token', v_saved);
END;
$function$;
-- MODULE production-port-directory-points-DRAFT.sql
-- UNAPPLIED; directory ID operations use the same explicit permissions and store scope as token operations.

CREATE OR REPLACE FUNCTION private.manage_card_directory_points_v1(p_card_id uuid, p_action text, p_store_id uuid DEFAULT NULL::uuid, p_request_id uuid DEFAULT NULL::uuid, p_total_yen integer DEFAULT NULL::integer, p_redeem_points integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_role text;
  v_scope_store uuid;
  v_card record;
BEGIN
  -- Keep the role, assigned store and grant stable for the transaction.
  -- Staff settings update the profile row before the grant.
  SELECT sp.role, sp.default_store_id INTO v_role, v_scope_store
  FROM public.staff_profiles sp
  WHERE sp.id = auth.uid() AND sp.active IS TRUE AND sp.retired_at IS NULL
  FOR SHARE OF sp;
  IF NOT FOUND OR public.is_shop_staff() IS DISTINCT FROM true THEN
    RAISE EXCEPTION '管理者として当営業日にログインしてください' USING ERRCODE = 'BC003';
  END IF;
  PERFORM private.bees_require_permission('card.read');
  IF p_action IS NULL OR p_action NOT IN ('select','visit','encounter','checkout') THEN RAISE EXCEPTION 'invalid directory operation' USING ERRCODE='22023'; END IF;
  IF v_role<>'staff' THEN v_scope_store:=NULL; END IF;
  IF p_action='visit' THEN PERFORM private.bees_lock_store_permission(p_store_id,'point.visit.award');
  ELSIF p_action='checkout' THEN PERFORM private.bees_lock_store_permission(p_store_id,'checkout.execute');
  ELSIF p_action='encounter' THEN PERFORM private.bees_require_permission('point.encounter.award'); END IF;

  SELECT c.member_id, c.card_number, c.issued_at, c.issued_store_id, c.issued_by, m.display_name
  INTO v_card
  FROM private.member_card_credentials c
  JOIN public.members m ON m.id = c.member_id
  WHERE c.id = p_card_id AND c.revoked_at IS NULL AND c.replaced_by IS NULL
    AND (private.bees_super_admin_current() OR private.bees_can_operate_store(c.issued_store_id));
  IF NOT FOUND THEN
    RAISE EXCEPTION '操作できる有効なカードが見つかりません。一覧を更新してください' USING ERRCODE = 'BC001';
  END IF;

  CASE p_action
    WHEN 'visit' THEN
      RETURN to_jsonb(private.award_visit_point_checked_v2(v_card.member_id, p_store_id, NULL, p_card_id));
    WHEN 'encounter' THEN
      RETURN to_jsonb(private.award_encounter_point_checked_v2(NULL, p_card_id));
    WHEN 'checkout' THEN
      RETURN private.process_checkout_once_checked_v2(
        p_request_id, v_card.member_id, p_store_id, p_total_yen, p_redeem_points, NULL, p_card_id);
    ELSE
      RETURN jsonb_build_object(
        'member_id', v_card.member_id, 'display_name', v_card.display_name,
        'balance', (SELECT coalesce(sum(t.delta), 0) FROM public.point_transactions t WHERE t.member_id = v_card.member_id),
        'card_number', lpad(v_card.card_number::text, 6, '0'), 'issued_at', v_card.issued_at,
        'issued_store_name', (SELECT s.name FROM public.stores s WHERE s.id = v_card.issued_store_id),
        'issued_staff_name', (SELECT sp.display_name FROM public.staff_profiles sp WHERE sp.id = v_card.issued_by),
        'operation_store_id', coalesce(v_scope_store,CASE WHEN private.bees_can_operate_store(p_store_id) THEN p_store_id END),
        'operation_stores',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',s.id,'name',s.name) ORDER BY s.name,s.id),'[]'::jsonb) FROM public.stores s WHERE private.bees_can_operate_store(s.id)),
        'history', (
          SELECT coalesce(jsonb_agg(jsonb_build_object(
            'kind', h.kind, 'delta', h.delta, 'created_at', h.created_at,
            'store', s.name, 'encounter_staff_name', h.encounter_staff_name
          ) ORDER BY h.created_at DESC, h.id DESC), '[]'::jsonb)
          FROM (
            SELECT t.id, t.kind, t.delta, t.created_at, t.store_id, t.encounter_staff_name
            FROM public.point_transactions t
            WHERE t.member_id = v_card.member_id AND (private.bees_super_admin_current() OR private.bees_can_operate_store(t.store_id) OR (t.kind = 'encounter' AND t.staff_id = auth.uid()))
            ORDER BY t.created_at DESC, t.id DESC LIMIT 20
          ) h LEFT JOIN public.stores s ON s.id = h.store_id
        )
      );
  END CASE;
END;
$function$;

CREATE OR REPLACE FUNCTION private.staff_directory_points_access_v1()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT private.bees_has_permission('card.read') AND
 (private.bees_has_permission('point.visit.award') OR private.bees_has_permission('point.encounter.award') OR private.bees_has_permission('checkout.execute'))
 AND EXISTS(SELECT 1 FROM public.stores s WHERE private.bees_can_operate_store(s.id));
$$;
-- MODULE production-port-legacy-work-permission-DRAFT.sql
-- UNAPPLIED. Requires individual-permission RPC draft. Existing public wrapper unchanged.

CREATE OR REPLACE FUNCTION private.set_staff_work_permission_v1(p_staff_id uuid,p_permission text,p_enabled boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 RETURN private.bees_set_legacy_permission(p_staff_id,p_permission,p_enabled);
END;
$$;
-- MODULE production-port-legacy-card-activation-DRAFT.sql
-- UNAPPLIED. Requires unified individual permission setter.

CREATE OR REPLACE FUNCTION public.set_card_activation_permission_v3(p_staff_id uuid,p_store_id uuid,p_enabled boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF p_staff_id IS NULL OR p_store_id IS NULL OR p_enabled IS NULL THEN RAISE EXCEPTION 'invalid input' USING ERRCODE='22023'; END IF;
 IF private.bees_can_delegate(p_staff_id,'card.issue') IS DISTINCT FROM true THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM public.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 IF NOT EXISTS(SELECT 1 FROM public.staff_profiles WHERE id=p_staff_id AND role='staff' AND active AND retired_at IS NULL AND default_store_id=p_store_id) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 RETURN public.bees_set_permission(p_staff_id,'card.issue',p_enabled);
END;
$$;
-- MODULE production-port-legacy-encounter-permission-DRAFT.sql
-- UNAPPLIED. Requires unified permission setter.

CREATE OR REPLACE FUNCTION public.set_staff_encounter_permission(p_staff_id uuid,p_enabled boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 RETURN public.bees_set_permission(p_staff_id,'point.encounter.award',p_enabled);
END;
$$;
-- MODULE production-port-legacy-permission-lists-DRAFT.sql
-- UNAPPLIED legacy permission-list compatibility with explicit multi-store delegation.

CREATE OR REPLACE FUNCTION private.staff_for_card_activation_management()
RETURNS SETOF public.staff_profiles LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT sp.* FROM public.staff_profiles sp JOIN public.stores s ON s.id=sp.default_store_id AND s.active
 WHERE sp.role='staff' AND sp.active AND sp.retired_at IS NULL AND private.bees_can_view_staff_permissions(sp.id);
$$;
CREATE OR REPLACE FUNCTION private.list_staff_work_permissions_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF private.bees_super_admin_current() IS DISTINCT FROM true AND private.bees_has_permission('staff.permission.grant') IS DISTINCT FROM true THEN RAISE EXCEPTION 'delegation required' USING ERRCODE='42501'; END IF;
 RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object(
 'id',sp.id,'display_name',sp.display_name,'role',sp.role,'active',sp.active,'default_store_id',sp.default_store_id,'default_store_name',s.name,
 'directory_points_allowed',sp.role='store_admin' AND sp.active AND d.staff_id IS NOT NULL,
 'card_registration_changeable',private.bees_can_delegate(sp.id,'card.issue'),
 'card_registration_allowed',EXISTS(SELECT 1 FROM private.bees_staff_permission_overrides o WHERE o.staff_id=sp.id AND o.permission='card.issue' AND o.enabled),
 'encounter_points_enabled',sp.encounter_points_enabled) ORDER BY sp.display_name,sp.id),'[]'::jsonb)
 FROM public.staff_profiles sp LEFT JOIN public.stores s ON s.id=sp.default_store_id
 LEFT JOIN private.directory_point_grants d ON d.staff_id=sp.id AND d.store_id=sp.default_store_id
 WHERE private.bees_can_view_staff_permissions(sp.id));
END; $$;
-- MODULE production-port-staff-access-legacy-guard-DRAFT.sql
-- UNAPPLIED; preserve old wrapper/signature, bind directory permission to explicit store grant.

CREATE OR REPLACE FUNCTION private.admin_update_staff_access_v2(p_staff_id uuid, p_active boolean, p_role text, p_store_id uuid, p_directory_points_allowed boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  -- Reuse the existing top-level role, current session and target validation.
  PERFORM public.admin_update_staff_access(p_staff_id, p_active, p_role, p_store_id);
  IF p_directory_points_allowed IS TRUE THEN
    IF p_active IS NOT TRUE OR p_role <> 'store_admin' OR p_store_id IS NULL OR NOT EXISTS(SELECT 1 FROM private.bees_store_management_grants WHERE staff_id=p_staff_id AND store_id=p_store_id) THEN
      RAISE EXCEPTION '担当店舗のある有効な店舗管理者に許可できます' USING ERRCODE = '22023';
    END IF;
    INSERT INTO private.directory_point_grants(staff_id, store_id)
    VALUES (p_staff_id, p_store_id)
    ON CONFLICT (staff_id) DO UPDATE SET store_id = EXCLUDED.store_id;
  ELSE
    DELETE FROM private.directory_point_grants WHERE staff_id = p_staff_id;
  END IF;
  RETURN true;
END;
$function$;
-- MODULE production-port-store-rpcs-DRAFT.sql
-- UNAPPLIED. Requires private.bees_require_store_management(uuid), not yet deployed.

CREATE OR REPLACE FUNCTION public.admin_save_store_profile(p_store_id uuid, p_profile jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  PERFORM private.bees_require_store_management(p_store_id);
  INSERT INTO private.store_profiles (store_id, address, phone, business_hours, closed_days, description, map_enabled)
  VALUES (p_store_id, coalesce(btrim(p_profile->>'address'), ''), coalesce(btrim(p_profile->>'phone'), ''),
    coalesce(btrim(p_profile->>'business_hours'), ''), coalesce(btrim(p_profile->>'closed_days'), ''),
    coalesce(btrim(p_profile->>'description'), ''), coalesce((p_profile->>'map_enabled')::boolean, false))
  ON CONFLICT (store_id) DO UPDATE SET address = excluded.address, phone = excluded.phone,
    business_hours = excluded.business_hours, closed_days = excluded.closed_days,
    description = excluded.description, map_enabled = excluded.map_enabled;
  RETURN true;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.admin_save_store_upcoming_event(p_store_id uuid, p_event jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_date date := nullif(p_event->>'event_date', '')::date;
  v_published boolean := coalesce((p_event->>'published')::boolean, false);
  v_poster text := nullif(p_event->>'poster_path', '');
BEGIN
  PERFORM private.bees_require_store_management(p_store_id);
  IF v_published AND (v_date IS NULL OR v_date < (now() AT TIME ZONE 'Asia/Tokyo')::date) THEN
    RAISE EXCEPTION '公開するイベントの開催日を確認してください' USING ERRCODE = '22023';
  END IF;
  IF v_poster IS NOT NULL AND split_part(v_poster,'/',1) IS DISTINCT FROM p_store_id::text THEN
    RAISE EXCEPTION 'poster must belong to this store' USING ERRCODE='22023';
  END IF;
  IF v_poster IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM storage.objects WHERE bucket_id = 'store-event-posters' AND name = v_poster
    AND archived_at IS NULL AND is_delete_marker IS NOT TRUE
  ) THEN
    RAISE EXCEPTION 'ポスター画像を再選択してください' USING ERRCODE = '22023';
  END IF;
  INSERT INTO private.store_upcoming_events (
    store_id, event_name, event_date, event_hours, venue_name, venue_address, event_description, poster_path, published
  ) VALUES (
    p_store_id, coalesce(btrim(p_event->>'event_name'), ''), v_date, coalesce(btrim(p_event->>'event_hours'), ''),
    coalesce(btrim(p_event->>'venue_name'), ''), coalesce(btrim(p_event->>'venue_address'), ''),
    coalesce(btrim(p_event->>'event_description'), ''), v_poster, v_published
  )
  ON CONFLICT (store_id) DO UPDATE SET event_name = excluded.event_name, event_date = excluded.event_date,
    event_hours = excluded.event_hours, venue_name = excluded.venue_name, venue_address = excluded.venue_address,
    event_description = excluded.event_description, poster_path = excluded.poster_path, published = excluded.published;
  RETURN true;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.admin_store_update_details_v540(p_store_id uuid, p_name text, p_links jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_name text;v_instagram text;
BEGIN
 PERFORM private.bees_require_store_management(p_store_id);
 v_name:=pg_catalog.btrim(p_name);
 IF p_store_id IS NULL OR v_name IS NULL OR char_length(v_name) NOT BETWEEN 1 AND 80 OR
 v_name ~ '[[:cntrl:]]' THEN
 RAISE EXCEPTION '店舗名を確認してください' USING ERRCODE='22023';
 END IF;
 PERFORM 1 FROM public.stores WHERE id=p_store_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION '店舗が見つかりません' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM public.stores WHERE id<>p_store_id AND pg_catalog.lower(name)=pg_catalog.lower(v_name)) THEN
 RAISE EXCEPTION '同名の店舗が登録されています' USING ERRCODE='23505';
 END IF;
 PERFORM private.replace_store_links_v540(p_store_id,p_links);
 SELECT l.url INTO v_instagram FROM private.store_links l
 WHERE l.store_id=p_store_id AND l.kind='instagram' ORDER BY l.sort_order LIMIT 1;
 UPDATE public.stores SET name=v_name,instagram_url=v_instagram WHERE id=p_store_id;
 RETURN true;
END;$function$
;
-- MODULE production-port-store-editor-DRAFT.sql
-- UNAPPLIED single-profile/private-store editor; exact event Storage verification retained.

CREATE FUNCTION private.bees_can_manage_store(p_store_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT private.bees_has_permission('store.manage') AND (private.bees_super_admin_current() OR private.bees_can_operate_store(p_store_id))
 AND EXISTS(SELECT 1 FROM public.stores WHERE id=p_store_id);
$$;
CREATE OR REPLACE FUNCTION public.manage_store_settings(p_store_id uuid,p_visit_points integer,p_active boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE current_active boolean;
BEGIN
 IF p_store_id IS NULL OR p_visit_points IS NULL OR p_visit_points NOT BETWEEN 1 AND 100000 OR p_active IS NULL THEN RAISE EXCEPTION 'invalid store settings' USING ERRCODE='22023'; END IF;
 PERFORM private.bees_require_store_management(p_store_id);
 SELECT active INTO current_active FROM public.stores WHERE id=p_store_id FOR UPDATE;
 IF p_active IS DISTINCT FROM current_active AND private.bees_super_admin_current() IS DISTINCT FROM true THEN RAISE EXCEPTION 'only super admin changes store active state' USING ERRCODE='42501'; END IF;
 UPDATE public.stores SET visit_points=p_visit_points,active=p_active WHERE id=p_store_id;
 RETURN true;
END; $$;
CREATE FUNCTION private.bees_store_editor_patch_valid_v1(p jsonb)
RETURNS boolean LANGUAGE plpgsql IMMUTABLE SET search_path='' AS $$
DECLARE k text; item jsonb;
BEGIN
 IF jsonb_typeof(p) IS DISTINCT FROM 'object' OR length(p::text)>60000 THEN RETURN false; END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p))<>5 OR NOT(p ?& ARRAY['name','visit_points','links','profile','event']) THEN RETURN false; END IF;
 IF jsonb_typeof(p->'name') IS DISTINCT FROM 'string' OR length(btrim(p->>'name')) NOT BETWEEN 1 AND 80 OR p->>'name' ~ '[[:cntrl:]]' THEN RETURN false; END IF;
 IF jsonb_typeof(p->'visit_points') IS DISTINCT FROM 'number' OR p->>'visit_points' !~ '^[1-9][0-9]{0,5}$' THEN RETURN false; END IF;
 IF (p->>'visit_points')::integer>100000 THEN RETURN false; END IF;
 IF jsonb_typeof(p->'links') IS DISTINCT FROM 'array' THEN RETURN false; END IF;
 IF jsonb_array_length(p->'links')>5 THEN RETURN false; END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(p->'links') LOOP
  IF jsonb_typeof(item) IS DISTINCT FROM 'object' THEN RETURN false; END IF;
  IF (SELECT count(*) FROM jsonb_object_keys(item))<>3 OR NOT(item ?& ARRAY['kind','label','url']) THEN RETURN false; END IF;
  IF jsonb_typeof(item->'kind') IS DISTINCT FROM 'string' OR item->>'kind' NOT IN('website','instagram','line','x','tiktok','youtube','reservation','other')
  OR jsonb_typeof(item->'label') IS DISTINCT FROM 'string' OR length(btrim(item->>'label')) NOT BETWEEN 1 AND 24
  OR jsonb_typeof(item->'url') IS DISTINCT FROM 'string' OR length(item->>'url') NOT BETWEEN 9 AND 2048
  OR item->>'url' !~ '^https://[A-Za-z0-9][A-Za-z0-9.-]*(:[0-9]{1,5})?([/?#][^[:space:]]*)?$' THEN RETURN false; END IF;
 END LOOP;
 IF jsonb_typeof(p->'profile') IS DISTINCT FROM 'object' THEN RETURN false; END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p->'profile'))<>6 OR NOT((p->'profile') ?& ARRAY['address','phone','business_hours','closed_days','description','map_enabled']) THEN RETURN false; END IF;
 FOREACH k IN ARRAY ARRAY['address','phone','business_hours','closed_days','description'] LOOP
  IF jsonb_typeof(p->'profile'->k) IS DISTINCT FROM 'string' OR length(p->'profile'->>k)>8000 THEN RETURN false; END IF;
 END LOOP;
 IF jsonb_typeof(p->'profile'->'map_enabled') IS DISTINCT FROM 'boolean' THEN RETURN false; END IF;
 IF jsonb_typeof(p->'event') IS DISTINCT FROM 'object' THEN RETURN false; END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p->'event'))<>8 OR NOT((p->'event') ?& ARRAY['event_name','event_date','event_hours','venue_name','venue_address','event_description','poster_path','published']) THEN RETURN false; END IF;
 FOREACH k IN ARRAY ARRAY['event_name','event_hours','venue_name','venue_address','event_description'] LOOP
  IF jsonb_typeof(p->'event'->k) IS DISTINCT FROM 'string' OR length(p->'event'->>k)>8000 THEN RETURN false; END IF;
 END LOOP;
 IF jsonb_typeof(p->'event'->'published') IS DISTINCT FROM 'boolean'
 OR jsonb_typeof(p->'event'->'event_date') NOT IN('string','null')
 OR jsonb_typeof(p->'event'->'poster_path') NOT IN('string','null') THEN RETURN false; END IF;
 RETURN true;
END;
$$;
CREATE FUNCTION public.bees_store_editor_snapshot_v1(p_store_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF private.bees_can_manage_store(p_store_id) IS DISTINCT FROM true THEN RAISE EXCEPTION 'store outside managed scope' USING ERRCODE='42501'; END IF;
 RETURN (SELECT jsonb_build_object('id',st.id,'name',coalesce(st.name,''),'visit_points',st.visit_points,'active',coalesce(st.active,false),
 'links',(SELECT coalesce(jsonb_agg(jsonb_build_object('kind',l.kind,'label',l.label,'url',l.url) ORDER BY l.sort_order,l.id),'[]'::jsonb) FROM private.store_links l WHERE l.store_id=st.id),
 'profile',jsonb_build_object('address',coalesce(p.address,''),'phone',coalesce(p.phone,''),'business_hours',coalesce(p.business_hours,''),'closed_days',coalesce(p.closed_days,''),'description',coalesce(p.description,''),'map_enabled',coalesce(p.map_enabled,false)),
 'event',jsonb_build_object('event_name',coalesce(e.event_name,''),'event_date',e.event_date,'event_hours',coalesce(e.event_hours,''),'venue_name',coalesce(e.venue_name,''),'venue_address',coalesce(e.venue_address,''),'event_description',coalesce(e.event_description,''),'poster_path',e.poster_path,'published',coalesce(e.published,false)))
 FROM public.stores st LEFT JOIN private.store_profiles p ON p.store_id=st.id LEFT JOIN private.store_upcoming_events e ON e.store_id=st.id WHERE st.id=p_store_id);
END;
$$;
CREATE FUNCTION public.bees_store_editor_list_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor_role text;
BEGIN
 IF private.bees_has_permission('store.manage') IS DISTINCT FROM true THEN RAISE EXCEPTION 'permission denied: store.manage' USING ERRCODE='42501'; END IF;
 SELECT a.role INTO actor_role FROM public.staff_profiles a WHERE a.id=auth.uid() AND a.active IS TRUE AND a.retired_at IS NULL;
 IF actor_role IS NULL OR actor_role NOT IN('super_admin','store_admin','staff') THEN RAISE EXCEPTION 'invalid actor profile' USING ERRCODE='42501'; END IF;
 RETURN jsonb_build_object('actor_role',actor_role,'stores',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',st.id,'name',coalesce(st.name,''),'active',coalesce(st.active,false)) ORDER BY st.name,st.id),'[]'::jsonb) FROM public.stores st WHERE private.bees_can_manage_store(st.id) IS TRUE));
END;
$$;
CREATE FUNCTION public.bees_save_store_editor_v1(p_store_id uuid,p_patch jsonb,p_expected jsonb)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE current_data jsonb;
BEGIN
 IF private.bees_can_manage_store(p_store_id) IS DISTINCT FROM true THEN RAISE EXCEPTION 'store outside managed scope' USING ERRCODE='42501'; END IF;
 IF private.bees_store_editor_patch_valid_v1(p_patch) IS DISTINCT FROM true THEN RAISE EXCEPTION 'invalid store information fields' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 PERFORM 1 FROM public.stores WHERE id=p_store_id FOR UPDATE;
 current_data:=public.bees_store_editor_snapshot_v1(p_store_id);
 IF p_expected IS DISTINCT FROM current_data THEN RAISE EXCEPTION 'store information changed; reload required' USING ERRCODE='PT409'; END IF;
 IF p_patch->'name' IS DISTINCT FROM current_data->'name' OR p_patch->'links' IS DISTINCT FROM current_data->'links' THEN
 PERFORM public.admin_store_update_details_v540(p_store_id,p_patch->>'name',p_patch->'links'); END IF;
 IF p_patch->'profile' IS DISTINCT FROM current_data->'profile' THEN PERFORM public.admin_save_store_profile(p_store_id,p_patch->'profile'); END IF;
 IF p_patch->'event' IS DISTINCT FROM current_data->'event' THEN PERFORM public.admin_save_store_upcoming_event(p_store_id,p_patch->'event'); END IF;
 IF p_patch->'visit_points' IS DISTINCT FROM current_data->'visit_points' THEN PERFORM public.manage_store_settings(p_store_id,(p_patch->>'visit_points')::integer,(current_data->>'active')::boolean); END IF;
 RETURN true;
END;
$$;
CREATE FUNCTION public.bees_set_store_editor_active_v1(p_store_id uuid,p_enabled boolean,p_expected_active boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE current_active boolean;
BEGIN
 IF private.bees_super_admin_current() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;
 IF p_enabled IS NULL OR p_expected_active IS NULL THEN RAISE EXCEPTION 'invalid state' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 SELECT coalesce(active,false) INTO current_active FROM public.stores WHERE id=p_store_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'store missing' USING ERRCODE='22023'; END IF;
 IF private.bees_super_admin_current() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;
 IF current_active IS DISTINCT FROM p_expected_active THEN RAISE EXCEPTION 'store state changed; reload required' USING ERRCODE='PT409'; END IF;
 UPDATE public.stores SET active=p_enabled WHERE id=p_store_id;
 RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION private.bees_can_manage_store(uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.manage_store_settings(uuid,integer,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.manage_store_settings(uuid,integer,boolean) TO authenticated;
REVOKE ALL ON FUNCTION private.bees_store_editor_patch_valid_v1(jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.bees_store_editor_snapshot_v1(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_store_editor_snapshot_v1(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.bees_store_editor_list_v1() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_store_editor_list_v1() TO authenticated;
REVOKE ALL ON FUNCTION public.bees_save_store_editor_v1(uuid,jsonb,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_save_store_editor_v1(uuid,jsonb,jsonb) TO authenticated;
REVOKE ALL ON FUNCTION public.bees_set_store_editor_active_v1(uuid,boolean,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_set_store_editor_active_v1(uuid,boolean,boolean) TO authenticated;
-- MODULE production-port-poster-upload-DRAFT.sql
-- UNAPPLIED production-port fragment. Requires production-shaped isolated schema and grant table.
-- Do not execute on production. New uploads only; no UPDATE/DELETE grants.

CREATE FUNCTION private.bees_can_upload_store_poster(p_name text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $$
 SELECT CASE WHEN p_name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|png|webp)$'
 THEN public.is_shop_staff() IS TRUE AND EXISTS (
 SELECT 1 FROM public.staff_profiles sp JOIN public.stores s ON s.id=split_part(p_name,'/',1)::uuid
 WHERE sp.id=auth.uid() AND sp.active AND sp.retired_at IS NULL
 AND (sp.role='super_admin' OR (sp.role='store_admin' AND s.active AND EXISTS (
 SELECT 1 FROM private.bees_store_management_grants g WHERE g.staff_id=sp.id AND g.store_id=s.id)))
 ) ELSE false END;
$$;
REVOKE ALL ON FUNCTION private.bees_can_upload_store_poster(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.bees_can_upload_store_poster(text) TO authenticated;
ALTER POLICY "Store directory administrators can upload posters" ON storage.objects
WITH CHECK (bucket_id='store-event-posters' AND private.bees_can_upload_store_poster(name));
-- MODULE production-port-poster-editor-DRAFT.sql
-- UNAPPLIED. Poster-only editing is independent of broad store.manage; staff cannot use it.

CREATE FUNCTION public.bees_poster_store_list_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor_role text;
BEGIN
 IF public.is_shop_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'current staff session required' USING ERRCODE='42501'; END IF;
 SELECT role INTO actor_role FROM public.staff_profiles WHERE id=auth.uid() AND active AND retired_at IS NULL;
 IF actor_role IS NULL OR actor_role NOT IN('super_admin','store_admin') THEN RAISE EXCEPTION 'poster upload is not permitted for staff' USING ERRCODE='42501'; END IF;
 RETURN jsonb_build_object('actor_role',actor_role,'stores',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'active',s.active,'poster_path',e.poster_path) ORDER BY s.name,s.id),'[]'::jsonb)
 FROM public.stores s LEFT JOIN private.store_upcoming_events e ON e.store_id=s.id
 WHERE private.bees_can_upload_store_poster(s.id::text||'/00000000-0000-4000-8000-000000000000.png')));
END; $$;
CREATE FUNCTION public.bees_set_store_poster_v1(p_store_id uuid,p_poster_path text,p_expected_path text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE previous_path text;
BEGIN
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR SHARE;
 PERFORM 1 FROM public.stores WHERE id=p_store_id FOR UPDATE;
 IF NOT FOUND OR private.bees_can_upload_store_poster(p_store_id::text||'/00000000-0000-4000-8000-000000000000.png') IS DISTINCT FROM true THEN RAISE EXCEPTION 'poster outside managed scope' USING ERRCODE='42501'; END IF;
 IF p_poster_path IS NULL OR split_part(p_poster_path,'/',1) IS DISTINCT FROM p_store_id::text OR private.bees_can_upload_store_poster(p_poster_path) IS DISTINCT FROM true THEN RAISE EXCEPTION 'invalid poster path' USING ERRCODE='22023'; END IF;
 SELECT poster_path INTO previous_path FROM private.store_upcoming_events WHERE store_id=p_store_id;
 IF previous_path IS DISTINCT FROM p_expected_path THEN RAISE EXCEPTION 'poster changed; reload' USING ERRCODE='PT409'; END IF;
 IF NOT EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='store-event-posters' AND name=p_poster_path AND archived_at IS NULL AND is_delete_marker IS NOT TRUE) THEN RAISE EXCEPTION 'uploaded poster not found' USING ERRCODE='22023'; END IF;
 INSERT INTO private.store_upcoming_events(store_id,poster_path) VALUES(p_store_id,p_poster_path) ON CONFLICT(store_id) DO UPDATE SET poster_path=excluded.poster_path;
 RETURN true;
END; $$;
REVOKE ALL ON FUNCTION public.bees_poster_store_list_v1(),public.bees_set_store_poster_v1(uuid,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_poster_store_list_v1(),public.bees_set_store_poster_v1(uuid,text,text) TO authenticated;
-- MODULE production-port-initial-individual-permissions-DRAFT.sql
-- UNAPPLIED. Requires initial managed stores migration and overrides table.

DO $$ BEGIN
INSERT INTO private.bees_permission_migration_markers(name) VALUES('initial_individual_permissions') ON CONFLICT DO NOTHING;
IF FOUND THEN
INSERT INTO private.bees_staff_permission_overrides(staff_id,permission,enabled) SELECT a.id,k,true FROM public.staff_profiles a CROSS JOIN unnest(ARRAY['card.read','point.visit.award','checkout.execute']) k WHERE a.active AND a.retired_at IS NULL AND a.role IN ('staff','store_admin') ON CONFLICT(staff_id,permission) DO NOTHING;
INSERT INTO private.bees_staff_permission_overrides(staff_id,permission,enabled) SELECT a.id,k,true FROM public.staff_profiles a JOIN public.stores st ON st.id=a.default_store_id AND st.active CROSS JOIN unnest(ARRAY['card.memo.write','card.manage']) k WHERE a.active AND a.retired_at IS NULL AND a.role='store_admin' ON CONFLICT(staff_id,permission) DO NOTHING;
INSERT INTO private.bees_staff_permission_overrides(staff_id,permission,enabled) SELECT sp.id,v.permission,v.enabled FROM public.staff_profiles sp CROSS JOIN LATERAL (VALUES ('point.encounter.award',sp.encounter_points_enabled),('card.issue',CASE WHEN sp.role='store_admin' THEN NOT EXISTS(SELECT 1 FROM private.card_activation_admin_denials d WHERE d.staff_id=sp.id) WHEN sp.role='staff' THEN EXISTS(SELECT 1 FROM private.card_activation_grants g WHERE g.staff_id=sp.id AND g.store_id=sp.default_store_id) ELSE false END)) v(permission,enabled) WHERE sp.active AND sp.retired_at IS NULL AND sp.role IN ('staff','store_admin') ON CONFLICT(staff_id,permission) DO NOTHING;
INSERT INTO private.bees_staff_permission_overrides(staff_id,permission,enabled) SELECT a.id,v.k,(v.k='card.memo.read' AND a.role='store_admin' AND EXISTS(SELECT 1 FROM public.stores st WHERE st.id=a.default_store_id AND st.active)) FROM public.staff_profiles a CROSS JOIN unnest(ARRAY['card.memo.read','store.manage','staff.manage','staff.permission.grant']) v(k) WHERE a.active AND a.retired_at IS NULL AND a.role IN ('staff','store_admin') ON CONFLICT(staff_id,permission) DO NOTHING;
END IF;
END $$;
-- MODULE production-port-grant-lifecycle-DRAFT.sql
-- UNAPPLIED draft; requires private.bees_store_management_grants.

CREATE FUNCTION private.bees_revoke_managed_stores_on_staff_change()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
BEGIN
 IF NEW.role IS DISTINCT FROM OLD.role OR NEW.active IS NOT TRUE OR NEW.retired_at IS NOT NULL OR NEW.default_store_id IS DISTINCT FROM OLD.default_store_id THEN
 DELETE FROM private.bees_store_management_grants WHERE staff_id=NEW.id;
 END IF;
 RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.bees_revoke_managed_stores_on_staff_change() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER bees_revoke_managed_stores_on_staff_change
AFTER UPDATE OF role,active,retired_at,default_store_id ON public.staff_profiles
FOR EACH ROW EXECUTE FUNCTION private.bees_revoke_managed_stores_on_staff_change();
CREATE FUNCTION private.bees_revoke_managed_stores_on_store_disable()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
BEGIN
 IF NEW.active IS NOT TRUE THEN
 DELETE FROM private.bees_store_management_grants WHERE store_id=NEW.id;
 END IF;
 RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.bees_revoke_managed_stores_on_store_disable() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER bees_revoke_managed_stores_on_store_disable
AFTER UPDATE OF active ON public.stores
FOR EACH ROW EXECUTE FUNCTION private.bees_revoke_managed_stores_on_store_disable();
-- MODULE production-port-individual-lifecycle-DRAFT.sql
-- UNAPPLIED. Reset individual rights on role change, disable or retirement; no automatic restoration.

CREATE FUNCTION private.bees_reset_individual_permissions() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF NEW.role IS DISTINCT FROM OLD.role OR NOT NEW.active OR NEW.retired_at IS NOT NULL OR NEW.default_store_id IS DISTINCT FROM OLD.default_store_id THEN
  DELETE FROM private.bees_staff_permission_overrides WHERE staff_id=NEW.id;
  DELETE FROM private.card_activation_grants WHERE staff_id=NEW.id;
  IF NEW.role='store_admin' THEN INSERT INTO private.card_activation_admin_denials(staff_id) VALUES(NEW.id) ON CONFLICT DO NOTHING; END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE FUNCTION private.bees_reset_encounter_on_access_change() RETURNS trigger LANGUAGE plpgsql SET search_path TO '' AS $$
BEGIN
 IF NEW.role IS DISTINCT FROM OLD.role OR NOT NEW.active OR NEW.retired_at IS NOT NULL OR NEW.default_store_id IS DISTINCT FROM OLD.default_store_id THEN NEW.encounter_points_enabled:=false; END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.bees_reset_individual_permissions(),private.bees_reset_encounter_on_access_change() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER bees_reset_individual_permissions AFTER UPDATE OF role,active,retired_at,default_store_id ON public.staff_profiles FOR EACH ROW EXECUTE FUNCTION private.bees_reset_individual_permissions();
CREATE TRIGGER bees_reset_encounter_on_access_change BEFORE UPDATE OF role,active,retired_at,default_store_id ON public.staff_profiles FOR EACH ROW EXECUTE FUNCTION private.bees_reset_encounter_on_access_change();
COMMIT;
