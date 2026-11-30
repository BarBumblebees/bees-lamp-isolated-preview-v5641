-- UNAPPLIED. Poster-only editing is independent of broad store.manage; staff cannot use it.
BEGIN;
CREATE FUNCTION public.bees_poster_store_list_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor_role text;
BEGIN
 IF public.is_shop_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'current staff session required' USING ERRCODE='42501'; END IF;
 SELECT role INTO actor_role FROM public.staff_profiles WHERE id=auth.uid() AND active AND retired_at IS NULL;
 IF actor_role IS NULL OR actor_role NOT IN('super_admin','store_admin') THEN RAISE EXCEPTION 'poster upload is not permitted for staff' USING ERRCODE='42501'; END IF;
 RETURN jsonb_build_object('actor_role',actor_role,'stores',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'active',s.active,'poster_path',e.poster_path) ORDER BY s.name,s.id),'[]'::jsonb)
 FROM public.stores s LEFT JOIN private.store_upcoming_events e ON e.store_id=s.id
 WHERE private.bees_can_upload_store_poster(s.id::text||'/00000000-0000-4000-8000-000000000000.png')));
END; $$;
CREATE FUNCTION public.bees_set_store_poster_v1(p_store_id uuid,p_poster_path text,p_expected_path text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE previous_path text;
BEGIN
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR SHARE;
 PERFORM 1 FROM public.stores WHERE id=p_store_id FOR UPDATE;
 IF NOT FOUND OR private.bees_can_upload_store_poster(p_store_id::text||'/00000000-0000-4000-8000-000000000000.png') IS DISTINCT FROM true THEN RAISE EXCEPTION 'poster outside managed scope' USING ERRCODE='42501'; END IF;
 IF p_poster_path IS NULL OR split_part(p_poster_path,'/',1) IS DISTINCT FROM p_store_id::text OR private.bees_can_upload_store_poster(p_poster_path) IS DISTINCT FROM true THEN RAISE EXCEPTION 'invalid poster path' USING ERRCODE='22023'; END IF;
 SELECT poster_path INTO previous_path FROM private.store_upcoming_events WHERE store_id=p_store_id;
 IF previous_path IS DISTINCT FROM p_expected_path THEN RAISE EXCEPTION 'poster changed; reload' USING ERRCODE='PT409'; END IF;
 IF NOT EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='store-event-posters' AND name=p_poster_path AND archived_at IS NULL AND is_delete_marker IS NOT TRUE) THEN RAISE EXCEPTION 'uploaded poster not found' USING ERRCODE='22023'; END IF;
 INSERT INTO private.store_upcoming_events(store_id,poster_path) VALUES(p_store_id,p_poster_path) ON CONFLICT(store_id) DO UPDATE SET poster_path=excluded.poster_path;
 RETURN true;
END; $$;
REVOKE ALL ON FUNCTION public.bees_poster_store_list_v1(),public.bees_set_store_poster_v1(uuid,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_poster_store_list_v1(),public.bees_set_store_poster_v1(uuid,text,text) TO authenticated;
COMMIT;
