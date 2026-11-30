-- UNAPPLIED targeted rollback; existing functions only. Preserve existing ACL by CREATE OR REPLACE. Requires original dependencies.
BEGIN;
CREATE OR REPLACE FUNCTION public.admin_save_store_profile(p_store_id uuid, p_profile jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF NOT public.can_manage_store_directory() THEN
    RAISE EXCEPTION '最高管理責任者として当営業日にログインしてください' USING ERRCODE = '42501';
  END IF;
  INSERT INTO private.store_profiles (store_id, address, phone, business_hours, closed_days, description, map_enabled)
  VALUES (p_store_id, coalesce(btrim(p_profile->>'address'), ''), coalesce(btrim(p_profile->>'phone'), ''),
    coalesce(btrim(p_profile->>'business_hours'), ''), coalesce(btrim(p_profile->>'closed_days'), ''),
    coalesce(btrim(p_profile->>'description'), ''), coalesce((p_profile->>'map_enabled')::boolean, false))
  ON CONFLICT (store_id) DO UPDATE SET address = excluded.address, phone = excluded.phone,
    business_hours = excluded.business_hours, closed_days = excluded.closed_days,
    description = excluded.description, map_enabled = excluded.map_enabled;
  RETURN true;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.admin_save_store_upcoming_event(p_store_id uuid, p_event jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_date date := nullif(p_event->>'event_date', '')::date;
  v_published boolean := coalesce((p_event->>'published')::boolean, false);
  v_poster text := nullif(p_event->>'poster_path', '');
BEGIN
  IF NOT public.can_manage_store_directory() THEN
    RAISE EXCEPTION '最高管理責任者として当営業日にログインしてください' USING ERRCODE = '42501';
  END IF;
  IF v_published AND (v_date IS NULL OR v_date < (now() AT TIME ZONE 'Asia/Tokyo')::date) THEN
    RAISE EXCEPTION '公開するイベントの開催日を確認してください' USING ERRCODE = '22023';
  END IF;
  IF v_poster IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM storage.objects WHERE bucket_id = 'store-event-posters' AND name = v_poster
    AND archived_at IS NULL AND is_delete_marker IS NOT TRUE
  ) THEN
    RAISE EXCEPTION 'ポスター画像を再選択してください' USING ERRCODE = '22023';
  END IF;
  INSERT INTO private.store_upcoming_events (
    store_id, event_name, event_date, event_hours, venue_name, venue_address, event_description, poster_path, published
  ) VALUES (
    p_store_id, coalesce(btrim(p_event->>'event_name'), ''), v_date, coalesce(btrim(p_event->>'event_hours'), ''),
    coalesce(btrim(p_event->>'venue_name'), ''), coalesce(btrim(p_event->>'venue_address'), ''),
    coalesce(btrim(p_event->>'event_description'), ''), v_poster, v_published
  )
  ON CONFLICT (store_id) DO UPDATE SET event_name = excluded.event_name, event_date = excluded.event_date,
    event_hours = excluded.event_hours, venue_name = excluded.venue_name, venue_address = excluded.venue_address,
    event_description = excluded.event_description, poster_path = excluded.poster_path, published = excluded.published;
  RETURN true;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.admin_store_update_details_v540(p_store_id uuid, p_name text, p_links jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_name text;v_instagram text;
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM public.staff_profiles s
 WHERE s.id=auth.uid() AND s.role='super_admin' AND s.active IS TRUE)
 OR NOT private.is_staff_business_session_current() THEN
 RAISE EXCEPTION '最高管理責任者として当営業日にログインしてください' USING ERRCODE='42501';
 END IF;
 v_name:=pg_catalog.btrim(p_name);
 IF p_store_id IS NULL OR v_name IS NULL OR char_length(v_name) NOT BETWEEN 1 AND 80 OR
 v_name ~ '[[:cntrl:]]' THEN
 RAISE EXCEPTION '店舗名を確認してください' USING ERRCODE='22023';
 END IF;
 PERFORM 1 FROM public.stores WHERE id=p_store_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION '店舗が見つかりません' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM public.stores WHERE id<>p_store_id AND pg_catalog.lower(name)=pg_catalog.lower(v_name)) THEN
 RAISE EXCEPTION '同名の店舗が登録されています' USING ERRCODE='23505';
 END IF;
 PERFORM private.replace_store_links_v540(p_store_id,p_links);
 SELECT l.url INTO v_instagram FROM private.store_links l
 WHERE l.store_id=p_store_id AND l.kind='instagram' ORDER BY l.sort_order LIMIT 1;
 UPDATE public.stores SET name=v_name,instagram_url=v_instagram WHERE id=p_store_id;
 RETURN true;
END;$function$
;
COMMIT;
