-- ISOLATED PROJECT ONLY sjwitcwhjtznextxswbm.
CREATE OR REPLACE FUNCTION private.p10_delegation_policy_v1(a_id uuid,t_id uuid,a_role text,t_role text,in_scope boolean,can_delegate boolean,has_permission boolean)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path='' AS $$
 SELECT coalesce(a_id IS NOT NULL AND t_id IS NOT NULL AND a_id<>t_id AND
 ((a_role='super_admin' AND t_role IN ('staff','store_admin')) OR
 (a_role='store_admin' AND t_role='staff' AND in_scope AND can_delegate AND has_permission)),false);
$$;
REVOKE ALL ON FUNCTION private.p10_delegation_policy_v1(uuid,uuid,text,text,boolean,boolean,boolean) FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION private.p10_can_delegate_v1(p_actor uuid,p_target uuid,p_permission text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT coalesce((SELECT private.p10_delegation_policy_v1(a.id,t.id,a.role,t.role,
 EXISTS(SELECT 1 FROM bees_p10_business_trial.store_management_grants g
 JOIN bees_p10_business_trial.stores st ON st.id=g.store_id AND st.active IS TRUE
 WHERE g.staff_id=a.id AND g.store_id=t.default_store_id),
 EXISTS(SELECT 1 FROM private.bees_staff_permission_overrides o WHERE o.staff_id=a.id AND o.permission='staff.permission.grant' AND o.enabled IS TRUE),
 EXISTS(SELECT 1 FROM private.bees_staff_permission_overrides o WHERE o.staff_id=a.id AND o.permission=p_permission AND o.enabled IS TRUE))
 FROM public.staff_profiles a
 JOIN bees_p10_business_trial.staff_profiles ac ON ac.id=a.id AND ac.role=a.role AND ac.default_store_id IS NOT DISTINCT FROM a.default_store_id AND ac.active IS TRUE AND ac.retired_at IS NULL
 CROSS JOIN public.staff_profiles t
 JOIN bees_p10_business_trial.staff_profiles tc ON tc.id=t.id AND tc.role=t.role AND tc.default_store_id IS NOT DISTINCT FROM t.default_store_id AND tc.active IS TRUE AND tc.retired_at IS NULL
 WHERE a.id=p_actor AND t.id=p_target AND a.active IS TRUE AND t.active IS TRUE AND a.retired_at IS NULL AND t.retired_at IS NULL),false);
$$;
REVOKE ALL ON FUNCTION private.p10_can_delegate_v1(uuid,uuid,text) FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION public.bees_permission_set_v1(p_staff_id uuid,p_permission text,p_enabled boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF public.is_shop_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'permission denied' USING ERRCODE='42501'; END IF;
 IF p_enabled IS NULL OR p_permission IS NULL OR p_permission NOT IN ('card.read','point.visit.award','point.encounter.award','checkout.execute','card.memo.read','card.memo.write','card.issue','card.manage','store.manage','staff.manage','staff.permission.grant') THEN RAISE EXCEPTION 'invalid permission' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM public.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 -- Serialize store deactivation with delegation. Grant removal locks the same actor profile.
 PERFORM 1 FROM bees_p10_business_trial.stores WHERE id=(SELECT default_store_id FROM public.staff_profiles WHERE id=p_staff_id) FOR SHARE;
 IF private.p10_can_delegate_v1(auth.uid(),p_staff_id,p_permission) IS DISTINCT FROM true THEN RAISE EXCEPTION 'permission denied' USING ERRCODE='42501'; END IF;
 INSERT INTO private.bees_staff_permission_overrides(staff_id,permission,enabled) VALUES(p_staff_id,p_permission,p_enabled) ON CONFLICT(staff_id,permission) DO UPDATE SET enabled=excluded.enabled;
 RETURN true;
END;
$$;
CREATE OR REPLACE FUNCTION public.bees_permission_staff_list_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE a public.staff_profiles%ROWTYPE;
BEGIN
 IF public.is_shop_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'permission denied' USING ERRCODE='42501'; END IF;
 SELECT p.* INTO a FROM public.staff_profiles p JOIN bees_p10_business_trial.staff_profiles c ON c.id=p.id AND c.role=p.role AND c.default_store_id IS NOT DISTINCT FROM p.default_store_id AND c.active IS TRUE AND c.retired_at IS NULL WHERE p.id=auth.uid() AND p.active IS TRUE AND p.retired_at IS NULL;
 IF a.id IS NULL OR NOT (a.role='super_admin' OR (a.role='store_admin' AND EXISTS(SELECT 1 FROM private.bees_staff_permission_overrides WHERE staff_id=a.id AND permission='staff.permission.grant' AND enabled IS TRUE))) THEN RAISE EXCEPTION 'permission denied' USING ERRCODE='42501'; END IF;
 RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',s.id,'role',s.role,'store_id',s.default_store_id,'store_name',st.name) ORDER BY s.id),'[]'::jsonb)
 FROM public.staff_profiles s JOIN bees_p10_business_trial.staff_profiles c ON c.id=s.id AND c.role=s.role AND c.default_store_id IS NOT DISTINCT FROM s.default_store_id AND c.active IS TRUE AND c.retired_at IS NULL
 LEFT JOIN bees_p10_business_trial.stores st ON st.id=s.default_store_id
 WHERE s.active IS TRUE AND s.retired_at IS NULL AND s.id<>a.id AND
 ((a.role='super_admin' AND s.role IN('staff','store_admin')) OR
 (a.role='store_admin' AND s.role='staff' AND st.active IS TRUE AND EXISTS(SELECT 1 FROM bees_p10_business_trial.store_management_grants g WHERE g.staff_id=a.id AND g.store_id=s.default_store_id))));
END;
$$;
CREATE OR REPLACE FUNCTION private.bees_permission_self_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE a public.staff_profiles%ROWTYPE;
BEGIN
 IF public.is_shop_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'permission denied' USING ERRCODE='42501'; END IF;
 SELECT p.* INTO a FROM public.staff_profiles p JOIN bees_p10_business_trial.staff_profiles c ON c.id=p.id AND c.role=p.role AND c.default_store_id IS NOT DISTINCT FROM p.default_store_id AND c.active IS TRUE AND c.retired_at IS NULL WHERE p.id=auth.uid() AND p.active IS TRUE AND p.retired_at IS NULL;
 IF a.id IS NULL OR a.role NOT IN('super_admin','store_admin') OR a.role IS NULL THEN RAISE EXCEPTION 'permission denied' USING ERRCODE='42501'; END IF;
 RETURN jsonb_build_object('role',a.role,'permissions',(SELECT coalesce(jsonb_object_agg(permission,enabled),'{}'::jsonb) FROM private.bees_staff_permission_overrides WHERE staff_id=a.id));
END;
$$;
-- Synchronize legacy flags through the same authorization; never retain the old default-store gate.
CREATE OR REPLACE FUNCTION bees_p10_business_trial.set_staff_work_permission_v1(p_staff_id uuid,p_permission text,p_enabled boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE k text; t bees_p10_business_trial.staff_profiles%ROWTYPE;
BEGIN
 IF p_enabled IS NULL OR p_permission IS NULL OR p_permission NOT IN('card_registration','encounter_points') THEN RAISE EXCEPTION 'invalid permission' USING ERRCODE='22023'; END IF;
 k:=CASE WHEN p_permission='card_registration' THEN 'card.issue' ELSE 'point.encounter.award' END;
 IF public.is_shop_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'permission denied' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM public.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.stores WHERE id=(SELECT default_store_id FROM public.staff_profiles WHERE id=p_staff_id) FOR SHARE;
 IF private.p10_can_delegate_v1(auth.uid(),p_staff_id,k) IS DISTINCT FROM true THEN RAISE EXCEPTION 'permission denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO t FROM bees_p10_business_trial.staff_profiles WHERE id=p_staff_id;
 IF p_permission='encounter_points' THEN
 UPDATE bees_p10_business_trial.staff_profiles SET encounter_points_enabled=p_enabled WHERE id=p_staff_id;
 ELSIF t.role='staff' THEN
 IF t.default_store_id IS NULL OR NOT EXISTS(SELECT 1 FROM bees_p10_business_trial.stores WHERE id=t.default_store_id AND active IS TRUE) THEN RAISE EXCEPTION 'invalid store' USING ERRCODE='42501'; END IF;
 IF p_enabled THEN INSERT INTO bees_p10_business_trial.card_activation_grants(staff_id,store_id,granted_by) VALUES(t.id,t.default_store_id,auth.uid()) ON CONFLICT(staff_id,store_id) DO NOTHING;
 ELSE DELETE FROM bees_p10_business_trial.card_activation_grants WHERE staff_id=t.id AND store_id=t.default_store_id; END IF;
 ELSIF p_enabled THEN DELETE FROM bees_p10_business_trial.card_activation_admin_denials WHERE staff_id=t.id;
 ELSE INSERT INTO bees_p10_business_trial.card_activation_admin_denials(staff_id) VALUES(t.id) ON CONFLICT(staff_id) DO NOTHING;
 END IF;
 RETURN true;
END;
$$;
CREATE OR REPLACE FUNCTION public.bees_permission_list_v1(p_staff_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF public.is_shop_staff() IS DISTINCT FROM true OR private.p10_can_delegate_v1(auth.uid(),p_staff_id,'staff.permission.grant') IS DISTINCT FROM true THEN RAISE EXCEPTION 'permission denied' USING ERRCODE='42501'; END IF;
 RETURN (SELECT coalesce(jsonb_object_agg(permission,enabled),'{}'::jsonb) FROM private.bees_staff_permission_overrides WHERE staff_id=p_staff_id);
END;
$$;
CREATE OR REPLACE FUNCTION bees_p10_business_trial.staff_for_card_activation_management()
RETURNS SETOF bees_p10_business_trial.staff_profiles LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT sp.* FROM bees_p10_business_trial.staff_profiles sp JOIN bees_p10_business_trial.stores s ON s.id=sp.default_store_id
 WHERE public.is_shop_staff() IS TRUE AND sp.active IS TRUE AND sp.retired_at IS NULL AND sp.role='staff' AND s.active IS TRUE
 AND private.p10_can_delegate_v1(auth.uid(),sp.id,'card.issue') IS TRUE;
$$;
