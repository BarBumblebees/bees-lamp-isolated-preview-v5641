-- REVIEW ONLY. Restores original behavior/ACL. Retains new configuration tables owner-only.
BEGIN;
DROP TRIGGER bees_revoke_managed_stores_on_staff_change ON public.staff_profiles;
DROP TRIGGER bees_revoke_managed_stores_on_store_disable ON public.stores;
DROP TRIGGER bees_reset_individual_permissions ON public.staff_profiles;
DROP TRIGGER bees_reset_encounter_on_access_change ON public.staff_profiles;
CREATE OR REPLACE FUNCTION private.activate_card_with_qr_v1(p_card_token text, p_display_name text, p_store_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_activation jsonb;
BEGIN
  v_activation := public.activate_prepared_card_v3(p_card_token, p_display_name, p_store_id);
  IF v_activation->>'status' = 'active' THEN
    PERFORM private.store_card_qr_token_v1((v_activation->>'card_id')::uuid, p_card_token);
  END IF;
  RETURN v_activation;
END;
$function$;
ALTER FUNCTION private.activate_card_with_qr_v1(p_card_token text, p_display_name text, p_store_id uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION private.activate_card_with_qr_v1(p_card_token text, p_display_name text, p_store_id uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.activate_card_with_qr_v1(p_card_token text, p_display_name text, p_store_id uuid) TO postgres;
GRANT EXECUTE ON FUNCTION private.activate_card_with_qr_v1(p_card_token text, p_display_name text, p_store_id uuid) TO authenticated;
CREATE OR REPLACE FUNCTION private.admin_update_staff_access_v2(p_staff_id uuid, p_active boolean, p_role text, p_store_id uuid, p_directory_points_allowed boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  -- Reuse the existing top-level role, current session and target validation.
  PERFORM public.admin_update_staff_access(p_staff_id, p_active, p_role, p_store_id);
  IF p_directory_points_allowed IS TRUE THEN
    IF p_active IS NOT TRUE OR p_role <> 'store_admin' OR p_store_id IS NULL THEN
      RAISE EXCEPTION '担当店舗のある有効な店舗管理者に許可できます' USING ERRCODE = '22023';
    END IF;
    INSERT INTO private.directory_point_grants(staff_id, store_id)
    VALUES (p_staff_id, p_store_id)
    ON CONFLICT (staff_id) DO UPDATE SET store_id = EXCLUDED.store_id;
  ELSE
    DELETE FROM private.directory_point_grants WHERE staff_id = p_staff_id;
  END IF;
  RETURN true;
END;
$function$;
ALTER FUNCTION private.admin_update_staff_access_v2(p_staff_id uuid, p_active boolean, p_role text, p_store_id uuid, p_directory_points_allowed boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION private.admin_update_staff_access_v2(p_staff_id uuid, p_active boolean, p_role text, p_store_id uuid, p_directory_points_allowed boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.admin_update_staff_access_v2(p_staff_id uuid, p_active boolean, p_role text, p_store_id uuid, p_directory_points_allowed boolean) TO postgres;
GRANT EXECUTE ON FUNCTION private.admin_update_staff_access_v2(p_staff_id uuid, p_active boolean, p_role text, p_store_id uuid, p_directory_points_allowed boolean) TO authenticated;
CREATE OR REPLACE FUNCTION private.allowed_card_activation_stores()
 RETURNS SETOF stores
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT s.* FROM public.stores s
  JOIN public.staff_profiles sp ON sp.id = auth.uid()
  WHERE s.active IS TRUE AND sp.active IS TRUE AND sp.retired_at IS NULL
    AND public.is_shop_staff() IS TRUE
    AND (sp.role = 'super_admin' OR s.id = sp.default_store_id)
    AND private.card_activation_is_allowed(sp.id, sp.role, s.id);
$function$;
ALTER FUNCTION private.allowed_card_activation_stores() OWNER TO postgres;
REVOKE ALL ON FUNCTION private.allowed_card_activation_stores() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.allowed_card_activation_stores() TO postgres;
CREATE OR REPLACE FUNCTION private.award_encounter_point_checked_v2(p_card_token text, p_directory_card_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_staff_id uuid := auth.uid();
  v_staff_name text;
  v_member_id uuid;
  v_business_day date := ((pg_catalog.now() AT TIME ZONE 'Asia/Tokyo') - INTERVAL '8 hours')::date;
  v_tx_id uuid;
BEGIN
  IF v_staff_id IS NULL THEN
    RAISE EXCEPTION 'スタッフとしてログインしてください' USING ERRCODE='42501';
  END IF;

  -- Consult current DB permission on EVERY award, including after an admin revokes it.
  SELECT COALESCE(sp.encounter_public_name,sp.display_name) INTO v_staff_name
  FROM public.staff_profiles sp
  WHERE sp.id = v_staff_id AND sp.encounter_points_enabled IS TRUE AND sp.active IS TRUE;

  IF NOT FOUND THEN
    RAISE EXCEPTION '遭遇ポイント付与権限がありません' USING ERRCODE='42501';
  END IF;

  IF NOT private.is_staff_business_session_current() THEN
    RAISE EXCEPTION '営業日が切り替わりました。再ログインしてください' USING ERRCODE='42501';
  END IF;

  IF p_directory_card_id IS NULL AND (p_card_token IS NULL OR p_card_token !~ '^[a-zA-Z0-9_-]{43}$') THEN
    RAISE EXCEPTION 'カード情報を確認してください' USING ERRCODE='22023';
  END IF;

  -- Serialize operations for the same member after resolving the card.
  SELECT m.id INTO v_member_id
  FROM private.member_card_credentials c
  JOIN public.members m ON m.id = c.member_id
  WHERE (CASE WHEN p_directory_card_id IS NULL
      THEN c.token_hash = extensions.digest(p_card_token,'sha256')
      ELSE c.id = p_directory_card_id AND c.replaced_by IS NULL
    END)
    AND c.revoked_at IS NULL
  FOR UPDATE OF m;

  IF NOT FOUND THEN
    RAISE EXCEPTION '有効な会員カードが見つかりません' USING ERRCODE='22023';
  END IF;

  IF p_directory_card_id IS NULL THEN
    PERFORM private.require_current_point_card(v_member_id, p_card_token);
  ELSE
    PERFORM private.require_directory_point_card(p_directory_card_id, v_member_id);
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.point_transactions t
    WHERE t.member_id = v_member_id
      AND t.staff_id = v_staff_id
      AND t.kind = 'encounter'
      AND t.encounter_business_date = v_business_day
  ) THEN
    RAISE EXCEPTION 'このスタッフからの遭遇ポイントは当営業日に付与済みです'
      USING ERRCODE='23505';
  END IF;

  INSERT INTO public.point_transactions
    (member_id, store_id, staff_id, kind, delta,
     encounter_business_date, encounter_staff_name)
  VALUES
    (v_member_id, NULL, v_staff_id, 'encounter', 1,
     v_business_day, v_staff_name)
  RETURNING id INTO v_tx_id;

  RETURN v_tx_id;
END;
$function$;
ALTER FUNCTION private.award_encounter_point_checked_v2(p_card_token text, p_directory_card_id uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION private.award_encounter_point_checked_v2(p_card_token text, p_directory_card_id uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.award_encounter_point_checked_v2(p_card_token text, p_directory_card_id uuid) TO postgres;
CREATE OR REPLACE FUNCTION private.award_visit_point_checked_v2(p_member_id uuid, p_store_id uuid, p_card_token text, p_directory_card_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_staff_id uuid := auth.uid();
  v_visit_date date :=
    (
      (now() AT TIME ZONE 'Asia/Tokyo')
      - INTERVAL '8 hours'
    )::date;
  v_visit_points integer;
  v_transaction_id uuid;
BEGIN
  IF v_staff_id IS NULL
     OR NOT public.is_shop_staff() THEN
    RAISE EXCEPTION 'スタッフ権限がありません';
  END IF;

  IF NOT private.is_staff_business_session_current() THEN
    RAISE EXCEPTION '営業日が切り替わったため再ログインしてください';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.staff_profiles sp WHERE sp.id = v_staff_id AND sp.active IS TRUE AND sp.retired_at IS NULL AND (sp.role = 'super_admin' OR sp.default_store_id = p_store_id)) THEN
    RAISE EXCEPTION '担当店舗の操作権限がありません' USING ERRCODE = '42501';
  END IF;

  -- 有効な店舗の付与ポイントを取得
  SELECT visit_points
  INTO v_visit_points
  FROM public.stores
  WHERE id = p_store_id
    AND active = true;

  IF NOT FOUND THEN
    RAISE EXCEPTION '有効な店舗ではありません';
  END IF;

  IF v_visit_points IS NULL
     OR v_visit_points <= 0 THEN
    RAISE EXCEPTION '店舗のポイント設定が不正です';
  END IF;

  -- 同一会員の処理を直列化
  PERFORM 1
  FROM public.members
  WHERE id = p_member_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION '会員が見つかりません' USING ERRCODE = 'BC001';
  END IF;

  IF p_directory_card_id IS NULL THEN
    PERFORM private.require_current_point_card(p_member_id, p_card_token);
  ELSE
    PERFORM private.require_directory_point_card(p_directory_card_id, p_member_id);
  END IF;

  -- 同一店舗・同一営業日の二重付与を防止
  IF EXISTS (
    SELECT 1
    FROM public.point_transactions
    WHERE member_id = p_member_id
      AND store_id = p_store_id
      AND kind = 'visit'
      AND visit_date = v_visit_date
  ) THEN
    RAISE EXCEPTION
      'この営業日の来店ポイントは付与済みです';
  END IF;

  INSERT INTO public.point_transactions (
    member_id,
    store_id,
    staff_id,
    kind,
    delta,
    visit_date
  )
  VALUES (
    p_member_id,
    p_store_id,
    v_staff_id,
    'visit',
    v_visit_points,
    v_visit_date
  )
  RETURNING id INTO v_transaction_id;

  RETURN v_transaction_id;
END;
$function$;
ALTER FUNCTION private.award_visit_point_checked_v2(p_member_id uuid, p_store_id uuid, p_card_token text, p_directory_card_id uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION private.award_visit_point_checked_v2(p_member_id uuid, p_store_id uuid, p_card_token text, p_directory_card_id uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.award_visit_point_checked_v2(p_member_id uuid, p_store_id uuid, p_card_token text, p_directory_card_id uuid) TO postgres;
CREATE OR REPLACE FUNCTION private.card_activation_is_allowed(p_staff_id uuid, p_role text, p_store_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT CASE
    WHEN p_role IN ('super_admin', 'store_admin') THEN NOT EXISTS (
      SELECT 1 FROM private.card_activation_admin_denials d WHERE d.staff_id = p_staff_id
    )
    WHEN p_role = 'staff' THEN EXISTS (
      SELECT 1 FROM private.card_activation_grants g
      WHERE g.staff_id = p_staff_id AND g.store_id = p_store_id
    )
    ELSE false
  END;
$function$;
ALTER FUNCTION private.card_activation_is_allowed(p_staff_id uuid, p_role text, p_store_id uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION private.card_activation_is_allowed(p_staff_id uuid, p_role text, p_store_id uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.card_activation_is_allowed(p_staff_id uuid, p_role text, p_store_id uuid) TO postgres;
CREATE OR REPLACE FUNCTION private.list_registered_cards_v2(p_query text, p_kind text, p_offset integer, p_status text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_store uuid := private.registered_card_store_scope();
  v_query text := lower(btrim(coalesce(p_query, '')));
  v_number integer;
  v_result jsonb;
BEGIN
  IF char_length(v_query) > 80 OR p_kind IS NULL OR
     p_kind NOT IN ('all', 'reserved', 'general', 'legacy') OR
     p_status IS NULL OR p_status NOT IN ('active','revoked') OR p_offset IS NULL OR p_offset < 0 THEN
    RAISE EXCEPTION '検索条件を確認してください' USING ERRCODE = '22023';
  END IF;
  IF v_query ~ '^(no[.] ?)?[0-9]{1,6}$' THEN
    v_number := regexp_replace(v_query, '[^0-9]', '', 'g')::integer;
  END IF;
  WITH page AS (
    SELECT c.id, c.member_id, c.card_number, c.issued_at, c.issued_store_id, c.issued_by, c.revoked_at, m.display_name
    FROM private.member_card_credentials c
    JOIN public.members m ON m.id = c.member_id
    WHERE c.replaced_by IS NULL
      AND ((c.revoked_at IS NULL) = (p_status = 'active'))
      AND (v_store IS NULL OR c.issued_store_id = v_store)
      AND (p_kind = 'all'
        OR (p_kind = 'reserved' AND c.card_number BETWEEN 1 AND 100)
        OR (p_kind = 'general' AND c.card_number >= 101)
        OR (p_kind = 'legacy' AND c.card_number IS NULL))
      AND (v_query = '' OR c.card_number = v_number OR strpos(lower(m.display_name), v_query) > 0)
    ORDER BY c.card_number ASC NULLS LAST, c.id
    LIMIT 31 OFFSET p_offset
  )
  SELECT jsonb_build_object(
    'scope_store_name', (SELECT name FROM public.stores WHERE id = v_store),
    'has_more', (SELECT count(*) > 30 FROM page),
    'cards', coalesce(jsonb_agg(jsonb_build_object(
      'id', c.id, 'card_number', lpad(c.card_number::text, 6, '0'),
      'display_name', c.display_name, 'issued_at', c.issued_at, 'revoked_at', c.revoked_at,
      'store_name', s.name, 'staff_name', sp.display_name,
      'customer_note', coalesce(note.note, ''),
      'balance', (SELECT coalesce(sum(t.delta), 0) FROM public.point_transactions t WHERE t.member_id = c.member_id)
    ) ORDER BY c.card_number ASC NULLS LAST, c.id), '[]'::jsonb))
  INTO v_result
  FROM (SELECT * FROM page ORDER BY card_number ASC NULLS LAST, id LIMIT 30) c
  LEFT JOIN public.stores s ON s.id = c.issued_store_id
  LEFT JOIN public.staff_profiles sp ON sp.id = c.issued_by
  LEFT JOIN private.member_customer_notes note ON note.member_id = c.member_id;
  RETURN v_result;
END;
$function$;
ALTER FUNCTION private.list_registered_cards_v2(p_query text, p_kind text, p_offset integer, p_status text) OWNER TO postgres;
REVOKE ALL ON FUNCTION private.list_registered_cards_v2(p_query text, p_kind text, p_offset integer, p_status text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.list_registered_cards_v2(p_query text, p_kind text, p_offset integer, p_status text) TO postgres;
GRANT EXECUTE ON FUNCTION private.list_registered_cards_v2(p_query text, p_kind text, p_offset integer, p_status text) TO authenticated;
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
$function$;
ALTER FUNCTION private.list_staff_work_permissions_v1() OWNER TO postgres;
REVOKE ALL ON FUNCTION private.list_staff_work_permissions_v1() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.list_staff_work_permissions_v1() TO postgres;
GRANT EXECUTE ON FUNCTION private.list_staff_work_permissions_v1() TO authenticated;
CREATE OR REPLACE FUNCTION private.manage_card_directory_points_v1(p_card_id uuid, p_action text, p_store_id uuid DEFAULT NULL::uuid, p_request_id uuid DEFAULT NULL::uuid, p_total_yen integer DEFAULT NULL::integer, p_redeem_points integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_role text;
  v_scope_store uuid;
  v_card record;
BEGIN
  -- Keep the role, assigned store and grant stable for the transaction.
  -- Staff settings update the profile row before the grant.
  SELECT sp.role, sp.default_store_id INTO v_role, v_scope_store
  FROM public.staff_profiles sp
  WHERE sp.id = auth.uid() AND sp.active IS TRUE AND sp.retired_at IS NULL
  FOR SHARE OF sp;
  IF NOT FOUND OR public.is_shop_staff() IS DISTINCT FROM true THEN
    RAISE EXCEPTION '管理者として当営業日にログインしてください' USING ERRCODE = 'BC003';
  END IF;
  IF v_role = 'super_admin' THEN
    v_scope_store := NULL;
  ELSIF v_role = 'store_admin' THEN
    PERFORM 1
    FROM private.directory_point_grants g
    JOIN public.stores s ON s.id = g.store_id AND s.active IS TRUE
    WHERE g.staff_id = auth.uid() AND g.store_id = v_scope_store
    FOR SHARE OF g, s;
    IF NOT FOUND THEN
      RAISE EXCEPTION '一覧からのポイント操作は許可されていません' USING ERRCODE = 'BC003';
    END IF;
  ELSE
    RAISE EXCEPTION '一覧からのポイント操作は許可されていません' USING ERRCODE = 'BC003';
  END IF;

  IF p_action IS NULL OR p_action NOT IN ('select', 'visit', 'encounter', 'checkout') THEN
    RAISE EXCEPTION 'ポイント操作を確認してください' USING ERRCODE = '22023';
  END IF;
  IF p_action IN ('visit', 'checkout') AND v_scope_store IS NOT NULL
     AND p_store_id IS DISTINCT FROM v_scope_store THEN
    RAISE EXCEPTION '担当店舗のみポイント操作ができます' USING ERRCODE = 'BC003';
  END IF;

  SELECT c.member_id, c.card_number, c.issued_at, c.issued_store_id, c.issued_by, m.display_name
  INTO v_card
  FROM private.member_card_credentials c
  JOIN public.members m ON m.id = c.member_id
  WHERE c.id = p_card_id AND c.revoked_at IS NULL AND c.replaced_by IS NULL
    AND (v_scope_store IS NULL OR c.issued_store_id = v_scope_store);
  IF NOT FOUND THEN
    RAISE EXCEPTION '操作できる有効なカードが見つかりません。一覧を更新してください' USING ERRCODE = 'BC001';
  END IF;

  CASE p_action
    WHEN 'visit' THEN
      RETURN to_jsonb(private.award_visit_point_checked_v2(v_card.member_id, p_store_id, NULL, p_card_id));
    WHEN 'encounter' THEN
      RETURN to_jsonb(private.award_encounter_point_checked_v2(NULL, p_card_id));
    WHEN 'checkout' THEN
      RETURN private.process_checkout_once_checked_v2(
        p_request_id, v_card.member_id, p_store_id, p_total_yen, p_redeem_points, NULL, p_card_id);
    ELSE
      RETURN jsonb_build_object(
        'member_id', v_card.member_id, 'display_name', v_card.display_name,
        'balance', (SELECT coalesce(sum(t.delta), 0) FROM public.point_transactions t WHERE t.member_id = v_card.member_id),
        'card_number', lpad(v_card.card_number::text, 6, '0'), 'issued_at', v_card.issued_at,
        'issued_store_name', (SELECT s.name FROM public.stores s WHERE s.id = v_card.issued_store_id),
        'issued_staff_name', (SELECT sp.display_name FROM public.staff_profiles sp WHERE sp.id = v_card.issued_by),
        'operation_store_id', v_scope_store,
        'history', (
          SELECT coalesce(jsonb_agg(jsonb_build_object(
            'kind', h.kind, 'delta', h.delta, 'created_at', h.created_at,
            'store', s.name, 'encounter_staff_name', h.encounter_staff_name
          ) ORDER BY h.created_at DESC, h.id DESC), '[]'::jsonb)
          FROM (
            SELECT t.id, t.kind, t.delta, t.created_at, t.store_id, t.encounter_staff_name
            FROM public.point_transactions t
            WHERE t.member_id = v_card.member_id AND (v_scope_store IS NULL OR t.store_id = v_scope_store
              OR (t.kind = 'encounter' AND t.staff_id = auth.uid()))
            ORDER BY t.created_at DESC, t.id DESC LIMIT 20
          ) h LEFT JOIN public.stores s ON s.id = h.store_id
        )
      );
  END CASE;
END;
$function$;
ALTER FUNCTION private.manage_card_directory_points_v1(p_card_id uuid, p_action text, p_store_id uuid, p_request_id uuid, p_total_yen integer, p_redeem_points integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION private.manage_card_directory_points_v1(p_card_id uuid, p_action text, p_store_id uuid, p_request_id uuid, p_total_yen integer, p_redeem_points integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.manage_card_directory_points_v1(p_card_id uuid, p_action text, p_store_id uuid, p_request_id uuid, p_total_yen integer, p_redeem_points integer) TO postgres;
GRANT EXECUTE ON FUNCTION private.manage_card_directory_points_v1(p_card_id uuid, p_action text, p_store_id uuid, p_request_id uuid, p_total_yen integer, p_redeem_points integer) TO authenticated;
CREATE OR REPLACE FUNCTION private.manage_registered_card_v1(p_card_id uuid, p_action text, p_value text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_store uuid := private.registered_card_store_scope();
  v_member uuid;
  v_card private.member_card_credentials%ROWTYPE;
  v_name text;
  v_hash bytea;
  v_new uuid;
BEGIN
  IF p_action IS NULL OR p_action NOT IN ('rename', 'revoke', 'reissue', 'delete') THEN
    RAISE EXCEPTION '操作を確認してください' USING ERRCODE = '22023';
  END IF;
  IF p_action = 'delete' THEN
    -- The scope function returns NULL only for an active super admin.
    IF v_store IS NOT NULL THEN
      RAISE EXCEPTION 'カードの完全削除は最高管理責任者のみ行えます' USING ERRCODE = '42501';
    END IF;
    IF p_value IS DISTINCT FROM 'confirm_permanent_deletion' THEN
      RAISE EXCEPTION '完全削除の確認が必要です' USING ERRCODE = '22023';
    END IF;
  ELSIF p_action = 'rename' THEN
    v_name := regexp_replace(p_value, '^[[:space:]　]+|[[:space:]　]+$', '', 'g');
    IF v_name IS NULL OR char_length(v_name) NOT BETWEEN 1 AND 8 OR v_name ~ '[[:cntrl:]]' THEN
      RAISE EXCEPTION 'お客様のお名前は改行なしの1〜8文字で入力してください' USING ERRCODE = '22023';
    END IF;
  ELSIF p_action = 'reissue' THEN
    IF p_value IS NULL OR p_value !~ '^[A-Za-z0-9_-]{43}$' THEN
      RAISE EXCEPTION '新しいカード専用URLを確認してください' USING ERRCODE = '22023';
    END IF;
    v_hash := extensions.digest(p_value, 'sha256');
  END IF;

  SELECT c.member_id INTO v_member
  FROM private.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id IS NOT NULL
    AND (v_store IS NULL OR c.issued_store_id = v_store);
  IF NOT FOUND THEN
    RAISE EXCEPTION '操作できるカードが見つかりません' USING ERRCODE = '42501';
  END IF;

  -- Use the same member-first lock order as point operations.
  PERFORM 1 FROM public.members m WHERE m.id = v_member FOR UPDATE;
  v_store := private.registered_card_store_scope();
  IF p_action = 'delete' AND v_store IS NOT NULL THEN
    RAISE EXCEPTION 'カードの完全削除は最高管理責任者のみ行えます' USING ERRCODE = '42501';
  END IF;
  SELECT c.* INTO v_card
  FROM private.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id = v_member
    AND (v_store IS NULL OR c.issued_store_id = v_store)
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION '操作できるカードが見つかりません' USING ERRCODE = '42501';
  END IF;

  IF v_card.replaced_by IS NOT NULL THEN
    IF p_action = 'reissue' AND EXISTS (
      SELECT 1 FROM private.member_card_credentials c
      WHERE c.id = v_card.replaced_by AND c.token_hash = v_hash AND c.revoked_at IS NULL
    ) THEN
      RETURN jsonb_build_object('status','reissued','replayed',true);
    END IF;
    RAISE EXCEPTION 'このカードは再発行済みです。一覧を更新して最新のカードを確認してください' USING ERRCODE = '22023';
  END IF;

  IF p_action = 'rename' THEN
    UPDATE public.members SET display_name = v_name WHERE id = v_member;
    RETURN jsonb_build_object('status','renamed','display_name',v_name);
  END IF;

  IF p_action = 'revoke' THEN
    UPDATE private.member_card_credentials
    SET revoked_at = now() WHERE id = v_card.id AND revoked_at IS NULL;
    RETURN jsonb_build_object('status','revoked');
  END IF;

  IF EXISTS (SELECT 1 FROM private.member_card_credentials c
             WHERE c.member_id = v_member AND c.id <> v_card.id AND c.revoked_at IS NULL) THEN
    RAISE EXCEPTION 'この会員には別の有効なカードがあります。一覧を更新してください' USING ERRCODE = '22023';
  END IF;
  IF p_action = 'delete' THEN
    -- The member foreign keys cascade to credentials (including replaced cards) and notes.
    DELETE FROM public.checkout_requests WHERE member_id = v_member;
    DELETE FROM public.point_transactions WHERE member_id = v_member;
    DELETE FROM public.members WHERE id = v_member;
    RETURN jsonb_build_object('status','deleted', 'member_id', v_member);
  END IF;
  IF EXISTS (SELECT 1 FROM private.member_card_credentials c WHERE c.token_hash = v_hash) THEN
    RAISE EXCEPTION 'このURLは使用済みです。新しいURLを作成してください' USING ERRCODE = '22023';
  END IF;

  -- Transfer the unique number atomically and keep the original issuance metadata.
  UPDATE private.member_card_credentials
    SET revoked_at = coalesce(revoked_at, now()), card_number = NULL
    WHERE id = v_card.id;
  INSERT INTO private.member_card_credentials
    (member_id, token_hash, created_by, activated_at, card_number, issued_store_id, issued_by, issued_at)
  VALUES
    (v_member, v_hash, auth.uid(), now(), v_card.card_number, v_card.issued_store_id, v_card.issued_by, v_card.issued_at)
  RETURNING id INTO v_new;
  UPDATE private.member_card_credentials SET replaced_by = v_new WHERE id = v_card.id;
  RETURN jsonb_build_object('status','reissued','replayed',false);
END;
$function$;
ALTER FUNCTION private.manage_registered_card_v1(p_card_id uuid, p_action text, p_value text) OWNER TO postgres;
REVOKE ALL ON FUNCTION private.manage_registered_card_v1(p_card_id uuid, p_action text, p_value text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.manage_registered_card_v1(p_card_id uuid, p_action text, p_value text) TO postgres;
GRANT EXECUTE ON FUNCTION private.manage_registered_card_v1(p_card_id uuid, p_action text, p_value text) TO authenticated;
CREATE OR REPLACE FUNCTION private.process_checkout_once_checked_v2(p_request_id uuid, p_member_id uuid, p_store_id uuid, p_total_yen integer, p_redeem_points integer, p_card_token text, p_directory_card_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_staff_id uuid := auth.uid();
  v_old public.checkout_requests%ROWTYPE;
  v_balance bigint;
  v_paid bigint;
  v_earned integer;
BEGIN
  IF v_staff_id IS NULL
     OR NOT public.is_shop_staff() THEN
    RAISE EXCEPTION 'スタッフ権限がありません';
  END IF;

  IF NOT private.is_staff_business_session_current() THEN
    RAISE EXCEPTION '営業日が切り替わったため再ログインしてください';
  END IF;

  IF p_request_id IS NULL
     OR p_member_id IS NULL
     OR p_store_id IS NULL
     OR p_total_yen IS NULL
     OR p_redeem_points IS NULL
     OR p_total_yen < 0
     OR p_redeem_points < 0
     OR p_redeem_points > p_total_yen
     OR p_redeem_points % 10 <> 0 THEN
    RAISE EXCEPTION '会計データが不正です';
  END IF;

  -- 同じ受付IDの同時実行を防止
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(
      p_request_id::text, 0
    )
  );

  -- 同一会員の会計を直列化
  PERFORM 1
  FROM public.members
  WHERE id = p_member_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION '会員が見つかりません' USING ERRCODE = 'BC002';
  END IF;

  -- すでに処理した会計か確認
  SELECT *
  INTO v_old
  FROM public.checkout_requests
  WHERE request_id = p_request_id;

  IF FOUND THEN
    IF v_old.member_id IS DISTINCT FROM p_member_id
       OR v_old.store_id IS DISTINCT FROM p_store_id
       OR v_old.staff_id IS DISTINCT FROM v_staff_id
       OR v_old.total_yen IS DISTINCT FROM p_total_yen
       OR v_old.redeemed_points IS DISTINCT FROM p_redeem_points THEN
      RAISE EXCEPTION '受付IDが別の会計で使用されています';
    END IF;

    RETURN jsonb_build_object(
      'replayed', true,
      'paid_yen',
        v_old.total_yen - v_old.redeemed_points,
      'redeemed_points', v_old.redeemed_points,
      'earned_points', v_old.earned_points,
      'balance_after', v_old.balance_after
    );
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.staff_profiles sp WHERE sp.id = v_staff_id AND sp.active IS TRUE AND sp.retired_at IS NULL AND (sp.role = 'super_admin' OR sp.default_store_id = p_store_id)) THEN
    RAISE EXCEPTION '担当店舗の操作権限がありません' USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.stores
    WHERE id = p_store_id
      AND active = true
  ) THEN
    RAISE EXCEPTION '有効な店舗ではありません';
  END IF;

  IF p_directory_card_id IS NULL THEN
    PERFORM private.require_current_point_card(p_member_id, p_card_token);
  ELSE
    PERFORM private.require_directory_point_card(p_directory_card_id, p_member_id);
  END IF;

  SELECT COALESCE(SUM(delta), 0)
  INTO v_balance
  FROM public.point_transactions
  WHERE member_id = p_member_id;

  IF p_redeem_points > v_balance THEN
    RAISE EXCEPTION 'ポイント残高が不足しています';
  END IF;

  -- 支払100円ごとに5ポイント付与
  v_paid := p_total_yen::bigint - p_redeem_points;
  v_earned := ((v_paid / 100) * 5)::integer;

  IF p_redeem_points > 0 THEN
    INSERT INTO public.point_transactions (
      member_id, store_id, staff_id,
      kind, delta
    )
    VALUES (
      p_member_id, p_store_id, v_staff_id,
      'redeem', -p_redeem_points
    );
  END IF;

  IF v_earned > 0 THEN
    INSERT INTO public.point_transactions (
      member_id, store_id, staff_id,
      kind, delta
    )
    VALUES (
      p_member_id, p_store_id, v_staff_id,
      'earn', v_earned
    );
  END IF;

  -- 受付IDと処理結果を保存
  INSERT INTO public.checkout_requests (
    request_id, member_id, store_id,
    staff_id, total_yen,
    redeemed_points, earned_points,
    balance_after
  )
  VALUES (
    p_request_id, p_member_id, p_store_id,
    v_staff_id, p_total_yen,
    p_redeem_points, v_earned,
    v_balance - p_redeem_points + v_earned
  );

  RETURN jsonb_build_object(
    'replayed', false,
    'paid_yen', v_paid,
    'redeemed_points', p_redeem_points,
    'earned_points', v_earned,
    'balance_after',
      v_balance - p_redeem_points + v_earned
  );
END;
$function$;
ALTER FUNCTION private.process_checkout_once_checked_v2(p_request_id uuid, p_member_id uuid, p_store_id uuid, p_total_yen integer, p_redeem_points integer, p_card_token text, p_directory_card_id uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION private.process_checkout_once_checked_v2(p_request_id uuid, p_member_id uuid, p_store_id uuid, p_total_yen integer, p_redeem_points integer, p_card_token text, p_directory_card_id uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.process_checkout_once_checked_v2(p_request_id uuid, p_member_id uuid, p_store_id uuid, p_total_yen integer, p_redeem_points integer, p_card_token text, p_directory_card_id uuid) TO postgres;
CREATE OR REPLACE FUNCTION private.registered_card_activity_v2(p_card_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_store uuid := private.registered_card_store_scope();
  v_member uuid;
BEGIN
  SELECT c.member_id INTO v_member
  FROM private.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id IS NOT NULL AND c.replaced_by IS NULL
    AND (v_store IS NULL OR c.issued_store_id = v_store);
  IF NOT FOUND THEN
    RAISE EXCEPTION '表示できる登録済みカードが見つかりません' USING ERRCODE = '42501';
  END IF;

  RETURN jsonb_build_object(
    'visits', (
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'store_name', visit.store_name, 'count', visit.total, 'last_at', visit.last_at
      ) ORDER BY visit.store_name, visit.store_id), '[]'::jsonb)
      FROM (
        SELECT t.store_id, s.name as store_name, count(*) AS total, max(t.created_at) AS last_at
        FROM public.point_transactions t LEFT JOIN public.stores s ON s.id = t.store_id
        WHERE t.member_id = v_member AND t.kind = 'visit' AND (v_store IS NULL OR t.store_id = v_store)
        GROUP BY t.store_id, s.name
      ) visit
    ),
    'encounter_count', CASE WHEN v_store IS NULL THEN (
      SELECT count(*) FROM public.point_transactions t WHERE t.member_id = v_member AND t.kind = 'encounter'
    ) END,
    'history', (
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'kind', h.kind, 'delta', h.delta, 'created_at', h.created_at,
        'store_name', s.name, 'encounter_staff_name', h.encounter_staff_name
      ) ORDER BY h.created_at DESC, h.id DESC), '[]'::jsonb)
      FROM (
        SELECT t.id, t.kind, t.delta, t.created_at, t.store_id, t.encounter_staff_name
        FROM public.point_transactions t
        WHERE t.member_id = v_member AND (v_store IS NULL OR (t.store_id = v_store AND t.kind <> 'encounter'))
        ORDER BY t.created_at DESC, t.id DESC LIMIT 20
      ) h LEFT JOIN public.stores s ON s.id = h.store_id
    )
  );
END;
$function$;
ALTER FUNCTION private.registered_card_activity_v2(p_card_id uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION private.registered_card_activity_v2(p_card_id uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.registered_card_activity_v2(p_card_id uuid) TO postgres;
GRANT EXECUTE ON FUNCTION private.registered_card_activity_v2(p_card_id uuid) TO authenticated;
CREATE OR REPLACE FUNCTION private.registered_card_qr_v1(p_card_id uuid, p_card_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_scope uuid := private.registered_card_store_scope();
  v_hash bytea;
  v_saved text;
BEGIN
  SELECT c.token_hash INTO v_hash FROM private.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id IS NOT NULL AND c.revoked_at IS NULL
    AND c.replaced_by IS NULL AND (v_scope IS NULL OR c.issued_store_id = v_scope)
  FOR SHARE OF c;
  IF NOT FOUND THEN
    RAISE EXCEPTION '表示できる有効なカードが見つかりません' USING ERRCODE = '42501';
  END IF;

  IF p_card_token IS NOT NULL THEN
    PERFORM private.store_card_qr_token_v1(p_card_id, p_card_token);
    RETURN jsonb_build_object('status', 'ready', 'card_token', p_card_token);
  END IF;

  SELECT extensions.pgp_sym_decrypt(q.ciphertext, private.card_qr_key_v1()) INTO v_saved
  FROM private.card_qr_tokens_v1 q WHERE q.card_id = p_card_id;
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
ALTER FUNCTION private.registered_card_qr_v1(p_card_id uuid, p_card_token text) OWNER TO postgres;
REVOKE ALL ON FUNCTION private.registered_card_qr_v1(p_card_id uuid, p_card_token text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.registered_card_qr_v1(p_card_id uuid, p_card_token text) TO postgres;
GRANT EXECUTE ON FUNCTION private.registered_card_qr_v1(p_card_id uuid, p_card_token text) TO authenticated;
CREATE OR REPLACE FUNCTION private.reissue_card_with_qr_v1(p_card_id uuid, p_card_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_reissue jsonb;
  v_replacement uuid;
BEGIN
  v_reissue := private.manage_registered_card_v1(p_card_id, 'reissue', p_card_token);
  IF v_reissue->>'status' = 'reissued' THEN
    SELECT c.replaced_by INTO v_replacement FROM private.member_card_credentials c WHERE c.id = p_card_id;
    PERFORM private.store_card_qr_token_v1(v_replacement, p_card_token);
    DELETE FROM private.card_qr_tokens_v1 WHERE card_id = p_card_id;
  END IF;
  RETURN v_reissue;
END;
$function$;
ALTER FUNCTION private.reissue_card_with_qr_v1(p_card_id uuid, p_card_token text) OWNER TO postgres;
REVOKE ALL ON FUNCTION private.reissue_card_with_qr_v1(p_card_id uuid, p_card_token text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.reissue_card_with_qr_v1(p_card_id uuid, p_card_token text) TO postgres;
GRANT EXECUTE ON FUNCTION private.reissue_card_with_qr_v1(p_card_id uuid, p_card_token text) TO authenticated;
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
$function$;
ALTER FUNCTION private.set_staff_work_permission_v1(p_staff_id uuid, p_permission text, p_enabled boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION private.set_staff_work_permission_v1(p_staff_id uuid, p_permission text, p_enabled boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.set_staff_work_permission_v1(p_staff_id uuid, p_permission text, p_enabled boolean) TO postgres;
GRANT EXECUTE ON FUNCTION private.set_staff_work_permission_v1(p_staff_id uuid, p_permission text, p_enabled boolean) TO authenticated;
CREATE OR REPLACE FUNCTION private.staff_directory_points_access_v1()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT public.is_shop_staff() IS TRUE AND EXISTS (
    SELECT 1
    FROM public.staff_profiles sp
    LEFT JOIN private.directory_point_grants g ON g.staff_id = sp.id AND g.store_id = sp.default_store_id
    LEFT JOIN public.stores s ON s.id = g.store_id AND s.active IS TRUE
    WHERE sp.id = auth.uid() AND sp.active IS TRUE AND sp.retired_at IS NULL
      AND (sp.role = 'super_admin' OR (sp.role = 'store_admin' AND s.id IS NOT NULL))
  );
$function$;
ALTER FUNCTION private.staff_directory_points_access_v1() OWNER TO postgres;
REVOKE ALL ON FUNCTION private.staff_directory_points_access_v1() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.staff_directory_points_access_v1() TO postgres;
GRANT EXECUTE ON FUNCTION private.staff_directory_points_access_v1() TO authenticated;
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
$function$;
ALTER FUNCTION private.staff_for_card_activation_management() OWNER TO postgres;
REVOKE ALL ON FUNCTION private.staff_for_card_activation_management() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.staff_for_card_activation_management() TO postgres;
CREATE OR REPLACE FUNCTION public.activate_prepared_card_v3(p_card_token text, p_display_name text, p_store_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_card_id uuid;
  v_number integer;
  v_member_id uuid;
  v_name text := btrim(p_display_name);
  v_store_name text;
BEGIN
  SELECT s.name INTO v_store_name FROM private.allowed_card_activation_stores() s WHERE s.id = p_store_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'この店舗でカードを有効化する権限がありません' USING ERRCODE = '42501';
  END IF;
  IF v_name IS NULL OR char_length(v_name) NOT BETWEEN 1 AND 8 OR v_name ~ '^[[:space:]　]+$' THEN
    RAISE EXCEPTION 'ニックネームは1〜8文字で入力してください';
  END IF;
  IF p_card_token IS NULL OR p_card_token !~ '^[a-zA-Z0-9_-]{43}$' THEN
    RAISE EXCEPTION '正しいNFCカードを読み取ってください';
  END IF;

  SELECT c.id, c.card_number INTO v_card_id, v_number
  FROM private.member_card_credentials c
  WHERE c.token_hash = extensions.digest(p_card_token, 'sha256')
    AND c.card_number IS NOT NULL AND c.member_id IS NULL AND c.revoked_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION '未登録の準備済みカードを読み取ってください。登録済みの場合は照会し直してください';
  END IF;
  -- Recheck access after waiting for a competing operation on this card.
  IF NOT EXISTS (SELECT 1 FROM private.allowed_card_activation_stores() s WHERE s.id = p_store_id) THEN
    RAISE EXCEPTION 'この店舗でカードを有効化する権限がありません' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.members(display_name) VALUES (v_name) RETURNING id INTO v_member_id;
  UPDATE private.member_card_credentials
  SET member_id = v_member_id, activated_at = now(),
      issued_store_id = p_store_id, issued_by = auth.uid(), issued_at = now()
  WHERE id = v_card_id;
  RETURN jsonb_build_object(
    'status', 'active', 'card_id', v_card_id, 'member_id', v_member_id,
    'display_name', v_name, 'balance', 0, 'card_number', lpad(v_number::text, 6, '0'),
    'issued_store_name', v_store_name, 'issued_at', now()
  );
END;
$function$;
ALTER FUNCTION public.activate_prepared_card_v3(p_card_token text, p_display_name text, p_store_id uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.activate_prepared_card_v3(p_card_token text, p_display_name text, p_store_id uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.activate_prepared_card_v3(p_card_token text, p_display_name text, p_store_id uuid) TO postgres;
GRANT EXECUTE ON FUNCTION public.activate_prepared_card_v3(p_card_token text, p_display_name text, p_store_id uuid) TO authenticated;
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
$function$;
ALTER FUNCTION public.admin_save_store_profile(p_store_id uuid, p_profile jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.admin_save_store_profile(p_store_id uuid, p_profile jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.admin_save_store_profile(p_store_id uuid, p_profile jsonb) TO postgres;
GRANT EXECUTE ON FUNCTION public.admin_save_store_profile(p_store_id uuid, p_profile jsonb) TO authenticated;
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
$function$;
ALTER FUNCTION public.admin_save_store_upcoming_event(p_store_id uuid, p_event jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.admin_save_store_upcoming_event(p_store_id uuid, p_event jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.admin_save_store_upcoming_event(p_store_id uuid, p_event jsonb) TO postgres;
GRANT EXECUTE ON FUNCTION public.admin_save_store_upcoming_event(p_store_id uuid, p_event jsonb) TO authenticated;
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
END;$function$;
ALTER FUNCTION public.admin_store_update_details_v540(p_store_id uuid, p_name text, p_links jsonb) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.admin_store_update_details_v540(p_store_id uuid, p_name text, p_links jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.admin_store_update_details_v540(p_store_id uuid, p_name text, p_links jsonb) TO postgres;
GRANT EXECUTE ON FUNCTION public.admin_store_update_details_v540(p_store_id uuid, p_name text, p_links jsonb) TO authenticated;
CREATE OR REPLACE FUNCTION public.list_registered_cards_v1(p_query text, p_kind text, p_offset integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_store uuid := private.registered_card_store_scope();
  v_query text := lower(btrim(coalesce(p_query, '')));
  v_number integer;
  v_result jsonb;
BEGIN
  IF char_length(v_query) > 80 OR p_kind IS NULL OR
     p_kind NOT IN ('all', 'reserved', 'general', 'legacy') OR p_offset IS NULL OR p_offset < 0 THEN
    RAISE EXCEPTION '検索条件を確認してください' USING ERRCODE = '22023';
  END IF;
  IF v_query ~ '^(no[.] ?)?[0-9]{1,6}$' THEN
    v_number := regexp_replace(v_query, '[^0-9]', '', 'g')::integer;
  END IF;
  WITH page AS (
    SELECT c.id, c.member_id, c.card_number, c.issued_at, c.issued_store_id, c.issued_by, m.display_name
    FROM private.member_card_credentials c
    JOIN public.members m ON m.id = c.member_id
    WHERE c.revoked_at IS NULL
      AND (v_store IS NULL OR c.issued_store_id = v_store)
      AND (p_kind = 'all'
        OR (p_kind = 'reserved' AND c.card_number BETWEEN 1 AND 100)
        OR (p_kind = 'general' AND c.card_number >= 101)
        OR (p_kind = 'legacy' AND c.card_number IS NULL))
      AND (v_query = '' OR c.card_number = v_number OR strpos(lower(m.display_name), v_query) > 0)
    ORDER BY c.card_number ASC NULLS LAST, c.id
    LIMIT 31 OFFSET p_offset
  )
  SELECT jsonb_build_object(
    'scope_store_name', (SELECT name FROM public.stores WHERE id = v_store),
    'has_more', (SELECT count(*) > 30 FROM page),
    'cards', coalesce(jsonb_agg(jsonb_build_object(
      'id', c.id, 'card_number', lpad(c.card_number::text, 6, '0'),
      'display_name', c.display_name, 'issued_at', c.issued_at,
      'store_name', s.name, 'staff_name', sp.display_name,
      'customer_note', coalesce(note.note, ''),
      'balance', (SELECT coalesce(sum(t.delta), 0) FROM public.point_transactions t WHERE t.member_id = c.member_id)
    ) ORDER BY c.card_number ASC NULLS LAST, c.id), '[]'::jsonb))
  INTO v_result
  FROM (SELECT * FROM page ORDER BY card_number ASC NULLS LAST, id LIMIT 30) c
  LEFT JOIN public.stores s ON s.id = c.issued_store_id
  LEFT JOIN public.staff_profiles sp ON sp.id = c.issued_by
  LEFT JOIN private.member_customer_notes note ON note.member_id = c.member_id;
  RETURN v_result;
END;
$function$;
ALTER FUNCTION public.list_registered_cards_v1(p_query text, p_kind text, p_offset integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.list_registered_cards_v1(p_query text, p_kind text, p_offset integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.list_registered_cards_v1(p_query text, p_kind text, p_offset integer) TO postgres;
GRANT EXECUTE ON FUNCTION public.list_registered_cards_v1(p_query text, p_kind text, p_offset integer) TO authenticated;
CREATE OR REPLACE FUNCTION public.manage_store_settings(p_store_id uuid, p_visit_points integer, p_active boolean)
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
  FROM public.staff_profiles s
  WHERE s.id=auth.uid() AND s.active IS TRUE;
  IF v_role IS NULL OR v_role NOT IN ('super_admin','store_admin')
     OR NOT private.is_staff_business_session_current() THEN
    RAISE EXCEPTION '管理者として当営業日にログインしてください' USING ERRCODE='42501';
  END IF;
  IF p_store_id IS NULL OR p_visit_points IS NULL OR
     p_visit_points NOT BETWEEN 1 AND 100000 OR p_active IS NULL THEN
    RAISE EXCEPTION '店舗と1〜100000の来店ポイント数、公開状態を指定してください' USING ERRCODE='22023';
  END IF;
  UPDATE public.stores st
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
$function$;
ALTER FUNCTION public.manage_store_settings(p_store_id uuid, p_visit_points integer, p_active boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.manage_store_settings(p_store_id uuid, p_visit_points integer, p_active boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.manage_store_settings(p_store_id uuid, p_visit_points integer, p_active boolean) TO postgres;
GRANT EXECUTE ON FUNCTION public.manage_store_settings(p_store_id uuid, p_visit_points integer, p_active boolean) TO authenticated;
CREATE OR REPLACE FUNCTION public.prepare_member_cards_v3(p_count integer, p_reserved_number integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_token text;
  v_id uuid;
  v_number integer;
  v_cards jsonb := '[]'::jsonb;
BEGIN
  IF NOT public.is_shop_staff() OR NOT EXISTS (
    SELECT 1 FROM public.staff_profiles WHERE id = auth.uid() AND active AND role = 'super_admin'
  ) THEN
    RAISE EXCEPTION '最高管理責任者のみカードを事前準備できます' USING ERRCODE = '42501';
  END IF;
  IF p_count IS NULL OR p_count NOT BETWEEN 1 AND 30 THEN
    RAISE EXCEPTION '準備枚数は1〜30枚です';
  END IF;
  IF p_reserved_number IS NOT NULL AND (p_count <> 1 OR p_reserved_number NOT BETWEEN 1 AND 100) THEN
    RAISE EXCEPTION '関係者用は1〜100の番号を1枚ずつ指定してください';
  END IF;

  FOR i IN 1..p_count LOOP
    v_number := coalesce(p_reserved_number, nextval('private.member_card_number_seq')::integer);
    v_token := translate(rtrim(encode(extensions.gen_random_bytes(32), 'base64'), '='), '+/', '-_');
    INSERT INTO private.member_card_credentials (member_id, token_hash, created_by, card_number)
    VALUES (NULL, extensions.digest(v_token, 'sha256'), auth.uid(), v_number)
    ON CONFLICT (card_number) DO NOTHING
    RETURNING id INTO v_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'カード番号 No.% は使用済みです', lpad(v_number::text, 6, '0');
    END IF;
    v_cards := v_cards || jsonb_build_array(jsonb_build_object(
      'card_id', v_id, 'card_token', v_token, 'card_number', lpad(v_number::text, 6, '0')
    ));
  END LOOP;
  RETURN jsonb_build_object('count', p_count, 'cards', v_cards);
END;
$function$;
ALTER FUNCTION public.prepare_member_cards_v3(p_count integer, p_reserved_number integer) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.prepare_member_cards_v3(p_count integer, p_reserved_number integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.prepare_member_cards_v3(p_count integer, p_reserved_number integer) TO postgres;
GRANT EXECUTE ON FUNCTION public.prepare_member_cards_v3(p_count integer, p_reserved_number integer) TO authenticated;
CREATE OR REPLACE FUNCTION public.registered_card_activity_v1(p_card_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_store uuid := private.registered_card_store_scope();
  v_member uuid;
BEGIN
  SELECT c.member_id INTO v_member
  FROM private.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id IS NOT NULL AND c.revoked_at IS NULL
    AND (v_store IS NULL OR c.issued_store_id = v_store);
  IF NOT FOUND THEN
    RAISE EXCEPTION '表示できる登録済みカードが見つかりません' USING ERRCODE = '42501';
  END IF;

  RETURN jsonb_build_object(
    'visits', (
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'store_name', visit.store_name, 'count', visit.total, 'last_at', visit.last_at
      ) ORDER BY visit.store_name, visit.store_id), '[]'::jsonb)
      FROM (
        SELECT t.store_id, s.name as store_name, count(*) AS total, max(t.created_at) AS last_at
        FROM public.point_transactions t LEFT JOIN public.stores s ON s.id = t.store_id
        WHERE t.member_id = v_member AND t.kind = 'visit' AND (v_store IS NULL OR t.store_id = v_store)
        GROUP BY t.store_id, s.name
      ) visit
    ),
    'encounter_count', CASE WHEN v_store IS NULL THEN (
      SELECT count(*) FROM public.point_transactions t WHERE t.member_id = v_member AND t.kind = 'encounter'
    ) END,
    'history', (
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'kind', h.kind, 'delta', h.delta, 'created_at', h.created_at,
        'store_name', s.name, 'encounter_staff_name', h.encounter_staff_name
      ) ORDER BY h.created_at DESC, h.id DESC), '[]'::jsonb)
      FROM (
        SELECT t.id, t.kind, t.delta, t.created_at, t.store_id, t.encounter_staff_name
        FROM public.point_transactions t
        WHERE t.member_id = v_member AND (v_store IS NULL OR (t.store_id = v_store AND t.kind <> 'encounter'))
        ORDER BY t.created_at DESC, t.id DESC LIMIT 20
      ) h LEFT JOIN public.stores s ON s.id = h.store_id
    )
  );
END;
$function$;
ALTER FUNCTION public.registered_card_activity_v1(p_card_id uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.registered_card_activity_v1(p_card_id uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.registered_card_activity_v1(p_card_id uuid) TO postgres;
GRANT EXECUTE ON FUNCTION public.registered_card_activity_v1(p_card_id uuid) TO authenticated;
CREATE OR REPLACE FUNCTION public.save_registered_card_note_v1(p_card_id uuid, p_note text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_store uuid := private.registered_card_store_scope();
  v_member uuid;
  v_note text := btrim(coalesce(p_note, ''));
BEGIN
  SELECT c.member_id INTO v_member
  FROM private.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id IS NOT NULL AND c.revoked_at IS NULL
    AND (v_store IS NULL OR c.issued_store_id = v_store)
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION '編集できる登録済みカードが見つかりません' USING ERRCODE = '42501';
  END IF;
  IF char_length(v_note) > 60 OR v_note ~ '[[:cntrl:]]' THEN
    RAISE EXCEPTION 'メモは改行なしの60文字以内で入力してください' USING ERRCODE = '22023';
  END IF;
  IF v_note = '' THEN
    DELETE FROM private.member_customer_notes WHERE member_id = v_member;
  ELSE
    INSERT INTO private.member_customer_notes(member_id, note) VALUES (v_member, v_note)
    ON CONFLICT (member_id) DO UPDATE SET note = EXCLUDED.note;
  END IF;
  RETURN v_note;
END;
$function$;
ALTER FUNCTION public.save_registered_card_note_v1(p_card_id uuid, p_note text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.save_registered_card_note_v1(p_card_id uuid, p_note text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.save_registered_card_note_v1(p_card_id uuid, p_note text) TO postgres;
GRANT EXECUTE ON FUNCTION public.save_registered_card_note_v1(p_card_id uuid, p_note text) TO authenticated;
CREATE OR REPLACE FUNCTION public.set_card_activation_permission_v3(p_staff_id uuid, p_store_id uuid, p_enabled boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF p_enabled IS NULL THEN RAISE EXCEPTION '許可の有無を指定してください'; END IF;
  -- Serialize granting permission with removal of a staff account.
  PERFORM 1 FROM public.staff_profiles sp
  WHERE sp.id = p_staff_id AND sp.retired_at IS NULL
    AND EXISTS (
      SELECT 1 FROM private.staff_for_card_activation_management() allowed
      WHERE allowed.id = sp.id AND allowed.default_store_id = p_store_id
    )
  FOR SHARE OF sp;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'この店舗のスタッフの権限を変更できません' USING ERRCODE = '42501';
  END IF;

  IF p_enabled THEN
    INSERT INTO private.card_activation_grants (staff_id, store_id, granted_by)
    VALUES (p_staff_id, p_store_id, auth.uid())
    ON CONFLICT (staff_id, store_id) DO NOTHING;
  ELSE
    DELETE FROM private.card_activation_grants WHERE staff_id = p_staff_id AND store_id = p_store_id;
  END IF;
  RETURN true;
END;
$function$;
ALTER FUNCTION public.set_card_activation_permission_v3(p_staff_id uuid, p_store_id uuid, p_enabled boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.set_card_activation_permission_v3(p_staff_id uuid, p_store_id uuid, p_enabled boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.set_card_activation_permission_v3(p_staff_id uuid, p_store_id uuid, p_enabled boolean) TO postgres;
GRANT EXECUTE ON FUNCTION public.set_card_activation_permission_v3(p_staff_id uuid, p_store_id uuid, p_enabled boolean) TO authenticated;
CREATE OR REPLACE FUNCTION public.set_staff_encounter_permission(p_staff_id uuid, p_enabled boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF auth.uid() IS NULL
    OR NOT EXISTS (
      SELECT 1 FROM public.staff_profiles AS actor
      WHERE actor.id = auth.uid()
        AND actor.role = 'super_admin' AND actor.active IS TRUE
    )
  THEN
    RAISE EXCEPTION '最高管理責任者のみ操作できます'
      USING ERRCODE = '42501';
  END IF;

  IF NOT private.is_staff_business_session_current() THEN
    RAISE EXCEPTION '営業日が切り替わりました。再ログインしてください'
      USING ERRCODE = '42501';
  END IF;

  IF p_staff_id IS NULL OR p_enabled IS NULL THEN
    RAISE EXCEPTION 'スタッフと権限の値を指定してください'
      USING ERRCODE = '22023';
  END IF;

  UPDATE public.staff_profiles AS target
     SET encounter_points_enabled = p_enabled
   WHERE target.id = p_staff_id AND target.retired_at IS NULL AND (p_enabled IS NOT TRUE OR target.active IS TRUE);

  IF NOT FOUND THEN
    RAISE EXCEPTION '対象スタッフが見つかりません'
      USING ERRCODE = '22023';
  END IF;

  RETURN true;
END;
$function$;
ALTER FUNCTION public.set_staff_encounter_permission(p_staff_id uuid, p_enabled boolean) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.set_staff_encounter_permission(p_staff_id uuid, p_enabled boolean) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.set_staff_encounter_permission(p_staff_id uuid, p_enabled boolean) TO postgres;
GRANT EXECUTE ON FUNCTION public.set_staff_encounter_permission(p_staff_id uuid, p_enabled boolean) TO authenticated;
CREATE OR REPLACE FUNCTION public.staff_card_details_v3(p_card_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_card record;
  v_snapshot jsonb;
BEGIN
  IF NOT public.is_shop_staff() THEN
    RAISE EXCEPTION 'スタッフとして当営業日にログインしてください' USING ERRCODE = '42501';
  END IF;
  IF p_card_token IS NULL OR p_card_token !~ '^[a-zA-Z0-9_-]{43}$' THEN RETURN NULL; END IF;
  SELECT c.member_id, c.revoked_at, lpad(c.card_number::text, 6, '0') AS number,
         c.issued_at, s.name AS store_name, sp.display_name AS staff_name
  INTO v_card
  FROM private.member_card_credentials c
  LEFT JOIN public.stores s ON s.id = c.issued_store_id
  LEFT JOIN public.staff_profiles sp ON sp.id = c.issued_by
  WHERE c.token_hash = extensions.digest(p_card_token, 'sha256');
  IF NOT FOUND THEN RETURN NULL; END IF;
  IF v_card.revoked_at IS NOT NULL THEN RETURN jsonb_build_object('status', 'revoked'); END IF;
  IF v_card.member_id IS NULL THEN
    RETURN jsonb_build_object('status', 'prepared', 'card_number', v_card.number);
  END IF;
  v_snapshot := public.customer_card_snapshot(p_card_token);
  IF v_snapshot IS NULL THEN RETURN NULL; END IF;
  RETURN jsonb_build_object(
    'status', 'active', 'member_id', v_card.member_id,
    'display_name', v_snapshot -> 'display_name', 'balance', v_snapshot -> 'balance',
    'card_number', v_card.number, 'issued_store_name', v_card.store_name,
    'issued_staff_name', v_card.staff_name, 'issued_at', v_card.issued_at,
    'history', (
      SELECT coalesce(jsonb_agg(h.entry || jsonb_build_object('encounter_staff_name', h.entry -> 'staff_name') ORDER BY h.pos), '[]'::jsonb)
      FROM jsonb_array_elements(v_snapshot -> 'history') WITH ORDINALITY h(entry, pos)
    )
  );
END;
$function$;
ALTER FUNCTION public.staff_card_details_v3(p_card_token text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.staff_card_details_v3(p_card_token text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.staff_card_details_v3(p_card_token text) TO postgres;
GRANT EXECUTE ON FUNCTION public.staff_card_details_v3(p_card_token text) TO authenticated;
CREATE OR REPLACE FUNCTION public.staff_card_stock_stores()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_stores jsonb;
BEGIN
  IF auth.uid() IS NULL
    OR NOT public.is_shop_staff()
    OR NOT private.is_staff_business_session_current() THEN
    RAISE EXCEPTION 'スタッフとして当営業日に再ログインしてください';
  END IF;

  SELECT COALESCE(
    pg_catalog.jsonb_agg(
      pg_catalog.jsonb_build_object('id',s.id,'name',s.name)
      ORDER BY s.name
    ), '[]'::jsonb
  )
  INTO v_stores
  FROM public.stores AS s
  WHERE s.active IS TRUE;

  RETURN v_stores;
END;
$function$;
ALTER FUNCTION public.staff_card_stock_stores() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.staff_card_stock_stores() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.staff_card_stock_stores() TO postgres;
GRANT EXECUTE ON FUNCTION public.staff_card_stock_stores() TO authenticated;
CREATE OR REPLACE FUNCTION public.staff_member_by_card(p_card_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_member_id uuid;
  v_name text;
  v_balance bigint;
BEGIN
  IF auth.uid() IS NULL
    OR NOT public.is_shop_staff()
    OR NOT private.is_staff_business_session_current()
  THEN
    RAISE EXCEPTION 'スタッフとして当営業日に再ログインしてください';
  END IF;

  IF p_card_token IS NULL OR p_card_token !~ '^[a-zA-Z0-9_-]{43}$'
  THEN RETURN NULL;
  END IF;

  SELECT c.member_id, m.display_name
  INTO v_member_id, v_name
  FROM private.member_card_credentials AS c
  JOIN public.members AS m ON m.id = c.member_id
  WHERE c.token_hash = extensions.digest(p_card_token, 'sha256')
    AND c.revoked_at IS NULL;

  IF NOT FOUND THEN RETURN NULL; END IF;

  SELECT COALESCE(pg_catalog.sum(t.delta), 0)
  INTO v_balance
  FROM public.point_transactions AS t
  WHERE t.member_id = v_member_id;

  RETURN pg_catalog.jsonb_build_object(
    'member_id', v_member_id,
    'display_name', v_name,
    'balance', v_balance
  );
END;
$function$;
ALTER FUNCTION public.staff_member_by_card(p_card_token text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.staff_member_by_card(p_card_token text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.staff_member_by_card(p_card_token text) TO postgres;
GRANT EXECUTE ON FUNCTION public.staff_member_by_card(p_card_token text) TO authenticated;
CREATE OR REPLACE FUNCTION public.staff_prepared_card_status(p_card_token text)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_status text;
BEGIN
  IF auth.uid() IS NULL
    OR NOT public.is_shop_staff()
    OR NOT private.is_staff_business_session_current() THEN
    RAISE EXCEPTION 'スタッフとして当営業日に再ログインしてください';
  END IF;

  IF p_card_token IS NULL OR p_card_token !~ '^[a-zA-Z0-9_-]{43}$' THEN
    RETURN 'unknown';
  END IF;

  SELECT CASE
    WHEN c.revoked_at IS NOT NULL THEN 'revoked'
    WHEN c.member_id IS NULL THEN 'prepared'
    ELSE 'active'
  END
  INTO v_status
  FROM private.member_card_credentials c
  WHERE c.token_hash = extensions.digest(p_card_token, 'sha256');

  RETURN COALESCE(v_status, 'unknown');
END;
$function$;
ALTER FUNCTION public.staff_prepared_card_status(p_card_token text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.staff_prepared_card_status(p_card_token text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.staff_prepared_card_status(p_card_token text) TO postgres;
GRANT EXECUTE ON FUNCTION public.staff_prepared_card_status(p_card_token text) TO authenticated;
ALTER POLICY "Store directory administrators can upload posters" ON storage.objects WITH CHECK (((bucket_id = 'store-event-posters'::text) AND (name ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}[.](jpg|png|webp)$'::text) AND public.can_manage_store_directory()));
DO $cleanup$ DECLARE f record; remaining integer; progress integer; BEGIN LOOP progress:=0; remaining:=0; FOR f IN SELECT p.oid::regprocedure AS sig FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname||'.'||p.proname IN ('private.bees_can_delegate','private.bees_can_execute_store_permission','private.bees_can_manage_staff_information','private.bees_can_manage_store','private.bees_can_operate_store','private.bees_can_upload_store_poster','private.bees_can_view_staff_permissions','private.bees_has_permission','private.bees_lock_card_permission','private.bees_lock_store_permission','private.bees_require_card_management','private.bees_require_permission','private.bees_require_store_management','private.bees_require_store_permission','private.bees_reset_encounter_on_access_change','private.bees_reset_individual_permissions','private.bees_revoke_managed_stores_on_staff_change','private.bees_revoke_managed_stores_on_store_disable','private.bees_set_legacy_permission','private.bees_staff_security_snapshot_v1','private.bees_store_editor_patch_valid_v1','private.bees_super_admin_current','public.bees_managed_store_list','public.bees_permission_effective_v1','public.bees_permission_list_v1','public.bees_permission_self_v1','public.bees_permission_staff_list_v1','public.bees_poster_store_list_v1','public.bees_save_staff_access_editor_v1','public.bees_save_store_editor_v1','public.bees_set_managed_store','public.bees_set_permission','public.bees_set_store_editor_active_v1','public.bees_set_store_poster_v1','public.bees_staff_access_editor_list_v1','public.bees_staff_information_list_v1','public.bees_store_editor_list_v1','public.bees_store_editor_snapshot_v1','public.bees_update_staff_information_v1') LOOP BEGIN EXECUTE 'DROP FUNCTION '||f.sig; progress:=progress+1; EXCEPTION WHEN dependent_objects_still_exist THEN remaining:=remaining+1; END; END LOOP; EXIT WHEN remaining=0; IF progress=0 THEN RAISE EXCEPTION 'New function dependencies remain; rollback stopped without CASCADE'; END IF; END LOOP; END $cleanup$;
REVOKE ALL ON private.bees_store_management_grants FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE private.bees_store_management_grants ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.bees_staff_permission_overrides FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE private.bees_staff_permission_overrides ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.bees_permission_migration_markers FROM PUBLIC,anon,authenticated,service_role;
ALTER TABLE private.bees_permission_migration_markers ENABLE ROW LEVEL SECURITY;
COMMIT;
