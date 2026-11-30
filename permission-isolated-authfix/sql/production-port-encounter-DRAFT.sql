-- UNAPPLIED
BEGIN;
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

  PERFORM private.bees_require_permission('point.encounter.award');

  -- Consult current DB permission on EVERY award, including after an admin revokes it.
  SELECT COALESCE(sp.encounter_public_name,sp.display_name) INTO v_staff_name
  FROM public.staff_profiles sp
  WHERE sp.id = v_staff_id AND sp.active IS TRUE AND sp.retired_at IS NULL
  FOR SHARE;

  IF NOT FOUND OR private.bees_has_permission('point.encounter.award') IS DISTINCT FROM true THEN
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

COMMIT;
