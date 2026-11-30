-- UNAPPLIED rollback for newly introduced staff editor functions only.
BEGIN;
DROP FUNCTION public.bees_save_staff_access_editor_v1(uuid,text,uuid,boolean,jsonb);
DROP FUNCTION public.bees_staff_access_editor_list_v1();
DROP FUNCTION private.bees_staff_security_snapshot_v1(uuid);
DROP FUNCTION public.bees_update_staff_information_v1(uuid,jsonb,jsonb);
DROP FUNCTION public.bees_staff_information_list_v1();
DROP FUNCTION public.bees_managed_store_list(uuid);
DROP FUNCTION public.bees_permission_list_v1(uuid);
DROP FUNCTION public.bees_permission_staff_list_v1();
DROP FUNCTION public.bees_permission_self_v1();
DROP FUNCTION public.bees_permission_effective_v1();
DROP FUNCTION private.bees_can_view_staff_permissions(uuid);
DROP FUNCTION private.bees_can_manage_staff_information(uuid);
DROP FUNCTION private.bees_super_admin_current();
COMMIT;
