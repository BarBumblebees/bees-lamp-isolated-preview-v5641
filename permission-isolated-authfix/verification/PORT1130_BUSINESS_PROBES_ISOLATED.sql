-- ISOLATED ONLY; owner/service_role probes limited to new fixtures, no Auth claims fabricated.
BEGIN;
CREATE FUNCTION public.bees_port_1130_work_business_state()
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$
 SELECT jsonb_build_object('members',(SELECT coalesce(jsonb_agg(to_jsonb(m)),'[]'::jsonb) FROM bees_port_trial_1130.members m),
 'transactions',(SELECT coalesce(jsonb_agg(to_jsonb(t)),'[]'::jsonb) FROM bees_port_trial_1130.point_transactions t),
 'receipts',(SELECT coalesce(jsonb_agg(to_jsonb(r)),'[]'::jsonb) FROM bees_port_trial_1130.checkout_requests r),
 'cards',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',c.id,'member_id',c.member_id,'store_id',c.issued_store_id,'number',c.card_number,'revoked',c.revoked_at IS NOT NULL,'replaced_by',c.replaced_by)),'[]'::jsonb) FROM bees_port_trial_1130.member_card_credentials c));
$$;
CREATE FUNCTION public.bees_port_1130_work_set_card_store(p_card_id uuid,p_store_id uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF p_store_id IS NOT NULL AND p_store_id NOT IN('d1130a00-0000-4000-8000-000000000001','d1130a00-0000-4000-8000-000000000002','d1130a00-0000-4000-8000-000000000003') THEN RAISE EXCEPTION 'fixture store mismatch'; END IF;
 UPDATE bees_port_trial_1130.member_card_credentials SET issued_store_id=p_store_id WHERE id=p_card_id AND created_by IN('409c01ce-5f32-4803-8cf6-147947063aa6','799dc50a-63c9-4499-9801-70a5f241bb39');
 IF NOT FOUND THEN RAISE EXCEPTION 'fixture card mismatch'; END IF;
 RETURN true;
END; $$;
CREATE FUNCTION public.bees_port_1130_work_hold_profile(p_staff_id uuid,p_milliseconds integer)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF p_staff_id<>'799dc50a-63c9-4499-9801-70a5f241bb39' OR p_milliseconds NOT BETWEEN 1 AND 3000 THEN RAISE EXCEPTION 'fixture lock mismatch'; END IF;
 PERFORM 1 FROM bees_port_trial_1130.staff_profiles WHERE id=p_staff_id FOR NO KEY UPDATE;
 PERFORM pg_catalog.pg_sleep(p_milliseconds/1000.0);
 RETURN true;
END; $$;
CREATE FUNCTION public.bees_port_1130_work_gate_state()
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$
 SELECT jsonb_build_object(
 'holders',count(*) FILTER(WHERE query LIKE '%bees_port_1130_work_hold_profile%' AND wait_event='PgSleep'),
 'revokes',count(*) FILTER(WHERE query LIKE '%bees_port_1130_bees_set_permission%' AND wait_event_type='Lock'),
 'business',count(*) FILTER(WHERE query LIKE '%bees_port_1130_process_checkout_once_for_card_v1%' AND wait_event_type='Lock'))
 FROM pg_catalog.pg_stat_activity WHERE datname=current_database() AND pid<>pg_backend_pid();
$$;
REVOKE ALL ON FUNCTION public.bees_port_1130_work_business_state(),public.bees_port_1130_work_set_card_store(uuid,uuid),public.bees_port_1130_work_hold_profile(uuid,integer),public.bees_port_1130_work_gate_state() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_work_business_state(),public.bees_port_1130_work_set_card_store(uuid,uuid),public.bees_port_1130_work_hold_profile(uuid,integer),public.bees_port_1130_work_gate_state() TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;
