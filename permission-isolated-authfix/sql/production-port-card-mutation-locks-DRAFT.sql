-- UNAPPLIED; preserve super-admin management of inactive/unassigned historical cards.
BEGIN;
CREATE FUNCTION private.bees_lock_card_permission(p_store_id uuid,p_permission text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR SHARE;
 IF p_store_id IS NOT NULL THEN PERFORM 1 FROM public.stores WHERE id=p_store_id FOR SHARE; END IF;
 PERFORM private.bees_require_permission(p_permission);
 IF private.bees_super_admin_current() IS DISTINCT FROM true AND private.bees_can_operate_store(p_store_id) IS DISTINCT FROM true THEN RAISE EXCEPTION 'card outside managed scope' USING ERRCODE='42501'; END IF;
END; $$;
CREATE OR REPLACE FUNCTION private.bees_require_card_management(p_store_id uuid,p_action text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF p_action IS NULL OR p_action NOT IN('rename','revoke','reissue','delete') THEN RAISE EXCEPTION 'invalid card operation' USING ERRCODE='22023'; END IF;
 PERFORM private.bees_lock_card_permission(p_store_id,'card.manage');
 IF p_action='delete' AND private.bees_super_admin_current() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin deletion only' USING ERRCODE='42501'; END IF;
END; $$;
REVOKE ALL ON FUNCTION private.bees_lock_card_permission(uuid,text),private.bees_require_card_management(uuid,text) FROM PUBLIC,anon,authenticated;
COMMIT;
