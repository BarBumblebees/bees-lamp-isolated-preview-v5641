-- UNAPPLIED
BEGIN;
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
  PERFORM private.bees_require_permission('card.read');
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
  PERFORM private.bees_require_permission('card.read');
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

COMMIT;
