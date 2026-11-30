-- UNAPPLIED draft; requires management-grants draft.
BEGIN;
CREATE FUNCTION public.bees_set_managed_store(p_staff_id uuid,p_store_id uuid,p_enabled boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
BEGIN
 IF p_staff_id IS NULL OR p_store_id IS NULL OR p_enabled IS NULL THEN RAISE EXCEPTION 'invalid input' USING ERRCODE='22023'; END IF;
 IF public.can_manage_store_directory() IS DISTINCT FROM true THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM public.staff_profiles WHERE id IN (auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 IF public.can_manage_store_directory() IS DISTINCT FROM true OR NOT EXISTS (SELECT 1 FROM public.staff_profiles WHERE id=auth.uid() AND retired_at IS NULL AND active AND role='super_admin') THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 IF p_enabled THEN
  IF NOT EXISTS (SELECT 1 FROM public.staff_profiles WHERE id=p_staff_id AND role='store_admin' AND active AND retired_at IS NULL) THEN RAISE EXCEPTION 'invalid target' USING ERRCODE='42501'; END IF;
  PERFORM 1 FROM public.stores WHERE id=p_store_id AND active FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'invalid store' USING ERRCODE='42501'; END IF;
  INSERT INTO private.bees_store_management_grants(staff_id,store_id) VALUES(p_staff_id,p_store_id) ON CONFLICT DO NOTHING;
 ELSE
  DELETE FROM private.bees_store_management_grants WHERE staff_id=p_staff_id AND store_id=p_store_id;
 END IF;
 RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION public.bees_set_managed_store(uuid,uuid,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_set_managed_store(uuid,uuid,boolean) TO authenticated;
COMMIT;
