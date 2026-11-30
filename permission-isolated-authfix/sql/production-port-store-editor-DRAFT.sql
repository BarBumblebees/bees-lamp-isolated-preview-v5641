-- UNAPPLIED single-profile/private-store editor; exact event Storage verification retained.
BEGIN;
CREATE FUNCTION private.bees_can_manage_store(p_store_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT private.bees_has_permission('store.manage') AND (private.bees_super_admin_current() OR private.bees_can_operate_store(p_store_id))
 AND EXISTS(SELECT 1 FROM public.stores WHERE id=p_store_id);
$$;
CREATE OR REPLACE FUNCTION public.manage_store_settings(p_store_id uuid,p_visit_points integer,p_active boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE current_active boolean;
BEGIN
 IF p_store_id IS NULL OR p_visit_points IS NULL OR p_visit_points NOT BETWEEN 1 AND 100000 OR p_active IS NULL THEN RAISE EXCEPTION 'invalid store settings' USING ERRCODE='22023'; END IF;
 PERFORM private.bees_require_store_management(p_store_id);
 SELECT active INTO current_active FROM public.stores WHERE id=p_store_id FOR UPDATE;
 IF p_active IS DISTINCT FROM current_active AND private.bees_super_admin_current() IS DISTINCT FROM true THEN RAISE EXCEPTION 'only super admin changes store active state' USING ERRCODE='42501'; END IF;
 UPDATE public.stores SET visit_points=p_visit_points,active=p_active WHERE id=p_store_id;
 RETURN true;
END; $$;
CREATE FUNCTION private.bees_store_editor_patch_valid_v1(p jsonb)
RETURNS boolean LANGUAGE plpgsql IMMUTABLE SET search_path='' AS $$
DECLARE k text; item jsonb;
BEGIN
 IF jsonb_typeof(p) IS DISTINCT FROM 'object' OR length(p::text)>60000 THEN RETURN false; END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p))<>5 OR NOT(p ?& ARRAY['name','visit_points','links','profile','event']) THEN RETURN false; END IF;
 IF jsonb_typeof(p->'name') IS DISTINCT FROM 'string' OR length(btrim(p->>'name')) NOT BETWEEN 1 AND 80 OR p->>'name' ~ '[[:cntrl:]]' THEN RETURN false; END IF;
 IF jsonb_typeof(p->'visit_points') IS DISTINCT FROM 'number' OR p->>'visit_points' !~ '^[1-9][0-9]{0,5}$' THEN RETURN false; END IF;
 IF (p->>'visit_points')::integer>100000 THEN RETURN false; END IF;
 IF jsonb_typeof(p->'links') IS DISTINCT FROM 'array' THEN RETURN false; END IF;
 IF jsonb_array_length(p->'links')>5 THEN RETURN false; END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(p->'links') LOOP
  IF jsonb_typeof(item) IS DISTINCT FROM 'object' THEN RETURN false; END IF;
  IF (SELECT count(*) FROM jsonb_object_keys(item))<>3 OR NOT(item ?& ARRAY['kind','label','url']) THEN RETURN false; END IF;
  IF jsonb_typeof(item->'kind') IS DISTINCT FROM 'string' OR item->>'kind' NOT IN('website','instagram','line','x','tiktok','youtube','reservation','other')
  OR jsonb_typeof(item->'label') IS DISTINCT FROM 'string' OR length(btrim(item->>'label')) NOT BETWEEN 1 AND 24
  OR jsonb_typeof(item->'url') IS DISTINCT FROM 'string' OR length(item->>'url') NOT BETWEEN 9 AND 2048
  OR item->>'url' !~ '^https://[A-Za-z0-9][A-Za-z0-9.-]*(:[0-9]{1,5})?([/?#][^[:space:]]*)?$' THEN RETURN false; END IF;
 END LOOP;
 IF jsonb_typeof(p->'profile') IS DISTINCT FROM 'object' THEN RETURN false; END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p->'profile'))<>6 OR NOT((p->'profile') ?& ARRAY['address','phone','business_hours','closed_days','description','map_enabled']) THEN RETURN false; END IF;
 FOREACH k IN ARRAY ARRAY['address','phone','business_hours','closed_days','description'] LOOP
  IF jsonb_typeof(p->'profile'->k) IS DISTINCT FROM 'string' OR length(p->'profile'->>k)>8000 THEN RETURN false; END IF;
 END LOOP;
 IF jsonb_typeof(p->'profile'->'map_enabled') IS DISTINCT FROM 'boolean' THEN RETURN false; END IF;
 IF jsonb_typeof(p->'event') IS DISTINCT FROM 'object' THEN RETURN false; END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p->'event'))<>8 OR NOT((p->'event') ?& ARRAY['event_name','event_date','event_hours','venue_name','venue_address','event_description','poster_path','published']) THEN RETURN false; END IF;
 FOREACH k IN ARRAY ARRAY['event_name','event_hours','venue_name','venue_address','event_description'] LOOP
  IF jsonb_typeof(p->'event'->k) IS DISTINCT FROM 'string' OR length(p->'event'->>k)>8000 THEN RETURN false; END IF;
 END LOOP;
 IF jsonb_typeof(p->'event'->'published') IS DISTINCT FROM 'boolean'
 OR jsonb_typeof(p->'event'->'event_date') NOT IN('string','null')
 OR jsonb_typeof(p->'event'->'poster_path') NOT IN('string','null') THEN RETURN false; END IF;
 RETURN true;
END;
$$;
CREATE FUNCTION public.bees_store_editor_snapshot_v1(p_store_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF private.bees_can_manage_store(p_store_id) IS DISTINCT FROM true THEN RAISE EXCEPTION 'store outside managed scope' USING ERRCODE='42501'; END IF;
 RETURN (SELECT jsonb_build_object('id',st.id,'name',coalesce(st.name,''),'visit_points',st.visit_points,'active',coalesce(st.active,false),
 'links',(SELECT coalesce(jsonb_agg(jsonb_build_object('kind',l.kind,'label',l.label,'url',l.url) ORDER BY l.sort_order,l.id),'[]'::jsonb) FROM private.store_links l WHERE l.store_id=st.id),
 'profile',jsonb_build_object('address',coalesce(p.address,''),'phone',coalesce(p.phone,''),'business_hours',coalesce(p.business_hours,''),'closed_days',coalesce(p.closed_days,''),'description',coalesce(p.description,''),'map_enabled',coalesce(p.map_enabled,false)),
 'event',jsonb_build_object('event_name',coalesce(e.event_name,''),'event_date',e.event_date,'event_hours',coalesce(e.event_hours,''),'venue_name',coalesce(e.venue_name,''),'venue_address',coalesce(e.venue_address,''),'event_description',coalesce(e.event_description,''),'poster_path',e.poster_path,'published',coalesce(e.published,false)))
 FROM public.stores st LEFT JOIN private.store_profiles p ON p.store_id=st.id LEFT JOIN private.store_upcoming_events e ON e.store_id=st.id WHERE st.id=p_store_id);
END;
$$;
CREATE FUNCTION public.bees_store_editor_list_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor_role text;
BEGIN
 IF private.bees_has_permission('store.manage') IS DISTINCT FROM true THEN RAISE EXCEPTION 'permission denied: store.manage' USING ERRCODE='42501'; END IF;
 SELECT a.role INTO actor_role FROM public.staff_profiles a WHERE a.id=auth.uid() AND a.active IS TRUE AND a.retired_at IS NULL;
 IF actor_role IS NULL OR actor_role NOT IN('super_admin','store_admin','staff') THEN RAISE EXCEPTION 'invalid actor profile' USING ERRCODE='42501'; END IF;
 RETURN jsonb_build_object('actor_role',actor_role,'stores',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',st.id,'name',coalesce(st.name,''),'active',coalesce(st.active,false)) ORDER BY st.name,st.id),'[]'::jsonb) FROM public.stores st WHERE private.bees_can_manage_store(st.id) IS TRUE));
END;
$$;
CREATE FUNCTION public.bees_save_store_editor_v1(p_store_id uuid,p_patch jsonb,p_expected jsonb)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE current_data jsonb;
BEGIN
 IF private.bees_can_manage_store(p_store_id) IS DISTINCT FROM true THEN RAISE EXCEPTION 'store outside managed scope' USING ERRCODE='42501'; END IF;
 IF private.bees_store_editor_patch_valid_v1(p_patch) IS DISTINCT FROM true THEN RAISE EXCEPTION 'invalid store information fields' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 PERFORM 1 FROM public.stores WHERE id=p_store_id FOR UPDATE;
 current_data:=public.bees_store_editor_snapshot_v1(p_store_id);
 IF p_expected IS DISTINCT FROM current_data THEN RAISE EXCEPTION 'store information changed; reload required' USING ERRCODE='PT409'; END IF;
 IF p_patch->'name' IS DISTINCT FROM current_data->'name' OR p_patch->'links' IS DISTINCT FROM current_data->'links' THEN
 PERFORM public.admin_store_update_details_v540(p_store_id,p_patch->>'name',p_patch->'links'); END IF;
 IF p_patch->'profile' IS DISTINCT FROM current_data->'profile' THEN PERFORM public.admin_save_store_profile(p_store_id,p_patch->'profile'); END IF;
 IF p_patch->'event' IS DISTINCT FROM current_data->'event' THEN PERFORM public.admin_save_store_upcoming_event(p_store_id,p_patch->'event'); END IF;
 IF p_patch->'visit_points' IS DISTINCT FROM current_data->'visit_points' THEN PERFORM public.manage_store_settings(p_store_id,(p_patch->>'visit_points')::integer,(current_data->>'active')::boolean); END IF;
 RETURN true;
END;
$$;
CREATE FUNCTION public.bees_set_store_editor_active_v1(p_store_id uuid,p_enabled boolean,p_expected_active boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE current_active boolean;
BEGIN
 IF private.bees_super_admin_current() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;
 IF p_enabled IS NULL OR p_expected_active IS NULL THEN RAISE EXCEPTION 'invalid state' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 SELECT coalesce(active,false) INTO current_active FROM public.stores WHERE id=p_store_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'store missing' USING ERRCODE='22023'; END IF;
 IF private.bees_super_admin_current() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;
 IF current_active IS DISTINCT FROM p_expected_active THEN RAISE EXCEPTION 'store state changed; reload required' USING ERRCODE='PT409'; END IF;
 UPDATE public.stores SET active=p_enabled WHERE id=p_store_id;
 RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION private.bees_can_manage_store(uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.manage_store_settings(uuid,integer,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.manage_store_settings(uuid,integer,boolean) TO authenticated;
REVOKE ALL ON FUNCTION private.bees_store_editor_patch_valid_v1(jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.bees_store_editor_snapshot_v1(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_store_editor_snapshot_v1(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.bees_store_editor_list_v1() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_store_editor_list_v1() TO authenticated;
REVOKE ALL ON FUNCTION public.bees_save_store_editor_v1(uuid,jsonb,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_save_store_editor_v1(uuid,jsonb,jsonb) TO authenticated;
REVOKE ALL ON FUNCTION public.bees_set_store_editor_active_v1(uuid,boolean,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_set_store_editor_active_v1(uuid,boolean,boolean) TO authenticated;
COMMIT;
