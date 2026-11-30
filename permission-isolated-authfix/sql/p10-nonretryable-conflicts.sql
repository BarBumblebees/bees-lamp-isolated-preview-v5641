-- ISOLATED PROJECT ONLY sjwitcwhjtznextxswbm.
-- Application expected-value conflicts must not use PostgreSQL serialization_failure (40001).
-- PT409 returns an explicit HTTP 409 without PostgREST transaction retry.
CREATE OR REPLACE FUNCTION bees_p10_business_trial.update_staff_information_v1(p_staff_id uuid, p_patch jsonb, p_expected jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 RAISE EXCEPTION 'staff information changed; reload required' USING ERRCODE='PT409'; END IF;
 UPDATE bees_p10_business_trial.staff_profiles SET display_name=btrim(p_patch->>'display_name'),encounter_public_name=nullif(btrim(p_patch->>'encounter_public_name'),'') WHERE id=p_staff_id;
 RETURN true;
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_p10_business_trial.save_store_editor_v1(p_store_id uuid, p_patch jsonb, p_expected jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE current_data jsonb;
BEGIN
 IF bees_p10_business_trial.can_manage_store_scope_v1(p_store_id) IS DISTINCT FROM true THEN RAISE EXCEPTION 'store outside managed scope' USING ERRCODE='42501'; END IF;
 IF private.p10_store_editor_patch_valid_v1(p_patch) IS DISTINCT FROM true THEN RAISE EXCEPTION 'invalid store information fields' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.stores WHERE id=p_store_id FOR UPDATE;
 current_data:=bees_p10_business_trial.store_editor_snapshot_v1(p_store_id);
 IF p_expected IS DISTINCT FROM current_data THEN RAISE EXCEPTION 'store information changed; reload required' USING ERRCODE='PT409'; END IF;
 IF p_patch->'event'->'poster_path' IS DISTINCT FROM current_data->'event'->'poster_path' THEN RAISE EXCEPTION 'poster changes are not supported by this editor' USING ERRCODE='22023'; END IF;
 IF p_patch->'name' IS DISTINCT FROM current_data->'name' OR p_patch->'links' IS DISTINCT FROM current_data->'links' THEN
 PERFORM bees_p10_business_trial.admin_store_update_details_v540(p_store_id,p_patch->>'name',p_patch->'links'); END IF;
 IF p_patch->'profile' IS DISTINCT FROM current_data->'profile' THEN PERFORM bees_p10_business_trial.admin_save_store_profile(p_store_id,p_patch->'profile'); END IF;
 IF p_patch->'event' IS DISTINCT FROM current_data->'event' THEN PERFORM bees_p10_business_trial.admin_save_store_upcoming_event(p_store_id,p_patch->'event'); END IF;
 IF p_patch->'visit_points' IS DISTINCT FROM current_data->'visit_points' THEN PERFORM bees_p10_business_trial.manage_store_settings(p_store_id,(p_patch->>'visit_points')::integer,(current_data->>'active')::boolean); END IF;
 RETURN true;
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_p10_business_trial.set_store_editor_active_v1(p_store_id uuid, p_enabled boolean, p_expected_active boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE current_active boolean;
BEGIN
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;
 IF p_enabled IS NULL OR p_expected_active IS NULL THEN RAISE EXCEPTION 'invalid state' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 SELECT coalesce(active,false) INTO current_active FROM bees_p10_business_trial.stores WHERE id=p_store_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'store missing' USING ERRCODE='22023'; END IF;
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;
 IF current_active IS DISTINCT FROM p_expected_active THEN RAISE EXCEPTION 'store state changed; reload required' USING ERRCODE='PT409'; END IF;
 UPDATE bees_p10_business_trial.stores SET active=p_enabled WHERE id=p_store_id;
 RETURN true;
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_p10_business_trial.save_staff_access_editor_v1(p_staff_id uuid, p_role text, p_store_id uuid, p_active boolean, p_expected jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;
 IF p_staff_id IS NULL OR p_staff_id=auth.uid() THEN RAISE EXCEPTION 'invalid target' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM public.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;
 IF private.p10_staff_security_snapshot_v1(p_staff_id) IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'staff security state changed; reload required' USING ERRCODE='PT409'; END IF;
 RETURN bees_p10_business_trial.admin_update_staff_access(p_staff_id,p_active,p_role,p_store_id);
END;
$function$
;
