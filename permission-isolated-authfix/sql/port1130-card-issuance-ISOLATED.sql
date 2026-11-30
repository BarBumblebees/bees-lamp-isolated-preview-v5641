-- ISOLATED sjwitcwhjtznextxswbm ONLY. No production schema writes.
BEGIN;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.card_activation_is_allowed(p_staff_id uuid, p_role text, p_store_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT CASE
    WHEN p_role IN ('super_admin', 'store_admin') THEN NOT EXISTS (
      SELECT 1 FROM bees_port_trial_1130.card_activation_admin_denials d WHERE d.staff_id = p_staff_id
    )
    WHEN p_role = 'staff' THEN EXISTS (
      SELECT 1 FROM bees_port_trial_1130.card_activation_grants g
      WHERE g.staff_id = p_staff_id AND g.store_id = p_store_id
    )
    ELSE false
  END;
$function$;
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.activate_card_with_qr_v1(p_card_token text, p_display_name text, p_store_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_activation jsonb;
BEGIN
  v_activation := bees_port_trial_1130.api_activate_prepared_card_v3(p_card_token, p_display_name, p_store_id);
  IF v_activation->>'status' = 'active' THEN
    PERFORM bees_port_trial_1130.store_card_qr_token_v1((v_activation->>'card_id')::uuid, p_card_token);
  END IF;
  RETURN v_activation;
END;
$function$;
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.allowed_card_activation_stores()
 RETURNS SETOF bees_port_trial_1130.stores
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT s.* FROM bees_port_trial_1130.stores s
  JOIN bees_port_trial_1130.staff_profiles sp ON sp.id = auth.uid()
  WHERE s.active IS TRUE AND sp.active IS TRUE AND sp.retired_at IS NULL
    AND bees_port_trial_1130.is_current_staff() IS TRUE
    AND (sp.role = 'super_admin' OR s.id = sp.default_store_id)
    AND bees_port_trial_1130.card_activation_is_allowed(sp.id, sp.role, s.id);
$function$;
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.registered_card_store_scope()
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_role text;
  v_store uuid;
BEGIN
  IF bees_port_trial_1130.is_current_staff() IS DISTINCT FROM true THEN
    RAISE EXCEPTION '管理者として当営業日にログインしてください' USING ERRCODE = '42501';
  END IF;
  SELECT sp.role, sp.default_store_id INTO v_role, v_store
  FROM bees_port_trial_1130.staff_profiles sp WHERE sp.id = auth.uid() AND sp.active IS TRUE;
  IF v_role = 'super_admin' THEN RETURN NULL; END IF;
  IF v_role = 'store_admin' AND EXISTS (
    SELECT 1 FROM bees_port_trial_1130.stores s WHERE s.id = v_store AND s.active IS TRUE
  ) THEN RETURN v_store; END IF;
  RAISE EXCEPTION '登録済みカード一覧を閲覧する権限がありません' USING ERRCODE = '42501';
END;
$function$;
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.reissue_card_with_qr_v1(p_card_id uuid, p_card_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_reissue jsonb;
  v_replacement uuid;
BEGIN
  v_reissue := bees_port_trial_1130.manage_registered_card_v1(p_card_id, 'reissue', p_card_token);
  IF v_reissue->>'status' = 'reissued' THEN
    SELECT c.replaced_by INTO v_replacement FROM bees_port_trial_1130.member_card_credentials c WHERE c.id = p_card_id;
    PERFORM bees_port_trial_1130.store_card_qr_token_v1(v_replacement, p_card_token);
    DELETE FROM bees_port_trial_1130.card_qr_tokens_v1 WHERE card_id = p_card_id;
  END IF;
  RETURN v_reissue;
END;
$function$;
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.store_card_qr_token_v1(p_card_id uuid, p_card_token text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
  IF p_card_token IS NULL OR p_card_token !~ '^[A-Za-z0-9_-]{43}$' OR NOT EXISTS (
    SELECT FROM bees_port_trial_1130.member_card_credentials c
    WHERE c.id = p_card_id AND c.member_id IS NOT NULL AND c.revoked_at IS NULL
      AND c.replaced_by IS NULL AND c.token_hash = extensions.digest(p_card_token, 'sha256')
  ) THEN
    RAISE EXCEPTION 'このカードに一致する専用URLを確認できません' USING ERRCODE = '22023';
  END IF;
  INSERT INTO bees_port_trial_1130.card_qr_tokens_v1(card_id, ciphertext)
  VALUES (p_card_id, extensions.pgp_sym_encrypt(p_card_token, bees_port_trial_1130.card_qr_key_v1(), 'cipher-algo=aes256,compress-algo=0'))
  ON CONFLICT (card_id) DO NOTHING;
END;
$function$;
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_activate_card_with_qr_v1(p_card_token text, p_display_name text, p_store_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
BEGIN ATOMIC
 SELECT bees_port_trial_1130.activate_card_with_qr_v1(p_card_token, p_display_name, p_store_id) AS activate_card_with_qr_v1;
END
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_activate_prepared_card(p_card_token text, p_display_name text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
  RAISE EXCEPTION 'v5.6.9のスタッフ画面で発行店舗を指定してください' USING ERRCODE = '42501';
END;
$function$;
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_activate_prepared_card_v3(p_card_token text, p_display_name text, p_store_id uuid)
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
  SELECT s.name INTO v_store_name FROM bees_port_trial_1130.allowed_card_activation_stores() s WHERE s.id = p_store_id;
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
  FROM bees_port_trial_1130.member_card_credentials c
  WHERE c.token_hash = extensions.digest(p_card_token, 'sha256')
    AND c.card_number IS NOT NULL AND c.member_id IS NULL AND c.revoked_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION '未登録の準備済みカードを読み取ってください。登録済みの場合は照会し直してください';
  END IF;
  -- Recheck access after waiting for a competing operation on this card.
  IF NOT EXISTS (SELECT 1 FROM bees_port_trial_1130.allowed_card_activation_stores() s WHERE s.id = p_store_id) THEN
    RAISE EXCEPTION 'この店舗でカードを有効化する権限がありません' USING ERRCODE = '42501';
  END IF;

  INSERT INTO bees_port_trial_1130.members(display_name) VALUES (v_name) RETURNING id INTO v_member_id;
  UPDATE bees_port_trial_1130.member_card_credentials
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
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_issue_member_card(p_member_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
  RAISE EXCEPTION '従来の直接発行は終了しました。事前準備済みカードの登録画面を使用してください' USING ERRCODE = '42501';
END;
$function$;
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_prepare_member_cards(p_count integer, p_store_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
  RAISE EXCEPTION 'v5.6.9のスタッフ画面でカードを事前準備してください' USING ERRCODE = '42501';
END;
$function$;
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_prepare_member_cards_v3(p_count integer, p_reserved_number integer DEFAULT NULL::integer)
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
  IF NOT bees_port_trial_1130.is_current_staff() OR NOT EXISTS (
    SELECT 1 FROM bees_port_trial_1130.staff_profiles WHERE id = auth.uid() AND active AND role = 'super_admin'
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
    v_number := coalesce(p_reserved_number, nextval('bees_port_trial_1130.member_card_number_seq')::integer);
    v_token := translate(rtrim(encode(extensions.gen_random_bytes(32), 'base64'), '='), '+/', '-_');
    INSERT INTO bees_port_trial_1130.member_card_credentials (member_id, token_hash, created_by, card_number)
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
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_reissue_card_with_qr_v1(p_card_id uuid, p_card_token text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
BEGIN ATOMIC
 SELECT bees_port_trial_1130.reissue_card_with_qr_v1(p_card_id, p_card_token) AS reissue_card_with_qr_v1;
END
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_staff_authorized_activation_stores()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF NOT bees_port_trial_1130.is_current_staff() THEN
    RAISE EXCEPTION 'スタッフとして当営業日にログインしてください' USING ERRCODE = '42501';
  END IF;
  RETURN (
    SELECT coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name) ORDER BY s.name, s.id), '[]'::jsonb)
    FROM bees_port_trial_1130.allowed_card_activation_stores() s
  );
END;
$function$;
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_staff_card_stock_stores()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_stores jsonb;
BEGIN
  IF auth.uid() IS NULL
    OR NOT bees_port_trial_1130.is_current_staff()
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
  FROM bees_port_trial_1130.stores AS s
  WHERE s.active IS TRUE;

  RETURN v_stores;
END;
$function$;
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_staff_prepared_card_status(p_card_token text)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_status text;
BEGIN
  IF auth.uid() IS NULL
    OR NOT bees_port_trial_1130.is_current_staff()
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
  FROM bees_port_trial_1130.member_card_credentials c
  WHERE c.token_hash = extensions.digest(p_card_token, 'sha256');

  RETURN COALESCE(v_status, 'unknown');
END;
$function$;
;
-- UNAPPLIED production draft. Requires operation guards; isolated port validation pending.

CREATE FUNCTION bees_port_trial_1130.bees_lock_store_permission(p_store_id uuid,p_permission text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
BEGIN
 PERFORM 1 FROM bees_port_trial_1130.staff_profiles WHERE id=auth.uid() FOR SHARE;
 PERFORM 1 FROM bees_port_trial_1130.stores WHERE id=p_store_id FOR SHARE;
 PERFORM bees_port_trial_1130.require_store_permission(p_store_id,p_permission);
END;
$function$;
REVOKE ALL ON FUNCTION bees_port_trial_1130.bees_lock_store_permission(uuid,text) FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.allowed_card_activation_stores()
RETURNS SETOF bees_port_trial_1130.stores LANGUAGE sql STABLE SET search_path='' AS $function$
 SELECT s.* FROM bees_port_trial_1130.stores s WHERE bees_port_trial_1130.can_execute_store_permission(s.id,'card.issue') IS TRUE;
$function$;;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.card_activation_is_allowed(p_staff_id uuid,p_role text,p_store_id uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $function$
 SELECT p_staff_id=auth.uid() AND EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_profiles WHERE id=p_staff_id AND role=p_role AND active AND retired_at IS NULL)
 AND bees_port_trial_1130.can_execute_store_permission(p_store_id,'card.issue');
$function$;;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_activate_prepared_card_v3(p_card_token text, p_display_name text, p_store_id uuid)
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
  PERFORM bees_port_trial_1130.bees_lock_store_permission(p_store_id,'card.issue');
  SELECT s.name INTO v_store_name FROM bees_port_trial_1130.allowed_card_activation_stores() s WHERE s.id = p_store_id;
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
  FROM bees_port_trial_1130.member_card_credentials c
  WHERE c.token_hash = extensions.digest(p_card_token, 'sha256')
    AND c.card_number IS NOT NULL AND c.member_id IS NULL AND c.revoked_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION '未登録の準備済みカードを読み取ってください。登録済みの場合は照会し直してください';
  END IF;
  -- Recheck access after waiting for a competing operation on this card.
  IF NOT EXISTS (SELECT 1 FROM bees_port_trial_1130.allowed_card_activation_stores() s WHERE s.id = p_store_id) THEN
    RAISE EXCEPTION 'この店舗でカードを有効化する権限がありません' USING ERRCODE = '42501';
  END IF;

  INSERT INTO bees_port_trial_1130.members(display_name) VALUES (v_name) RETURNING id INTO v_member_id;
  UPDATE bees_port_trial_1130.member_card_credentials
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
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.activate_card_with_qr_v1(p_card_token text, p_display_name text, p_store_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_activation jsonb;
BEGIN
  PERFORM bees_port_trial_1130.bees_lock_store_permission(p_store_id,'card.issue');
  v_activation := bees_port_trial_1130.api_activate_prepared_card_v3(p_card_token, p_display_name, p_store_id);
  IF v_activation->>'status' = 'active' THEN
    PERFORM bees_port_trial_1130.store_card_qr_token_v1((v_activation->>'card_id')::uuid, p_card_token);
  END IF;
  RETURN v_activation;
END;
$function$;
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.reissue_card_with_qr_v1(p_card_id uuid, p_card_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_reissue jsonb;
  v_replacement uuid;
BEGIN
  PERFORM bees_port_trial_1130.require_permission('card.manage');
  v_reissue := bees_port_trial_1130.manage_registered_card_v1(p_card_id, 'reissue', p_card_token);
  IF v_reissue->>'status' = 'reissued' THEN
    SELECT c.replaced_by INTO v_replacement FROM bees_port_trial_1130.member_card_credentials c WHERE c.id = p_card_id;
    PERFORM bees_port_trial_1130.store_card_qr_token_v1(v_replacement, p_card_token);
    DELETE FROM bees_port_trial_1130.card_qr_tokens_v1 WHERE card_id = p_card_id;
  END IF;
  RETURN v_reissue;
END;
$function$;
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_prepare_member_cards_v3(p_count integer, p_reserved_number integer DEFAULT NULL::integer)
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
  PERFORM 1 FROM bees_port_trial_1130.staff_profiles WHERE id=auth.uid() FOR SHARE;
  PERFORM bees_port_trial_1130.require_permission('card.issue');
  IF NOT bees_port_trial_1130.is_current_staff() OR NOT EXISTS (
    SELECT 1 FROM bees_port_trial_1130.staff_profiles WHERE id = auth.uid() AND active AND role = 'super_admin'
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
    v_number := coalesce(p_reserved_number, nextval('bees_port_trial_1130.member_card_number_seq')::integer);
    v_token := translate(rtrim(encode(extensions.gen_random_bytes(32), 'base64'), '='), '+/', '-_');
    INSERT INTO bees_port_trial_1130.member_card_credentials (member_id, token_hash, created_by, card_number)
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
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_staff_card_stock_stores()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_stores jsonb;
BEGIN
  IF auth.uid() IS NULL
    OR NOT bees_port_trial_1130.is_current_staff()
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
  FROM bees_port_trial_1130.stores AS s
  WHERE s.active IS TRUE AND bees_port_trial_1130.can_operate_store(s.id)
 AND (bees_port_trial_1130.has_permission('card.read') OR bees_port_trial_1130.has_permission('card.issue') OR bees_port_trial_1130.has_permission('point.visit.award') OR bees_port_trial_1130.has_permission('checkout.execute'));

  RETURN v_stores;
END;
$function$;
;
CREATE OR REPLACE FUNCTION bees_port_trial_1130.api_staff_prepared_card_status(p_card_token text)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_status text;
BEGIN
 IF bees_port_trial_1130.has_permission('card.read') IS DISTINCT FROM true AND bees_port_trial_1130.has_permission('card.issue') IS DISTINCT FROM true THEN RAISE EXCEPTION 'card read or issue permission required' USING ERRCODE='42501'; END IF;
  IF auth.uid() IS NULL
    OR NOT bees_port_trial_1130.is_current_staff()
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
  FROM bees_port_trial_1130.member_card_credentials c
  WHERE c.token_hash = extensions.digest(p_card_token, 'sha256');

  RETURN COALESCE(v_status, 'unknown');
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
  v_card bees_port_trial_1130.member_card_credentials%ROWTYPE;
  v_name text;
  v_hash bytea;
  v_new uuid;
BEGIN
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

  SELECT c.member_id INTO v_member
  FROM bees_port_trial_1130.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id IS NOT NULL
    AND bees_port_trial_1130.can_operate_store(c.issued_store_id);
  IF NOT FOUND THEN
    RAISE EXCEPTION '操作できるカードが見つかりません' USING ERRCODE = '42501';
  END IF;

  -- Use the same member-first lock order as point operations.
  PERFORM 1 FROM bees_port_trial_1130.members m WHERE m.id = v_member FOR UPDATE;
  SELECT c.* INTO v_card
  FROM bees_port_trial_1130.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id = v_member
    AND bees_port_trial_1130.can_operate_store(c.issued_store_id)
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


REVOKE ALL ON ALL FUNCTIONS IN SCHEMA bees_port_trial_1130 FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.bees_port_1130_activate_card_with_qr_v1(p_card_token text, p_display_name text, p_store_id uuid) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_activate_card_with_qr_v1(p_card_token,p_display_name,p_store_id); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_activate_card_with_qr_v1(text,text,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_activate_card_with_qr_v1(text,text,uuid) TO authenticated;
CREATE FUNCTION public.bees_port_1130_activate_prepared_card(p_card_token text, p_display_name text) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_activate_prepared_card(p_card_token,p_display_name); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_activate_prepared_card(text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_activate_prepared_card(text,text) TO authenticated;
CREATE FUNCTION public.bees_port_1130_activate_prepared_card_v3(p_card_token text, p_display_name text, p_store_id uuid) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_activate_prepared_card_v3(p_card_token,p_display_name,p_store_id); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_activate_prepared_card_v3(text,text,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_activate_prepared_card_v3(text,text,uuid) TO authenticated;
CREATE FUNCTION public.bees_port_1130_issue_member_card(p_member_id uuid) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_issue_member_card(p_member_id); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_issue_member_card(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_issue_member_card(uuid) TO authenticated;
CREATE FUNCTION public.bees_port_1130_prepare_member_cards(p_count integer, p_store_id uuid) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_prepare_member_cards(p_count,p_store_id); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_prepare_member_cards(integer,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_prepare_member_cards(integer,uuid) TO authenticated;
CREATE FUNCTION public.bees_port_1130_prepare_member_cards_v3(p_count integer, p_reserved_number integer DEFAULT NULL) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_prepare_member_cards_v3(p_count,p_reserved_number); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_prepare_member_cards_v3(integer,integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_prepare_member_cards_v3(integer,integer) TO authenticated;
CREATE FUNCTION public.bees_port_1130_reissue_card_with_qr_v1(p_card_id uuid, p_card_token text) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_reissue_card_with_qr_v1(p_card_id,p_card_token); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_reissue_card_with_qr_v1(uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_reissue_card_with_qr_v1(uuid,text) TO authenticated;
CREATE FUNCTION public.bees_port_1130_staff_authorized_activation_stores() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_staff_authorized_activation_stores(); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_staff_authorized_activation_stores() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_staff_authorized_activation_stores() TO authenticated;
CREATE FUNCTION public.bees_port_1130_staff_card_stock_stores() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_staff_card_stock_stores(); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_staff_card_stock_stores() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_staff_card_stock_stores() TO authenticated;
CREATE FUNCTION public.bees_port_1130_staff_prepared_card_status(p_card_token text) RETURNS text LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.api_staff_prepared_card_status(p_card_token); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_staff_prepared_card_status(text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_staff_prepared_card_status(text) TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
