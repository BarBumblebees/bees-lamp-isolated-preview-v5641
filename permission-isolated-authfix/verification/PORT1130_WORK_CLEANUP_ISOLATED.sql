-- ISOLATED ONLY. Exact newly-created run, never the previously removed Android account.
CREATE OR REPLACE FUNCTION public.bees_port_1130_work_cleanup()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE ids uuid[]:=ARRAY['409c01ce-5f32-4803-8cf6-147947063aa6','065166a4-3f7c-4296-91cf-a59d01f759a2','799dc50a-63c9-4499-9801-70a5f241bb39','cd8ee65f-3415-4fd2-a814-8ffe0a6b433a','f197ca73-b362-4b5b-b7b8-b2d9ea192fd2']::uuid[];
 cleanup_store_ids uuid[]:=ARRAY['d1130a00-0000-4000-8000-000000000001','d1130a00-0000-4000-8000-000000000002','d1130a00-0000-4000-8000-000000000003']::uuid[];
 cleanup_member_ids uuid[];result jsonb;
BEGIN
 SELECT r.result INTO result FROM public.port1130_work_results r WHERE r.run='port1130-work-cleanup' AND r.step='database cleanup';
 IF FOUND THEN RETURN result; END IF;
 IF (SELECT count(*) FROM auth.users WHERE id=ANY(ids) AND raw_app_meta_data->>'bees_fixture_run'='port1130wfcdcf681e1')<>5 THEN RAISE EXCEPTION 'new fixture Auth identity mismatch'; END IF;
 SELECT array_agg(DISTINCT member_id) INTO cleanup_member_ids FROM bees_port_trial_1130.member_card_credentials WHERE created_by=ANY(ids) AND member_id IS NOT NULL;
 IF EXISTS(SELECT 1 FROM bees_port_trial_1130.member_card_credentials WHERE member_id=ANY(cleanup_member_ids) AND NOT(created_by=ANY(ids))) THEN RAISE EXCEPTION 'mixed card ownership; stop'; END IF;
 DELETE FROM bees_port_trial_1130.checkout_requests WHERE member_id=ANY(cleanup_member_ids);
 DELETE FROM bees_port_trial_1130.point_transactions WHERE member_id=ANY(cleanup_member_ids);
 DELETE FROM bees_port_trial_1130.members WHERE id=ANY(cleanup_member_ids);
 DELETE FROM bees_port_trial_1130.member_card_credentials WHERE created_by=ANY(ids) AND member_id IS NULL;
 DELETE FROM bees_port_trial_1130.store_upcoming_events WHERE store_id=ANY(cleanup_store_ids);
 DELETE FROM bees_port_trial_1130.store_links WHERE store_id=ANY(cleanup_store_ids);
 DELETE FROM bees_port_trial_1130.store_profiles WHERE store_id=ANY(cleanup_store_ids);
 DELETE FROM bees_port_trial_1130.bees_store_management_grants WHERE staff_id=ANY(ids) OR store_id=ANY(cleanup_store_ids);
 DELETE FROM bees_port_trial_1130.staff_permission_overrides WHERE staff_id=ANY(ids);
 DELETE FROM bees_port_trial_1130.card_activation_grants WHERE staff_id=ANY(ids);
 DELETE FROM bees_port_trial_1130.card_activation_admin_denials WHERE staff_id=ANY(ids);
 DELETE FROM bees_port_trial_1130.directory_point_grants WHERE staff_id=ANY(ids);
 DELETE FROM bees_port_trial_1130.staff_onboarding WHERE staff_id=ANY(ids);
 DELETE FROM bees_port_trial_1130.staff_profiles WHERE id=ANY(ids);
 DELETE FROM bees_port_trial_1130.stores WHERE id=ANY(cleanup_store_ids);
 DELETE FROM bees_port_trial_1130.fixture_qr_key;
 result:=jsonb_build_object('fixture_profiles',(SELECT count(*) FROM bees_port_trial_1130.staff_profiles WHERE id=ANY(ids)),
 'fixture_stores',(SELECT count(*) FROM bees_port_trial_1130.stores WHERE id=ANY(cleanup_store_ids)),
 'fixture_credentials',(SELECT count(*) FROM bees_port_trial_1130.member_card_credentials WHERE created_by=ANY(ids)));
 INSERT INTO public.port1130_work_results(run,step,result) VALUES('port1130-work-cleanup','database cleanup',result);
 RETURN result;
END; $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_work_cleanup() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_work_cleanup() TO service_role;
NOTIFY pgrst,'reload schema';
