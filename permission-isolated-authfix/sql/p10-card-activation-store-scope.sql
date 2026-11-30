-- ISOLATED PROJECT ONLY sjwitcwhjtznextxswbm.
CREATE OR REPLACE FUNCTION bees_p10_business_trial.allowed_card_activation_stores()
RETURNS SETOF bees_p10_business_trial.stores LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT st.* FROM bees_p10_business_trial.stores st
 JOIN bees_p10_business_trial.staff_profiles sp ON sp.id=auth.uid()
 JOIN public.staff_profiles a ON a.id=sp.id AND a.role=sp.role AND a.default_store_id IS NOT DISTINCT FROM sp.default_store_id
 WHERE st.active IS TRUE AND sp.active IS TRUE AND sp.retired_at IS NULL AND a.active IS TRUE AND a.retired_at IS NULL
 AND public.is_shop_staff() IS TRUE AND private.bees_permission_has_v1('card.issue') IS TRUE
 AND (sp.role='super_admin'
 OR (sp.role='staff' AND st.id=sp.default_store_id)
 OR (sp.role='store_admin' AND EXISTS(SELECT 1 FROM bees_p10_business_trial.store_management_grants g WHERE g.staff_id=sp.id AND g.store_id=st.id)))
 AND bees_p10_business_trial.card_activation_is_allowed(sp.id,sp.role,st.id) IS TRUE;
$$;
CREATE OR REPLACE FUNCTION bees_p10_business_trial.card_activation_is_allowed(p_staff_id uuid,p_role text,p_store_id uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT CASE
 WHEN p_role='super_admin' THEN true
 WHEN p_role='store_admin' THEN NOT EXISTS(SELECT 1 FROM bees_p10_business_trial.card_activation_admin_denials d WHERE d.staff_id=p_staff_id)
 WHEN p_role='staff' THEN EXISTS(SELECT 1 FROM bees_p10_business_trial.card_activation_grants g WHERE g.staff_id=p_staff_id AND g.store_id=p_store_id)
 ELSE false END;
$$;
