-- ISOLATED PROJECT ONLY sjwitcwhjtznextxswbm.
CREATE FUNCTION private.p10_super_admin_current_v1()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT public.is_shop_staff() IS TRUE AND EXISTS(
 SELECT 1 FROM public.staff_profiles a JOIN bees_p10_business_trial.staff_profiles c
 ON c.id=a.id AND c.role=a.role AND c.default_store_id IS NOT DISTINCT FROM a.default_store_id
 WHERE a.id=auth.uid() AND a.role='super_admin' AND a.active IS TRUE AND c.active IS TRUE
 AND a.retired_at IS NULL AND c.retired_at IS NULL);
$$;
REVOKE ALL ON FUNCTION private.p10_super_admin_current_v1() FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION bees_p10_business_trial.admin_save_store_profile(p_store_id uuid, p_profile jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF bees_p10_business_trial.can_manage_store_scope_v1(p_store_id) IS DISTINCT FROM true THEN RAISE EXCEPTION 'store outside managed scope' USING ERRCODE='42501'; END IF;

 -- Serialize profile/permission changes before evaluating authorization.
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.stores WHERE id=p_store_id FOR UPDATE;


 IF private.bees_permission_has_v1('store.manage') IS DISTINCT FROM true THEN RAISE EXCEPTION 'P10 permission denied: store.manage' USING ERRCODE='42501';END IF;
  IF bees_p10_business_trial.can_manage_store_scope_v1(p_store_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION '対象店舗への変更権限がありません' USING ERRCODE = '42501';
  END IF;
  INSERT INTO bees_p10_business_trial.store_profiles (store_id, address, phone, business_hours, closed_days, description, map_enabled)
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

CREATE OR REPLACE FUNCTION bees_p10_business_trial.admin_save_store_upcoming_event(p_store_id uuid, p_event jsonb)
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
 IF bees_p10_business_trial.can_manage_store_scope_v1(p_store_id) IS DISTINCT FROM true THEN RAISE EXCEPTION 'store outside managed scope' USING ERRCODE='42501'; END IF;

 -- Serialize profile/permission changes before evaluating authorization.
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.stores WHERE id=p_store_id FOR UPDATE;


 IF private.bees_permission_has_v1('store.manage') IS DISTINCT FROM true THEN RAISE EXCEPTION 'P10 permission denied: store.manage' USING ERRCODE='42501';END IF;
  IF bees_p10_business_trial.can_manage_store_scope_v1(p_store_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION '対象店舗への変更権限がありません' USING ERRCODE = '42501';
  END IF;
  IF v_published AND (v_date IS NULL OR v_date < (now() AT TIME ZONE 'Asia/Tokyo')::date) THEN
    RAISE EXCEPTION '公開するイベントの開催日を確認してください' USING ERRCODE = '22023';
  END IF;
  IF v_poster IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM bees_p10_business_trial.storage_objects WHERE bucket_id = 'store-event-posters' AND name = v_poster
    AND archived_at IS NULL AND is_delete_marker IS NOT TRUE
  ) THEN
    RAISE EXCEPTION 'ポスター画像を再選択してください' USING ERRCODE = '22023';
  END IF;
  INSERT INTO bees_p10_business_trial.store_upcoming_events (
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

CREATE OR REPLACE FUNCTION bees_p10_business_trial.admin_store_create_v540(p_name text, p_visit_points integer, p_active boolean, p_links jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_name text;v_id uuid;v_instagram text;
BEGIN
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;

 -- Serialize profile/permission changes before evaluating authorization.
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;


 IF private.bees_permission_has_v1('store.manage') IS DISTINCT FROM true THEN RAISE EXCEPTION 'P10 permission denied: store.manage' USING ERRCODE='42501';END IF;
 IF auth.uid() IS NULL OR NOT EXISTS(SELECT 1 FROM bees_p10_business_trial.staff_profiles s
 WHERE s.id=auth.uid() AND s.role='super_admin' AND s.active IS TRUE)
 OR NOT private.is_staff_business_session_current() THEN
 RAISE EXCEPTION '最高管理責任者として当営業日にログインしてください' USING ERRCODE='42501';
 END IF;
 v_name:=pg_catalog.btrim(p_name);
 IF v_name IS NULL OR char_length(v_name) NOT BETWEEN 1 AND 80 OR
 v_name ~ '[[:cntrl:]]' OR p_visit_points IS NULL OR
 p_visit_points NOT BETWEEN 1 AND 100000 OR p_active IS NULL THEN
 RAISE EXCEPTION '店舗名・来店ポイント・状態を確認してください' USING ERRCODE='22023';
 END IF;
 IF EXISTS(SELECT 1 FROM bees_p10_business_trial.stores s WHERE pg_catalog.lower(s.name)=pg_catalog.lower(v_name)) THEN
 RAISE EXCEPTION '同名の店舗が登録されています' USING ERRCODE='23505';
 END IF;
 INSERT INTO bees_p10_business_trial.stores(name,active,visit_points) VALUES(v_name,p_active,p_visit_points) RETURNING id INTO v_id;
 PERFORM bees_p10_business_trial.replace_store_links_v540(v_id,p_links);
 SELECT l.url INTO v_instagram FROM bees_p10_business_trial.store_links l
 WHERE l.store_id=v_id AND l.kind='instagram' ORDER BY l.sort_order LIMIT 1;
 UPDATE bees_p10_business_trial.stores SET instagram_url=v_instagram WHERE id=v_id;
 RETURN v_id;
END;$function$
;

CREATE OR REPLACE FUNCTION bees_p10_business_trial.admin_store_directory_details(p_store_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN

 IF private.bees_permission_has_v1('store.manage') IS DISTINCT FROM true THEN RAISE EXCEPTION 'P10 permission denied: store.manage' USING ERRCODE='42501';END IF;
  IF bees_p10_business_trial.can_manage_store_scope_v1(p_store_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION '対象店舗への照会権限がありません' USING ERRCODE = '42501';
  END IF;
  RETURN (
    SELECT jsonb_build_object('profile', to_jsonb(p) - 'store_id', 'event', to_jsonb(e) - 'store_id')
    FROM bees_p10_business_trial.stores s
    LEFT JOIN bees_p10_business_trial.store_profiles p ON p.store_id = s.id
    LEFT JOIN bees_p10_business_trial.store_upcoming_events e ON e.store_id = s.id
    WHERE s.id = p_store_id
  );
END;
$function$
;

CREATE OR REPLACE FUNCTION bees_p10_business_trial.admin_store_update_details_v540(p_store_id uuid, p_name text, p_links jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_name text;v_instagram text;
BEGIN
 IF bees_p10_business_trial.can_manage_store_scope_v1(p_store_id) IS DISTINCT FROM true THEN RAISE EXCEPTION 'store outside managed scope' USING ERRCODE='42501'; END IF;

 -- Serialize profile/permission changes before evaluating authorization.
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.stores WHERE id=p_store_id FOR UPDATE;


 IF private.bees_permission_has_v1('store.manage') IS DISTINCT FROM true THEN RAISE EXCEPTION 'P10 permission denied: store.manage' USING ERRCODE='42501';END IF;
 IF bees_p10_business_trial.can_manage_store_scope_v1(p_store_id) IS DISTINCT FROM true THEN
 RAISE EXCEPTION '対象店舗への変更権限がありません' USING ERRCODE='42501';
 END IF;
 v_name:=pg_catalog.btrim(p_name);
 IF p_store_id IS NULL OR v_name IS NULL OR char_length(v_name) NOT BETWEEN 1 AND 80 OR
 v_name ~ '[[:cntrl:]]' THEN
 RAISE EXCEPTION '店舗名を確認してください' USING ERRCODE='22023';
 END IF;
 PERFORM 1 FROM bees_p10_business_trial.stores WHERE id=p_store_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION '店舗が見つかりません' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM bees_p10_business_trial.stores WHERE id<>p_store_id AND pg_catalog.lower(name)=pg_catalog.lower(v_name)) THEN
 RAISE EXCEPTION '同名の店舗が登録されています' USING ERRCODE='23505';
 END IF;
 PERFORM bees_p10_business_trial.replace_store_links_v540(p_store_id,p_links);
 SELECT l.url INTO v_instagram FROM bees_p10_business_trial.store_links l
 WHERE l.store_id=p_store_id AND l.kind='instagram' ORDER BY l.sort_order LIMIT 1;
 UPDATE bees_p10_business_trial.stores SET name=v_name,instagram_url=v_instagram WHERE id=p_store_id;
 RETURN true;
END;$function$
;

CREATE OR REPLACE FUNCTION bees_p10_business_trial.admin_update_staff_access(p_staff_id uuid, p_active boolean, p_role text, p_store_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;

 -- Serialize profile/permission changes before evaluating authorization.
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;


 IF private.bees_permission_has_v1('staff.manage') IS DISTINCT FROM true THEN RAISE EXCEPTION 'P10 permission denied: staff.manage' USING ERRCODE='42501';END IF;
 IF EXISTS(SELECT 1 FROM bees_p10_business_trial.staff_profiles WHERE id=p_staff_id AND (role IS DISTINCT FROM p_role OR default_store_id IS DISTINCT FROM p_store_id OR (active IS NOT TRUE AND p_active IS TRUE))) AND private.bees_permission_has_v1('staff.permission.grant') IS DISTINCT FROM true THEN RAISE EXCEPTION 'P10 permission denied: staff.permission.grant' USING ERRCODE='42501';END IF;
 IF auth.uid() IS NULL
    OR NOT EXISTS (
      SELECT 1 FROM bees_p10_business_trial.staff_profiles a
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
    SELECT 1 FROM bees_p10_business_trial.stores WHERE id=p_store_id AND active IS TRUE
 ) THEN
    RAISE EXCEPTION '担当店舗が無効です' USING ERRCODE='22023';
 END IF;
 UPDATE bees_p10_business_trial.staff_profiles sp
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

CREATE OR REPLACE FUNCTION bees_p10_business_trial.admin_update_staff_access_v2(p_staff_id uuid, p_active boolean, p_role text, p_store_id uuid, p_directory_points_allowed boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;

 -- Serialize profile/permission changes before evaluating authorization.
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;


 IF private.bees_permission_has_v1('staff.manage') IS DISTINCT FROM true THEN RAISE EXCEPTION 'P10 permission denied: staff.manage' USING ERRCODE='42501';END IF;
 IF private.bees_permission_has_v1('staff.permission.grant') IS DISTINCT FROM true THEN RAISE EXCEPTION 'P10 permission denied: staff.permission.grant' USING ERRCODE='42501';END IF;
  -- Reuse the existing top-level role, current session and target validation.
  PERFORM bees_p10_business_trial.admin_update_staff_access(p_staff_id, p_active, p_role, p_store_id);
  IF p_directory_points_allowed IS TRUE THEN
    IF p_active IS NOT TRUE OR p_role <> 'store_admin' OR p_store_id IS NULL THEN
      RAISE EXCEPTION '担当店舗のある有効な店舗管理者に許可できます' USING ERRCODE = '22023';
    END IF;
    INSERT INTO bees_p10_business_trial.directory_point_grants(staff_id, store_id)
    VALUES (p_staff_id, p_store_id)
    ON CONFLICT (staff_id) DO UPDATE SET store_id = EXCLUDED.store_id;
  ELSE
    DELETE FROM bees_p10_business_trial.directory_point_grants WHERE staff_id = p_staff_id;
  END IF;
  RETURN true;
END;
$function$
;

CREATE OR REPLACE FUNCTION bees_p10_business_trial.manage_store_settings(p_store_id uuid, p_visit_points integer, p_active boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_role text;
  v_store_id uuid;
BEGIN
 IF bees_p10_business_trial.can_manage_store_scope_v1(p_store_id) IS DISTINCT FROM true THEN RAISE EXCEPTION 'store outside managed scope' USING ERRCODE='42501'; END IF;

 -- Serialize profile/permission changes before evaluating authorization.
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.stores WHERE id=p_store_id FOR UPDATE;


 IF private.bees_permission_has_v1('store.manage') IS DISTINCT FROM true THEN RAISE EXCEPTION 'P10 permission denied: store.manage' USING ERRCODE='42501';END IF;
  SELECT s.role,s.default_store_id INTO v_role,v_store_id
  FROM bees_p10_business_trial.staff_profiles s
  WHERE s.id=auth.uid() AND s.active IS TRUE;
  IF v_role IS NULL OR v_role NOT IN ('super_admin','store_admin','staff')
     OR NOT private.is_staff_business_session_current() THEN
    RAISE EXCEPTION '管理者として当営業日にログインしてください' USING ERRCODE='42501';
  END IF;
  IF p_store_id IS NULL OR p_visit_points IS NULL OR
     p_visit_points NOT BETWEEN 1 AND 100000 OR p_active IS NULL THEN
    RAISE EXCEPTION '店舗と1〜100000の来店ポイント数、公開状態を指定してください' USING ERRCODE='22023';
  END IF;
  UPDATE bees_p10_business_trial.stores st
    SET visit_points=p_visit_points,
        active=CASE WHEN v_role='super_admin' THEN p_active ELSE st.active END
  WHERE st.id=p_store_id AND bees_p10_business_trial.can_manage_store_scope_v1(p_store_id) IS TRUE
    AND (v_role='super_admin' OR
         (st.active IS TRUE AND p_active IS TRUE));
  IF NOT FOUND THEN
    RAISE EXCEPTION '対象店舗への変更権限がありません' USING ERRCODE='42501';
  END IF;
  RETURN true;
END;
$function$
;

CREATE OR REPLACE FUNCTION bees_p10_business_trial.retire_staff_v1(p_staff_id uuid, p_confirm boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;

 -- Serialize profile/permission changes before evaluating authorization.
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_p10_business_trial.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;


 IF private.bees_permission_has_v1('staff.manage') IS DISTINCT FROM true THEN RAISE EXCEPTION 'P10 permission denied: staff.manage' USING ERRCODE='42501';END IF;
  IF public.is_shop_staff() IS DISTINCT FROM true OR NOT EXISTS (
    SELECT 1 FROM bees_p10_business_trial.staff_profiles actor
    WHERE actor.id = auth.uid() AND actor.role = 'super_admin' AND actor.active IS TRUE
  ) THEN
    RAISE EXCEPTION '最高管理責任者として当営業日にログインしてください' USING ERRCODE = '42501';
  END IF;
  IF p_confirm IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'スタッフ登録の削除を確認してください' USING ERRCODE = '22023';
  END IF;
  IF p_staff_id IS NULL OR p_staff_id = auth.uid() THEN
    RAISE EXCEPTION '削除できないスタッフです' USING ERRCODE = '22023';
  END IF;

  -- Retain the profile row because historical point and checkout records reference it.
  UPDATE bees_p10_business_trial.staff_profiles
  SET retired_at = COALESCE(retired_at, now()), active = false, encounter_points_enabled = false
  WHERE id = p_staff_id AND role IN ('staff', 'store_admin');
  IF NOT FOUND THEN
    RAISE EXCEPTION '対象スタッフが見つからないか、削除できない役職です' USING ERRCODE = '22023';
  END IF;
  DELETE FROM bees_p10_business_trial.card_activation_grants WHERE staff_id = p_staff_id;
  RETURN true;
END;
$function$
;
