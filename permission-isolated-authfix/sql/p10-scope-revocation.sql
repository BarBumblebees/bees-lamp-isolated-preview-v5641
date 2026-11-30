-- ISOLATED PROJECT ONLY: sjwitcwhjtznextxswbm. Never apply to production.
-- Existing grants are untouched until a profile security attribute changes.
CREATE OR REPLACE FUNCTION bees_p10_business_trial.reset_store_management_grants_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
 IF TG_OP = 'DELETE' THEN
  DELETE FROM bees_p10_business_trial.store_management_grants WHERE staff_id=OLD.id;
  RETURN OLD;
 END IF;
 IF OLD.role IS DISTINCT FROM NEW.role
    OR OLD.active IS DISTINCT FROM NEW.active
    OR OLD.retired_at IS DISTINCT FROM NEW.retired_at
    OR OLD.default_store_id IS DISTINCT FROM NEW.default_store_id THEN
  DELETE FROM bees_p10_business_trial.store_management_grants WHERE staff_id=OLD.id;
 END IF;
 RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION bees_p10_business_trial.reset_store_management_grants_v1() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER p10_reset_store_management_grants_v1
AFTER UPDATE OF role, active, retired_at, default_store_id OR DELETE
ON bees_p10_business_trial.staff_profiles FOR EACH ROW
EXECUTE FUNCTION bees_p10_business_trial.reset_store_management_grants_v1();
CREATE TRIGGER p10_reset_trial_store_management_grants_v1
AFTER UPDATE OF role, active, retired_at, default_store_id OR DELETE
ON public.staff_profiles FOR EACH ROW
EXECUTE FUNCTION bees_p10_business_trial.reset_store_management_grants_v1();
