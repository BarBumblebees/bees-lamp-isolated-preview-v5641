-- UNAPPLIED draft; requires private.bees_store_management_grants.
BEGIN;
CREATE FUNCTION private.bees_revoke_managed_stores_on_staff_change()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
BEGIN
 IF NEW.role IS DISTINCT FROM OLD.role OR NEW.active IS NOT TRUE OR NEW.retired_at IS NOT NULL OR NEW.default_store_id IS DISTINCT FROM OLD.default_store_id THEN
 DELETE FROM private.bees_store_management_grants WHERE staff_id=NEW.id;
 END IF;
 RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.bees_revoke_managed_stores_on_staff_change() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER bees_revoke_managed_stores_on_staff_change
AFTER UPDATE OF role,active,retired_at,default_store_id ON public.staff_profiles
FOR EACH ROW EXECUTE FUNCTION private.bees_revoke_managed_stores_on_staff_change();
CREATE FUNCTION private.bees_revoke_managed_stores_on_store_disable()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
BEGIN
 IF NEW.active IS NOT TRUE THEN
 DELETE FROM private.bees_store_management_grants WHERE store_id=NEW.id;
 END IF;
 RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.bees_revoke_managed_stores_on_store_disable() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER bees_revoke_managed_stores_on_store_disable
AFTER UPDATE OF active ON public.stores
FOR EACH ROW EXECUTE FUNCTION private.bees_revoke_managed_stores_on_store_disable();
COMMIT;
