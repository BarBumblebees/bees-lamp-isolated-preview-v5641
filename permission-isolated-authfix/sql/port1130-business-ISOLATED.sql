-- ISOLATED ONLY; current production business definitions followed by reviewed permission port.
BEGIN;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.award_encounter_point_checked_v2(p_card_token text, p_directory_card_id uuid)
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
  FROM bees_port_trial_1130.staff_profiles sp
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
  FROM bees_port_trial_1130.member_card_credentials c
  JOIN bees_port_trial_1130.members m ON m.id = c.member_id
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
    PERFORM bees_port_trial_1130.require_current_point_card(v_member_id, p_card_token);
  ELSE
    PERFORM bees_port_trial_1130.require_directory_point_card(p_directory_card_id, v_member_id);
  END IF;

  IF EXISTS (
    SELECT 1 FROM bees_port_trial_1130.point_transactions t
    WHERE t.member_id = v_member_id
      AND t.staff_id = v_staff_id
      AND t.kind = 'encounter'
      AND t.encounter_business_date = v_business_day
  ) THEN
    RAISE EXCEPTION 'このスタッフからの遭遇ポイントは当営業日に付与済みです'
      USING ERRCODE='23505';
  END IF;

  INSERT INTO bees_port_trial_1130.point_transactions
    (member_id, store_id, staff_id, kind, delta,
     encounter_business_date, encounter_staff_name)
  VALUES
    (v_member_id, NULL, v_staff_id, 'encounter', 1,
     v_business_day, v_staff_name)
  RETURNING id INTO v_tx_id;

  RETURN v_tx_id;
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.award_visit_point_checked_v2(p_member_id uuid, p_store_id uuid, p_card_token text, p_directory_card_id uuid)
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
     OR NOT bees_port_trial_1130.is_current_staff() THEN
    RAISE EXCEPTION 'スタッフ権限がありません';
  END IF;

  IF NOT private.is_staff_business_session_current() THEN
    RAISE EXCEPTION '営業日が切り替わったため再ログインしてください';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM bees_port_trial_1130.staff_profiles sp WHERE sp.id = v_staff_id AND sp.active IS TRUE AND sp.retired_at IS NULL AND (sp.role = 'super_admin' OR sp.default_store_id = p_store_id)) THEN
    RAISE EXCEPTION '担当店舗の操作権限がありません' USING ERRCODE = '42501';
  END IF;

  -- 有効な店舗の付与ポイントを取得
  SELECT visit_points
  INTO v_visit_points
  FROM bees_port_trial_1130.stores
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
  FROM bees_port_trial_1130.members
  WHERE id = p_member_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION '会員が見つかりません' USING ERRCODE = 'BC001';
  END IF;

  IF p_directory_card_id IS NULL THEN
    PERFORM bees_port_trial_1130.require_current_point_card(p_member_id, p_card_token);
  ELSE
    PERFORM bees_port_trial_1130.require_directory_point_card(p_directory_card_id, p_member_id);
  END IF;

  -- 同一店舗・同一営業日の二重付与を防止
  IF EXISTS (
    SELECT 1
    FROM bees_port_trial_1130.point_transactions
    WHERE member_id = p_member_id
      AND store_id = p_store_id
      AND kind = 'visit'
      AND visit_date = v_visit_date
  ) THEN
    RAISE EXCEPTION
      'この営業日の来店ポイントは付与済みです';
  END IF;

  INSERT INTO bees_port_trial_1130.point_transactions (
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
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.list_registered_cards_v2(p_query text, p_kind text, p_offset integer, p_status text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_store uuid := bees_port_trial_1130.registered_card_store_scope();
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
    FROM bees_port_trial_1130.member_card_credentials c
    JOIN bees_port_trial_1130.members m ON m.id = c.member_id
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
    'scope_store_name', (SELECT name FROM bees_port_trial_1130.stores WHERE id = v_store),
    'has_more', (SELECT count(*) > 30 FROM page),
    'cards', coalesce(jsonb_agg(jsonb_build_object(
      'id', c.id, 'card_number', lpad(c.card_number::text, 6, '0'),
      'display_name', c.display_name, 'issued_at', c.issued_at, 'revoked_at', c.revoked_at,
      'store_name', s.name, 'staff_name', sp.display_name,
      'customer_note', coalesce(note.note, ''),
      'balance', (SELECT coalesce(sum(t.delta), 0) FROM bees_port_trial_1130.point_transactions t WHERE t.member_id = c.member_id)
    ) ORDER BY c.card_number ASC NULLS LAST, c.id), '[]'::jsonb))
  INTO v_result
  FROM (SELECT * FROM page ORDER BY card_number ASC NULLS LAST, id LIMIT 30) c
  LEFT JOIN bees_port_trial_1130.stores s ON s.id = c.issued_store_id
  LEFT JOIN bees_port_trial_1130.staff_profiles sp ON sp.id = c.issued_by
  LEFT JOIN bees_port_trial_1130.member_customer_notes note ON note.member_id = c.member_id;
  RETURN v_result;
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.process_checkout_once_checked_v2(p_request_id uuid, p_member_id uuid, p_store_id uuid, p_total_yen integer, p_redeem_points integer, p_card_token text, p_directory_card_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_staff_id uuid := auth.uid();
  v_old bees_port_trial_1130.checkout_requests%ROWTYPE;
  v_balance bigint;
  v_paid bigint;
  v_earned integer;
BEGIN
  IF v_staff_id IS NULL
     OR NOT bees_port_trial_1130.is_current_staff() THEN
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
  FROM bees_port_trial_1130.members
  WHERE id = p_member_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION '会員が見つかりません' USING ERRCODE = 'BC002';
  END IF;

  -- すでに処理した会計か確認
  SELECT *
  INTO v_old
  FROM bees_port_trial_1130.checkout_requests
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

  IF NOT EXISTS (SELECT 1 FROM bees_port_trial_1130.staff_profiles sp WHERE sp.id = v_staff_id AND sp.active IS TRUE AND sp.retired_at IS NULL AND (sp.role = 'super_admin' OR sp.default_store_id = p_store_id)) THEN
    RAISE EXCEPTION '担当店舗の操作権限がありません' USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM bees_port_trial_1130.stores
    WHERE id = p_store_id
      AND active = true
  ) THEN
    RAISE EXCEPTION '有効な店舗ではありません';
  END IF;

  IF p_directory_card_id IS NULL THEN
    PERFORM bees_port_trial_1130.require_current_point_card(p_member_id, p_card_token);
  ELSE
    PERFORM bees_port_trial_1130.require_directory_point_card(p_directory_card_id, p_member_id);
  END IF;

  SELECT COALESCE(SUM(delta), 0)
  INTO v_balance
  FROM bees_port_trial_1130.point_transactions
  WHERE member_id = p_member_id;

  IF p_redeem_points > v_balance THEN
    RAISE EXCEPTION 'ポイント残高が不足しています';
  END IF;

  -- 支払100円ごとに5ポイント付与
  v_paid := p_total_yen::bigint - p_redeem_points;
  v_earned := ((v_paid / 100) * 5)::integer;

  IF p_redeem_points > 0 THEN
    INSERT INTO bees_port_trial_1130.point_transactions (
      member_id, store_id, staff_id,
      kind, delta
    )
    VALUES (
      p_member_id, p_store_id, v_staff_id,
      'redeem', -p_redeem_points
    );
  END IF;

  IF v_earned > 0 THEN
    INSERT INTO bees_port_trial_1130.point_transactions (
      member_id, store_id, staff_id,
      kind, delta
    )
    VALUES (
      p_member_id, p_store_id, v_staff_id,
      'earn', v_earned
    );
  END IF;

  -- 受付IDと処理結果を保存
  INSERT INTO bees_port_trial_1130.checkout_requests (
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
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.registered_card_activity_v2(p_card_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_store uuid := bees_port_trial_1130.registered_card_store_scope();
  v_member uuid;
BEGIN
  SELECT c.member_id INTO v_member
  FROM bees_port_trial_1130.member_card_credentials c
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
        FROM bees_port_trial_1130.point_transactions t LEFT JOIN bees_port_trial_1130.stores s ON s.id = t.store_id
        WHERE t.member_id = v_member AND t.kind = 'visit' AND (v_store IS NULL OR t.store_id = v_store)
        GROUP BY t.store_id, s.name
      ) visit
    ),
    'encounter_count', CASE WHEN v_store IS NULL THEN (
      SELECT count(*) FROM bees_port_trial_1130.point_transactions t WHERE t.member_id = v_member AND t.kind = 'encounter'
    ) END,
    'history', (
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'kind', h.kind, 'delta', h.delta, 'created_at', h.created_at,
        'store_name', s.name, 'encounter_staff_name', h.encounter_staff_name
      ) ORDER BY h.created_at DESC, h.id DESC), '[]'::jsonb)
      FROM (
        SELECT t.id, t.kind, t.delta, t.created_at, t.store_id, t.encounter_staff_name
        FROM bees_port_trial_1130.point_transactions t
        WHERE t.member_id = v_member AND (v_store IS NULL OR (t.store_id = v_store AND t.kind <> 'encounter'))
        ORDER BY t.created_at DESC, t.id DESC LIMIT 20
      ) h LEFT JOIN bees_port_trial_1130.stores s ON s.id = h.store_id
    )
  );
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.award_encounter_point_checked_v1(p_card_token text)
 RETURNS uuid
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
BEGIN ATOMIC
 SELECT bees_port_trial_1130.award_encounter_point_checked_v2(p_card_token, NULL::uuid) AS award_encounter_point_checked_v2;
END
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.award_visit_point_checked_v1(p_member_id uuid, p_store_id uuid, p_card_token text)
 RETURNS uuid
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
BEGIN ATOMIC
 SELECT bees_port_trial_1130.award_visit_point_checked_v2(p_member_id, p_store_id, p_card_token, NULL::uuid) AS award_visit_point_checked_v2;
END
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.manage_card_directory_points_v1(p_card_id uuid, p_action text, p_store_id uuid DEFAULT NULL::uuid, p_request_id uuid DEFAULT NULL::uuid, p_total_yen integer DEFAULT NULL::integer, p_redeem_points integer DEFAULT NULL::integer)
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
  FROM bees_port_trial_1130.staff_profiles sp
  WHERE sp.id = auth.uid() AND sp.active IS TRUE AND sp.retired_at IS NULL
  FOR SHARE OF sp;
  IF NOT FOUND OR bees_port_trial_1130.is_current_staff() IS DISTINCT FROM true THEN
    RAISE EXCEPTION '管理者として当営業日にログインしてください' USING ERRCODE = 'BC003';
  END IF;
  IF v_role = 'super_admin' THEN
    v_scope_store := NULL;
  ELSIF v_role = 'store_admin' THEN
    PERFORM 1
    FROM bees_port_trial_1130.directory_point_grants g
    JOIN bees_port_trial_1130.stores s ON s.id = g.store_id AND s.active IS TRUE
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
  FROM bees_port_trial_1130.member_card_credentials c
  JOIN bees_port_trial_1130.members m ON m.id = c.member_id
  WHERE c.id = p_card_id AND c.revoked_at IS NULL AND c.replaced_by IS NULL
    AND (v_scope_store IS NULL OR c.issued_store_id = v_scope_store);
  IF NOT FOUND THEN
    RAISE EXCEPTION '操作できる有効なカードが見つかりません。一覧を更新してください' USING ERRCODE = 'BC001';
  END IF;

  CASE p_action
    WHEN 'visit' THEN
      RETURN to_jsonb(bees_port_trial_1130.award_visit_point_checked_v2(v_card.member_id, p_store_id, NULL, p_card_id));
    WHEN 'encounter' THEN
      RETURN to_jsonb(bees_port_trial_1130.award_encounter_point_checked_v2(NULL, p_card_id));
    WHEN 'checkout' THEN
      RETURN bees_port_trial_1130.process_checkout_once_checked_v2(
        p_request_id, v_card.member_id, p_store_id, p_total_yen, p_redeem_points, NULL, p_card_id);
    ELSE
      RETURN jsonb_build_object(
        'member_id', v_card.member_id, 'display_name', v_card.display_name,
        'balance', (SELECT coalesce(sum(t.delta), 0) FROM bees_port_trial_1130.point_transactions t WHERE t.member_id = v_card.member_id),
        'card_number', lpad(v_card.card_number::text, 6, '0'), 'issued_at', v_card.issued_at,
        'issued_store_name', (SELECT s.name FROM bees_port_trial_1130.stores s WHERE s.id = v_card.issued_store_id),
        'issued_staff_name', (SELECT sp.display_name FROM bees_port_trial_1130.staff_profiles sp WHERE sp.id = v_card.issued_by),
        'operation_store_id', v_scope_store,
        'history', (
          SELECT coalesce(jsonb_agg(jsonb_build_object(
            'kind', h.kind, 'delta', h.delta, 'created_at', h.created_at,
            'store', s.name, 'encounter_staff_name', h.encounter_staff_name
          ) ORDER BY h.created_at DESC, h.id DESC), '[]'::jsonb)
          FROM (
            SELECT t.id, t.kind, t.delta, t.created_at, t.store_id, t.encounter_staff_name
            FROM bees_port_trial_1130.point_transactions t
            WHERE t.member_id = v_card.member_id AND (v_scope_store IS NULL OR t.store_id = v_scope_store
              OR (t.kind = 'encounter' AND t.staff_id = auth.uid()))
            ORDER BY t.created_at DESC, t.id DESC LIMIT 20
          ) h LEFT JOIN bees_port_trial_1130.stores s ON s.id = h.store_id
        )
      );
  END CASE;
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.process_checkout_once_checked_v1(p_request_id uuid, p_member_id uuid, p_store_id uuid, p_total_yen integer, p_redeem_points integer, p_card_token text)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
BEGIN ATOMIC
 SELECT bees_port_trial_1130.process_checkout_once_checked_v2(p_request_id, p_member_id, p_store_id, p_total_yen, p_redeem_points, p_card_token, NULL::uuid) AS process_checkout_once_checked_v2;
END
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.require_current_point_card(p_member_id uuid, p_card_token text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
  IF p_card_token IS NULL THEN
    PERFORM 1 FROM bees_port_trial_1130.member_card_credentials c
    WHERE c.member_id = p_member_id AND c.revoked_at IS NULL
      AND NOT EXISTS (SELECT 1 FROM bees_port_trial_1130.member_card_credentials previous WHERE previous.replaced_by = c.id)
    FOR SHARE OF c;
  ELSE
    PERFORM 1 FROM bees_port_trial_1130.member_card_credentials c
    WHERE c.member_id = p_member_id AND c.revoked_at IS NULL
      AND p_card_token ~ '^[A-Za-z0-9_-]{43}$'
      AND c.token_hash = extensions.digest(p_card_token, 'sha256')
    FOR SHARE OF c;
  END IF;
  IF NOT FOUND THEN
    RAISE EXCEPTION '失効したカード、または再照会が必要なカードです。有効なカードを読み取ってください'
      USING ERRCODE = 'BC001';
  END IF;
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.require_directory_point_card(p_card_id uuid, p_member_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
  PERFORM 1 FROM bees_port_trial_1130.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id = p_member_id
    AND c.revoked_at IS NULL AND c.replaced_by IS NULL
  FOR SHARE OF c;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'カードが無効になりました。一覧を更新してください' USING ERRCODE = 'BC001';
  END IF;
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.staff_directory_points_access_v1()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT bees_port_trial_1130.is_current_staff() IS TRUE AND EXISTS (
    SELECT 1
    FROM bees_port_trial_1130.staff_profiles sp
    LEFT JOIN bees_port_trial_1130.directory_point_grants g ON g.staff_id = sp.id AND g.store_id = sp.default_store_id
    LEFT JOIN bees_port_trial_1130.stores s ON s.id = g.store_id AND s.active IS TRUE
    WHERE sp.id = auth.uid() AND sp.active IS TRUE AND sp.retired_at IS NULL
      AND (sp.role = 'super_admin' OR (sp.role = 'store_admin' AND s.id IS NOT NULL))
  );
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_award_encounter_point(p_card_token text)
 RETURNS uuid
 LANGUAGE sql
 SET search_path TO ''
BEGIN ATOMIC
 SELECT bees_port_trial_1130.award_encounter_point_checked_v1(p_card_token) AS award_encounter_point_checked_v1;
END
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_award_visit_point(p_member_id uuid, p_store_id uuid)
 RETURNS uuid
 LANGUAGE sql
 SET search_path TO ''
BEGIN ATOMIC
 SELECT bees_port_trial_1130.award_visit_point_checked_v1(p_member_id, p_store_id, NULL::text) AS award_visit_point_checked_v1;
END
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_award_visit_point_for_card_v1(p_member_id uuid, p_store_id uuid, p_card_token text)
 RETURNS uuid
 LANGUAGE sql
 SET search_path TO ''
BEGIN ATOMIC
 SELECT bees_port_trial_1130.award_visit_point_checked_v1(p_member_id, p_store_id, COALESCE(p_card_token, ''::text)) AS award_visit_point_checked_v1;
END
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_customer_card_snapshot(p_card_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_member_id uuid;
 v_name text;
 v_balance bigint;
 v_history jsonb;
 v_stores jsonb;
 v_encounter_staff jsonb;
BEGIN
 -- Preserve original card-token authorization, with no other public data exposure.
 IF p_card_token IS NULL OR p_card_token !~ '^[a-zA-Z0-9_-]{43}$' THEN
   RETURN NULL;
 END IF;

 SELECT c.member_id, m.display_name
 INTO v_member_id, v_name
 FROM bees_port_trial_1130.member_card_credentials c
 JOIN bees_port_trial_1130.members m ON m.id = c.member_id
 WHERE c.token_hash=extensions.digest(p_card_token,'sha256')
   AND c.revoked_at IS NULL;
 IF NOT FOUND THEN RETURN NULL; END IF;

 SELECT COALESCE(pg_catalog.sum(t.delta),0)
 INTO v_balance
 FROM bees_port_trial_1130.point_transactions t
 WHERE t.member_id=v_member_id;

 SELECT COALESCE(
   pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'created_at', h.created_at,
      'kind', h.kind,
      'delta', h.delta,
      'store', h.store_name,
      'staff_name', h.encounter_staff_name
   ) ORDER BY h.created_at DESC,h.id DESC),
   '[]'::jsonb
 )
 INTO v_history
 FROM (
   SELECT t.id,t.created_at,t.kind,t.delta,
     CASE WHEN t.kind='encounter' THEN 'スタッフ遭遇ポイント'
          ELSE COALESCE(s.name,'不明な店舗') END AS store_name,
     CASE WHEN t.kind='encounter' THEN t.encounter_staff_name
          ELSE NULL END AS encounter_staff_name
   FROM bees_port_trial_1130.point_transactions t
   LEFT JOIN bees_port_trial_1130.stores s ON s.id=t.store_id
   WHERE t.member_id=v_member_id
   ORDER BY t.created_at DESC,t.id DESC LIMIT 20
 ) h;

 SELECT COALESCE(
   pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
     'name', s.name, 'instagram_url', s.instagram_url
   ) ORDER BY s.name),
   '[]'::jsonb
 )
 INTO v_stores
 FROM bees_port_trial_1130.stores s WHERE s.active IS TRUE;

 -- Only public display names of staff CURRENTLY authorized to award encounters.
 -- Not emails, permissions, user IDs or other private staff information.
 SELECT COALESCE(
   pg_catalog.jsonb_agg(COALESCE(sp.encounter_public_name,sp.display_name) ORDER BY COALESCE(sp.encounter_public_name,sp.display_name),sp.id),
   '[]'::jsonb
 )
 INTO v_encounter_staff
 FROM bees_port_trial_1130.staff_profiles sp
 WHERE sp.encounter_points_enabled IS TRUE AND sp.active IS TRUE;

 RETURN pg_catalog.jsonb_build_object(
   'display_name', v_name,
   'balance', v_balance,
   'history', v_history,
   'stores', v_stores,
   'encounter_staff', v_encounter_staff
 );
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_list_registered_cards_v1(p_query text, p_kind text, p_offset integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_store uuid := bees_port_trial_1130.registered_card_store_scope();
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
    FROM bees_port_trial_1130.member_card_credentials c
    JOIN bees_port_trial_1130.members m ON m.id = c.member_id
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
    'scope_store_name', (SELECT name FROM bees_port_trial_1130.stores WHERE id = v_store),
    'has_more', (SELECT count(*) > 30 FROM page),
    'cards', coalesce(jsonb_agg(jsonb_build_object(
      'id', c.id, 'card_number', lpad(c.card_number::text, 6, '0'),
      'display_name', c.display_name, 'issued_at', c.issued_at,
      'store_name', s.name, 'staff_name', sp.display_name,
      'customer_note', coalesce(note.note, ''),
      'balance', (SELECT coalesce(sum(t.delta), 0) FROM bees_port_trial_1130.point_transactions t WHERE t.member_id = c.member_id)
    ) ORDER BY c.card_number ASC NULLS LAST, c.id), '[]'::jsonb))
  INTO v_result
  FROM (SELECT * FROM page ORDER BY card_number ASC NULLS LAST, id LIMIT 30) c
  LEFT JOIN bees_port_trial_1130.stores s ON s.id = c.issued_store_id
  LEFT JOIN bees_port_trial_1130.staff_profiles sp ON sp.id = c.issued_by
  LEFT JOIN bees_port_trial_1130.member_customer_notes note ON note.member_id = c.member_id;
  RETURN v_result;
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_list_registered_cards_v2(p_query text, p_kind text, p_offset integer, p_status text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
BEGIN ATOMIC
 SELECT bees_port_trial_1130.list_registered_cards_v2(p_query, p_kind, p_offset, p_status) AS list_registered_cards_v2;
END
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_manage_card_directory_points_v1(p_card_id uuid, p_action text, p_store_id uuid DEFAULT NULL::uuid, p_request_id uuid DEFAULT NULL::uuid, p_total_yen integer DEFAULT NULL::integer, p_redeem_points integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
BEGIN ATOMIC
 SELECT bees_port_trial_1130.manage_card_directory_points_v1(p_card_id, p_action, p_store_id, p_request_id, p_total_yen, p_redeem_points) AS manage_card_directory_points_v1;
END
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_process_checkout(p_member_id uuid, p_store_id uuid, p_total_yen integer, p_redeem_points integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_staff_id uuid := auth.uid();
  v_balance bigint;
  v_paid_yen bigint;
  v_earned bigint;
BEGIN
  -- スタッフ認証
  IF v_staff_id IS NULL
     OR NOT bees_port_trial_1130.is_current_staff() THEN
    RAISE EXCEPTION 'スタッフ権限がありません';
  END IF;

  -- 金額と利用ポイントを検証
  IF p_total_yen IS NULL
     OR p_redeem_points IS NULL
     OR p_total_yen < 0
     OR p_redeem_points < 0
     OR p_redeem_points > p_total_yen THEN
    RAISE EXCEPTION '会計金額または利用ポイントが不正です';
  END IF;

  -- 店舗の確認
  IF NOT EXISTS (
    SELECT 1
    FROM bees_port_trial_1130.stores
    WHERE id = p_store_id AND active = true
  ) THEN
    RAISE EXCEPTION '有効な店舗ではありません';
  END IF;

  -- 同じ会員への同時操作を防ぐ
  PERFORM 1
  FROM bees_port_trial_1130.members
  WHERE id = p_member_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION '会員が見つかりません';
  END IF;

  -- 現在の共通残高を計算
  SELECT COALESCE(SUM(delta), 0)
  INTO v_balance
  FROM bees_port_trial_1130.point_transactions
  WHERE member_id = p_member_id;

  -- 残高不足を防止
  IF p_redeem_points > v_balance THEN
    RAISE EXCEPTION 'ポイント残高が不足しています';
  END IF;

  -- ポイント利用後の支払額
  v_paid_yen := p_total_yen::bigint
              - p_redeem_points::bigint;

  -- 支払額100円につき1ポイント
  v_earned := v_paid_yen / 100;

  IF v_earned > 2147483647 THEN
    RAISE EXCEPTION '付与ポイントが上限を超えています';
  END IF;

  -- ポイント利用履歴
  IF p_redeem_points > 0 THEN
    INSERT INTO bees_port_trial_1130.point_transactions (
      member_id, store_id, staff_id,
      kind, delta
    )
    VALUES (
      p_member_id, p_store_id, v_staff_id,
      'redeem', -p_redeem_points
    );
  END IF;

  -- 購入ポイント付与履歴
  IF v_earned > 0 THEN
    INSERT INTO bees_port_trial_1130.point_transactions (
      member_id, store_id, staff_id,
      kind, delta
    )
    VALUES (
      p_member_id, p_store_id, v_staff_id,
      'earn', v_earned::integer
    );
  END IF;

  RETURN jsonb_build_object(
    'balance_before', v_balance,
    'total_yen', p_total_yen,
    'redeemed_points', p_redeem_points,
    'paid_yen', v_paid_yen,
    'earned_points', v_earned,
    'balance_after',
      v_balance - p_redeem_points + v_earned
  );
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_process_checkout_once(p_request_id uuid, p_member_id uuid, p_store_id uuid, p_total_yen integer, p_redeem_points integer)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
BEGIN ATOMIC
 SELECT bees_port_trial_1130.process_checkout_once_checked_v1(p_request_id, p_member_id, p_store_id, p_total_yen, p_redeem_points, NULL::text) AS process_checkout_once_checked_v1;
END
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_process_checkout_once_for_card_v1(p_request_id uuid, p_member_id uuid, p_store_id uuid, p_total_yen integer, p_redeem_points integer, p_card_token text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
BEGIN ATOMIC
 SELECT bees_port_trial_1130.process_checkout_once_checked_v1(p_request_id, p_member_id, p_store_id, p_total_yen, p_redeem_points, COALESCE(p_card_token, ''::text)) AS process_checkout_once_checked_v1;
END
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_registered_card_activity_v1(p_card_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_store uuid := bees_port_trial_1130.registered_card_store_scope();
  v_member uuid;
BEGIN
  SELECT c.member_id INTO v_member
  FROM bees_port_trial_1130.member_card_credentials c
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
        FROM bees_port_trial_1130.point_transactions t LEFT JOIN bees_port_trial_1130.stores s ON s.id = t.store_id
        WHERE t.member_id = v_member AND t.kind = 'visit' AND (v_store IS NULL OR t.store_id = v_store)
        GROUP BY t.store_id, s.name
      ) visit
    ),
    'encounter_count', CASE WHEN v_store IS NULL THEN (
      SELECT count(*) FROM bees_port_trial_1130.point_transactions t WHERE t.member_id = v_member AND t.kind = 'encounter'
    ) END,
    'history', (
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'kind', h.kind, 'delta', h.delta, 'created_at', h.created_at,
        'store_name', s.name, 'encounter_staff_name', h.encounter_staff_name
      ) ORDER BY h.created_at DESC, h.id DESC), '[]'::jsonb)
      FROM (
        SELECT t.id, t.kind, t.delta, t.created_at, t.store_id, t.encounter_staff_name
        FROM bees_port_trial_1130.point_transactions t
        WHERE t.member_id = v_member AND (v_store IS NULL OR (t.store_id = v_store AND t.kind <> 'encounter'))
        ORDER BY t.created_at DESC, t.id DESC LIMIT 20
      ) h LEFT JOIN bees_port_trial_1130.stores s ON s.id = h.store_id
    )
  );
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_registered_card_activity_v2(p_card_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
BEGIN ATOMIC
 SELECT bees_port_trial_1130.registered_card_activity_v2(p_card_id) AS registered_card_activity_v2;
END
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_staff_checkout_result_by_request_v1(p_request_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_staff_id uuid := auth.uid();
  v_row bees_port_trial_1130.checkout_requests%ROWTYPE;
BEGIN
  IF v_staff_id IS NULL OR NOT bees_port_trial_1130.is_current_staff() THEN
    RAISE EXCEPTION 'スタッフ権限がありません' USING ERRCODE = '42501';
  END IF;
  IF NOT private.is_staff_business_session_current() THEN
    RAISE EXCEPTION '営業日が切り替わったため再ログインしてください' USING ERRCODE = '42501';
  END IF;
  IF p_request_id IS NULL THEN
    RAISE EXCEPTION '受付IDが不正です' USING ERRCODE = '22023';
  END IF;
  SELECT * INTO v_row FROM bees_port_trial_1130.checkout_requests
  WHERE request_id = p_request_id AND staff_id = v_staff_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status','unconfirmed');
  END IF;
  RETURN jsonb_build_object(
    'status','confirmed',
    'paid_yen',v_row.total_yen-v_row.redeemed_points,
    'redeemed_points',v_row.redeemed_points,
    'earned_points',v_row.earned_points,
    'balance_after',v_row.balance_after
  );
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_staff_directory_points_access_v1()
 RETURNS boolean
 LANGUAGE sql
 SET search_path TO ''
BEGIN ATOMIC
 SELECT bees_port_trial_1130.staff_directory_points_access_v1() AS staff_directory_points_access_v1;
END
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_save_registered_card_note_v1(p_card_id uuid, p_note text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_store uuid := bees_port_trial_1130.registered_card_store_scope();
  v_member uuid;
  v_note text := btrim(coalesce(p_note, ''));
BEGIN
  SELECT c.member_id INTO v_member
  FROM bees_port_trial_1130.member_card_credentials c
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
    DELETE FROM bees_port_trial_1130.member_customer_notes WHERE member_id = v_member;
  ELSE
    INSERT INTO bees_port_trial_1130.member_customer_notes(member_id, note) VALUES (v_member, v_note)
    ON CONFLICT (member_id) DO UPDATE SET note = EXCLUDED.note;
  END IF;
  RETURN v_note;
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_staff_card_details_v3(p_card_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_card record;
  v_snapshot jsonb;
BEGIN
  IF NOT bees_port_trial_1130.is_current_staff() THEN
    RAISE EXCEPTION 'スタッフとして当営業日にログインしてください' USING ERRCODE = '42501';
  END IF;
  IF p_card_token IS NULL OR p_card_token !~ '^[a-zA-Z0-9_-]{43}$' THEN RETURN NULL; END IF;
  SELECT c.member_id, c.revoked_at, lpad(c.card_number::text, 6, '0') AS number,
         c.issued_at, s.name AS store_name, sp.display_name AS staff_name
  INTO v_card
  FROM bees_port_trial_1130.member_card_credentials c
  LEFT JOIN bees_port_trial_1130.stores s ON s.id = c.issued_store_id
  LEFT JOIN bees_port_trial_1130.staff_profiles sp ON sp.id = c.issued_by
  WHERE c.token_hash = extensions.digest(p_card_token, 'sha256');
  IF NOT FOUND THEN RETURN NULL; END IF;
  IF v_card.revoked_at IS NOT NULL THEN RETURN jsonb_build_object('status', 'revoked'); END IF;
  IF v_card.member_id IS NULL THEN
    RETURN jsonb_build_object('status', 'prepared', 'card_number', v_card.number);
  END IF;
  v_snapshot := bees_port_trial_1130.api_customer_card_snapshot(p_card_token);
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
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_staff_member_by_card(p_card_token text)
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
    OR NOT bees_port_trial_1130.is_current_staff()
    OR NOT private.is_staff_business_session_current()
  THEN
    RAISE EXCEPTION 'スタッフとして当営業日に再ログインしてください';
  END IF;

  IF p_card_token IS NULL OR p_card_token !~ '^[a-zA-Z0-9_-]{43}$'
  THEN RETURN NULL;
  END IF;

  SELECT c.member_id, m.display_name
  INTO v_member_id, v_name
  FROM bees_port_trial_1130.member_card_credentials AS c
  JOIN bees_port_trial_1130.members AS m ON m.id = c.member_id
  WHERE c.token_hash = extensions.digest(p_card_token, 'sha256')
    AND c.revoked_at IS NULL;

  IF NOT FOUND THEN RETURN NULL; END IF;

  SELECT COALESCE(pg_catalog.sum(t.delta), 0)
  INTO v_balance
  FROM bees_port_trial_1130.point_transactions AS t
  WHERE t.member_id = v_member_id;

  RETURN pg_catalog.jsonb_build_object(
    'member_id', v_member_id,
    'display_name', v_name,
    'balance', v_balance
  );
END;
$function$
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_manage_registered_card_v1(p_card_id uuid, p_action text, p_value text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
BEGIN ATOMIC
 SELECT bees_port_trial_1130.manage_registered_card_v1(p_card_id, p_action, p_value) AS manage_registered_card_v1;
END
;
-- UNAPPLIED; preserve super-admin management of inactive/unassigned historical cards.

CREATE FUNCTION bees_port_trial_1130.bees_lock_card_permission(p_store_id uuid,p_permission text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 PERFORM 1 FROM bees_port_trial_1130.staff_profiles WHERE id=auth.uid() FOR SHARE;
 IF p_store_id IS NOT NULL THEN PERFORM 1 FROM bees_port_trial_1130.stores WHERE id=p_store_id FOR SHARE; END IF;
 PERFORM bees_port_trial_1130.require_permission(p_permission);
 IF bees_port_trial_1130.bees_super_admin_current() IS DISTINCT FROM true AND bees_port_trial_1130.can_operate_store(p_store_id) IS DISTINCT FROM true THEN RAISE EXCEPTION 'card outside managed scope' USING ERRCODE='42501'; END IF;
END; $$;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.require_card_management(p_store_id uuid,p_action text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF p_action IS NULL OR p_action NOT IN('rename','revoke','reissue','delete') THEN RAISE EXCEPTION 'invalid card operation' USING ERRCODE='22023'; END IF;
 PERFORM bees_port_trial_1130.bees_lock_card_permission(p_store_id,'card.manage');
 IF p_action='delete' AND bees_port_trial_1130.bees_super_admin_current() IS DISTINCT FROM true THEN RAISE EXCEPTION 'super admin deletion only' USING ERRCODE='42501'; END IF;
END; $$;
REVOKE ALL ON FUNCTION bees_port_trial_1130.bees_lock_card_permission(uuid,text),bees_port_trial_1130.require_card_management(uuid,text) FROM PUBLIC,anon,authenticated;

-- UNAPPLIED

CREATE OR REPLACE FUNCTION bees_port_trial_1130.award_visit_point_checked_v2(p_member_id uuid, p_store_id uuid, p_card_token text, p_directory_card_id uuid)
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
     OR NOT bees_port_trial_1130.is_current_staff() THEN
    RAISE EXCEPTION 'スタッフ権限がありません';
  END IF;

  IF NOT private.is_staff_business_session_current() THEN
    RAISE EXCEPTION '営業日が切り替わったため再ログインしてください';
  END IF;

  PERFORM bees_port_trial_1130.bees_lock_store_permission(p_store_id, 'point.visit.award');

  -- 有効な店舗の付与ポイントを取得
  SELECT visit_points
  INTO v_visit_points
  FROM bees_port_trial_1130.stores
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
  FROM bees_port_trial_1130.members
  WHERE id = p_member_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION '会員が見つかりません' USING ERRCODE = 'BC001';
  END IF;

  IF p_directory_card_id IS NULL THEN
    PERFORM bees_port_trial_1130.require_current_point_card(p_member_id, p_card_token);
  ELSE
    PERFORM bees_port_trial_1130.require_directory_point_card(p_directory_card_id, p_member_id);
  END IF;

  -- 同一店舗・同一営業日の二重付与を防止
  IF EXISTS (
    SELECT 1
    FROM bees_port_trial_1130.point_transactions
    WHERE member_id = p_member_id
      AND store_id = p_store_id
      AND kind = 'visit'
      AND visit_date = v_visit_date
  ) THEN
    RAISE EXCEPTION
      'この営業日の来店ポイントは付与済みです';
  END IF;

  INSERT INTO bees_port_trial_1130.point_transactions (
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

CREATE OR REPLACE FUNCTION bees_port_trial_1130.process_checkout_once_checked_v2(p_request_id uuid, p_member_id uuid, p_store_id uuid, p_total_yen integer, p_redeem_points integer, p_card_token text, p_directory_card_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_staff_id uuid := auth.uid();
  v_old bees_port_trial_1130.checkout_requests%ROWTYPE;
  v_balance bigint;
  v_paid bigint;
  v_earned integer;
BEGIN
  IF v_staff_id IS NULL
     OR NOT bees_port_trial_1130.is_current_staff() THEN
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

  -- Lock the authorization rows before member locks, without changing replay semantics.
  PERFORM 1 FROM bees_port_trial_1130.staff_profiles WHERE id=v_staff_id FOR SHARE;
  PERFORM 1 FROM bees_port_trial_1130.stores WHERE id=p_store_id FOR SHARE;
  IF bees_port_trial_1130.is_current_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'staff session no longer current' USING ERRCODE='42501'; END IF;

  -- 同じ受付IDの同時実行を防止
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(
      p_request_id::text, 0
    )
  );

  -- 同一会員の会計を直列化
  PERFORM 1
  FROM bees_port_trial_1130.members
  WHERE id = p_member_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION '会員が見つかりません' USING ERRCODE = 'BC002';
  END IF;

  -- すでに処理した会計か確認
  SELECT *
  INTO v_old
  FROM bees_port_trial_1130.checkout_requests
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

  PERFORM bees_port_trial_1130.bees_lock_store_permission(p_store_id, 'checkout.execute');

  IF NOT EXISTS (
    SELECT 1
    FROM bees_port_trial_1130.stores
    WHERE id = p_store_id
      AND active = true
  ) THEN
    RAISE EXCEPTION '有効な店舗ではありません';
  END IF;

  IF p_directory_card_id IS NULL THEN
    PERFORM bees_port_trial_1130.require_current_point_card(p_member_id, p_card_token);
  ELSE
    PERFORM bees_port_trial_1130.require_directory_point_card(p_directory_card_id, p_member_id);
  END IF;

  SELECT COALESCE(SUM(delta), 0)
  INTO v_balance
  FROM bees_port_trial_1130.point_transactions
  WHERE member_id = p_member_id;

  IF p_redeem_points > v_balance THEN
    RAISE EXCEPTION 'ポイント残高が不足しています';
  END IF;

  -- 支払100円ごとに5ポイント付与
  v_paid := p_total_yen::bigint - p_redeem_points;
  v_earned := ((v_paid / 100) * 5)::integer;

  IF p_redeem_points > 0 THEN
    INSERT INTO bees_port_trial_1130.point_transactions (
      member_id, store_id, staff_id,
      kind, delta
    )
    VALUES (
      p_member_id, p_store_id, v_staff_id,
      'redeem', -p_redeem_points
    );
  END IF;

  IF v_earned > 0 THEN
    INSERT INTO bees_port_trial_1130.point_transactions (
      member_id, store_id, staff_id,
      kind, delta
    )
    VALUES (
      p_member_id, p_store_id, v_staff_id,
      'earn', v_earned
    );
  END IF;

  -- 受付IDと処理結果を保存
  INSERT INTO bees_port_trial_1130.checkout_requests (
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


-- UNAPPLIED

CREATE OR REPLACE FUNCTION bees_port_trial_1130.manage_registered_card_v1(p_card_id uuid, p_action text, p_value text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_member uuid;
  v_issued_store uuid;
  v_card bees_port_trial_1130.member_card_credentials%ROWTYPE;
  v_name text;
  v_hash bytea;
  v_new uuid;
BEGIN
  PERFORM 1 FROM bees_port_trial_1130.staff_profiles WHERE id=auth.uid() FOR SHARE;
  PERFORM bees_port_trial_1130.require_permission('card.manage');
  IF p_action IS NULL OR p_action NOT IN ('rename', 'revoke', 'reissue', 'delete') THEN
    RAISE EXCEPTION '操作を確認してください' USING ERRCODE = '22023';
  END IF;
  IF p_action = 'delete' THEN
    IF NOT EXISTS (SELECT 1 FROM bees_port_trial_1130.staff_profiles WHERE id=auth.uid() AND role='super_admin' AND active AND retired_at IS NULL) THEN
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

  SELECT c.member_id,c.issued_store_id INTO v_member,v_issued_store
  FROM bees_port_trial_1130.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id IS NOT NULL
    AND (bees_port_trial_1130.bees_super_admin_current() OR bees_port_trial_1130.can_operate_store(c.issued_store_id));
  IF NOT FOUND THEN
    RAISE EXCEPTION '操作できるカードが見つかりません' USING ERRCODE = '42501';
  END IF;

  PERFORM bees_port_trial_1130.bees_lock_card_permission(v_issued_store,'card.manage');

  -- Use the same member-first lock order as point operations.
  PERFORM 1 FROM bees_port_trial_1130.members m WHERE m.id = v_member FOR UPDATE;
  SELECT c.* INTO v_card
  FROM bees_port_trial_1130.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id = v_member
    AND (bees_port_trial_1130.bees_super_admin_current() OR bees_port_trial_1130.can_operate_store(c.issued_store_id))
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION '操作できるカードが見つかりません' USING ERRCODE = '42501';
  END IF;

  PERFORM bees_port_trial_1130.require_card_management(v_card.issued_store_id,p_action);

  IF v_card.replaced_by IS NOT NULL THEN
    IF p_action = 'reissue' AND EXISTS (
      SELECT 1 FROM bees_port_trial_1130.member_card_credentials c
      WHERE c.id = v_card.replaced_by AND c.token_hash = v_hash AND c.revoked_at IS NULL
    ) THEN
      RETURN jsonb_build_object('status','reissued','replayed',true);
    END IF;
    RAISE EXCEPTION 'このカードは再発行済みです。一覧を更新して最新のカードを確認してください' USING ERRCODE = '22023';
  END IF;

  IF p_action = 'rename' THEN
    UPDATE bees_port_trial_1130.members SET display_name = v_name WHERE id = v_member;
    RETURN jsonb_build_object('status','renamed','display_name',v_name);
  END IF;

  IF p_action = 'revoke' THEN
    UPDATE bees_port_trial_1130.member_card_credentials
    SET revoked_at = now() WHERE id = v_card.id AND revoked_at IS NULL;
    RETURN jsonb_build_object('status','revoked');
  END IF;

  IF EXISTS (SELECT 1 FROM bees_port_trial_1130.member_card_credentials c
             WHERE c.member_id = v_member AND c.id <> v_card.id AND c.revoked_at IS NULL) THEN
    RAISE EXCEPTION 'この会員には別の有効なカードがあります。一覧を更新してください' USING ERRCODE = '22023';
  END IF;
  IF p_action = 'delete' THEN
    -- The member foreign keys cascade to credentials (including replaced cards) and notes.
    DELETE FROM bees_port_trial_1130.checkout_requests WHERE member_id = v_member;
    DELETE FROM bees_port_trial_1130.point_transactions WHERE member_id = v_member;
    DELETE FROM bees_port_trial_1130.members WHERE id = v_member;
    RETURN jsonb_build_object('status','deleted', 'member_id', v_member);
  END IF;
  IF EXISTS (SELECT 1 FROM bees_port_trial_1130.member_card_credentials c WHERE c.token_hash = v_hash) THEN
    RAISE EXCEPTION 'このURLは使用済みです。新しいURLを作成してください' USING ERRCODE = '22023';
  END IF;

  -- Transfer the unique number atomically and keep the original issuance metadata.
  UPDATE bees_port_trial_1130.member_card_credentials
    SET revoked_at = coalesce(revoked_at, now()), card_number = NULL
    WHERE id = v_card.id;
  INSERT INTO bees_port_trial_1130.member_card_credentials
    (member_id, token_hash, created_by, activated_at, card_number, issued_store_id, issued_by, issued_at)
  VALUES
    (v_member, v_hash, auth.uid(), now(), v_card.card_number, v_card.issued_store_id, v_card.issued_by, v_card.issued_at)
  RETURNING id INTO v_new;
  UPDATE bees_port_trial_1130.member_card_credentials SET replaced_by = v_new WHERE id = v_card.id;
  RETURN jsonb_build_object('status','reissued','replayed',false);
END;
$function$;


-- UNAPPLIED; actor/store/member/card lock order matches other card mutations.

CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_save_registered_card_note_v1(p_card_id uuid,p_note text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v_store uuid;v_member uuid;v_note text:=btrim(coalesce(p_note,''));
BEGIN
 PERFORM 1 FROM bees_port_trial_1130.staff_profiles WHERE id=auth.uid() FOR SHARE;
 PERFORM bees_port_trial_1130.require_permission('card.memo.write');
 SELECT c.member_id,c.issued_store_id INTO v_member,v_store FROM bees_port_trial_1130.member_card_credentials c
 WHERE c.id=p_card_id AND c.member_id IS NOT NULL AND c.revoked_at IS NULL AND c.replaced_by IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'active registered card not found' USING ERRCODE='42501'; END IF;
 PERFORM bees_port_trial_1130.bees_lock_card_permission(v_store,'card.memo.write');
 PERFORM 1 FROM bees_port_trial_1130.members WHERE id=v_member FOR UPDATE;
 PERFORM 1 FROM bees_port_trial_1130.member_card_credentials c WHERE c.id=p_card_id AND c.member_id=v_member
 AND c.issued_store_id IS NOT DISTINCT FROM v_store AND c.revoked_at IS NULL AND c.replaced_by IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'card changed; reload' USING ERRCODE='42501'; END IF;
 IF char_length(v_note)>60 OR v_note ~ '[[:cntrl:]]' THEN RAISE EXCEPTION 'memo must be within 60 characters without control characters' USING ERRCODE='22023'; END IF;
 IF v_note='' THEN DELETE FROM bees_port_trial_1130.member_customer_notes WHERE member_id=v_member;
 ELSE INSERT INTO bees_port_trial_1130.member_customer_notes(member_id,note) VALUES(v_member,v_note) ON CONFLICT(member_id) DO UPDATE SET note=excluded.note; END IF;
 RETURN v_note;
END; $$;

-- UNAPPLIED; directory ID operations use the same explicit permissions and store scope as token operations.

CREATE OR REPLACE FUNCTION bees_port_trial_1130.manage_card_directory_points_v1(p_card_id uuid, p_action text, p_store_id uuid DEFAULT NULL::uuid, p_request_id uuid DEFAULT NULL::uuid, p_total_yen integer DEFAULT NULL::integer, p_redeem_points integer DEFAULT NULL::integer)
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
  FROM bees_port_trial_1130.staff_profiles sp
  WHERE sp.id = auth.uid() AND sp.active IS TRUE AND sp.retired_at IS NULL
  FOR SHARE OF sp;
  IF NOT FOUND OR bees_port_trial_1130.is_current_staff() IS DISTINCT FROM true THEN
    RAISE EXCEPTION '管理者として当営業日にログインしてください' USING ERRCODE = 'BC003';
  END IF;
  PERFORM bees_port_trial_1130.require_permission('card.read');
  IF p_action IS NULL OR p_action NOT IN ('select','visit','encounter','checkout') THEN RAISE EXCEPTION 'invalid directory operation' USING ERRCODE='22023'; END IF;
  IF v_role<>'staff' THEN v_scope_store:=NULL; END IF;
  IF p_action='visit' THEN PERFORM bees_port_trial_1130.bees_lock_store_permission(p_store_id,'point.visit.award');
  ELSIF p_action='checkout' THEN PERFORM bees_port_trial_1130.bees_lock_store_permission(p_store_id,'checkout.execute');
  ELSIF p_action='encounter' THEN PERFORM bees_port_trial_1130.require_permission('point.encounter.award'); END IF;

  SELECT c.member_id, c.card_number, c.issued_at, c.issued_store_id, c.issued_by, m.display_name
  INTO v_card
  FROM bees_port_trial_1130.member_card_credentials c
  JOIN bees_port_trial_1130.members m ON m.id = c.member_id
  WHERE c.id = p_card_id AND c.revoked_at IS NULL AND c.replaced_by IS NULL
    AND (bees_port_trial_1130.bees_super_admin_current() OR bees_port_trial_1130.can_operate_store(c.issued_store_id));
  IF NOT FOUND THEN
    RAISE EXCEPTION '操作できる有効なカードが見つかりません。一覧を更新してください' USING ERRCODE = 'BC001';
  END IF;

  CASE p_action
    WHEN 'visit' THEN
      RETURN to_jsonb(bees_port_trial_1130.award_visit_point_checked_v2(v_card.member_id, p_store_id, NULL, p_card_id));
    WHEN 'encounter' THEN
      RETURN to_jsonb(bees_port_trial_1130.award_encounter_point_checked_v2(NULL, p_card_id));
    WHEN 'checkout' THEN
      RETURN bees_port_trial_1130.process_checkout_once_checked_v2(
        p_request_id, v_card.member_id, p_store_id, p_total_yen, p_redeem_points, NULL, p_card_id);
    ELSE
      RETURN jsonb_build_object(
        'member_id', v_card.member_id, 'display_name', v_card.display_name,
        'balance', (SELECT coalesce(sum(t.delta), 0) FROM bees_port_trial_1130.point_transactions t WHERE t.member_id = v_card.member_id),
        'card_number', lpad(v_card.card_number::text, 6, '0'), 'issued_at', v_card.issued_at,
        'issued_store_name', (SELECT s.name FROM bees_port_trial_1130.stores s WHERE s.id = v_card.issued_store_id),
        'issued_staff_name', (SELECT sp.display_name FROM bees_port_trial_1130.staff_profiles sp WHERE sp.id = v_card.issued_by),
        'operation_store_id', coalesce(v_scope_store,CASE WHEN bees_port_trial_1130.can_operate_store(p_store_id) THEN p_store_id END),
        'operation_stores',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',s.id,'name',s.name) ORDER BY s.name,s.id),'[]'::jsonb) FROM bees_port_trial_1130.stores s WHERE bees_port_trial_1130.can_operate_store(s.id)),
        'history', (
          SELECT coalesce(jsonb_agg(jsonb_build_object(
            'kind', h.kind, 'delta', h.delta, 'created_at', h.created_at,
            'store', s.name, 'encounter_staff_name', h.encounter_staff_name
          ) ORDER BY h.created_at DESC, h.id DESC), '[]'::jsonb)
          FROM (
            SELECT t.id, t.kind, t.delta, t.created_at, t.store_id, t.encounter_staff_name
            FROM bees_port_trial_1130.point_transactions t
            WHERE t.member_id = v_card.member_id AND (bees_port_trial_1130.bees_super_admin_current() OR bees_port_trial_1130.can_operate_store(t.store_id) OR (t.kind = 'encounter' AND t.staff_id = auth.uid()))
            ORDER BY t.created_at DESC, t.id DESC LIMIT 20
          ) h LEFT JOIN bees_port_trial_1130.stores s ON s.id = h.store_id
        )
      );
  END CASE;
END;
$function$;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.staff_directory_points_access_v1()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT bees_port_trial_1130.has_permission('card.read') AND
 (bees_port_trial_1130.has_permission('point.visit.award') OR bees_port_trial_1130.has_permission('point.encounter.award') OR bees_port_trial_1130.has_permission('checkout.execute'))
 AND EXISTS(SELECT 1 FROM bees_port_trial_1130.stores s WHERE bees_port_trial_1130.can_operate_store(s.id));
$$;

-- UNAPPLIED

CREATE OR REPLACE FUNCTION bees_port_trial_1130.award_encounter_point_checked_v2(p_card_token text, p_directory_card_id uuid)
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

  PERFORM bees_port_trial_1130.require_permission('point.encounter.award');

  -- Consult current DB permission on EVERY award, including after an admin revokes it.
  SELECT COALESCE(sp.encounter_public_name,sp.display_name) INTO v_staff_name
  FROM bees_port_trial_1130.staff_profiles sp
  WHERE sp.id = v_staff_id AND sp.active IS TRUE AND sp.retired_at IS NULL
  FOR SHARE;

  IF NOT FOUND OR bees_port_trial_1130.has_permission('point.encounter.award') IS DISTINCT FROM true THEN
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
  FROM bees_port_trial_1130.member_card_credentials c
  JOIN bees_port_trial_1130.members m ON m.id = c.member_id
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
    PERFORM bees_port_trial_1130.require_current_point_card(v_member_id, p_card_token);
  ELSE
    PERFORM bees_port_trial_1130.require_directory_point_card(p_directory_card_id, v_member_id);
  END IF;

  IF EXISTS (
    SELECT 1 FROM bees_port_trial_1130.point_transactions t
    WHERE t.member_id = v_member_id
      AND t.staff_id = v_staff_id
      AND t.kind = 'encounter'
      AND t.encounter_business_date = v_business_day
  ) THEN
    RAISE EXCEPTION 'このスタッフからの遭遇ポイントは当営業日に付与済みです'
      USING ERRCODE='23505';
  END IF;

  INSERT INTO bees_port_trial_1130.point_transactions
    (member_id, store_id, staff_id, kind, delta,
     encounter_business_date, encounter_staff_name)
  VALUES
    (v_member_id, NULL, v_staff_id, 'encounter', 1,
     v_business_day, v_staff_name)
  RETURNING id INTO v_tx_id;

  RETURN v_tx_id;
END;
$function$;


-- UNAPPLIED

CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_staff_card_details_v3(p_card_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_card record;
  v_snapshot jsonb;
BEGIN
  PERFORM bees_port_trial_1130.require_permission('card.read');
  IF NOT bees_port_trial_1130.is_current_staff() THEN
    RAISE EXCEPTION 'スタッフとして当営業日にログインしてください' USING ERRCODE = '42501';
  END IF;
  IF p_card_token IS NULL OR p_card_token !~ '^[a-zA-Z0-9_-]{43}$' THEN RETURN NULL; END IF;
  SELECT c.member_id, c.revoked_at, lpad(c.card_number::text, 6, '0') AS number,
         c.issued_at, s.name AS store_name, sp.display_name AS staff_name
  INTO v_card
  FROM bees_port_trial_1130.member_card_credentials c
  LEFT JOIN bees_port_trial_1130.stores s ON s.id = c.issued_store_id
  LEFT JOIN bees_port_trial_1130.staff_profiles sp ON sp.id = c.issued_by
  WHERE c.token_hash = extensions.digest(p_card_token, 'sha256');
  IF NOT FOUND THEN RETURN NULL; END IF;
  IF v_card.revoked_at IS NOT NULL THEN RETURN jsonb_build_object('status', 'revoked'); END IF;
  IF v_card.member_id IS NULL THEN
    RETURN jsonb_build_object('status', 'prepared', 'card_number', v_card.number);
  END IF;
  v_snapshot := bees_port_trial_1130.api_customer_card_snapshot(p_card_token);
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

CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_staff_member_by_card(p_card_token text)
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
  PERFORM bees_port_trial_1130.require_permission('card.read');
  IF auth.uid() IS NULL
    OR NOT bees_port_trial_1130.is_current_staff()
    OR NOT private.is_staff_business_session_current()
  THEN
    RAISE EXCEPTION 'スタッフとして当営業日に再ログインしてください';
  END IF;

  IF p_card_token IS NULL OR p_card_token !~ '^[a-zA-Z0-9_-]{43}$'
  THEN RETURN NULL;
  END IF;

  SELECT c.member_id, m.display_name
  INTO v_member_id, v_name
  FROM bees_port_trial_1130.member_card_credentials AS c
  JOIN bees_port_trial_1130.members AS m ON m.id = c.member_id
  WHERE c.token_hash = extensions.digest(p_card_token, 'sha256')
    AND c.revoked_at IS NULL;

  IF NOT FOUND THEN RETURN NULL; END IF;

  SELECT COALESCE(pg_catalog.sum(t.delta), 0)
  INTO v_balance
  FROM bees_port_trial_1130.point_transactions AS t
  WHERE t.member_id = v_member_id;

  RETURN pg_catalog.jsonb_build_object(
    'member_id', v_member_id,
    'display_name', v_name,
    'balance', v_balance
  );
END;
$function$;


-- UNAPPLIED

CREATE OR REPLACE FUNCTION bees_port_trial_1130.list_registered_cards_v2(p_query text, p_kind text, p_offset integer, p_status text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_store uuid;
  v_query text := lower(btrim(coalesce(p_query, '')));
  v_number integer;
  v_result jsonb;
BEGIN
  PERFORM bees_port_trial_1130.require_permission('card.read');
  SELECT CASE WHEN role='staff' THEN default_store_id ELSE NULL END INTO v_store FROM bees_port_trial_1130.staff_profiles WHERE id=auth.uid();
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
    FROM bees_port_trial_1130.member_card_credentials c
    JOIN bees_port_trial_1130.members m ON m.id = c.member_id
    WHERE c.replaced_by IS NULL
      AND ((c.revoked_at IS NULL) = (p_status = 'active'))
      AND (EXISTS (SELECT 1 FROM bees_port_trial_1130.staff_profiles actor WHERE actor.id=auth.uid() AND actor.role='super_admin' AND actor.active AND actor.retired_at IS NULL) OR bees_port_trial_1130.can_operate_store(c.issued_store_id))
      AND (p_kind = 'all'
        OR (p_kind = 'reserved' AND c.card_number BETWEEN 1 AND 100)
        OR (p_kind = 'general' AND c.card_number >= 101)
        OR (p_kind = 'legacy' AND c.card_number IS NULL))
      AND (v_query = '' OR c.card_number = v_number OR strpos(lower(m.display_name), v_query) > 0)
    ORDER BY c.card_number ASC NULLS LAST, c.id
    LIMIT 31 OFFSET p_offset
  )
  SELECT jsonb_build_object(
    'scope_store_name', (SELECT name FROM bees_port_trial_1130.stores WHERE id = v_store),
    'has_more', (SELECT count(*) > 30 FROM page),
    'cards', coalesce(jsonb_agg(jsonb_build_object(
      'id', c.id, 'card_number', lpad(c.card_number::text, 6, '0'),
      'display_name', c.display_name, 'issued_at', c.issued_at, 'revoked_at', c.revoked_at,
      'store_name', s.name, 'staff_name', sp.display_name,
      'customer_note', CASE WHEN bees_port_trial_1130.has_permission('card.memo.read') THEN coalesce(note.note, '') ELSE NULL END,
      'balance', (SELECT coalesce(sum(t.delta), 0) FROM bees_port_trial_1130.point_transactions t WHERE t.member_id = c.member_id)
    ) ORDER BY c.card_number ASC NULLS LAST, c.id), '[]'::jsonb))
  INTO v_result
  FROM (SELECT * FROM page ORDER BY card_number ASC NULLS LAST, id LIMIT 30) c
  LEFT JOIN bees_port_trial_1130.stores s ON s.id = c.issued_store_id
  LEFT JOIN bees_port_trial_1130.staff_profiles sp ON sp.id = c.issued_by
  LEFT JOIN bees_port_trial_1130.member_customer_notes note ON note.member_id = c.member_id;
  RETURN v_result;
END;
$function$;


-- UNAPPLIED

CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_list_registered_cards_v1(p_query text, p_kind text, p_offset integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_store uuid;
  v_query text := lower(btrim(coalesce(p_query, '')));
  v_number integer;
  v_result jsonb;
BEGIN
  PERFORM bees_port_trial_1130.require_permission('card.read');
  SELECT CASE WHEN role='staff' THEN default_store_id ELSE NULL END INTO v_store FROM bees_port_trial_1130.staff_profiles WHERE id=auth.uid();
  IF char_length(v_query) > 80 OR p_kind IS NULL OR
     p_kind NOT IN ('all', 'reserved', 'general', 'legacy') OR p_offset IS NULL OR p_offset < 0 THEN
    RAISE EXCEPTION '検索条件を確認してください' USING ERRCODE = '22023';
  END IF;
  IF v_query ~ '^(no[.] ?)?[0-9]{1,6}$' THEN
    v_number := regexp_replace(v_query, '[^0-9]', '', 'g')::integer;
  END IF;
  WITH page AS (
    SELECT c.id, c.member_id, c.card_number, c.issued_at, c.issued_store_id, c.issued_by, m.display_name
    FROM bees_port_trial_1130.member_card_credentials c
    JOIN bees_port_trial_1130.members m ON m.id = c.member_id
    WHERE c.revoked_at IS NULL
      AND (EXISTS (SELECT 1 FROM bees_port_trial_1130.staff_profiles actor WHERE actor.id=auth.uid() AND actor.role='super_admin' AND actor.active AND actor.retired_at IS NULL) OR bees_port_trial_1130.can_operate_store(c.issued_store_id))
      AND (p_kind = 'all'
        OR (p_kind = 'reserved' AND c.card_number BETWEEN 1 AND 100)
        OR (p_kind = 'general' AND c.card_number >= 101)
        OR (p_kind = 'legacy' AND c.card_number IS NULL))
      AND (v_query = '' OR c.card_number = v_number OR strpos(lower(m.display_name), v_query) > 0)
    ORDER BY c.card_number ASC NULLS LAST, c.id
    LIMIT 31 OFFSET p_offset
  )
  SELECT jsonb_build_object(
    'scope_store_name', (SELECT name FROM bees_port_trial_1130.stores WHERE id = v_store),
    'has_more', (SELECT count(*) > 30 FROM page),
    'cards', coalesce(jsonb_agg(jsonb_build_object(
      'id', c.id, 'card_number', lpad(c.card_number::text, 6, '0'),
      'display_name', c.display_name, 'issued_at', c.issued_at,
      'store_name', s.name, 'staff_name', sp.display_name,
      'customer_note', CASE WHEN bees_port_trial_1130.has_permission('card.memo.read') THEN coalesce(note.note, '') ELSE NULL END,
      'balance', (SELECT coalesce(sum(t.delta), 0) FROM bees_port_trial_1130.point_transactions t WHERE t.member_id = c.member_id)
    ) ORDER BY c.card_number ASC NULLS LAST, c.id), '[]'::jsonb))
  INTO v_result
  FROM (SELECT * FROM page ORDER BY card_number ASC NULLS LAST, id LIMIT 30) c
  LEFT JOIN bees_port_trial_1130.stores s ON s.id = c.issued_store_id
  LEFT JOIN bees_port_trial_1130.staff_profiles sp ON sp.id = c.issued_by
  LEFT JOIN bees_port_trial_1130.member_customer_notes note ON note.member_id = c.member_id;
  RETURN v_result;
END;
$function$;


-- UNAPPLIED

CREATE OR REPLACE FUNCTION bees_port_trial_1130.registered_card_activity_v2(p_card_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_super boolean;
  v_member uuid;
BEGIN
  PERFORM bees_port_trial_1130.require_permission('card.read');
  SELECT role='super_admin' INTO v_super FROM bees_port_trial_1130.staff_profiles WHERE id=auth.uid();
  SELECT c.member_id INTO v_member
  FROM bees_port_trial_1130.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id IS NOT NULL AND c.replaced_by IS NULL
    AND (v_super OR bees_port_trial_1130.can_operate_store(c.issued_store_id));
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
        FROM bees_port_trial_1130.point_transactions t LEFT JOIN bees_port_trial_1130.stores s ON s.id = t.store_id
        WHERE t.member_id = v_member AND t.kind = 'visit' AND (v_super OR bees_port_trial_1130.can_operate_store(t.store_id))
        GROUP BY t.store_id, s.name
      ) visit
    ),
    'encounter_count', CASE WHEN v_super THEN (
      SELECT count(*) FROM bees_port_trial_1130.point_transactions t WHERE t.member_id = v_member AND t.kind = 'encounter'
    ) END,
    'history', (
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'kind', h.kind, 'delta', h.delta, 'created_at', h.created_at,
        'store_name', s.name, 'encounter_staff_name', h.encounter_staff_name
      ) ORDER BY h.created_at DESC, h.id DESC), '[]'::jsonb)
      FROM (
        SELECT t.id, t.kind, t.delta, t.created_at, t.store_id, t.encounter_staff_name
        FROM bees_port_trial_1130.point_transactions t
        WHERE t.member_id = v_member AND (v_super OR (bees_port_trial_1130.can_operate_store(t.store_id) AND t.kind <> 'encounter'))
        ORDER BY t.created_at DESC, t.id DESC LIMIT 20
      ) h LEFT JOIN bees_port_trial_1130.stores s ON s.id = h.store_id
    )
  );
END;
$function$;


-- UNAPPLIED

CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_registered_card_activity_v1(p_card_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_super boolean;
  v_member uuid;
BEGIN
  PERFORM bees_port_trial_1130.require_permission('card.read');
  SELECT role='super_admin' INTO v_super FROM bees_port_trial_1130.staff_profiles WHERE id=auth.uid();
  SELECT c.member_id INTO v_member
  FROM bees_port_trial_1130.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id IS NOT NULL AND c.revoked_at IS NULL
    AND (v_super OR bees_port_trial_1130.can_operate_store(c.issued_store_id));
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
        FROM bees_port_trial_1130.point_transactions t LEFT JOIN bees_port_trial_1130.stores s ON s.id = t.store_id
        WHERE t.member_id = v_member AND t.kind = 'visit' AND (v_super OR bees_port_trial_1130.can_operate_store(t.store_id))
        GROUP BY t.store_id, s.name
      ) visit
    ),
    'encounter_count', CASE WHEN v_super THEN (
      SELECT count(*) FROM bees_port_trial_1130.point_transactions t WHERE t.member_id = v_member AND t.kind = 'encounter'
    ) END,
    'history', (
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'kind', h.kind, 'delta', h.delta, 'created_at', h.created_at,
        'store_name', s.name, 'encounter_staff_name', h.encounter_staff_name
      ) ORDER BY h.created_at DESC, h.id DESC), '[]'::jsonb)
      FROM (
        SELECT t.id, t.kind, t.delta, t.created_at, t.store_id, t.encounter_staff_name
        FROM bees_port_trial_1130.point_transactions t
        WHERE t.member_id = v_member AND (v_super OR (bees_port_trial_1130.can_operate_store(t.store_id) AND t.kind <> 'encounter'))
        ORDER BY t.created_at DESC, t.id DESC LIMIT 20
      ) h LEFT JOIN bees_port_trial_1130.stores s ON s.id = h.store_id
    )
  );
END;
$function$;


REVOKE ALL ON ALL FUNCTIONS IN SCHEMA bees_port_trial_1130 FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.bees_port_1130_award_encounter_point(p_card_token text) RETURNS uuid LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_award_encounter_point(p_card_token); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_award_encounter_point(text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_award_encounter_point(text) TO authenticated;
CREATE FUNCTION public.bees_port_1130_award_visit_point(p_member_id uuid, p_store_id uuid) RETURNS uuid LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_award_visit_point(p_member_id,p_store_id); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_award_visit_point(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_award_visit_point(uuid,uuid) TO authenticated;
CREATE FUNCTION public.bees_port_1130_award_visit_point_for_card_v1(p_member_id uuid, p_store_id uuid, p_card_token text) RETURNS uuid LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_award_visit_point_for_card_v1(p_member_id,p_store_id,p_card_token); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_award_visit_point_for_card_v1(uuid,uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_award_visit_point_for_card_v1(uuid,uuid,text) TO authenticated;
CREATE FUNCTION public.bees_port_1130_list_registered_cards_v1(p_query text, p_kind text, p_offset integer) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_list_registered_cards_v1(p_query,p_kind,p_offset); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_list_registered_cards_v1(text,text,integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_list_registered_cards_v1(text,text,integer) TO authenticated;
CREATE FUNCTION public.bees_port_1130_list_registered_cards_v2(p_query text, p_kind text, p_offset integer, p_status text) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_list_registered_cards_v2(p_query,p_kind,p_offset,p_status); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_list_registered_cards_v2(text,text,integer,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_list_registered_cards_v2(text,text,integer,text) TO authenticated;
CREATE FUNCTION public.bees_port_1130_manage_card_directory_points_v1(p_card_id uuid, p_action text, p_store_id uuid, p_request_id uuid, p_total_yen integer, p_redeem_points integer) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_manage_card_directory_points_v1(p_card_id,p_action,p_store_id,p_request_id,p_total_yen,p_redeem_points); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_manage_card_directory_points_v1(uuid,text,uuid,uuid,integer,integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_manage_card_directory_points_v1(uuid,text,uuid,uuid,integer,integer) TO authenticated;
CREATE FUNCTION public.bees_port_1130_process_checkout_once(p_request_id uuid, p_member_id uuid, p_store_id uuid, p_total_yen integer, p_redeem_points integer) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_process_checkout_once(p_request_id,p_member_id,p_store_id,p_total_yen,p_redeem_points); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_process_checkout_once(uuid,uuid,uuid,integer,integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_process_checkout_once(uuid,uuid,uuid,integer,integer) TO authenticated;
CREATE FUNCTION public.bees_port_1130_process_checkout_once_for_card_v1(p_request_id uuid, p_member_id uuid, p_store_id uuid, p_total_yen integer, p_redeem_points integer, p_card_token text) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_process_checkout_once_for_card_v1(p_request_id,p_member_id,p_store_id,p_total_yen,p_redeem_points,p_card_token); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_process_checkout_once_for_card_v1(uuid,uuid,uuid,integer,integer,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_process_checkout_once_for_card_v1(uuid,uuid,uuid,integer,integer,text) TO authenticated;
CREATE FUNCTION public.bees_port_1130_registered_card_activity_v1(p_card_id uuid) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_registered_card_activity_v1(p_card_id); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_registered_card_activity_v1(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_registered_card_activity_v1(uuid) TO authenticated;
CREATE FUNCTION public.bees_port_1130_registered_card_activity_v2(p_card_id uuid) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_registered_card_activity_v2(p_card_id); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_registered_card_activity_v2(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_registered_card_activity_v2(uuid) TO authenticated;
CREATE FUNCTION public.bees_port_1130_staff_checkout_result_by_request_v1(p_request_id uuid) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_staff_checkout_result_by_request_v1(p_request_id); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_staff_checkout_result_by_request_v1(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_staff_checkout_result_by_request_v1(uuid) TO authenticated;
CREATE FUNCTION public.bees_port_1130_staff_directory_points_access_v1() RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_staff_directory_points_access_v1(); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_staff_directory_points_access_v1() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_staff_directory_points_access_v1() TO authenticated;
CREATE FUNCTION public.bees_port_1130_save_registered_card_note_v1(p_card_id uuid, p_note text) RETURNS text LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_save_registered_card_note_v1(p_card_id,p_note); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_save_registered_card_note_v1(uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_save_registered_card_note_v1(uuid,text) TO authenticated;
CREATE FUNCTION public.bees_port_1130_staff_card_details_v3(p_card_token text) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_staff_card_details_v3(p_card_token); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_staff_card_details_v3(text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_staff_card_details_v3(text) TO authenticated;
CREATE FUNCTION public.bees_port_1130_staff_member_by_card(p_card_token text) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_staff_member_by_card(p_card_token); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_staff_member_by_card(text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_staff_member_by_card(text) TO authenticated;
CREATE FUNCTION public.bees_port_1130_manage_registered_card_v1(p_card_id uuid, p_action text, p_value text) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_manage_registered_card_v1(p_card_id,p_action,p_value); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_manage_registered_card_v1(uuid,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_manage_registered_card_v1(uuid,text,text) TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
