-- UNAPPLIED. Requires individual-permission RPC draft. Existing public wrapper unchanged.
BEGIN;
CREATE OR REPLACE FUNCTION private.set_staff_work_permission_v1(p_staff_id uuid,p_permission text,p_enabled boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 RETURN private.bees_set_legacy_permission(p_staff_id,p_permission,p_enabled);
END;
$$;
COMMIT;
