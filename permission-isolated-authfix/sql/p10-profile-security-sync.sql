-- ISOLATED PROJECT ONLY sjwitcwhjtznextxswbm. No automatic repair or bulk rewrite of existing profiles.
-- Data-only writer is private/invoker and callable only by the existing guarded admin entry points.
CREATE FUNCTION private.p10_write_matching_staff_security_v1(p_staff_id uuid,p_active boolean,p_role text,p_store_id uuid,p_retired_at timestamptz)
RETURNS boolean LANGUAGE plpgsql SET search_path='' AS $$
DECLARE a public.staff_profiles%ROWTYPE;t bees_p10_business_trial.staff_profiles%ROWTYPE;
BEGIN
 IF p_staff_id IS NULL OR p_active IS NULL OR p_role IS NULL OR p_role NOT IN('staff','store_admin') OR (p_retired_at IS NOT NULL AND p_active IS TRUE) OR (p_active IS TRUE AND p_role='staff' AND p_store_id IS NULL) THEN RAISE EXCEPTION 'invalid staff security state' USING ERRCODE='22023'; END IF;
 SELECT * INTO a FROM public.staff_profiles WHERE id=p_staff_id FOR NO KEY UPDATE;
 SELECT * INTO t FROM bees_p10_business_trial.staff_profiles WHERE id=p_staff_id FOR NO KEY UPDATE;
 IF a.id IS NULL OR t.id IS NULL OR a.role NOT IN('staff','store_admin') OR t.role NOT IN('staff','store_admin') OR a.role IS NULL OR t.role IS NULL
 OR a.role IS DISTINCT FROM t.role OR a.active IS DISTINCT FROM t.active OR a.default_store_id IS DISTINCT FROM t.default_store_id OR a.retired_at IS DISTINCT FROM t.retired_at THEN
 RAISE EXCEPTION 'staff security profiles do not match' USING ERRCODE='42501'; END IF;
 IF a.retired_at IS NOT NULL AND (p_retired_at IS DISTINCT FROM a.retired_at OR p_active IS TRUE OR p_role IS DISTINCT FROM a.role OR p_store_id IS DISTINCT FROM a.default_store_id) THEN RAISE EXCEPTION 'retired staff cannot be reactivated' USING ERRCODE='42501'; END IF;
 IF p_store_id IS NOT NULL AND (p_active IS TRUE OR p_store_id IS DISTINCT FROM a.default_store_id) THEN
  PERFORM 1 FROM public.stores s JOIN bees_p10_business_trial.stores c ON c.id=s.id WHERE s.id=p_store_id AND s.active IS TRUE AND c.active IS TRUE FOR SHARE OF s,c;
  IF NOT FOUND THEN RAISE EXCEPTION 'store must be active in both isolated registries' USING ERRCODE='22023'; END IF;
 END IF;
 -- Both updates share this transaction. Either failure rolls back both and their revocation triggers.
 UPDATE public.staff_profiles SET active=p_active,role=p_role,default_store_id=p_store_id,retired_at=p_retired_at WHERE id=p_staff_id;
 UPDATE bees_p10_business_trial.staff_profiles SET active=p_active,role=p_role,default_store_id=p_store_id,retired_at=p_retired_at WHERE id=p_staff_id;
 RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION private.p10_write_matching_staff_security_v1(uuid,boolean,text,uuid,timestamptz) FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION bees_p10_business_trial.admin_update_staff_access(p_staff_id uuid,p_active boolean,p_role text,p_store_id uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;
 IF p_staff_id IS NULL OR p_staff_id=auth.uid() THEN RAISE EXCEPTION 'invalid staff target' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM public.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true OR private.bees_permission_has_v1('staff.manage') IS DISTINCT FROM true OR private.bees_permission_has_v1('staff.permission.grant') IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;
 IF EXISTS(SELECT 1 FROM public.staff_profiles WHERE id=p_staff_id AND retired_at IS NOT NULL) OR EXISTS(SELECT 1 FROM bees_p10_business_trial.staff_profiles WHERE id=p_staff_id AND retired_at IS NOT NULL) THEN RAISE EXCEPTION 'retired staff cannot be updated' USING ERRCODE='42501'; END IF;
 RETURN private.p10_write_matching_staff_security_v1(p_staff_id,p_active,p_role,p_store_id,NULL);
END;
$$;
CREATE OR REPLACE FUNCTION bees_p10_business_trial.admin_update_staff_access_v2(p_staff_id uuid,p_active boolean,p_role text,p_store_id uuid,p_directory_points_allowed boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;
 IF p_directory_points_allowed IS NULL THEN RAISE EXCEPTION 'explicit directory permission required' USING ERRCODE='22023'; END IF;
 PERFORM bees_p10_business_trial.admin_update_staff_access(p_staff_id,p_active,p_role,p_store_id);
 IF p_directory_points_allowed THEN
  IF p_active IS DISTINCT FROM true OR p_role IS DISTINCT FROM 'store_admin' OR p_store_id IS NULL OR NOT EXISTS(SELECT 1 FROM bees_p10_business_trial.store_management_grants WHERE staff_id=p_staff_id AND store_id=p_store_id) THEN RAISE EXCEPTION 'directory permission requires an explicitly assigned active manager store' USING ERRCODE='42501'; END IF;
  INSERT INTO bees_p10_business_trial.directory_point_grants(staff_id,store_id) VALUES(p_staff_id,p_store_id) ON CONFLICT(staff_id) DO UPDATE SET store_id=excluded.store_id;
 ELSE DELETE FROM bees_p10_business_trial.directory_point_grants WHERE staff_id=p_staff_id;
 END IF;
 RETURN true;
END;
$$;
CREATE OR REPLACE FUNCTION bees_p10_business_trial.retire_staff_v1(p_staff_id uuid,p_confirm boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE t bees_p10_business_trial.staff_profiles%ROWTYPE;retired timestamptz;
BEGIN
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;
 IF p_confirm IS DISTINCT FROM true OR p_staff_id IS NULL OR p_staff_id=auth.uid() THEN RAISE EXCEPTION 'explicit retirement confirmation required' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM public.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true OR private.bees_permission_has_v1('staff.manage') IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;
 SELECT * INTO t FROM bees_p10_business_trial.staff_profiles WHERE id=p_staff_id;
 IF t.id IS NULL THEN RAISE EXCEPTION 'staff missing' USING ERRCODE='22023'; END IF;
 retired:=coalesce(t.retired_at,now());
 RETURN private.p10_write_matching_staff_security_v1(p_staff_id,false,t.role,t.default_store_id,retired);
END;
$$;
