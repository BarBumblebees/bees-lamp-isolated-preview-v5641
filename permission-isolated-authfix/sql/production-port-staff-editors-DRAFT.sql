-- UNAPPLIED production single-profile staff-information/editor APIs.
BEGIN;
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
COMMIT;
