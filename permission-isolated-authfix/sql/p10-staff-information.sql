-- ISOLATED PROJECT ONLY: sjwitcwhjtznextxswbm. No production deployment.
-- Staff information is a separate API from access/role/permission administration.
CREATE FUNCTION private.p10_staff_information_policy_v1(a_role text,t_role text,in_scope boolean)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path='' AS $$
 SELECT coalesce((a_role='super_admin' AND t_role IN('staff','store_admin','super_admin'))
 OR (a_role IN('staff','store_admin') AND t_role='staff' AND in_scope),false);
$$;
CREATE FUNCTION private.p10_staff_information_patch_valid_v1(p_patch jsonb)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path='' AS $$
 SELECT CASE WHEN jsonb_typeof(p_patch)='object' THEN
 (SELECT count(*)=2 AND bool_and(k IN('display_name','encounter_public_name')) FROM jsonb_object_keys(p_patch) AS keys(k))
 AND jsonb_typeof(p_patch->'display_name')='string'
 AND jsonb_typeof(p_patch->'encounter_public_name')='string'
 AND length(btrim(p_patch->>'display_name')) BETWEEN 1 AND 100
 AND length(btrim(p_patch->>'encounter_public_name'))<=100
 ELSE false END IS TRUE;
$$;
CREATE FUNCTION bees_p10_business_trial.can_manage_staff_information_v1(p_staff_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT public.is_shop_staff() IS TRUE
 AND private.is_staff_business_session_current() IS TRUE
 AND private.bees_permission_has_v1('staff.manage') IS TRUE
 AND EXISTS(SELECT 1 FROM public.staff_profiles a
 JOIN bees_p10_business_trial.staff_profiles ac ON ac.id=a.id AND ac.role=a.role AND ac.default_store_id IS NOT DISTINCT FROM a.default_store_id AND ac.active IS TRUE AND ac.retired_at IS NULL
 CROSS JOIN public.staff_profiles t
 JOIN bees_p10_business_trial.staff_profiles tc ON tc.id=t.id AND tc.role=t.role AND tc.default_store_id IS NOT DISTINCT FROM t.default_store_id AND tc.active IS TRUE AND tc.retired_at IS NULL
 WHERE a.id=auth.uid() AND a.active IS TRUE AND a.retired_at IS NULL
 AND t.id=p_staff_id AND t.active IS TRUE AND t.retired_at IS NULL
 AND private.p10_staff_information_policy_v1(a.role,t.role,
 EXISTS(SELECT 1 FROM bees_p10_business_trial.stores st WHERE st.id=t.default_store_id AND st.active IS TRUE
 AND ((a.role='staff' AND a.default_store_id=st.id) OR (a.role='store_admin' AND EXISTS(SELECT 1 FROM bees_p10_business_trial.store_management_grants g WHERE g.staff_id=a.id AND g.store_id=st.id))))) IS TRUE);
$$;
CREATE FUNCTION bees_p10_business_trial.staff_information_list_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF public.is_shop_staff() IS DISTINCT FROM true OR private.is_staff_business_session_current() IS DISTINCT FROM true OR private.bees_permission_has_v1('staff.manage') IS DISTINCT FROM true THEN
 RAISE EXCEPTION 'permission denied: staff.manage' USING ERRCODE='42501'; END IF;
 RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',s.id,'role',s.role,'store_id',s.default_store_id,'store_name',coalesce(st.name,''),'display_name',coalesce(s.display_name,''),'encounter_public_name',coalesce(s.encounter_public_name,'')) ORDER BY s.id),'[]'::jsonb)
 FROM bees_p10_business_trial.staff_profiles s LEFT JOIN bees_p10_business_trial.stores st ON st.id=s.default_store_id
 WHERE bees_p10_business_trial.can_manage_staff_information_v1(s.id) IS TRUE);
END;
$$;
CREATE FUNCTION bees_p10_business_trial.update_staff_information_v1(p_staff_id uuid,p_patch jsonb,p_expected jsonb)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE t bees_p10_business_trial.staff_profiles%ROWTYPE;
BEGIN
 IF public.is_shop_staff() IS DISTINCT FROM true OR private.is_staff_business_session_current() IS DISTINCT FROM true OR private.bees_permission_has_v1('staff.manage') IS DISTINCT FROM true THEN
 RAISE EXCEPTION 'permission denied: staff.manage' USING ERRCODE='42501'; END IF;
 -- Closed field list: role, store assignment, active, retired_at and permission flags are never accepted.
 IF p_staff_id IS NULL OR private.p10_staff_information_patch_valid_v1(p_patch) IS DISTINCT FROM true
 OR jsonb_typeof(p_expected) IS DISTINCT FROM 'object'
 OR (SELECT count(*) FROM jsonb_object_keys(p_expected))<>2
 OR NOT(p_expected ? 'display_name' AND p_expected ? 'encounter_public_name')
 OR jsonb_typeof(p_expected->'display_name') IS DISTINCT FROM 'string'
 OR jsonb_typeof(p_expected->'encounter_public_name') IS DISTINCT FROM 'string' THEN
 RAISE EXCEPTION 'invalid staff information fields' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM public.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.stores WHERE id=(SELECT default_store_id FROM bees_p10_business_trial.staff_profiles WHERE id=p_staff_id) FOR SHARE;
 IF bees_p10_business_trial.can_manage_staff_information_v1(p_staff_id) IS DISTINCT FROM true THEN RAISE EXCEPTION 'staff outside managed scope' USING ERRCODE='42501'; END IF;
 SELECT * INTO t FROM bees_p10_business_trial.staff_profiles WHERE id=p_staff_id;
 IF jsonb_build_object('display_name',coalesce(t.display_name,''),'encounter_public_name',coalesce(t.encounter_public_name,'')) IS DISTINCT FROM p_expected THEN
 RAISE EXCEPTION 'staff information changed; reload required' USING ERRCODE='40001'; END IF;
 UPDATE bees_p10_business_trial.staff_profiles SET display_name=btrim(p_patch->>'display_name'),encounter_public_name=nullif(btrim(p_patch->>'encounter_public_name'),'') WHERE id=p_staff_id;
 RETURN true;
END;
$$;
CREATE FUNCTION public.bees_p10_trial_staff_information_list_v1()
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT bees_p10_business_trial.staff_information_list_v1();
$$;
CREATE FUNCTION public.bees_p10_trial_update_staff_information_v1(p_staff_id uuid,p_patch jsonb,p_expected jsonb)
RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$
 SELECT bees_p10_business_trial.update_staff_information_v1(p_staff_id,p_patch,p_expected);
$$;
REVOKE ALL ON FUNCTION private.p10_staff_information_policy_v1(text,text,boolean),private.p10_staff_information_patch_valid_v1(jsonb),bees_p10_business_trial.can_manage_staff_information_v1(uuid),bees_p10_business_trial.staff_information_list_v1(),bees_p10_business_trial.update_staff_information_v1(uuid,jsonb,jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.bees_p10_trial_staff_information_list_v1(),public.bees_p10_trial_update_staff_information_v1(uuid,jsonb,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_p10_trial_staff_information_list_v1(),public.bees_p10_trial_update_staff_information_v1(uuid,jsonb,jsonb) TO authenticated;
