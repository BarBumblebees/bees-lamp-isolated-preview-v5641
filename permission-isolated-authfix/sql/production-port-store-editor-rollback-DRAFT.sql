-- UNAPPLIED store editor rollback; existing manage_store_settings owner/ACL preserved.
BEGIN;
DROP FUNCTION public.bees_set_store_editor_active_v1(uuid,boolean,boolean);
DROP FUNCTION public.bees_save_store_editor_v1(uuid,jsonb,jsonb);
DROP FUNCTION public.bees_store_editor_list_v1();
DROP FUNCTION public.bees_store_editor_snapshot_v1(uuid);
DROP FUNCTION private.bees_store_editor_patch_valid_v1(jsonb);
DROP FUNCTION private.bees_can_manage_store(uuid);
CREATE OR REPLACE FUNCTION public.manage_store_settings(p_store_id uuid, p_visit_points integer, p_active boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_role text;
  v_store_id uuid;
BEGIN
  SELECT s.role,s.default_store_id INTO v_role,v_store_id
  FROM public.staff_profiles s
  WHERE s.id=auth.uid() AND s.active IS TRUE;
  IF v_role IS NULL OR v_role NOT IN ('super_admin','store_admin')
     OR NOT private.is_staff_business_session_current() THEN
    RAISE EXCEPTION '管理者として当営業日にログインしてください' USING ERRCODE='42501';
  END IF;
  IF p_store_id IS NULL OR p_visit_points IS NULL OR
     p_visit_points NOT BETWEEN 1 AND 100000 OR p_active IS NULL THEN
    RAISE EXCEPTION '店舗と1〜100000の来店ポイント数、公開状態を指定してください' USING ERRCODE='22023';
  END IF;
  UPDATE public.stores st
    SET visit_points=p_visit_points,
        active=CASE WHEN v_role='super_admin' THEN p_active ELSE st.active END
  WHERE st.id=p_store_id
    AND (v_role='super_admin' OR
         (st.id=v_store_id AND st.active IS TRUE AND p_active IS TRUE));
  IF NOT FOUND THEN
    RAISE EXCEPTION '対象店舗への変更権限がありません' USING ERRCODE='42501';
  END IF;
  RETURN true;
END;
$function$
;
COMMIT;
