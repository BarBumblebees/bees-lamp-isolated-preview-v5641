-- UNAPPLIED production draft. Requires operation guards; isolated port validation pending.
BEGIN;
CREATE FUNCTION private.bees_lock_store_permission(p_store_id uuid,p_permission text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
BEGIN
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR SHARE;
 PERFORM 1 FROM public.stores WHERE id=p_store_id FOR SHARE;
 PERFORM private.bees_require_store_permission(p_store_id,p_permission);
END;
$function$;
REVOKE ALL ON FUNCTION private.bees_lock_store_permission(uuid,text) FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION private.allowed_card_activation_stores()
RETURNS SETOF public.stores LANGUAGE sql STABLE SET search_path='' AS $function$
 SELECT s.* FROM public.stores s WHERE private.bees_can_execute_store_permission(s.id,'card.issue') IS TRUE;
$function$;;
CREATE OR REPLACE FUNCTION private.card_activation_is_allowed(p_staff_id uuid,p_role text,p_store_id uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $function$
 SELECT EXISTS(SELECT 1 FROM public.staff_profiles t JOIN public.stores s ON s.id=p_store_id AND s.active
 WHERE t.id=p_staff_id AND t.role=p_role AND t.active AND t.retired_at IS NULL
 AND (t.role='super_admin' OR (EXISTS(SELECT 1 FROM private.bees_staff_permission_overrides o WHERE o.staff_id=t.id AND o.permission='card.issue' AND o.enabled)
 AND ((t.role='staff' AND t.default_store_id=s.id) OR (t.role='store_admin' AND EXISTS(SELECT 1 FROM private.bees_store_management_grants g WHERE g.staff_id=t.id AND g.store_id=s.id))))));
$function$;;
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
  PERFORM private.bees_lock_store_permission(p_store_id,'card.issue');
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
$function$
;
CREATE OR REPLACE FUNCTION private.activate_card_with_qr_v1(p_card_token text, p_display_name text, p_store_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_activation jsonb;
BEGIN
  PERFORM private.bees_lock_store_permission(p_store_id,'card.issue');
  v_activation := public.activate_prepared_card_v3(p_card_token, p_display_name, p_store_id);
  IF v_activation->>'status' = 'active' THEN
    PERFORM private.store_card_qr_token_v1((v_activation->>'card_id')::uuid, p_card_token);
  END IF;
  RETURN v_activation;
END;
$function$
;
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
  PERFORM private.bees_require_permission('card.manage');
  v_reissue := private.manage_registered_card_v1(p_card_id, 'reissue', p_card_token);
  IF v_reissue->>'status' = 'reissued' THEN
    SELECT c.replaced_by INTO v_replacement FROM private.member_card_credentials c WHERE c.id = p_card_id;
    PERFORM private.store_card_qr_token_v1(v_replacement, p_card_token);
    DELETE FROM private.card_qr_tokens_v1 WHERE card_id = p_card_id;
  END IF;
  RETURN v_reissue;
END;
$function$
;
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
  PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR SHARE;
  PERFORM private.bees_require_permission('card.issue');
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
$function$
;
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
  WHERE s.active IS TRUE AND private.bees_can_operate_store(s.id)
 AND (private.bees_has_permission('card.read') OR private.bees_has_permission('card.issue') OR private.bees_has_permission('point.visit.award') OR private.bees_has_permission('checkout.execute'));

  RETURN v_stores;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.staff_prepared_card_status(p_card_token text)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_status text;
BEGIN
 IF private.bees_has_permission('card.read') IS DISTINCT FROM true AND private.bees_has_permission('card.issue') IS DISTINCT FROM true THEN RAISE EXCEPTION 'card read or issue permission required' USING ERRCODE='42501'; END IF;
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
$function$
;
COMMIT;
