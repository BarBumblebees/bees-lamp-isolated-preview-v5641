-- UNAPPLIED. Requires unified permission setter.
BEGIN;
CREATE OR REPLACE FUNCTION public.set_staff_encounter_permission(p_staff_id uuid,p_enabled boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 RETURN public.bees_set_permission(p_staff_id,'point.encounter.award',p_enabled);
END;
$$;
COMMIT;
