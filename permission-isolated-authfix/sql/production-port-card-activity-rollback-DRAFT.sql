-- UNAPPLIED
BEGIN;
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
$function$

COMMIT;
