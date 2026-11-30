-- ISOLATED ONLY. Production staff/store bodies; no dual-profile dependencies.
BEGIN;
CREATE TABLE bees_port_trial_1130.staff_onboarding (staff_id uuid NOT NULL,approved_at timestamp with time zone,approved_by uuid,delivery_email text,mail_attempt_id uuid,mail_review_at timestamp with time zone,mail_started_at timestamp with time zone,mail_sent_at timestamp with time zone,mail_provider_id text,PRIMARY KEY(staff_id),FOREIGN KEY(staff_id) REFERENCES bees_port_trial_1130.staff_profiles(id) ON DELETE CASCADE);
ALTER TABLE bees_port_trial_1130.staff_onboarding ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON bees_port_trial_1130.staff_onboarding FROM PUBLIC,anon,authenticated;
ALTER TABLE bees_port_trial_1130.staff_profiles DISABLE TRIGGER revoke_staff_grants;
ALTER TABLE bees_port_trial_1130.stores DISABLE TRIGGER revoke_store_grants;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.check_staff_onboarding_activation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF NEW.active IS TRUE AND EXISTS (
    SELECT 1 FROM bees_port_trial_1130.staff_onboarding o
    WHERE o.staff_id = NEW.id AND o.approved_at IS NULL
  ) THEN
    RAISE EXCEPTION '登録済みスタッフの「承認して案内メールを送る」から承認してください'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.reset_directory_point_grant()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF NEW.active IS NOT TRUE OR NEW.retired_at IS NOT NULL OR
     NEW.role IS DISTINCT FROM OLD.role OR
     NEW.default_store_id IS DISTINCT FROM OLD.default_store_id THEN
    DELETE FROM bees_port_trial_1130.directory_point_grants WHERE staff_id = NEW.id;
  END IF;
  RETURN NEW;
END;
$function$
;
CREATE TRIGGER check_staff_onboarding_activation BEFORE UPDATE OF active ON bees_port_trial_1130.staff_profiles FOR EACH ROW EXECUTE FUNCTION bees_port_trial_1130.check_staff_onboarding_activation();
CREATE TRIGGER reset_directory_point_grant AFTER UPDATE OF active,retired_at,role,default_store_id ON bees_port_trial_1130.staff_profiles FOR EACH ROW EXECUTE FUNCTION bees_port_trial_1130.reset_directory_point_grant();
CREATE OR REPLACE FUNCTION bees_port_trial_1130.admin_update_staff_access_v2(p_staff_id uuid, p_active boolean, p_role text, p_store_id uuid, p_directory_points_allowed boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  -- Reuse the existing top-level role, current session and target validation.
  PERFORM bees_port_trial_1130.api_admin_update_staff_access(p_staff_id, p_active, p_role, p_store_id);
  IF p_directory_points_allowed IS TRUE THEN
    IF p_active IS NOT TRUE OR p_role <> 'store_admin' OR p_store_id IS NULL THEN
      RAISE EXCEPTION '担当店舗のある有効な店舗管理者に許可できます' USING ERRCODE = '22023';
    END IF;
    INSERT INTO bees_port_trial_1130.directory_point_grants(staff_id, store_id)
    VALUES (p_staff_id, p_store_id)
    ON CONFLICT (staff_id) DO UPDATE SET store_id = EXCLUDED.store_id;
  ELSE
    DELETE FROM bees_port_trial_1130.directory_point_grants WHERE staff_id = p_staff_id;
  END IF;
  RETURN true;
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.replace_store_links_v540(p_store_id uuid, p_links jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE v_entry jsonb; v_label text; v_url text;v_kind text;v_i integer:=0;
BEGIN
 IF p_links IS NULL OR pg_catalog.jsonb_typeof(p_links)<>'array' OR pg_catalog.jsonb_array_length(p_links)>5 THEN
   RAISE EXCEPTION 'リンクは0〜5件の配列で指定してください' USING ERRCODE='22023';
 END IF;
 FOR v_entry IN SELECT value FROM pg_catalog.jsonb_array_elements(p_links) LOOP
   v_i:=v_i+1;
   IF pg_catalog.jsonb_typeof(v_entry)<>'object' THEN
    RAISE EXCEPTION 'リンク情報を確認してください' USING ERRCODE='22023';
   END IF;
   v_label:=pg_catalog.btrim(v_entry->>'label');
   v_url:=v_entry->>'url';
   v_kind:=v_entry->>'kind';
   IF v_label IS NULL OR char_length(v_label) NOT BETWEEN 1 AND 24
      OR v_url IS NULL OR char_length(v_url) NOT BETWEEN 9 AND 2048
      OR v_url !~ '^https://[A-Za-z0-9][A-Za-z0-9.-]*(:[0-9]{1,5})?([/?#][^[:space:]]*)?$'
      OR v_kind IS NULL OR v_kind NOT IN ('website','instagram','line','x','tiktok','youtube','reservation','other') THEN
     RAISE EXCEPTION 'リンクの名前・種類・https URLを確認してください' USING ERRCODE='22023';
   END IF;
 END LOOP;
 DELETE FROM bees_port_trial_1130.store_links WHERE store_id=p_store_id;
 INSERT INTO bees_port_trial_1130.store_links(store_id,sort_order,kind,label,url)
 SELECT p_store_id,ordinality::integer,value->>'kind',pg_catalog.btrim(value->>'label'),value->>'url'
 FROM pg_catalog.jsonb_array_elements(p_links) WITH ORDINALITY;
END;$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.retire_staff_v1(p_staff_id uuid, p_confirm boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF bees_port_trial_1130.is_current_staff() IS DISTINCT FROM true OR NOT EXISTS (
    SELECT 1 FROM bees_port_trial_1130.staff_profiles actor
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
  UPDATE bees_port_trial_1130.staff_profiles
  SET retired_at = COALESCE(retired_at, now()), active = false, encounter_points_enabled = false
  WHERE id = p_staff_id AND role IN ('staff', 'store_admin');
  IF NOT FOUND THEN
    RAISE EXCEPTION '対象スタッフが見つからないか、削除できない役職です' USING ERRCODE = '22023';
  END IF;
  DELETE FROM bees_port_trial_1130.card_activation_grants WHERE staff_id = p_staff_id;
  RETURN true;
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_admin_staff_directory()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_items jsonb;
BEGIN
 IF auth.uid() IS NULL
    OR NOT EXISTS (
      SELECT 1 FROM bees_port_trial_1130.staff_profiles a
      WHERE a.id = auth.uid() AND a.role = 'super_admin' AND a.active IS TRUE
    )
    OR NOT private.is_staff_business_session_current()
 THEN
    RAISE EXCEPTION '最高管理責任者として当営業日にログインしてください'
       USING ERRCODE='42501';
 END IF;
 SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'id',s.id,
      'display_name',s.display_name,
      'role',s.role,
      'active',s.active,
      'default_store_id',s.default_store_id,
      'default_store_name',st.name,
      'directory_points_allowed', s.active IS TRUE AND s.role = 'store_admin' AND g.staff_id IS NOT NULL,
      'encounter_points_enabled',s.encounter_points_enabled,
      'encounter_public_name',COALESCE(s.encounter_public_name,s.display_name)
    ) ORDER BY s.display_name,s.id
 ), '[]'::jsonb) INTO v_items
 FROM bees_port_trial_1130.staff_profiles s
 LEFT JOIN bees_port_trial_1130.stores st ON st.id=s.default_store_id
 LEFT JOIN bees_port_trial_1130.directory_point_grants g ON g.staff_id = s.id AND g.store_id = s.default_store_id
 WHERE s.retired_at IS NULL;
 RETURN v_items;
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_admin_update_staff_access(p_staff_id uuid, p_active boolean, p_role text, p_store_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF auth.uid() IS NULL
    OR NOT EXISTS (
      SELECT 1 FROM bees_port_trial_1130.staff_profiles a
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
    SELECT 1 FROM bees_port_trial_1130.stores WHERE id=p_store_id AND active IS TRUE
 ) THEN
    RAISE EXCEPTION '担当店舗が無効です' USING ERRCODE='22023';
 END IF;
 UPDATE bees_port_trial_1130.staff_profiles sp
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
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_admin_update_staff_access_v2(p_staff_id uuid, p_active boolean, p_role text, p_store_id uuid, p_directory_points_allowed boolean)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
BEGIN ATOMIC
 SELECT bees_port_trial_1130.admin_update_staff_access_v2(p_staff_id, p_active, p_role, p_store_id, p_directory_points_allowed) AS admin_update_staff_access_v2;
END
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_manage_store_settings(p_store_id uuid, p_visit_points integer, p_active boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_role text;
  v_store_id uuid;
BEGIN
  SELECT s.role,s.default_store_id INTO v_role,v_store_id
  FROM bees_port_trial_1130.staff_profiles s
  WHERE s.id=auth.uid() AND s.active IS TRUE;
  IF v_role IS NULL OR v_role NOT IN ('super_admin','store_admin')
     OR NOT private.is_staff_business_session_current() THEN
    RAISE EXCEPTION '管理者として当営業日にログインしてください' USING ERRCODE='42501';
  END IF;
  IF p_store_id IS NULL OR p_visit_points IS NULL OR
     p_visit_points NOT BETWEEN 1 AND 100000 OR p_active IS NULL THEN
    RAISE EXCEPTION '店舗と1〜100000の来店ポイント数、公開状態を指定してください' USING ERRCODE='22023';
  END IF;
  UPDATE bees_port_trial_1130.stores st
    SET visit_points=p_visit_points,
        active=CASE WHEN v_role='super_admin' THEN p_active ELSE st.active END
  WHERE st.id=p_store_id
    AND (v_role='super_admin' OR
         (st.id=v_store_id AND st.active IS TRUE AND p_active IS TRUE));
  IF NOT FOUND THEN
    RAISE EXCEPTION '対象店舗への変更権限がありません' USING ERRCODE='42501';
  END IF;
  RETURN true;
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_retire_staff_v1(p_staff_id uuid, p_confirm boolean)
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
BEGIN ATOMIC
 SELECT bees_port_trial_1130.retire_staff_v1(p_staff_id, p_confirm) AS retire_staff_v1;
END
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.list_staff_work_permissions_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_scope_store uuid := bees_port_trial_1130.staff_work_permission_scope();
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
        AND bees_port_trial_1130.card_activation_is_allowed(sp.id, sp.role, sp.default_store_id),
      'encounter_points_enabled', sp.encounter_points_enabled IS TRUE
    ) ORDER BY sp.display_name, sp.id), '[]'::jsonb)
    FROM bees_port_trial_1130.staff_profiles sp
    LEFT JOIN bees_port_trial_1130.stores s ON s.id = sp.default_store_id
    LEFT JOIN bees_port_trial_1130.directory_point_grants d ON d.staff_id = sp.id AND d.store_id = sp.default_store_id
    WHERE sp.retired_at IS NULL
      AND (v_scope_store IS NULL OR (sp.role = 'staff' AND sp.default_store_id = v_scope_store))
  );
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.registered_card_qr_v1(p_card_id uuid, p_card_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_scope uuid := bees_port_trial_1130.registered_card_store_scope();
  v_hash bytea;
  v_saved text;
BEGIN
  SELECT c.token_hash INTO v_hash FROM bees_port_trial_1130.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id IS NOT NULL AND c.revoked_at IS NULL
    AND c.replaced_by IS NULL AND (v_scope IS NULL OR c.issued_store_id = v_scope)
  FOR SHARE OF c;
  IF NOT FOUND THEN
    RAISE EXCEPTION '表示できる有効なカードが見つかりません' USING ERRCODE = '42501';
  END IF;

  IF p_card_token IS NOT NULL THEN
    PERFORM bees_port_trial_1130.store_card_qr_token_v1(p_card_id, p_card_token);
    RETURN jsonb_build_object('status', 'ready', 'card_token', p_card_token);
  END IF;

  SELECT extensions.pgp_sym_decrypt(q.ciphertext, bees_port_trial_1130.card_qr_key_v1()) INTO v_saved
  FROM bees_port_trial_1130.card_qr_tokens_v1 q WHERE q.card_id = p_card_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'needs_url');
  END IF;
  IF v_saved IS NULL OR v_saved !~ '^[A-Za-z0-9_-]{43}$'
     OR extensions.digest(v_saved, 'sha256') IS DISTINCT FROM v_hash THEN
    RAISE EXCEPTION '保存されたQR情報を確認できません' USING ERRCODE = '22000';
  END IF;
  RETURN jsonb_build_object('status', 'ready', 'card_token', v_saved);
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.staff_for_card_activation_management()
 RETURNS SETOF bees_port_trial_1130.staff_profiles
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT sp.* FROM bees_port_trial_1130.staff_profiles sp
  JOIN bees_port_trial_1130.staff_profiles actor ON actor.id = auth.uid()
  JOIN bees_port_trial_1130.stores s ON s.id = sp.default_store_id
  WHERE bees_port_trial_1130.is_current_staff() AND sp.active AND sp.role = 'staff' AND s.active
    AND (actor.role = 'super_admin' OR (actor.role = 'store_admin' AND actor.default_store_id = s.id));
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_list_card_activation_permissions_v3()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF NOT bees_port_trial_1130.is_current_staff() OR NOT EXISTS (
    SELECT 1 FROM bees_port_trial_1130.staff_profiles WHERE id = auth.uid() AND role IN ('super_admin', 'store_admin')
  ) THEN
    RAISE EXCEPTION '管理責任者のみ権限を確認できます' USING ERRCODE = '42501';
  END IF;
  RETURN (
    SELECT coalesce(jsonb_agg(jsonb_build_object(
      'staff_id', sp.id, 'staff_name', sp.display_name, 'store_id', s.id,
      'store_name', s.name, 'allowed', g.staff_id IS NOT NULL
    ) ORDER BY s.name, sp.display_name, sp.id), '[]'::jsonb)
    FROM bees_port_trial_1130.staff_for_card_activation_management() sp
    JOIN bees_port_trial_1130.stores s ON s.id = sp.default_store_id
    LEFT JOIN bees_port_trial_1130.card_activation_grants g ON g.staff_id = sp.id AND g.store_id = s.id
  );
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_list_staff_encounter_permissions()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_result jsonb;
BEGIN
  IF auth.uid() IS NULL
     OR NOT EXISTS (
       SELECT 1 FROM bees_port_trial_1130.staff_profiles s
       WHERE s.id = auth.uid() AND s.role = 'super_admin' AND s.active IS TRUE
     )
  THEN
    RAISE EXCEPTION '最高管理責任者のみ参照できます'
      USING ERRCODE = '42501';
  END IF;

  IF NOT private.is_staff_business_session_current() THEN
    RAISE EXCEPTION '営業日が切り替わりました。再ログインしてください'
      USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(
    pg_catalog.jsonb_agg(
      pg_catalog.jsonb_build_object(
        'id',sp.id,
        'display_name',sp.display_name,
        'public_name',COALESCE(sp.encounter_public_name,sp.display_name),'public_name_customized',sp.encounter_public_name IS NOT NULL,'encounter_points_enabled',sp.encounter_points_enabled
      )
      ORDER BY sp.display_name, sp.id
    ),
    '[]'::jsonb
  )
  INTO v_result
  FROM bees_port_trial_1130.staff_profiles sp
  WHERE sp.retired_at IS NULL;

  RETURN v_result;
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_list_staff_work_permissions_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
BEGIN ATOMIC
 SELECT bees_port_trial_1130.list_staff_work_permissions_v1() AS list_staff_work_permissions_v1;
END
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_registered_card_qr_v1(p_card_id uuid, p_card_token text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
BEGIN ATOMIC
 SELECT bees_port_trial_1130.registered_card_qr_v1(p_card_id, p_card_token) AS registered_card_qr_v1;
END
;
CREATE FUNCTION bees_port_trial_1130.bees_require_store_management(p_store_id uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE a bees_port_trial_1130.staff_profiles%ROWTYPE;
BEGIN
 IF bees_port_trial_1130.is_current_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 SELECT * INTO a FROM bees_port_trial_1130.staff_profiles WHERE id=auth.uid() AND active AND retired_at IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM bees_port_trial_1130.stores WHERE id=p_store_id AND (active OR a.role='super_admin') FOR NO KEY UPDATE;
 IF NOT FOUND OR bees_port_trial_1130.is_current_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 IF a.role='super_admin' THEN RETURN; END IF;
 IF NOT EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_permission_overrides WHERE staff_id=a.id AND permission='store.manage' AND enabled) OR NOT ((a.role='staff' AND a.default_store_id=p_store_id) OR (a.role='store_admin' AND EXISTS(SELECT 1 FROM bees_port_trial_1130.bees_store_management_grants WHERE staff_id=a.id AND store_id=p_store_id))) IS TRUE THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
END $$;
-- UNAPPLIED production single-profile staff-information/editor APIs.

CREATE FUNCTION bees_port_trial_1130.bees_super_admin_current()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT bees_port_trial_1130.is_current_staff() AND EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_profiles WHERE id=auth.uid() AND role='super_admin' AND active AND retired_at IS NULL);
$$;
CREATE FUNCTION bees_port_trial_1130.bees_can_manage_staff_information(p_target uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT bees_port_trial_1130.has_permission('staff.manage') AND EXISTS(
 SELECT 1 FROM bees_port_trial_1130.staff_profiles a CROSS JOIN bees_port_trial_1130.staff_profiles t
 WHERE a.id=auth.uid() AND t.id=p_target AND a.active AND t.active AND a.retired_at IS NULL AND t.retired_at IS NULL
 AND (a.role='super_admin' OR (a.role IN('store_admin','staff') AND t.role='staff' AND bees_port_trial_1130.can_operate_store(t.default_store_id))));
$$;
CREATE FUNCTION bees_port_trial_1130.bees_can_view_staff_permissions(p_target uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT bees_port_trial_1130.is_current_staff() AND EXISTS(
 SELECT 1 FROM bees_port_trial_1130.staff_profiles a CROSS JOIN bees_port_trial_1130.staff_profiles t
 WHERE a.id=auth.uid() AND t.id=p_target AND a.id<>t.id AND a.active AND t.active AND a.retired_at IS NULL AND t.retired_at IS NULL
 AND ((a.role='super_admin' AND t.role IN('store_admin','staff')) OR
 (a.role='store_admin' AND t.role='staff' AND bees_port_trial_1130.has_permission('staff.permission.grant') AND bees_port_trial_1130.can_operate_store(t.default_store_id))));
$$;
CREATE FUNCTION bees_port_trial_1130.api_bees_permission_effective_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF bees_port_trial_1130.is_current_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'current staff session required' USING ERRCODE='42501'; END IF;
 RETURN (SELECT jsonb_object_agg(k,bees_port_trial_1130.has_permission(k)) FROM unnest(ARRAY['card.read','point.visit.award','point.encounter.award','checkout.execute','card.memo.read','card.memo.write','card.issue','card.manage','store.manage','staff.manage','staff.permission.grant']) k);
END; $$;
CREATE FUNCTION bees_port_trial_1130.api_bees_permission_self_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE a bees_port_trial_1130.staff_profiles%ROWTYPE;
BEGIN
 IF bees_port_trial_1130.is_current_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'current staff session required' USING ERRCODE='42501'; END IF;
 SELECT * INTO a FROM bees_port_trial_1130.staff_profiles WHERE id=auth.uid() AND active AND retired_at IS NULL;
 IF a.id IS NULL THEN RAISE EXCEPTION 'inactive staff' USING ERRCODE='42501'; END IF;
 RETURN jsonb_build_object('role',a.role,'permissions',bees_port_trial_1130.api_bees_permission_effective_v1());
END; $$;
CREATE FUNCTION bees_port_trial_1130.api_bees_permission_staff_list_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF bees_port_trial_1130.bees_super_admin_current() IS DISTINCT FROM true AND bees_port_trial_1130.has_permission('staff.permission.grant') IS DISTINCT FROM true THEN RAISE EXCEPTION 'permission list denied' USING ERRCODE='42501'; END IF;
 RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',t.id,'display_name',t.display_name,'role',t.role,'store_id',t.default_store_id,'store_name',s.name) ORDER BY t.id),'[]'::jsonb)
 FROM bees_port_trial_1130.staff_profiles t LEFT JOIN bees_port_trial_1130.stores s ON s.id=t.default_store_id WHERE bees_port_trial_1130.bees_can_view_staff_permissions(t.id));
END; $$;
CREATE FUNCTION bees_port_trial_1130.api_bees_permission_list_v1(p_staff_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF bees_port_trial_1130.bees_can_view_staff_permissions(p_staff_id) IS DISTINCT FROM true THEN RAISE EXCEPTION 'permission list denied' USING ERRCODE='42501'; END IF;
 RETURN (SELECT coalesce(jsonb_object_agg(permission,enabled),'{}'::jsonb) FROM bees_port_trial_1130.staff_permission_overrides WHERE staff_id=p_staff_id);
END; $$;
CREATE FUNCTION bees_port_trial_1130.api_bees_managed_store_list(p_staff_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF bees_port_trial_1130.bees_super_admin_current() IS DISTINCT FROM true OR NOT EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_profiles WHERE id=p_staff_id AND role='store_admin' AND active AND retired_at IS NULL) THEN RAISE EXCEPTION 'manager scope list denied' USING ERRCODE='42501'; END IF;
 RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'enabled',g.staff_id IS NOT NULL) ORDER BY s.name,s.id),'[]'::jsonb)
 FROM bees_port_trial_1130.stores s LEFT JOIN bees_port_trial_1130.bees_store_management_grants g ON g.store_id=s.id AND g.staff_id=p_staff_id WHERE s.active);
END; $$;
CREATE FUNCTION bees_port_trial_1130.api_bees_staff_information_list_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF bees_port_trial_1130.has_permission('staff.manage') IS DISTINCT FROM true THEN RAISE EXCEPTION 'staff.manage required' USING ERRCODE='42501'; END IF;
 RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',t.id,'role',t.role,'store_id',t.default_store_id,'store_name',coalesce(s.name,''),'display_name',t.display_name,'encounter_public_name',coalesce(t.encounter_public_name,'')) ORDER BY t.id),'[]'::jsonb)
 FROM bees_port_trial_1130.staff_profiles t LEFT JOIN bees_port_trial_1130.stores s ON s.id=t.default_store_id WHERE bees_port_trial_1130.bees_can_manage_staff_information(t.id));
END; $$;
CREATE FUNCTION bees_port_trial_1130.api_bees_update_staff_information_v1(p_staff_id uuid,p_patch jsonb,p_expected jsonb)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE t bees_port_trial_1130.staff_profiles%ROWTYPE;k text;
BEGIN
 IF bees_port_trial_1130.has_permission('staff.manage') IS DISTINCT FROM true THEN RAISE EXCEPTION 'staff.manage required' USING ERRCODE='42501'; END IF;
 IF p_staff_id IS NULL OR jsonb_typeof(p_patch) IS DISTINCT FROM 'object' OR jsonb_typeof(p_expected) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'invalid information fields' USING ERRCODE='22023'; END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p_patch))<>2 OR (SELECT count(*) FROM jsonb_object_keys(p_expected))<>2 OR NOT(p_patch ?& ARRAY['display_name','encounter_public_name']) OR NOT(p_expected ?& ARRAY['display_name','encounter_public_name']) THEN RAISE EXCEPTION 'only name fields accepted' USING ERRCODE='22023'; END IF;
 FOREACH k IN ARRAY ARRAY['display_name','encounter_public_name'] LOOP
 IF jsonb_typeof(p_patch->k) IS DISTINCT FROM 'string' OR jsonb_typeof(p_expected->k) IS DISTINCT FROM 'string' THEN RAISE EXCEPTION 'names must be text' USING ERRCODE='22023'; END IF;
 END LOOP;
 IF length(btrim(p_patch->>'display_name')) NOT BETWEEN 1 AND 100 OR length(btrim(p_patch->>'encounter_public_name'))>24 OR p_patch->>'display_name' ~ '[[:cntrl:]]' OR p_patch->>'encounter_public_name' ~ '[[:cntrl:]]' THEN RAISE EXCEPTION 'invalid name length or characters' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM bees_port_trial_1130.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 SELECT * INTO t FROM bees_port_trial_1130.staff_profiles WHERE id=p_staff_id;
 PERFORM 1 FROM bees_port_trial_1130.stores WHERE id=t.default_store_id FOR SHARE;
 IF bees_port_trial_1130.bees_can_manage_staff_information(p_staff_id) IS DISTINCT FROM true THEN RAISE EXCEPTION 'staff outside scope' USING ERRCODE='42501'; END IF;
 IF jsonb_build_object('display_name',t.display_name,'encounter_public_name',coalesce(t.encounter_public_name,'')) IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'staff information changed; reload' USING ERRCODE='PT409'; END IF;
 UPDATE bees_port_trial_1130.staff_profiles SET display_name=btrim(p_patch->>'display_name'),encounter_public_name=nullif(btrim(p_patch->>'encounter_public_name'),'') WHERE id=p_staff_id;
 RETURN true;
END; $$;
CREATE FUNCTION bees_port_trial_1130.bees_staff_security_snapshot_v1(p_staff_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path='' AS $$
DECLARE result jsonb;
BEGIN
 SELECT jsonb_build_object('id',id,'role',role,'store_id',default_store_id,'active',active,'display_name',display_name) INTO result FROM bees_port_trial_1130.staff_profiles WHERE id=p_staff_id AND role IN('staff','store_admin') AND retired_at IS NULL;
 IF result IS NULL THEN RAISE EXCEPTION 'staff missing' USING ERRCODE='42501'; END IF;
 RETURN result;
END; $$;
CREATE FUNCTION bees_port_trial_1130.api_bees_staff_access_editor_list_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF bees_port_trial_1130.bees_super_admin_current() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin required' USING ERRCODE='42501'; END IF;
 RETURN jsonb_build_object('actor_role','super_admin','staff',(SELECT coalesce(jsonb_agg(bees_port_trial_1130.bees_staff_security_snapshot_v1(id) ORDER BY id),'[]'::jsonb) FROM bees_port_trial_1130.staff_profiles WHERE id<>auth.uid() AND role IN('staff','store_admin') AND retired_at IS NULL),
 'stores',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'active',active) ORDER BY name,id),'[]'::jsonb) FROM bees_port_trial_1130.stores));
END; $$;
CREATE FUNCTION bees_port_trial_1130.api_bees_save_staff_access_editor_v1(p_staff_id uuid,p_role text,p_store_id uuid,p_active boolean,p_expected jsonb)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF bees_port_trial_1130.bees_super_admin_current() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin required' USING ERRCODE='42501'; END IF;
 IF p_staff_id IS NULL OR p_staff_id=auth.uid() THEN RAISE EXCEPTION 'invalid target' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM bees_port_trial_1130.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 IF bees_port_trial_1130.bees_super_admin_current() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin required' USING ERRCODE='42501'; END IF;
 IF bees_port_trial_1130.bees_staff_security_snapshot_v1(p_staff_id) IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'staff access changed; reload' USING ERRCODE='PT409'; END IF;
 RETURN bees_port_trial_1130.api_admin_update_staff_access(p_staff_id,p_active,p_role,p_store_id);
END; $$;
REVOKE ALL ON FUNCTION bees_port_trial_1130.bees_super_admin_current() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION bees_port_trial_1130.bees_can_manage_staff_information(uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION bees_port_trial_1130.bees_can_view_staff_permissions(uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION bees_port_trial_1130.api_bees_permission_effective_v1() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION bees_port_trial_1130.api_bees_permission_effective_v1() TO authenticated;
REVOKE ALL ON FUNCTION bees_port_trial_1130.api_bees_permission_self_v1() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION bees_port_trial_1130.api_bees_permission_self_v1() TO authenticated;
REVOKE ALL ON FUNCTION bees_port_trial_1130.api_bees_permission_staff_list_v1() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION bees_port_trial_1130.api_bees_permission_staff_list_v1() TO authenticated;
REVOKE ALL ON FUNCTION bees_port_trial_1130.api_bees_permission_list_v1(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION bees_port_trial_1130.api_bees_permission_list_v1(uuid) TO authenticated;
REVOKE ALL ON FUNCTION bees_port_trial_1130.api_bees_managed_store_list(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION bees_port_trial_1130.api_bees_managed_store_list(uuid) TO authenticated;
REVOKE ALL ON FUNCTION bees_port_trial_1130.api_bees_staff_information_list_v1() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION bees_port_trial_1130.api_bees_staff_information_list_v1() TO authenticated;
REVOKE ALL ON FUNCTION bees_port_trial_1130.api_bees_update_staff_information_v1(uuid,jsonb,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION bees_port_trial_1130.api_bees_update_staff_information_v1(uuid,jsonb,jsonb) TO authenticated;
REVOKE ALL ON FUNCTION bees_port_trial_1130.bees_staff_security_snapshot_v1(uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION bees_port_trial_1130.api_bees_staff_access_editor_list_v1() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION bees_port_trial_1130.api_bees_staff_access_editor_list_v1() TO authenticated;
REVOKE ALL ON FUNCTION bees_port_trial_1130.api_bees_save_staff_access_editor_v1(uuid,text,uuid,boolean,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION bees_port_trial_1130.api_bees_save_staff_access_editor_v1(uuid,text,uuid,boolean,jsonb) TO authenticated;

-- UNAPPLIED production draft; existing legacy endpoint integration separate.

CREATE OR REPLACE FUNCTION bees_port_trial_1130.bees_can_delegate(p_target uuid, p_permission text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ SELECT bees_port_trial_1130.is_current_staff() AND coalesce((SELECT a.id<>t.id AND ((a.role='super_admin' AND t.role IN ('staff','store_admin') AND NOT(t.role='staff' AND p_permission='staff.permission.grant')) OR (a.role='store_admin' AND t.role='staff' AND p_permission<>'staff.permission.grant' AND EXISTS(SELECT 1 FROM bees_port_trial_1130.bees_store_management_grants g JOIN bees_port_trial_1130.stores st ON st.id=g.store_id AND st.active WHERE g.staff_id=a.id AND g.store_id=t.default_store_id) AND EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_permission_overrides o WHERE o.staff_id=a.id AND o.permission='staff.permission.grant' AND o.enabled) AND EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_permission_overrides o WHERE o.staff_id=a.id AND o.permission=p_permission AND o.enabled))) FROM bees_port_trial_1130.staff_profiles a CROSS JOIN bees_port_trial_1130.staff_profiles t WHERE a.id=auth.uid() AND t.id=p_target AND a.active AND t.active AND a.retired_at IS NULL AND t.retired_at IS NULL),false) AND coalesce(p_permission IN ('card.read','point.visit.award','point.encounter.award','checkout.execute','card.memo.read','card.memo.write','card.issue','card.manage','store.manage','staff.manage','staff.permission.grant'),false) $function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_bees_set_permission(p_staff_id uuid, p_permission text, p_enabled boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ BEGIN
IF p_staff_id IS NULL OR p_enabled IS NULL OR p_permission IS NULL OR p_permission NOT IN ('card.read','point.visit.award','point.encounter.award','checkout.execute','card.memo.read','card.memo.write','card.issue','card.manage','store.manage','staff.manage','staff.permission.grant') THEN RAISE EXCEPTION 'invalid input' USING ERRCODE='22023'; END IF;
IF bees_port_trial_1130.is_current_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
PERFORM 1 FROM bees_port_trial_1130.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
PERFORM 1 FROM bees_port_trial_1130.stores WHERE id=(SELECT default_store_id FROM bees_port_trial_1130.staff_profiles WHERE id=p_staff_id) FOR SHARE;
IF bees_port_trial_1130.bees_can_delegate(p_staff_id,p_permission) IS DISTINCT FROM true THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
INSERT INTO bees_port_trial_1130.staff_permission_overrides VALUES(p_staff_id,p_permission,p_enabled) ON CONFLICT(staff_id,permission) DO UPDATE SET enabled=excluded.enabled;
IF p_permission='point.encounter.award' THEN UPDATE bees_port_trial_1130.staff_profiles SET encounter_points_enabled=p_enabled WHERE id=p_staff_id; END IF; IF p_permission='card.issue' THEN IF EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_profiles WHERE id=p_staff_id AND role='staff') THEN IF p_enabled THEN INSERT INTO bees_port_trial_1130.card_activation_grants(staff_id,store_id,granted_by) SELECT id,default_store_id,auth.uid() FROM bees_port_trial_1130.staff_profiles WHERE id=p_staff_id AND EXISTS(SELECT 1 FROM bees_port_trial_1130.stores WHERE id=default_store_id AND active) ON CONFLICT DO NOTHING; IF NOT FOUND AND NOT EXISTS(SELECT 1 FROM bees_port_trial_1130.card_activation_grants g JOIN bees_port_trial_1130.staff_profiles sp ON sp.id=g.staff_id AND sp.default_store_id=g.store_id JOIN bees_port_trial_1130.stores st ON st.id=g.store_id AND st.active WHERE g.staff_id=p_staff_id) THEN RAISE EXCEPTION 'invalid store' USING ERRCODE='42501'; END IF; ELSE DELETE FROM bees_port_trial_1130.card_activation_grants WHERE staff_id=p_staff_id AND store_id=(SELECT default_store_id FROM bees_port_trial_1130.staff_profiles WHERE id=p_staff_id); END IF; ELSIF p_enabled THEN DELETE FROM bees_port_trial_1130.card_activation_admin_denials WHERE staff_id=p_staff_id; ELSE INSERT INTO bees_port_trial_1130.card_activation_admin_denials VALUES(p_staff_id) ON CONFLICT DO NOTHING; END IF; END IF; RETURN true; END $function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.bees_set_legacy_permission(p_staff_id uuid, p_permission text, p_enabled boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ BEGIN IF p_permission IS NULL OR p_permission NOT IN ('card_registration','encounter_points') THEN RAISE EXCEPTION 'invalid legacy permission' USING ERRCODE='22023'; END IF; RETURN bees_port_trial_1130.api_bees_set_permission(p_staff_id,CASE p_permission WHEN 'card_registration' THEN 'card.issue' ELSE 'point.encounter.award' END,p_enabled); END $function$
;
REVOKE ALL ON FUNCTION bees_port_trial_1130.bees_can_delegate(uuid,text),bees_port_trial_1130.api_bees_set_permission(uuid,text,boolean),bees_port_trial_1130.bees_set_legacy_permission(uuid,text,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION bees_port_trial_1130.api_bees_set_permission(uuid,text,boolean) TO authenticated;

-- UNAPPLIED draft; requires management-grants draft.

CREATE FUNCTION bees_port_trial_1130.api_bees_set_managed_store(p_staff_id uuid,p_store_id uuid,p_enabled boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
BEGIN
 IF p_staff_id IS NULL OR p_store_id IS NULL OR p_enabled IS NULL THEN RAISE EXCEPTION 'invalid input' USING ERRCODE='22023'; END IF;
 IF bees_port_trial_1130.is_super_admin() IS DISTINCT FROM true THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM bees_port_trial_1130.staff_profiles WHERE id IN (auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 IF bees_port_trial_1130.is_super_admin() IS DISTINCT FROM true OR NOT EXISTS (SELECT 1 FROM bees_port_trial_1130.staff_profiles WHERE id=auth.uid() AND retired_at IS NULL AND active AND role='super_admin') THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 IF p_enabled THEN
  IF NOT EXISTS (SELECT 1 FROM bees_port_trial_1130.staff_profiles WHERE id=p_staff_id AND role='store_admin' AND active AND retired_at IS NULL) THEN RAISE EXCEPTION 'invalid target' USING ERRCODE='42501'; END IF;
  PERFORM 1 FROM bees_port_trial_1130.stores WHERE id=p_store_id AND active FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'invalid store' USING ERRCODE='42501'; END IF;
  INSERT INTO bees_port_trial_1130.bees_store_management_grants(staff_id,store_id) VALUES(p_staff_id,p_store_id) ON CONFLICT DO NOTHING;
 ELSE
  DELETE FROM bees_port_trial_1130.bees_store_management_grants WHERE staff_id=p_staff_id AND store_id=p_store_id;
 END IF;
 RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION bees_port_trial_1130.api_bees_set_managed_store(uuid,uuid,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION bees_port_trial_1130.api_bees_set_managed_store(uuid,uuid,boolean) TO authenticated;

-- UNAPPLIED. Requires individual-permission RPC draft. Existing public wrapper unchanged.

CREATE OR REPLACE FUNCTION bees_port_trial_1130.set_staff_work_permission_v1(p_staff_id uuid,p_permission text,p_enabled boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 RETURN bees_port_trial_1130.bees_set_legacy_permission(p_staff_id,p_permission,p_enabled);
END;
$$;

-- UNAPPLIED. Requires unified individual permission setter.

CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_set_card_activation_permission_v3(p_staff_id uuid,p_store_id uuid,p_enabled boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF p_staff_id IS NULL OR p_store_id IS NULL OR p_enabled IS NULL THEN RAISE EXCEPTION 'invalid input' USING ERRCODE='22023'; END IF;
 IF bees_port_trial_1130.bees_can_delegate(p_staff_id,'card.issue') IS DISTINCT FROM true THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM bees_port_trial_1130.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
 IF NOT EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_profiles WHERE id=p_staff_id AND role='staff' AND active AND retired_at IS NULL AND default_store_id=p_store_id) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 RETURN bees_port_trial_1130.api_bees_set_permission(p_staff_id,'card.issue',p_enabled);
END;
$$;

-- UNAPPLIED. Requires unified permission setter.

CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_set_staff_encounter_permission(p_staff_id uuid,p_enabled boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 RETURN bees_port_trial_1130.api_bees_set_permission(p_staff_id,'point.encounter.award',p_enabled);
END;
$$;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.admin_update_staff_access_v2(p_staff_id uuid, p_active boolean, p_role text, p_store_id uuid, p_directory_points_allowed boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  -- Reuse the existing top-level role, current session and target validation.
  PERFORM bees_port_trial_1130.api_admin_update_staff_access(p_staff_id, p_active, p_role, p_store_id);
  IF p_directory_points_allowed IS TRUE THEN
    IF p_active IS NOT TRUE OR p_role <> 'store_admin' OR p_store_id IS NULL OR NOT EXISTS(SELECT 1 FROM bees_port_trial_1130.bees_store_management_grants WHERE staff_id=p_staff_id AND store_id=p_store_id) THEN
      RAISE EXCEPTION '担当店舗のある有効な店舗管理者に許可できます' USING ERRCODE = '22023';
    END IF;
    INSERT INTO bees_port_trial_1130.directory_point_grants(staff_id, store_id)
    VALUES (p_staff_id, p_store_id)
    ON CONFLICT (staff_id) DO UPDATE SET store_id = EXCLUDED.store_id;
  ELSE
    DELETE FROM bees_port_trial_1130.directory_point_grants WHERE staff_id = p_staff_id;
  END IF;
  RETURN true;
END;
$function$;

-- UNAPPLIED draft; requires bees_port_trial_1130.bees_store_management_grants.

CREATE FUNCTION bees_port_trial_1130.bees_revoke_managed_stores_on_staff_change()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
BEGIN
 IF NEW.role IS DISTINCT FROM OLD.role OR NEW.active IS NOT TRUE OR NEW.retired_at IS NOT NULL OR NEW.default_store_id IS DISTINCT FROM OLD.default_store_id THEN
 DELETE FROM bees_port_trial_1130.bees_store_management_grants WHERE staff_id=NEW.id;
 END IF;
 RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION bees_port_trial_1130.bees_revoke_managed_stores_on_staff_change() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER bees_revoke_managed_stores_on_staff_change
AFTER UPDATE OF role,active,retired_at,default_store_id ON bees_port_trial_1130.staff_profiles
FOR EACH ROW EXECUTE FUNCTION bees_port_trial_1130.bees_revoke_managed_stores_on_staff_change();
CREATE FUNCTION bees_port_trial_1130.bees_revoke_managed_stores_on_store_disable()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
BEGIN
 IF NEW.active IS NOT TRUE THEN
 DELETE FROM bees_port_trial_1130.bees_store_management_grants WHERE store_id=NEW.id;
 END IF;
 RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION bees_port_trial_1130.bees_revoke_managed_stores_on_store_disable() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER bees_revoke_managed_stores_on_store_disable
AFTER UPDATE OF active ON bees_port_trial_1130.stores
FOR EACH ROW EXECUTE FUNCTION bees_port_trial_1130.bees_revoke_managed_stores_on_store_disable();

-- UNAPPLIED. Reset individual rights on role change, disable or retirement; no automatic restoration.

CREATE FUNCTION bees_port_trial_1130.bees_reset_individual_permissions() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF NEW.role IS DISTINCT FROM OLD.role OR NOT NEW.active OR NEW.retired_at IS NOT NULL OR NEW.default_store_id IS DISTINCT FROM OLD.default_store_id THEN
  DELETE FROM bees_port_trial_1130.staff_permission_overrides WHERE staff_id=NEW.id;
  DELETE FROM bees_port_trial_1130.card_activation_grants WHERE staff_id=NEW.id;
  IF NEW.role='store_admin' THEN INSERT INTO bees_port_trial_1130.card_activation_admin_denials(staff_id) VALUES(NEW.id) ON CONFLICT DO NOTHING; END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE FUNCTION bees_port_trial_1130.bees_reset_encounter_on_access_change() RETURNS trigger LANGUAGE plpgsql SET search_path TO '' AS $$
BEGIN
 IF NEW.role IS DISTINCT FROM OLD.role OR NOT NEW.active OR NEW.retired_at IS NOT NULL OR NEW.default_store_id IS DISTINCT FROM OLD.default_store_id THEN NEW.encounter_points_enabled:=false; END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION bees_port_trial_1130.bees_reset_individual_permissions(),bees_port_trial_1130.bees_reset_encounter_on_access_change() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER bees_reset_individual_permissions AFTER UPDATE OF role,active,retired_at,default_store_id ON bees_port_trial_1130.staff_profiles FOR EACH ROW EXECUTE FUNCTION bees_port_trial_1130.bees_reset_individual_permissions();
CREATE TRIGGER bees_reset_encounter_on_access_change BEFORE UPDATE OF role,active,retired_at,default_store_id ON bees_port_trial_1130.staff_profiles FOR EACH ROW EXECUTE FUNCTION bees_port_trial_1130.bees_reset_encounter_on_access_change();

-- UNAPPLIED. Requires bees_port_trial_1130.bees_require_store_management(uuid), not yet deployed.

CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_admin_save_store_profile(p_store_id uuid, p_profile jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  PERFORM bees_port_trial_1130.bees_require_store_management(p_store_id);
  INSERT INTO bees_port_trial_1130.store_profiles (store_id, address, phone, business_hours, closed_days, description, map_enabled)
  VALUES (p_store_id, coalesce(btrim(p_profile->>'address'), ''), coalesce(btrim(p_profile->>'phone'), ''),
    coalesce(btrim(p_profile->>'business_hours'), ''), coalesce(btrim(p_profile->>'closed_days'), ''),
    coalesce(btrim(p_profile->>'description'), ''), coalesce((p_profile->>'map_enabled')::boolean, false))
  ON CONFLICT (store_id) DO UPDATE SET address = excluded.address, phone = excluded.phone,
    business_hours = excluded.business_hours, closed_days = excluded.closed_days,
    description = excluded.description, map_enabled = excluded.map_enabled;
  RETURN true;
END;
$function$;
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_admin_save_store_upcoming_event(p_store_id uuid, p_event jsonb)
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
  PERFORM bees_port_trial_1130.bees_require_store_management(p_store_id);
  IF v_published AND (v_date IS NULL OR v_date < (now() AT TIME ZONE 'Asia/Tokyo')::date) THEN
    RAISE EXCEPTION '公開するイベントの開催日を確認してください' USING ERRCODE = '22023';
  END IF;
  IF v_poster IS NOT NULL AND split_part(v_poster,'/',1) IS DISTINCT FROM p_store_id::text THEN
    RAISE EXCEPTION 'poster must belong to this store' USING ERRCODE='22023';
  END IF;
  IF v_poster IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM storage.objects WHERE bucket_id = 'bees-port-1130-posters' AND name = v_poster
    AND archived_at IS NULL AND is_delete_marker IS NOT TRUE
  ) THEN
    RAISE EXCEPTION 'ポスター画像を再選択してください' USING ERRCODE = '22023';
  END IF;
  INSERT INTO bees_port_trial_1130.store_upcoming_events (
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
$function$;
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_admin_store_update_details_v540(p_store_id uuid, p_name text, p_links jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_name text;v_instagram text;
BEGIN
 PERFORM bees_port_trial_1130.bees_require_store_management(p_store_id);
 v_name:=pg_catalog.btrim(p_name);
 IF p_store_id IS NULL OR v_name IS NULL OR char_length(v_name) NOT BETWEEN 1 AND 80 OR
 v_name ~ '[[:cntrl:]]' THEN
 RAISE EXCEPTION '店舗名を確認してください' USING ERRCODE='22023';
 END IF;
 PERFORM 1 FROM bees_port_trial_1130.stores WHERE id=p_store_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION '店舗が見つかりません' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM bees_port_trial_1130.stores WHERE id<>p_store_id AND pg_catalog.lower(name)=pg_catalog.lower(v_name)) THEN
 RAISE EXCEPTION '同名の店舗が登録されています' USING ERRCODE='23505';
 END IF;
 PERFORM bees_port_trial_1130.replace_store_links_v540(p_store_id,p_links);
 SELECT l.url INTO v_instagram FROM bees_port_trial_1130.store_links l
 WHERE l.store_id=p_store_id AND l.kind='instagram' ORDER BY l.sort_order LIMIT 1;
 UPDATE bees_port_trial_1130.stores SET name=v_name,instagram_url=v_instagram WHERE id=p_store_id;
 RETURN true;
END;$function$
;

-- UNAPPLIED single-profile/private-store editor; exact event Storage verification retained.

CREATE FUNCTION bees_port_trial_1130.bees_can_manage_store(p_store_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT bees_port_trial_1130.has_permission('store.manage') AND (bees_port_trial_1130.bees_super_admin_current() OR bees_port_trial_1130.can_operate_store(p_store_id))
 AND EXISTS(SELECT 1 FROM bees_port_trial_1130.stores WHERE id=p_store_id);
$$;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_manage_store_settings(p_store_id uuid,p_visit_points integer,p_active boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE current_active boolean;
BEGIN
 IF p_store_id IS NULL OR p_visit_points IS NULL OR p_visit_points NOT BETWEEN 1 AND 100000 OR p_active IS NULL THEN RAISE EXCEPTION 'invalid store settings' USING ERRCODE='22023'; END IF;
 PERFORM bees_port_trial_1130.bees_require_store_management(p_store_id);
 SELECT active INTO current_active FROM bees_port_trial_1130.stores WHERE id=p_store_id FOR UPDATE;
 IF p_active IS DISTINCT FROM current_active AND bees_port_trial_1130.bees_super_admin_current() IS DISTINCT FROM true THEN RAISE EXCEPTION 'only super admin changes store active state' USING ERRCODE='42501'; END IF;
 UPDATE bees_port_trial_1130.stores SET visit_points=p_visit_points,active=p_active WHERE id=p_store_id;
 RETURN true;
END; $$;
CREATE FUNCTION bees_port_trial_1130.bees_store_editor_patch_valid_v1(p jsonb)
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
CREATE FUNCTION bees_port_trial_1130.api_bees_store_editor_snapshot_v1(p_store_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF bees_port_trial_1130.bees_can_manage_store(p_store_id) IS DISTINCT FROM true THEN RAISE EXCEPTION 'store outside managed scope' USING ERRCODE='42501'; END IF;
 RETURN (SELECT jsonb_build_object('id',st.id,'name',coalesce(st.name,''),'visit_points',st.visit_points,'active',coalesce(st.active,false),
 'links',(SELECT coalesce(jsonb_agg(jsonb_build_object('kind',l.kind,'label',l.label,'url',l.url) ORDER BY l.sort_order,l.id),'[]'::jsonb) FROM bees_port_trial_1130.store_links l WHERE l.store_id=st.id),
 'profile',jsonb_build_object('address',coalesce(p.address,''),'phone',coalesce(p.phone,''),'business_hours',coalesce(p.business_hours,''),'closed_days',coalesce(p.closed_days,''),'description',coalesce(p.description,''),'map_enabled',coalesce(p.map_enabled,false)),
 'event',jsonb_build_object('event_name',coalesce(e.event_name,''),'event_date',e.event_date,'event_hours',coalesce(e.event_hours,''),'venue_name',coalesce(e.venue_name,''),'venue_address',coalesce(e.venue_address,''),'event_description',coalesce(e.event_description,''),'poster_path',e.poster_path,'published',coalesce(e.published,false)))
 FROM bees_port_trial_1130.stores st LEFT JOIN bees_port_trial_1130.store_profiles p ON p.store_id=st.id LEFT JOIN bees_port_trial_1130.store_upcoming_events e ON e.store_id=st.id WHERE st.id=p_store_id);
END;
$$;
CREATE FUNCTION bees_port_trial_1130.api_bees_store_editor_list_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor_role text;
BEGIN
 IF bees_port_trial_1130.has_permission('store.manage') IS DISTINCT FROM true THEN RAISE EXCEPTION 'permission denied: store.manage' USING ERRCODE='42501'; END IF;
 SELECT a.role INTO actor_role FROM bees_port_trial_1130.staff_profiles a WHERE a.id=auth.uid() AND a.active IS TRUE AND a.retired_at IS NULL;
 IF actor_role IS NULL OR actor_role NOT IN('super_admin','store_admin','staff') THEN RAISE EXCEPTION 'invalid actor profile' USING ERRCODE='42501'; END IF;
 RETURN jsonb_build_object('actor_role',actor_role,'stores',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',st.id,'name',coalesce(st.name,''),'active',coalesce(st.active,false)) ORDER BY st.name,st.id),'[]'::jsonb) FROM bees_port_trial_1130.stores st WHERE bees_port_trial_1130.bees_can_manage_store(st.id) IS TRUE));
END;
$$;
CREATE FUNCTION bees_port_trial_1130.api_bees_save_store_editor_v1(p_store_id uuid,p_patch jsonb,p_expected jsonb)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE current_data jsonb;
BEGIN
 IF bees_port_trial_1130.bees_can_manage_store(p_store_id) IS DISTINCT FROM true THEN RAISE EXCEPTION 'store outside managed scope' USING ERRCODE='42501'; END IF;
 IF bees_port_trial_1130.bees_store_editor_patch_valid_v1(p_patch) IS DISTINCT FROM true THEN RAISE EXCEPTION 'invalid store information fields' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM bees_port_trial_1130.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 PERFORM 1 FROM bees_port_trial_1130.stores WHERE id=p_store_id FOR UPDATE;
 current_data:=bees_port_trial_1130.api_bees_store_editor_snapshot_v1(p_store_id);
 IF p_expected IS DISTINCT FROM current_data THEN RAISE EXCEPTION 'store information changed; reload required' USING ERRCODE='PT409'; END IF;
 IF p_patch->'name' IS DISTINCT FROM current_data->'name' OR p_patch->'links' IS DISTINCT FROM current_data->'links' THEN
 PERFORM bees_port_trial_1130.api_admin_store_update_details_v540(p_store_id,p_patch->>'name',p_patch->'links'); END IF;
 IF p_patch->'profile' IS DISTINCT FROM current_data->'profile' THEN PERFORM bees_port_trial_1130.api_admin_save_store_profile(p_store_id,p_patch->'profile'); END IF;
 IF p_patch->'event' IS DISTINCT FROM current_data->'event' THEN PERFORM bees_port_trial_1130.api_admin_save_store_upcoming_event(p_store_id,p_patch->'event'); END IF;
 IF p_patch->'visit_points' IS DISTINCT FROM current_data->'visit_points' THEN PERFORM bees_port_trial_1130.api_manage_store_settings(p_store_id,(p_patch->>'visit_points')::integer,(current_data->>'active')::boolean); END IF;
 RETURN true;
END;
$$;
CREATE FUNCTION bees_port_trial_1130.api_bees_set_store_editor_active_v1(p_store_id uuid,p_enabled boolean,p_expected_active boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE current_active boolean;
BEGIN
 IF bees_port_trial_1130.bees_super_admin_current() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;
 IF p_enabled IS NULL OR p_expected_active IS NULL THEN RAISE EXCEPTION 'invalid state' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM bees_port_trial_1130.staff_profiles WHERE id=auth.uid() FOR NO KEY UPDATE;
 SELECT coalesce(active,false) INTO current_active FROM bees_port_trial_1130.stores WHERE id=p_store_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'store missing' USING ERRCODE='22023'; END IF;
 IF bees_port_trial_1130.bees_super_admin_current() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin session required' USING ERRCODE='42501'; END IF;
 IF current_active IS DISTINCT FROM p_expected_active THEN RAISE EXCEPTION 'store state changed; reload required' USING ERRCODE='PT409'; END IF;
 UPDATE bees_port_trial_1130.stores SET active=p_enabled WHERE id=p_store_id;
 RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION bees_port_trial_1130.bees_can_manage_store(uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION bees_port_trial_1130.api_manage_store_settings(uuid,integer,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION bees_port_trial_1130.api_manage_store_settings(uuid,integer,boolean) TO authenticated;
REVOKE ALL ON FUNCTION bees_port_trial_1130.bees_store_editor_patch_valid_v1(jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION bees_port_trial_1130.api_bees_store_editor_snapshot_v1(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION bees_port_trial_1130.api_bees_store_editor_snapshot_v1(uuid) TO authenticated;
REVOKE ALL ON FUNCTION bees_port_trial_1130.api_bees_store_editor_list_v1() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION bees_port_trial_1130.api_bees_store_editor_list_v1() TO authenticated;
REVOKE ALL ON FUNCTION bees_port_trial_1130.api_bees_save_store_editor_v1(uuid,jsonb,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION bees_port_trial_1130.api_bees_save_store_editor_v1(uuid,jsonb,jsonb) TO authenticated;
REVOKE ALL ON FUNCTION bees_port_trial_1130.api_bees_set_store_editor_active_v1(uuid,boolean,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION bees_port_trial_1130.api_bees_set_store_editor_active_v1(uuid,boolean,boolean) TO authenticated;

-- UNAPPLIED legacy permission-list compatibility with explicit multi-store delegation.

CREATE OR REPLACE FUNCTION bees_port_trial_1130.staff_for_card_activation_management()
RETURNS SETOF bees_port_trial_1130.staff_profiles LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT sp.* FROM bees_port_trial_1130.staff_profiles sp JOIN bees_port_trial_1130.stores s ON s.id=sp.default_store_id AND s.active
 WHERE sp.role='staff' AND sp.active AND sp.retired_at IS NULL AND bees_port_trial_1130.bees_can_view_staff_permissions(sp.id);
$$;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.list_staff_work_permissions_v1()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF bees_port_trial_1130.bees_super_admin_current() IS DISTINCT FROM true AND bees_port_trial_1130.has_permission('staff.permission.grant') IS DISTINCT FROM true THEN RAISE EXCEPTION 'delegation required' USING ERRCODE='42501'; END IF;
 RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object(
 'id',sp.id,'display_name',sp.display_name,'role',sp.role,'active',sp.active,'default_store_id',sp.default_store_id,'default_store_name',s.name,
 'directory_points_allowed',sp.role='store_admin' AND sp.active AND d.staff_id IS NOT NULL,
 'card_registration_changeable',bees_port_trial_1130.bees_can_delegate(sp.id,'card.issue'),
 'card_registration_allowed',EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_permission_overrides o WHERE o.staff_id=sp.id AND o.permission='card.issue' AND o.enabled),
 'encounter_points_enabled',sp.encounter_points_enabled) ORDER BY sp.display_name,sp.id),'[]'::jsonb)
 FROM bees_port_trial_1130.staff_profiles sp LEFT JOIN bees_port_trial_1130.stores s ON s.id=sp.default_store_id
 LEFT JOIN bees_port_trial_1130.directory_point_grants d ON d.staff_id=sp.id AND d.store_id=sp.default_store_id
 WHERE bees_port_trial_1130.bees_can_view_staff_permissions(sp.id));
END; $$;

-- UNAPPLIED; public wrapper and encryption format unchanged.

CREATE OR REPLACE FUNCTION bees_port_trial_1130.registered_card_qr_v1(p_card_id uuid, p_card_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_hash bytea;
  v_saved text;
BEGIN
  PERFORM 1 FROM bees_port_trial_1130.staff_profiles WHERE id=auth.uid() FOR SHARE;
  PERFORM bees_port_trial_1130.require_permission('card.read');
  SELECT c.token_hash INTO v_hash FROM bees_port_trial_1130.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id IS NOT NULL AND c.revoked_at IS NULL
    AND c.replaced_by IS NULL AND (bees_port_trial_1130.bees_super_admin_current() OR bees_port_trial_1130.can_operate_store(c.issued_store_id))
  FOR SHARE OF c;
  IF NOT FOUND THEN
    RAISE EXCEPTION '表示できる有効なカードが見つかりません' USING ERRCODE = '42501';
  END IF;

  IF p_card_token IS NOT NULL THEN
    PERFORM bees_port_trial_1130.store_card_qr_token_v1(p_card_id, p_card_token);
    RETURN jsonb_build_object('status', 'ready', 'card_token', p_card_token);
  END IF;

  SELECT extensions.pgp_sym_decrypt(q.ciphertext, bees_port_trial_1130.card_qr_key_v1()) INTO v_saved
  FROM bees_port_trial_1130.card_qr_tokens_v1 q WHERE q.card_id = p_card_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'needs_url');
  END IF;
  IF v_saved IS NULL OR v_saved !~ '^[A-Za-z0-9_-]{43}$'
     OR extensions.digest(v_saved, 'sha256') IS DISTINCT FROM v_hash THEN
    RAISE EXCEPTION '保存されたQR情報を確認できません' USING ERRCODE = '22000';
  END IF;
  RETURN jsonb_build_object('status', 'ready', 'card_token', v_saved);
END;
$function$;


CREATE OR REPLACE FUNCTION bees_port_trial_1130.card_activation_is_allowed(p_staff_id uuid,p_role text,p_store_id uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $function$
 SELECT EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_profiles t JOIN bees_port_trial_1130.stores s ON s.id=p_store_id AND s.active
 WHERE t.id=p_staff_id AND t.role=p_role AND t.active AND t.retired_at IS NULL
 AND (t.role='super_admin' OR (EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_permission_overrides o WHERE o.staff_id=t.id AND o.permission='card.issue' AND o.enabled)
 AND ((t.role='staff' AND t.default_store_id=s.id) OR (t.role='store_admin' AND EXISTS(SELECT 1 FROM bees_port_trial_1130.bees_store_management_grants g WHERE g.staff_id=t.id AND g.store_id=s.id))))));
$function$;
-- UNAPPLIED production-port fragment. Requires production-shaped isolated schema and grant table.
-- Do not execute on production. New uploads only; no UPDATE/DELETE grants.

CREATE FUNCTION bees_port_trial_1130.bees_can_upload_store_poster(p_name text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $$
 SELECT CASE WHEN p_name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|png|webp)$'
 THEN bees_port_trial_1130.is_current_staff() IS TRUE AND EXISTS (
 SELECT 1 FROM bees_port_trial_1130.staff_profiles sp JOIN bees_port_trial_1130.stores s ON s.id=split_part(p_name,'/',1)::uuid
 WHERE sp.id=auth.uid() AND sp.active AND sp.retired_at IS NULL
 AND (sp.role='super_admin' OR (sp.role='store_admin' AND s.active AND EXISTS (
 SELECT 1 FROM bees_port_trial_1130.bees_store_management_grants g WHERE g.staff_id=sp.id AND g.store_id=s.id)))
 ) ELSE false END;
$$;
REVOKE ALL ON FUNCTION bees_port_trial_1130.bees_can_upload_store_poster(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION bees_port_trial_1130.bees_can_upload_store_poster(text) TO authenticated;

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA bees_port_trial_1130 FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.bees_port_1130_bees_permission_effective_v1() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_bees_permission_effective_v1(); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_bees_permission_effective_v1() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_bees_permission_effective_v1() TO authenticated;
CREATE FUNCTION public.bees_port_1130_bees_permission_self_v1() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_bees_permission_self_v1(); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_bees_permission_self_v1() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_bees_permission_self_v1() TO authenticated;
CREATE FUNCTION public.bees_port_1130_bees_permission_staff_list_v1() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_bees_permission_staff_list_v1(); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_bees_permission_staff_list_v1() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_bees_permission_staff_list_v1() TO authenticated;
CREATE FUNCTION public.bees_port_1130_bees_permission_list_v1(p_staff_id uuid) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_bees_permission_list_v1(p_staff_id); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_bees_permission_list_v1(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_bees_permission_list_v1(uuid) TO authenticated;
CREATE FUNCTION public.bees_port_1130_bees_managed_store_list(p_staff_id uuid) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_bees_managed_store_list(p_staff_id); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_bees_managed_store_list(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_bees_managed_store_list(uuid) TO authenticated;
CREATE FUNCTION public.bees_port_1130_bees_staff_information_list_v1() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_bees_staff_information_list_v1(); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_bees_staff_information_list_v1() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_bees_staff_information_list_v1() TO authenticated;
CREATE FUNCTION public.bees_port_1130_bees_update_staff_information_v1(p_staff_id uuid,p_patch jsonb,p_expected jsonb) RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_bees_update_staff_information_v1(p_staff_id,p_patch,p_expected); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_bees_update_staff_information_v1(uuid,jsonb,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_bees_update_staff_information_v1(uuid,jsonb,jsonb) TO authenticated;
CREATE FUNCTION public.bees_port_1130_bees_staff_access_editor_list_v1() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_bees_staff_access_editor_list_v1(); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_bees_staff_access_editor_list_v1() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_bees_staff_access_editor_list_v1() TO authenticated;
CREATE FUNCTION public.bees_port_1130_bees_save_staff_access_editor_v1(p_staff_id uuid,p_role text,p_store_id uuid,p_active boolean,p_expected jsonb) RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_bees_save_staff_access_editor_v1(p_staff_id,p_role,p_store_id,p_active,p_expected); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_bees_save_staff_access_editor_v1(uuid,text,uuid,boolean,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_bees_save_staff_access_editor_v1(uuid,text,uuid,boolean,jsonb) TO authenticated;
CREATE FUNCTION public.bees_port_1130_bees_set_permission(p_staff_id uuid, p_permission text, p_enabled boolean) RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_bees_set_permission(p_staff_id,p_permission,p_enabled); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_bees_set_permission(uuid,text,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_bees_set_permission(uuid,text,boolean) TO authenticated;
CREATE FUNCTION public.bees_port_1130_bees_set_managed_store(p_staff_id uuid,p_store_id uuid,p_enabled boolean) RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_bees_set_managed_store(p_staff_id,p_store_id,p_enabled); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_bees_set_managed_store(uuid,uuid,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_bees_set_managed_store(uuid,uuid,boolean) TO authenticated;
CREATE FUNCTION public.bees_port_1130_set_card_activation_permission_v3(p_staff_id uuid,p_store_id uuid,p_enabled boolean) RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_set_card_activation_permission_v3(p_staff_id,p_store_id,p_enabled); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_set_card_activation_permission_v3(uuid,uuid,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_set_card_activation_permission_v3(uuid,uuid,boolean) TO authenticated;
CREATE FUNCTION public.bees_port_1130_set_staff_encounter_permission(p_staff_id uuid,p_enabled boolean) RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_set_staff_encounter_permission(p_staff_id,p_enabled); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_set_staff_encounter_permission(uuid,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_set_staff_encounter_permission(uuid,boolean) TO authenticated;
CREATE FUNCTION public.bees_port_1130_admin_save_store_profile(p_store_id uuid, p_profile jsonb) RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_admin_save_store_profile(p_store_id,p_profile); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_admin_save_store_profile(uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_admin_save_store_profile(uuid,jsonb) TO authenticated;
CREATE FUNCTION public.bees_port_1130_admin_save_store_upcoming_event(p_store_id uuid, p_event jsonb) RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_admin_save_store_upcoming_event(p_store_id,p_event); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_admin_save_store_upcoming_event(uuid,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_admin_save_store_upcoming_event(uuid,jsonb) TO authenticated;
CREATE FUNCTION public.bees_port_1130_admin_store_update_details_v540(p_store_id uuid, p_name text, p_links jsonb) RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_admin_store_update_details_v540(p_store_id,p_name,p_links); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_admin_store_update_details_v540(uuid,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_admin_store_update_details_v540(uuid,text,jsonb) TO authenticated;
CREATE FUNCTION public.bees_port_1130_manage_store_settings(p_store_id uuid, p_visit_points integer, p_active boolean) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_manage_store_settings(p_store_id,p_visit_points,p_active); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_manage_store_settings(uuid,integer,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_manage_store_settings(uuid,integer,boolean) TO authenticated;
CREATE FUNCTION public.bees_port_1130_bees_store_editor_snapshot_v1(p_store_id uuid) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_bees_store_editor_snapshot_v1(p_store_id); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_bees_store_editor_snapshot_v1(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_bees_store_editor_snapshot_v1(uuid) TO authenticated;
CREATE FUNCTION public.bees_port_1130_bees_store_editor_list_v1() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_bees_store_editor_list_v1(); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_bees_store_editor_list_v1() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_bees_store_editor_list_v1() TO authenticated;
CREATE FUNCTION public.bees_port_1130_bees_save_store_editor_v1(p_store_id uuid,p_patch jsonb,p_expected jsonb) RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_bees_save_store_editor_v1(p_store_id,p_patch,p_expected); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_bees_save_store_editor_v1(uuid,jsonb,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_bees_save_store_editor_v1(uuid,jsonb,jsonb) TO authenticated;
CREATE FUNCTION public.bees_port_1130_bees_set_store_editor_active_v1(p_store_id uuid,p_enabled boolean,p_expected_active boolean) RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_bees_set_store_editor_active_v1(p_store_id,p_enabled,p_expected_active); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_bees_set_store_editor_active_v1(uuid,boolean,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_bees_set_store_editor_active_v1(uuid,boolean,boolean) TO authenticated;
CREATE FUNCTION public.bees_port_1130_admin_staff_directory() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_admin_staff_directory(); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_admin_staff_directory() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_admin_staff_directory() TO authenticated;
CREATE FUNCTION public.bees_port_1130_admin_update_staff_access(p_staff_id uuid, p_active boolean, p_role text, p_store_id uuid) RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_admin_update_staff_access(p_staff_id,p_active,p_role,p_store_id); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_admin_update_staff_access(uuid,boolean,text,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_admin_update_staff_access(uuid,boolean,text,uuid) TO authenticated;
CREATE FUNCTION public.bees_port_1130_admin_update_staff_access_v2(p_staff_id uuid, p_active boolean, p_role text, p_store_id uuid, p_directory_points_allowed boolean) RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_admin_update_staff_access_v2(p_staff_id,p_active,p_role,p_store_id,p_directory_points_allowed); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_admin_update_staff_access_v2(uuid,boolean,text,uuid,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_admin_update_staff_access_v2(uuid,boolean,text,uuid,boolean) TO authenticated;
CREATE FUNCTION public.bees_port_1130_retire_staff_v1(p_staff_id uuid, p_confirm boolean) RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_retire_staff_v1(p_staff_id,p_confirm); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_retire_staff_v1(uuid,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_retire_staff_v1(uuid,boolean) TO authenticated;
CREATE FUNCTION public.bees_port_1130_list_card_activation_permissions_v3() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_list_card_activation_permissions_v3(); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_list_card_activation_permissions_v3() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_list_card_activation_permissions_v3() TO authenticated;
CREATE FUNCTION public.bees_port_1130_list_staff_encounter_permissions() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_list_staff_encounter_permissions(); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_list_staff_encounter_permissions() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_list_staff_encounter_permissions() TO authenticated;
CREATE FUNCTION public.bees_port_1130_list_staff_work_permissions_v1() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_list_staff_work_permissions_v1(); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_list_staff_work_permissions_v1() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_list_staff_work_permissions_v1() TO authenticated;
CREATE FUNCTION public.bees_port_1130_registered_card_qr_v1(p_card_id uuid, p_card_token text) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_registered_card_qr_v1(p_card_id,p_card_token); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_registered_card_qr_v1(uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_registered_card_qr_v1(uuid,text) TO authenticated;
CREATE OR REPLACE FUNCTION public.bees_port_1130_poster_policy(p_bucket text,p_name text) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$ SELECT p_bucket='bees-port-1130-posters' AND bees_port_trial_1130.bees_can_upload_store_poster(p_name); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_poster_policy(text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_poster_policy(text,text) TO authenticated;
ALTER POLICY bees_port_1130_poster_insert ON storage.objects WITH CHECK (bucket_id='bees-port-1130-posters' AND public.bees_port_1130_poster_policy(bucket_id,name));
NOTIFY pgrst,'reload schema';
COMMIT;
