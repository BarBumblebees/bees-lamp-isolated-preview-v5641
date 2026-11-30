-- ISOLATED PROJECT ONLY sjwitcwhjtznextxswbm. Restore original function bodies.
CREATE OR REPLACE FUNCTION public.bees_permission_set_v1(p_staff_id uuid, p_permission text, p_enabled boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ DECLARE a public.staff_profiles%ROWTYPE; t public.staff_profiles%ROWTYPE; BEGIN IF public.is_shop_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'permission denied' USING ERRCODE='42501'; END IF; IF p_enabled IS NULL OR p_permission IS NULL OR p_permission NOT IN ('card.read','point.visit.award','point.encounter.award','checkout.execute','card.memo.read','card.memo.write','card.issue','card.manage','store.manage','staff.manage','staff.permission.grant') THEN RAISE EXCEPTION 'invalid permission' USING ERRCODE='22023'; END IF; PERFORM 1 FROM public.staff_profiles WHERE id IN (auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE; SELECT * INTO a FROM public.staff_profiles WHERE id=auth.uid() AND active IS TRUE AND retired_at IS NULL; SELECT * INTO t FROM public.staff_profiles WHERE id=p_staff_id AND active IS TRUE AND retired_at IS NULL; IF a.id IS NULL OR t.id IS NULL OR a.id=t.id OR NOT private.bees_delegation_allowed(a.role,a.default_store_id,t.role,t.default_store_id,EXISTS(SELECT 1 FROM private.bees_staff_permission_overrides WHERE staff_id=a.id AND permission='staff.permission.grant' AND enabled),EXISTS(SELECT 1 FROM private.bees_staff_permission_overrides WHERE staff_id=a.id AND permission=p_permission AND enabled)) OR (a.role='store_admin' AND NOT EXISTS(SELECT 1 FROM public.stores WHERE id=a.default_store_id AND active IS TRUE)) THEN RAISE EXCEPTION 'permission denied' USING ERRCODE='42501'; END IF; INSERT INTO private.bees_staff_permission_overrides VALUES(p_staff_id,p_permission,p_enabled) ON CONFLICT(staff_id,permission) DO UPDATE SET enabled=excluded.enabled; RETURN true; END $function$
;
CREATE OR REPLACE FUNCTION public.bees_permission_staff_list_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ DECLARE a public.staff_profiles%ROWTYPE; BEGIN IF public.is_shop_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'permission denied' USING ERRCODE='42501'; END IF; SELECT * INTO a FROM public.staff_profiles WHERE id=auth.uid() AND active IS TRUE AND retired_at IS NULL; IF a.id IS NULL OR NOT (a.role='super_admin' OR (a.role='store_admin' AND EXISTS(SELECT 1 FROM public.stores WHERE id=a.default_store_id AND active IS TRUE) AND EXISTS(SELECT 1 FROM private.bees_staff_permission_overrides WHERE staff_id=a.id AND permission='staff.permission.grant' AND enabled))) THEN RAISE EXCEPTION 'permission denied' USING ERRCODE='42501'; END IF; RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',s.id,'role',s.role,'store_id',s.default_store_id,'store_name',st.name) ORDER BY s.id),'[]'::jsonb) FROM public.staff_profiles s LEFT JOIN public.stores st ON st.id=s.default_store_id WHERE s.active IS TRUE AND s.retired_at IS NULL AND s.id<>a.id AND ( (a.role='super_admin' AND s.role IN ('staff','store_admin')) OR (a.role='store_admin' AND s.role='staff' AND s.default_store_id=a.default_store_id))); END $function$
;
CREATE OR REPLACE FUNCTION private.bees_permission_self_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ DECLARE a public.staff_profiles%ROWTYPE; BEGIN IF public.is_shop_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'permission denied' USING ERRCODE='42501'; END IF; SELECT * INTO a FROM public.staff_profiles WHERE id=auth.uid() AND active IS TRUE AND retired_at IS NULL; IF a.id IS NULL OR NOT (a.role='super_admin' OR (a.role='store_admin' AND EXISTS(SELECT 1 FROM public.stores WHERE id=a.default_store_id AND active IS TRUE))) THEN RAISE EXCEPTION 'permission denied' USING ERRCODE='42501'; END IF; RETURN jsonb_build_object('role',a.role,'permissions',(SELECT coalesce(jsonb_object_agg(permission,enabled),'{}'::jsonb) FROM private.bees_staff_permission_overrides WHERE staff_id=a.id)); END $function$
;
CREATE OR REPLACE FUNCTION bees_p10_business_trial.set_staff_work_permission_v1(p_staff_id uuid, p_permission text, p_enabled boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_scope_store uuid;
  v_target bees_p10_business_trial.staff_profiles%ROWTYPE;
BEGIN
  IF p_staff_id IS NULL OR p_enabled IS NULL OR p_permission IS NULL
    OR p_permission NOT IN ('card_registration', 'encounter_points') THEN
    RAISE EXCEPTION 'スタッフと権限の値を指定してください' USING ERRCODE = '22023';
  END IF;

  -- Check the actor before locking rows, then recheck after the lock in case of concurrent changes.
  v_scope_store := bees_p10_business_trial.staff_work_permission_scope();
  PERFORM 1 FROM bees_p10_business_trial.staff_profiles sp
  WHERE sp.id IN (auth.uid(), p_staff_id)
  ORDER BY sp.id
  FOR NO KEY UPDATE OF sp;
  v_scope_store := bees_p10_business_trial.staff_work_permission_scope();

  SELECT * INTO v_target
  FROM bees_p10_business_trial.staff_profiles sp
  WHERE sp.id = p_staff_id AND sp.active IS TRUE AND sp.retired_at IS NULL
    AND (v_scope_store IS NULL OR (sp.role = 'staff' AND sp.default_store_id = v_scope_store));
  IF NOT FOUND THEN
    RAISE EXCEPTION 'このスタッフの権限は変更できません' USING ERRCODE = '42501';
  END IF;

  IF v_scope_store IS NOT NULL OR (p_permission = 'card_registration' AND v_target.role <> 'super_admin') THEN
    PERFORM 1 FROM bees_p10_business_trial.stores s
    WHERE s.id = v_target.default_store_id AND s.active IS TRUE
    FOR SHARE OF s;
    IF NOT FOUND THEN
      RAISE EXCEPTION '有効な担当店舗を確認してください' USING ERRCODE = '42501';
    END IF;
  END IF;

  IF p_permission = 'encounter_points' THEN
    UPDATE bees_p10_business_trial.staff_profiles
    SET encounter_points_enabled = p_enabled
    WHERE id = v_target.id;
  ELSIF v_target.role = 'staff' THEN
    RETURN bees_p10_business_trial.set_card_activation_permission_v3(v_target.id, v_target.default_store_id, p_enabled);
  ELSIF p_enabled THEN
    DELETE FROM bees_p10_business_trial.card_activation_admin_denials WHERE staff_id = v_target.id;
  ELSE
    INSERT INTO bees_p10_business_trial.card_activation_admin_denials(staff_id)
    VALUES (v_target.id) ON CONFLICT (staff_id) DO NOTHING;
  END IF;
  RETURN true;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.bees_permission_list_v1(p_staff_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ DECLARE a public.staff_profiles%ROWTYPE; t public.staff_profiles%ROWTYPE; BEGIN IF public.is_shop_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'permission denied' USING ERRCODE='42501'; END IF; SELECT * INTO a FROM public.staff_profiles WHERE id=auth.uid() AND active IS TRUE AND retired_at IS NULL; SELECT * INTO t FROM public.staff_profiles WHERE id=p_staff_id AND active IS TRUE AND retired_at IS NULL; IF a.id IS NULL OR t.id IS NULL OR NOT (a.role='super_admin' OR (a.role='store_admin' AND t.role='staff' AND a.default_store_id IS NOT NULL AND a.default_store_id=t.default_store_id AND EXISTS(SELECT 1 FROM public.stores WHERE id=a.default_store_id AND active IS TRUE) AND EXISTS(SELECT 1 FROM private.bees_staff_permission_overrides WHERE staff_id=a.id AND permission='staff.permission.grant' AND enabled))) THEN RAISE EXCEPTION 'permission denied' USING ERRCODE='42501'; END IF; RETURN (SELECT coalesce(jsonb_object_agg(permission,enabled),'{}'::jsonb) FROM private.bees_staff_permission_overrides WHERE staff_id=p_staff_id); END $function$
;
CREATE OR REPLACE FUNCTION bees_p10_business_trial.staff_for_card_activation_management()
 RETURNS SETOF bees_p10_business_trial.staff_profiles
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT sp.* FROM bees_p10_business_trial.staff_profiles sp
  JOIN bees_p10_business_trial.staff_profiles actor ON actor.id = auth.uid()
  JOIN bees_p10_business_trial.stores s ON s.id = sp.default_store_id
  WHERE public.is_shop_staff() AND sp.active AND sp.role = 'staff' AND s.active
    AND (actor.role = 'super_admin' OR (actor.role = 'store_admin' AND actor.default_store_id = s.id));
$function$
;
DROP FUNCTION IF EXISTS private.p10_can_delegate_v1(uuid,uuid,text);
DROP FUNCTION IF EXISTS private.p10_delegation_policy_v1(uuid,uuid,text,text,boolean,boolean,boolean);
