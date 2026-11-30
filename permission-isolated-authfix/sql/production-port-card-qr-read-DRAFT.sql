-- UNAPPLIED; public wrapper and encryption format unchanged.
BEGIN;
CREATE OR REPLACE FUNCTION private.registered_card_qr_v1(p_card_id uuid, p_card_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_hash bytea;
  v_saved text;
BEGIN
  PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR SHARE;
  PERFORM private.bees_require_permission('card.read');
  SELECT c.token_hash INTO v_hash FROM private.member_card_credentials c
  WHERE c.id = p_card_id AND c.member_id IS NOT NULL AND c.revoked_at IS NULL
    AND c.replaced_by IS NULL AND (private.bees_super_admin_current() OR private.bees_can_operate_store(c.issued_store_id))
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

COMMIT;
