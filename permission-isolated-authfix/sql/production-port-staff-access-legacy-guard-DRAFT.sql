-- UNAPPLIED; preserve old wrapper/signature, bind directory permission to explicit store grant.
BEGIN;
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

COMMIT;
