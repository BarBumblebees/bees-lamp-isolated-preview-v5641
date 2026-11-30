-- UNAPPLIED. Reset individual rights on role change, disable or retirement; no automatic restoration.
BEGIN;
CREATE FUNCTION private.bees_reset_individual_permissions() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF NEW.role IS DISTINCT FROM OLD.role OR NOT NEW.active OR NEW.retired_at IS NOT NULL OR NEW.default_store_id IS DISTINCT FROM OLD.default_store_id THEN
  DELETE FROM private.bees_staff_permission_overrides WHERE staff_id=NEW.id;
  DELETE FROM private.card_activation_grants WHERE staff_id=NEW.id;
  IF NEW.role='store_admin' THEN INSERT INTO private.card_activation_admin_denials(staff_id) VALUES(NEW.id) ON CONFLICT DO NOTHING; END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE FUNCTION private.bees_reset_encounter_on_access_change() RETURNS trigger LANGUAGE plpgsql SET search_path TO '' AS $$
BEGIN
 IF NEW.role IS DISTINCT FROM OLD.role OR NOT NEW.active OR NEW.retired_at IS NOT NULL OR NEW.default_store_id IS DISTINCT FROM OLD.default_store_id THEN NEW.encounter_points_enabled:=false; END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION private.bees_reset_individual_permissions(),private.bees_reset_encounter_on_access_change() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER bees_reset_individual_permissions AFTER UPDATE OF role,active,retired_at,default_store_id ON public.staff_profiles FOR EACH ROW EXECUTE FUNCTION private.bees_reset_individual_permissions();
CREATE TRIGGER bees_reset_encounter_on_access_change BEFORE UPDATE OF role,active,retired_at,default_store_id ON public.staff_profiles FOR EACH ROW EXECUTE FUNCTION private.bees_reset_encounter_on_access_change();
COMMIT;
