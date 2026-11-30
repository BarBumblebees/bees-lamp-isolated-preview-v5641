-- UNAPPLIED
BEGIN;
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
$function$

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
$function$

COMMIT;
