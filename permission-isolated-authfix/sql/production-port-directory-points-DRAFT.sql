-- UNAPPLIED; directory ID operations use the same explicit permissions and store scope as token operations.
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
  PERFORM private.bees_require_permission('card.read');
  IF p_action IS NULL OR p_action NOT IN ('select','visit','encounter','checkout') THEN RAISE EXCEPTION 'invalid directory operation' USING ERRCODE='22023'; END IF;
  IF v_role<>'staff' THEN v_scope_store:=NULL; END IF;
  IF p_action='visit' THEN PERFORM private.bees_lock_store_permission(p_store_id,'point.visit.award');
  ELSIF p_action='checkout' THEN PERFORM private.bees_lock_store_permission(p_store_id,'checkout.execute');
  ELSIF p_action='encounter' THEN PERFORM private.bees_require_permission('point.encounter.award'); END IF;

  SELECT c.member_id, c.card_number, c.issued_at, c.issued_store_id, c.issued_by, m.display_name
  INTO v_card
  FROM private.member_card_credentials c
  JOIN public.members m ON m.id = c.member_id
  WHERE c.id = p_card_id AND c.revoked_at IS NULL AND c.replaced_by IS NULL
    AND (private.bees_super_admin_current() OR private.bees_can_operate_store(c.issued_store_id));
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
        'operation_store_id', coalesce(v_scope_store,CASE WHEN private.bees_can_operate_store(p_store_id) THEN p_store_id END),
        'operation_stores',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',s.id,'name',s.name) ORDER BY s.name,s.id),'[]'::jsonb) FROM public.stores s WHERE private.bees_can_operate_store(s.id)),
        'history', (
          SELECT coalesce(jsonb_agg(jsonb_build_object(
            'kind', h.kind, 'delta', h.delta, 'created_at', h.created_at,
            'store', s.name, 'encounter_staff_name', h.encounter_staff_name
          ) ORDER BY h.created_at DESC, h.id DESC), '[]'::jsonb)
          FROM (
            SELECT t.id, t.kind, t.delta, t.created_at, t.store_id, t.encounter_staff_name
            FROM public.point_transactions t
            WHERE t.member_id = v_card.member_id AND (private.bees_super_admin_current() OR private.bees_can_operate_store(t.store_id) OR (t.kind = 'encounter' AND t.staff_id = auth.uid()))
            ORDER BY t.created_at DESC, t.id DESC LIMIT 20
          ) h LEFT JOIN public.stores s ON s.id = h.store_id
        )
      );
  END CASE;
END;
$function$;

CREATE OR REPLACE FUNCTION private.staff_directory_points_access_v1()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT private.bees_has_permission('card.read') AND
 (private.bees_has_permission('point.visit.award') OR private.bees_has_permission('point.encounter.award') OR private.bees_has_permission('checkout.execute'))
 AND EXISTS(SELECT 1 FROM public.stores s WHERE private.bees_can_operate_store(s.id));
$$;
COMMIT;
