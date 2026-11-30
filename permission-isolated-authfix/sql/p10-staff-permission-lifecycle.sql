-- ISOLATED PROJECT ONLY sjwitcwhjtznextxswbm.
-- Extend the existing two profile triggers; do not mutate existing rows at migration time.
CREATE OR REPLACE FUNCTION bees_p10_business_trial.reset_store_management_grants_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE changed boolean;
BEGIN
 IF TG_OP='DELETE' THEN changed:=true;
 ELSE changed:=OLD.role IS DISTINCT FROM NEW.role
 OR OLD.active IS DISTINCT FROM NEW.active
 OR OLD.retired_at IS DISTINCT FROM NEW.retired_at
 OR OLD.default_store_id IS DISTINCT FROM NEW.default_store_id;
 END IF;
 IF changed THEN
  DELETE FROM bees_p10_business_trial.store_management_grants WHERE staff_id=OLD.id;
  DELETE FROM private.bees_staff_permission_overrides WHERE staff_id=OLD.id;
  DELETE FROM bees_p10_business_trial.card_activation_grants WHERE staff_id=OLD.id;
  DELETE FROM bees_p10_business_trial.directory_point_grants WHERE staff_id=OLD.id;
  -- This UPDATE does not modify trigger columns, so it cannot recurse into this trigger.
  UPDATE bees_p10_business_trial.staff_profiles SET encounter_points_enabled=false
  WHERE id=OLD.id AND encounter_points_enabled IS DISTINCT FROM false;
  -- Existing negative card-activation denials are deliberately retained.
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION bees_p10_business_trial.reset_store_management_grants_v1() FROM PUBLIC,anon,authenticated;
