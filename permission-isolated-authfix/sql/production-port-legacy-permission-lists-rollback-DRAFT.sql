BEGIN;
CREATE OR REPLACE FUNCTION private.list_staff_work_permissions_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_scope_store uuid := private.staff_work_permission_scope();
BEGIN
  RETURN (
    SELECT coalesce(jsonb_agg(jsonb_build_object(
      'id', sp.id,
      'display_name', sp.display_name,
      'role', sp.role,
      'active', sp.active,
      'default_store_id', sp.default_store_id,
      'default_store_name', s.name,
      'directory_points_allowed', sp.role = 'store_admin' AND sp.active IS TRUE AND d.staff_id IS NOT NULL,
      'card_registration_changeable', sp.active IS TRUE AND (sp.role = 'super_admin' OR s.active IS TRUE),
      'card_registration_allowed', sp.active IS TRUE AND (sp.role = 'super_admin' OR s.active IS TRUE)
        AND private.card_activation_is_allowed(sp.id, sp.role, sp.default_store_id),
      'encounter_points_enabled', sp.encounter_points_enabled IS TRUE
    ) ORDER BY sp.display_name, sp.id), '[]'::jsonb)
    FROM public.staff_profiles sp
    LEFT JOIN public.stores s ON s.id = sp.default_store_id
    LEFT JOIN private.directory_point_grants d ON d.staff_id = sp.id AND d.store_id = sp.default_store_id
    WHERE sp.retired_at IS NULL
      AND (v_scope_store IS NULL OR (sp.role = 'staff' AND sp.default_store_id = v_scope_store))
  );
END;
$function$
;
CREATE OR REPLACE FUNCTION private.staff_for_card_activation_management()
 RETURNS SETOF staff_profiles
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT sp.* FROM public.staff_profiles sp
  JOIN public.staff_profiles actor ON actor.id = auth.uid()
  JOIN public.stores s ON s.id = sp.default_store_id
  WHERE public.is_shop_staff() AND sp.active AND sp.role = 'staff' AND s.active
    AND (actor.role = 'super_admin' OR (actor.role = 'store_admin' AND actor.default_store_id = s.id));
$function$
;
COMMIT;
