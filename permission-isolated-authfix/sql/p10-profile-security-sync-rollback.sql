-- ISOLATED PROJECT ONLY. Restore previous entry point definitions; saved account states are retained.
CREATE OR REPLACE FUNCTION bees_p10_business_trial.retire_staff_v1(p_staff_id uuid, p_confirm boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;

 -- Serialize profile/permission changes before evaluating authorization.
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;


 IF private.bees_permission_has_v1('staff.manage') IS DISTINCT FROM true THEN RAISE EXCEPTION 'P10 permission denied: staff.manage' USING ERRCODE='42501';END IF;
  IF public.is_shop_staff() IS DISTINCT FROM true OR NOT EXISTS (
    SELECT 1 FROM bees_p10_business_trial.staff_profiles actor
    WHERE actor.id = auth.uid() AND actor.role = 'super_admin' AND actor.active IS TRUE
  ) THEN
    RAISE EXCEPTION '最高管理責任者として当営業日にログインしてください' USING ERRCODE = '42501';
  END IF;
  IF p_confirm IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'スタッフ登録の削除を確認してください' USING ERRCODE = '22023';
  END IF;
  IF p_staff_id IS NULL OR p_staff_id = auth.uid() THEN
    RAISE EXCEPTION '削除できないスタッフです' USING ERRCODE = '22023';
  END IF;

  -- Retain the profile row because historical point and checkout records reference it.
  UPDATE bees_p10_business_trial.staff_profiles
  SET retired_at = COALESCE(retired_at, now()), active = false, encounter_points_enabled = false
  WHERE id = p_staff_id AND role IN ('staff', 'store_admin');
  IF NOT FOUND THEN
    RAISE EXCEPTION '対象スタッフが見つからないか、削除できない役職です' USING ERRCODE = '22023';
  END IF;
  DELETE FROM bees_p10_business_trial.card_activation_grants WHERE staff_id = p_staff_id;
  RETURN true;
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_p10_business_trial.admin_update_staff_access(p_staff_id uuid, p_active boolean, p_role text, p_store_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;

 -- Serialize profile/permission changes before evaluating authorization.
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;


 IF private.bees_permission_has_v1('staff.manage') IS DISTINCT FROM true THEN RAISE EXCEPTION 'P10 permission denied: staff.manage' USING ERRCODE='42501';END IF;
 IF EXISTS(SELECT 1 FROM bees_p10_business_trial.staff_profiles WHERE id=p_staff_id AND (role IS DISTINCT FROM p_role OR default_store_id IS DISTINCT FROM p_store_id OR (active IS NOT TRUE AND p_active IS TRUE))) AND private.bees_permission_has_v1('staff.permission.grant') IS DISTINCT FROM true THEN RAISE EXCEPTION 'P10 permission denied: staff.permission.grant' USING ERRCODE='42501';END IF;
 IF auth.uid() IS NULL
    OR NOT EXISTS (
      SELECT 1 FROM bees_p10_business_trial.staff_profiles a
      WHERE a.id=auth.uid() AND a.role='super_admin' AND a.active IS TRUE
    )
    OR NOT private.is_staff_business_session_current()
 THEN
   RAISE EXCEPTION '最高管理責任者として当営業日にログインしてください'
     USING ERRCODE='42501';
 END IF;
 IF p_staff_id IS NULL
    OR p_staff_id = auth.uid()
    OR p_active IS NULL
    OR p_role IS NULL
    OR p_role NOT IN ('staff','store_admin')
 THEN
   RAISE EXCEPTION '変更できないスタッフ情報です' USING ERRCODE='22023';
 END IF;
 IF p_store_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM bees_p10_business_trial.stores WHERE id=p_store_id AND active IS TRUE
 ) THEN
    RAISE EXCEPTION '担当店舗が無効です' USING ERRCODE='22023';
 END IF;
 UPDATE bees_p10_business_trial.staff_profiles sp
    SET active=p_active,
        role=p_role,
        default_store_id=p_store_id,
        encounter_points_enabled = CASE WHEN p_active THEN sp.encounter_points_enabled ELSE false END
 WHERE sp.id=p_staff_id
   AND sp.role IN ('staff','store_admin')
   AND sp.retired_at IS NULL;
 IF NOT FOUND THEN
    RAISE EXCEPTION '対象スタッフが見つからないか、変更できない役職です'
      USING ERRCODE='22023';
 END IF;
 RETURN true;
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_p10_business_trial.admin_update_staff_access_v2(p_staff_id uuid, p_active boolean, p_role text, p_store_id uuid, p_directory_points_allowed boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;

 -- Serialize profile/permission changes before evaluating authorization.
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;


 IF private.bees_permission_has_v1('staff.manage') IS DISTINCT FROM true THEN RAISE EXCEPTION 'P10 permission denied: staff.manage' USING ERRCODE='42501';END IF;
 IF private.bees_permission_has_v1('staff.permission.grant') IS DISTINCT FROM true THEN RAISE EXCEPTION 'P10 permission denied: staff.permission.grant' USING ERRCODE='42501';END IF;
  -- Reuse the existing top-level role, current session and target validation.
  PERFORM bees_p10_business_trial.admin_update_staff_access(p_staff_id, p_active, p_role, p_store_id);
  IF p_directory_points_allowed IS TRUE THEN
    IF p_active IS NOT TRUE OR p_role <> 'store_admin' OR p_store_id IS NULL THEN
      RAISE EXCEPTION '担当店舗のある有効な店舗管理者に許可できます' USING ERRCODE = '22023';
    END IF;
    INSERT INTO bees_p10_business_trial.directory_point_grants(staff_id, store_id)
    VALUES (p_staff_id, p_store_id)
    ON CONFLICT (staff_id) DO UPDATE SET store_id = EXCLUDED.store_id;
  ELSE
    DELETE FROM bees_p10_business_trial.directory_point_grants WHERE staff_id = p_staff_id;
  END IF;
  RETURN true;
END;
$function$
;
DROP FUNCTION IF EXISTS private.p10_write_matching_staff_security_v1(uuid,boolean,text,uuid,timestamp with time zone);

