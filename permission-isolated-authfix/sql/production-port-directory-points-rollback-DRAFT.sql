BEGIN;
CREATE OR REPLACE FUNCTION private.manage_card_directory_points_v1(p_card_id uuid, p_action text, p_store_id uuid DEFAULT NULL::uuid, p_request_id uuid DEFAULT NULL::uuid, p_total_yen integer DEFAULT NULL::integer, p_redeem_points integer DEFAULT NULL::integer)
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
  FROM public.staff_profiles sp
  WHERE sp.id = auth.uid() AND sp.active IS TRUE AND sp.retired_at IS NULL
  FOR SHARE OF sp;
  IF NOT FOUND OR public.is_shop_staff() IS DISTINCT FROM true THEN
    RAISE EXCEPTION '管理者として当営業日にログインしてください' USING ERRCODE = 'BC003';
  END IF;
  IF v_role = 'super_admin' THEN
    v_scope_store := NULL;
  ELSIF v_role = 'store_admin' THEN
    PERFORM 1
    FROM private.directory_point_grants g
    JOIN public.stores s ON s.id = g.store_id AND s.active IS TRUE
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
  FROM private.member_card_credentials c
  JOIN public.members m ON m.id = c.member_id
  WHERE c.id = p_card_id AND c.revoked_at IS NULL AND c.replaced_by IS NULL
    AND (v_scope_store IS NULL OR c.issued_store_id = v_scope_store);
  IF NOT FOUND THEN
    RAISE EXCEPTION '操作できる有効なカードが見つかりません。一覧を更新してください' USING ERRCODE = 'BC001';
  END IF;

  CASE p_action
    WHEN 'visit' THEN
      RETURN to_jsonb(private.award_visit_point_checked_v2(v_card.member_id, p_store_id, NULL, p_card_id));
    WHEN 'encounter' THEN
      RETURN to_jsonb(private.award_encounter_point_checked_v2(NULL, p_card_id));
    WHEN 'checkout' THEN
      RETURN private.process_checkout_once_checked_v2(
        p_request_id, v_card.member_id, p_store_id, p_total_yen, p_redeem_points, NULL, p_card_id);
    ELSE
      RETURN jsonb_build_object(
        'member_id', v_card.member_id, 'display_name', v_card.display_name,
        'balance', (SELECT coalesce(sum(t.delta), 0) FROM public.point_transactions t WHERE t.member_id = v_card.member_id),
        'card_number', lpad(v_card.card_number::text, 6, '0'), 'issued_at', v_card.issued_at,
        'issued_store_name', (SELECT s.name FROM public.stores s WHERE s.id = v_card.issued_store_id),
        'issued_staff_name', (SELECT sp.display_name FROM public.staff_profiles sp WHERE sp.id = v_card.issued_by),
        'operation_store_id', v_scope_store,
        'history', (
          SELECT coalesce(jsonb_agg(jsonb_build_object(
            'kind', h.kind, 'delta', h.delta, 'created_at', h.created_at,
            'store', s.name, 'encounter_staff_name', h.encounter_staff_name
          ) ORDER BY h.created_at DESC, h.id DESC), '[]'::jsonb)
          FROM (
            SELECT t.id, t.kind, t.delta, t.created_at, t.store_id, t.encounter_staff_name
            FROM public.point_transactions t
            WHERE t.member_id = v_card.member_id AND (v_scope_store IS NULL OR t.store_id = v_scope_store
              OR (t.kind = 'encounter' AND t.staff_id = auth.uid()))
            ORDER BY t.created_at DESC, t.id DESC LIMIT 20
          ) h LEFT JOIN public.stores s ON s.id = h.store_id
        )
      );
  END CASE;
END;
$function$
;
CREATE OR REPLACE FUNCTION private.staff_directory_points_access_v1()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT public.is_shop_staff() IS TRUE AND EXISTS (
    SELECT 1
    FROM public.staff_profiles sp
    LEFT JOIN private.directory_point_grants g ON g.staff_id = sp.id AND g.store_id = sp.default_store_id
    LEFT JOIN public.stores s ON s.id = g.store_id AND s.active IS TRUE
    WHERE sp.id = auth.uid() AND sp.active IS TRUE AND sp.retired_at IS NULL
      AND (sp.role = 'super_admin' OR (sp.role = 'store_admin' AND s.id IS NOT NULL))
  );
$function$
;
COMMIT;
