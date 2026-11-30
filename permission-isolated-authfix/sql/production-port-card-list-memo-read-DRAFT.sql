-- UNAPPLIED
BEGIN;
CREATE OR REPLACE FUNCTION private.list_registered_cards_v2(p_query text, p_kind text, p_offset integer, p_status text)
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
  PERFORM private.bees_require_permission('card.read');
  SELECT CASE WHEN role='staff' THEN default_store_id ELSE NULL END INTO v_store FROM public.staff_profiles WHERE id=auth.uid();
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
      AND (EXISTS (SELECT 1 FROM public.staff_profiles actor WHERE actor.id=auth.uid() AND actor.role='super_admin' AND actor.active AND actor.retired_at IS NULL) OR private.bees_can_operate_store(c.issued_store_id))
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
      'customer_note', CASE WHEN private.bees_has_permission('card.memo.read') THEN coalesce(note.note, '') ELSE NULL END,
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

COMMIT;
