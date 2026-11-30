-- ISOLATED PROJECT ONLY sjwitcwhjtznextxswbm. Security attributes belong to super-admin administration.
CREATE FUNCTION private.p10_staff_security_snapshot_v1(p_staff_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path='' AS $$
DECLARE snapshot jsonb;
BEGIN
 SELECT jsonb_build_object('id',a.id,'role',a.role,'store_id',a.default_store_id,'active',a.active,'display_name',coalesce(t.display_name,'')) INTO snapshot
 FROM public.staff_profiles a JOIN bees_p10_business_trial.staff_profiles t ON t.id=a.id AND t.role=a.role AND t.default_store_id IS NOT DISTINCT FROM a.default_store_id AND t.active IS NOT DISTINCT FROM a.active AND t.retired_at IS NOT DISTINCT FROM a.retired_at
 WHERE a.id=p_staff_id AND a.role IN('staff','store_admin') AND a.retired_at IS NULL;
 IF snapshot IS NULL THEN RAISE EXCEPTION 'staff profiles missing or do not match' USING ERRCODE='42501'; END IF;
 RETURN snapshot;
END;
$$;
CREATE FUNCTION bees_p10_business_trial.staff_access_editor_list_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;
 RETURN jsonb_build_object('actor_role','super_admin',
 'staff',(SELECT coalesce(jsonb_agg(private.p10_staff_security_snapshot_v1(a.id) ORDER BY a.id),'[]'::jsonb)
 FROM public.staff_profiles a JOIN bees_p10_business_trial.staff_profiles t ON t.id=a.id AND t.role=a.role AND t.default_store_id IS NOT DISTINCT FROM a.default_store_id AND t.active IS NOT DISTINCT FROM a.active AND t.retired_at IS NOT DISTINCT FROM a.retired_at WHERE a.id<>auth.uid() AND a.role IN('staff','store_admin') AND a.retired_at IS NULL),
 'stores',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',t.id,'name',coalesce(t.name,''),'active',(a.active IS TRUE AND t.active IS TRUE)) ORDER BY t.name,t.id),'[]'::jsonb)
 FROM bees_p10_business_trial.stores t JOIN public.stores a ON a.id=t.id));
END;
$$;
CREATE FUNCTION bees_p10_business_trial.save_staff_access_editor_v1(p_staff_id uuid,p_role text,p_store_id uuid,p_active boolean,p_expected jsonb)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;
 IF p_staff_id IS NULL OR p_staff_id=auth.uid() THEN RAISE EXCEPTION 'invalid target' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM public.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;
 IF private.p10_staff_security_snapshot_v1(p_staff_id) IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'staff security state changed; reload required' USING ERRCODE='40001'; END IF;
 RETURN bees_p10_business_trial.admin_update_staff_access(p_staff_id,p_active,p_role,p_store_id);
END;
$$;
CREATE FUNCTION public.bees_p10_trial_staff_access_editor_list_v1()
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$ SELECT bees_p10_business_trial.staff_access_editor_list_v1(); $$;
CREATE FUNCTION public.bees_p10_trial_save_staff_access_editor_v1(p_staff_id uuid,p_role text,p_store_id uuid,p_active boolean,p_expected jsonb)
RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_p10_business_trial.save_staff_access_editor_v1(p_staff_id,p_role,p_store_id,p_active,p_expected); $$;
REVOKE ALL ON FUNCTION private.p10_staff_security_snapshot_v1(uuid),bees_p10_business_trial.staff_access_editor_list_v1(),bees_p10_business_trial.save_staff_access_editor_v1(uuid,text,uuid,boolean,jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.bees_p10_trial_staff_access_editor_list_v1(),public.bees_p10_trial_save_staff_access_editor_v1(uuid,text,uuid,boolean,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_p10_trial_staff_access_editor_list_v1(),public.bees_p10_trial_save_staff_access_editor_v1(uuid,text,uuid,boolean,jsonb) TO authenticated;
