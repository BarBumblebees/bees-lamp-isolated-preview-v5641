-- UNAPPLIED legacy permission-list compatibility with explicit multi-store delegation.
BEGIN;
CREATE OR REPLACE FUNCTION private.staff_for_card_activation_management()
RETURNS SETOF public.staff_profiles LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT sp.* FROM public.staff_profiles sp JOIN public.stores s ON s.id=sp.default_store_id AND s.active
 WHERE sp.role='staff' AND sp.active AND sp.retired_at IS NULL AND private.bees_can_view_staff_permissions(sp.id);
$$;
CREATE OR REPLACE FUNCTION private.list_staff_work_permissions_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF private.bees_super_admin_current() IS DISTINCT FROM true AND private.bees_has_permission('staff.permission.grant') IS DISTINCT FROM true THEN RAISE EXCEPTION 'delegation required' USING ERRCODE='42501'; END IF;
 RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object(
 'id',sp.id,'display_name',sp.display_name,'role',sp.role,'active',sp.active,'default_store_id',sp.default_store_id,'default_store_name',s.name,
 'directory_points_allowed',sp.role='store_admin' AND sp.active AND d.staff_id IS NOT NULL,
 'card_registration_changeable',private.bees_can_delegate(sp.id,'card.issue'),
 'card_registration_allowed',EXISTS(SELECT 1 FROM private.bees_staff_permission_overrides o WHERE o.staff_id=sp.id AND o.permission='card.issue' AND o.enabled),
 'encounter_points_enabled',sp.encounter_points_enabled) ORDER BY sp.display_name,sp.id),'[]'::jsonb)
 FROM public.staff_profiles sp LEFT JOIN public.stores s ON s.id=sp.default_store_id
 LEFT JOIN private.directory_point_grants d ON d.staff_id=sp.id AND d.store_id=sp.default_store_id
 WHERE private.bees_can_view_staff_permissions(sp.id));
END; $$;
COMMIT;
