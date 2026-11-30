-- UNAPPLIED. Requires unified individual permission setter.
BEGIN;
CREATE OR REPLACE FUNCTION public.set_card_activation_permission_v3(p_staff_id uuid,p_store_id uuid,p_enabled boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF p_staff_id IS NULL OR p_store_id IS NULL OR p_enabled IS NULL THEN RAISE EXCEPTION 'invalid input' USING ERRCODE='22023'; END IF;
 IF private.bees_can_delegate(p_staff_id,'card.issue') IS DISTINCT FROM true THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM public.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 IF NOT EXISTS(SELECT 1 FROM public.staff_profiles WHERE id=p_staff_id AND role='staff' AND active AND retired_at IS NULL AND default_store_id=p_store_id) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 RETURN public.bees_set_permission(p_staff_id,'card.issue',p_enabled);
END;
$$;
COMMIT;
