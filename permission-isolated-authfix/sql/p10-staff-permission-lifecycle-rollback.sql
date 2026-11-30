-- ISOLATED PROJECT ONLY. Restores earlier scope-only invalidation; revoked grants are not restored.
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
