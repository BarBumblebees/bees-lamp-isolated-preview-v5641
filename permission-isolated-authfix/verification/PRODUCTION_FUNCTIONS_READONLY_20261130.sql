-- READ-ONLY CAPTURE 2026-11-30. Source project cuoruflxfyubjpboqprb.
-- Review/rollback reference only. NOT a deployment script; never execute automatically.
-- Function definitions only: ACLs, ownership, dependencies and data are not captured here.

CREATE OR REPLACE FUNCTION private.is_staff_business_session_current()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM auth.sessions AS s
    WHERE s.id = NULLIF(auth.jwt() ->> 'session_id', '')::uuid
      AND s.user_id = auth.uid()
      AND s.created_at >= (
        (((now() AT TIME ZONE 'Asia/Tokyo') - INTERVAL '8 hours')::date
         + INTERVAL '8 hours')
        AT TIME ZONE 'Asia/Tokyo'
      )
  );
$function$
;

CREATE OR REPLACE FUNCTION private.set_staff_work_permission_v1(p_staff_id uuid, p_permission text, p_enabled boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_scope_store uuid;
  v_target public.staff_profiles%ROWTYPE;
BEGIN
  IF p_staff_id IS NULL OR p_enabled IS NULL OR p_permission IS NULL
    OR p_permission NOT IN ('card_registration', 'encounter_points') THEN
    RAISE EXCEPTION 'スタッフと権限の値を指定してください' USING ERRCODE = '22023';
  END IF;

  -- Check the actor before locking rows, then recheck after the lock in case of concurrent changes.
  v_scope_store := private.staff_work_permission_scope();
  PERFORM 1 FROM public.staff_profiles sp
  WHERE sp.id IN (auth.uid(), p_staff_id)
  ORDER BY sp.id
  FOR NO KEY UPDATE OF sp;
  v_scope_store := private.staff_work_permission_scope();

  SELECT * INTO v_target
  FROM public.staff_profiles sp
  WHERE sp.id = p_staff_id AND sp.active IS TRUE AND sp.retired_at IS NULL
    AND (v_scope_store IS NULL OR (sp.role = 'staff' AND sp.default_store_id = v_scope_store));
  IF NOT FOUND THEN
    RAISE EXCEPTION 'このスタッフの権限は変更できません' USING ERRCODE = '42501';
  END IF;

  IF v_scope_store IS NOT NULL OR (p_permission = 'card_registration' AND v_target.role <> 'super_admin') THEN
    PERFORM 1 FROM public.stores s
    WHERE s.id = v_target.default_store_id AND s.active IS TRUE
    FOR SHARE OF s;
    IF NOT FOUND THEN
      RAISE EXCEPTION '有効な担当店舗を確認してください' USING ERRCODE = '42501';
    END IF;
  END IF;

  IF p_permission = 'encounter_points' THEN
    UPDATE public.staff_profiles
    SET encounter_points_enabled = p_enabled
    WHERE id = v_target.id;
  ELSIF v_target.role = 'staff' THEN
    RETURN public.set_card_activation_permission_v3(v_target.id, v_target.default_store_id, p_enabled);
  ELSIF p_enabled THEN
    DELETE FROM private.card_activation_admin_denials WHERE staff_id = v_target.id;
  ELSE
    INSERT INTO private.card_activation_admin_denials(staff_id)
    VALUES (v_target.id) ON CONFLICT (staff_id) DO NOTHING;
  END IF;
  RETURN true;
END;
$function$
;

CREATE OR REPLACE FUNCTION private.staff_work_permission_scope()
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE
  v_role text;
  v_store_id uuid;
BEGIN
  IF public.is_shop_staff() IS DISTINCT FROM true THEN
    RAISE EXCEPTION '管理者として当営業日にログインしてください' USING ERRCODE = '42501';
  END IF;

  SELECT sp.role, sp.default_store_id INTO v_role, v_store_id
  FROM public.staff_profiles sp
  WHERE sp.id = auth.uid() AND sp.active IS TRUE AND sp.retired_at IS NULL;

  IF v_role = 'super_admin' THEN
    RETURN NULL;
  END IF;
  IF v_role = 'store_admin' AND EXISTS (
    SELECT 1 FROM public.stores s WHERE s.id = v_store_id AND s.active IS TRUE
  ) THEN
    RETURN v_store_id;
  END IF;
  RAISE EXCEPTION 'スタッフの許可を管理する権限がありません' USING ERRCODE = '42501';
END;
$function$
;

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

CREATE OR REPLACE FUNCTION public.admin_update_staff_access(p_staff_id uuid, p_active boolean, p_role text, p_store_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF auth.uid() IS NULL
    OR NOT EXISTS (
      SELECT 1 FROM public.staff_profiles a
      WHERE a.id=auth.uid() AND a.role='super_admin' AND a.active IS TRUE
    )
    OR NOT private.is_staff_business_session_current()
 THEN
   RAISE EXCEPTION '最高管理責任者として当営業日にログインしてください'
     USING ERRCODE='42501';
 END IF;
 IF p_staff_id IS NULL
    OR p_staff_id = auth.uid()
    OR p_active IS NULL
    OR p_role IS NULL
    OR p_role NOT IN ('staff','store_admin')
 THEN
   RAISE EXCEPTION '変更できないスタッフ情報です' USING ERRCODE='22023';
 END IF;
 IF p_store_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.stores WHERE id=p_store_id AND active IS TRUE
 ) THEN
    RAISE EXCEPTION '担当店舗が無効です' USING ERRCODE='22023';
 END IF;
 UPDATE public.staff_profiles sp
    SET active=p_active,
        role=p_role,
        default_store_id=p_store_id,
        encounter_points_enabled = CASE WHEN p_active THEN sp.encounter_points_enabled ELSE false END
 WHERE sp.id=p_staff_id
   AND sp.role IN ('staff','store_admin')
   AND sp.retired_at IS NULL;
 IF NOT FOUND THEN
    RAISE EXCEPTION '対象スタッフが見つからないか、変更できない役職です'
      USING ERRCODE='22023';
 END IF;
 RETURN true;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.admin_update_staff_access_v2(p_staff_id uuid, p_active boolean, p_role text, p_store_id uuid, p_directory_points_allowed boolean)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
BEGIN ATOMIC
 SELECT private.admin_update_staff_access_v2(p_staff_id, p_active, p_role, p_store_id, p_directory_points_allowed) AS admin_update_staff_access_v2;
END
;

CREATE OR REPLACE FUNCTION public.retire_staff_v1(p_staff_id uuid, p_confirm boolean)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
BEGIN ATOMIC
 SELECT private.retire_staff_v1(p_staff_id, p_confirm) AS retire_staff_v1;
END
;
