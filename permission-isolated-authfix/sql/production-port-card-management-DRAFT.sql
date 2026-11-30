-- UNAPPLIED
BEGIN;
CREATE OR REPLACE FUNCTION private.manage_registered_card_v1(p_card_id uuid, p_action text, p_value text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_member uuid;
  v_issued_store uuid;
  v_card private.member_card_credentials%ROWTYPE;
  v_name text;
  v_hash bytea;
  v_new uuid;
BEGIN
  PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR SHARE;
  PERFORM private.bees_require_permission('card.manage');
  IF p_action IS NULL OR p_action NOT IN ('rename', 'revoke', 'reissue', 'delete') THEN
    RAISE EXCEPTION '操作を確認してください' USING ERRCODE = '22023';
  END IF;
  IF p_action = 'delete' THEN
    IF NOT EXISTS (SELECT 1 FROM public.staff_profiles WHERE id=auth.uid() AND role='super_admin' AND active AND retired_at IS NULL) THEN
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
  FROM private.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id IS NOT NULL
    AND (private.bees_super_admin_current() OR private.bees_can_operate_store(c.issued_store_id));
  IF NOT FOUND THEN
    RAISE EXCEPTION '操作できるカードが見つかりません' USING ERRCODE = '42501';
  END IF;

  PERFORM private.bees_lock_card_permission(v_issued_store,'card.manage');

  -- Use the same member-first lock order as point operations.
  PERFORM 1 FROM public.members m WHERE m.id = v_member FOR UPDATE;
  SELECT c.* INTO v_card
  FROM private.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id = v_member
    AND (private.bees_super_admin_current() OR private.bees_can_operate_store(c.issued_store_id))
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION '操作できるカードが見つかりません' USING ERRCODE = '42501';
  END IF;

  PERFORM private.bees_require_card_management(v_card.issued_store_id,p_action);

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

COMMIT;
