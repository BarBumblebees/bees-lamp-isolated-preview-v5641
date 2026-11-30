-- ISOLATED PROJECT ONLY.
CREATE OR REPLACE FUNCTION bees_p10_business_trial.allowed_card_activation_stores()
 RETURNS SETOF bees_p10_business_trial.stores
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT s.* FROM bees_p10_business_trial.stores s
  JOIN bees_p10_business_trial.staff_profiles sp ON sp.id = auth.uid()
  WHERE s.active IS TRUE AND sp.active IS TRUE AND sp.retired_at IS NULL
    AND public.is_shop_staff() IS TRUE
    AND (sp.role = 'super_admin' OR s.id = sp.default_store_id)
    AND bees_p10_business_trial.card_activation_is_allowed(sp.id, sp.role, s.id);
$function$
;
CREATE OR REPLACE FUNCTION bees_p10_business_trial.card_activation_is_allowed(p_staff_id uuid, p_role text, p_store_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT CASE
    WHEN p_role IN ('super_admin', 'store_admin') THEN NOT EXISTS (
      SELECT 1 FROM bees_p10_business_trial.card_activation_admin_denials d WHERE d.staff_id = p_staff_id
    )
    WHEN p_role = 'staff' THEN EXISTS (
      SELECT 1 FROM bees_p10_business_trial.card_activation_grants g
      WHERE g.staff_id = p_staff_id AND g.store_id = p_store_id
    )
    ELSE false
  END;
$function$
;
