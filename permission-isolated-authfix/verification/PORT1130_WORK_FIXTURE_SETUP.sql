-- ISOLATED ONLY. One-off dedicated fixture IDs; do not rerun after cleanup.
BEGIN;
DO $$ BEGIN
 IF (SELECT count(*) FROM auth.users WHERE id IN ('409c01ce-5f32-4803-8cf6-147947063aa6','065166a4-3f7c-4296-91cf-a59d01f759a2','799dc50a-63c9-4499-9801-70a5f241bb39','cd8ee65f-3415-4fd2-a814-8ffe0a6b433a','f197ca73-b362-4b5b-b7b8-b2d9ea192fd2') AND raw_app_meta_data->>'bees_fixture_run'='port1130wfcdcf681e1')<>5 THEN RAISE EXCEPTION 'fixture identity mismatch'; END IF;
END $$;
INSERT INTO bees_port_trial_1130.stores(id,name,active,visit_points) VALUES
('d1130a00-0000-4000-8000-000000000001','Port1130 Work A',true,5),
('d1130a00-0000-4000-8000-000000000002','Port1130 Work B',true,5),
('d1130a00-0000-4000-8000-000000000003','Port1130 Work C',true,5);
INSERT INTO bees_port_trial_1130.staff_profiles(id,display_name,role,default_store_id) VALUES
('409c01ce-5f32-4803-8cf6-147947063aa6','Port Work admin','super_admin',NULL),
('065166a4-3f7c-4296-91cf-a59d01f759a2','Port Work manager','store_admin','d1130a00-0000-4000-8000-000000000001'),
('799dc50a-63c9-4499-9801-70a5f241bb39','Port Work staff A','staff','d1130a00-0000-4000-8000-000000000001'),
('cd8ee65f-3415-4fd2-a814-8ffe0a6b433a','Port Work staff B','staff','d1130a00-0000-4000-8000-000000000002'),
('f197ca73-b362-4b5b-b7b8-b2d9ea192fd2','Port Work staff C','staff','d1130a00-0000-4000-8000-000000000003');
INSERT INTO bees_port_trial_1130.bees_store_management_grants(staff_id,store_id) VALUES
('065166a4-3f7c-4296-91cf-a59d01f759a2','d1130a00-0000-4000-8000-000000000001'),
('065166a4-3f7c-4296-91cf-a59d01f759a2','d1130a00-0000-4000-8000-000000000002');
INSERT INTO bees_port_trial_1130.staff_permission_overrides(staff_id,permission,enabled)
SELECT id,k,true FROM bees_port_trial_1130.staff_profiles CROSS JOIN unnest(ARRAY['card.read','card.issue','card.manage']) k WHERE id IN ('065166a4-3f7c-4296-91cf-a59d01f759a2','799dc50a-63c9-4499-9801-70a5f241bb39');
INSERT INTO bees_port_trial_1130.staff_permission_overrides VALUES('065166a4-3f7c-4296-91cf-a59d01f759a2','staff.permission.grant',true);
CREATE FUNCTION public.bees_port_1130_work_set_permission(p_staff_id uuid,p_permission text,p_enabled boolean)
RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT bees_port_trial_1130.set_permission(p_staff_id,p_permission,p_enabled); $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_work_set_permission(uuid,text,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_work_set_permission(uuid,text,boolean) TO authenticated;
CREATE FUNCTION public.bees_port_1130_work_evidence()
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$
SELECT jsonb_build_object('cards',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',c.id,'member_id',c.member_id,'number',c.card_number,'issued_store_id',c.issued_store_id,'replaced_by',c.replaced_by,'revoked',c.revoked_at IS NOT NULL,'qr',EXISTS(SELECT 1 FROM bees_port_trial_1130.card_qr_tokens_v1 q WHERE q.card_id=c.id),'balance',(SELECT coalesce(sum(delta),0) FROM bees_port_trial_1130.point_transactions t WHERE t.member_id=c.member_id),'transactions',(SELECT count(*) FROM bees_port_trial_1130.point_transactions t WHERE t.member_id=c.member_id))),'[]'::jsonb) FROM bees_port_trial_1130.member_card_credentials c),
'profile_count',(SELECT count(*) FROM bees_port_trial_1130.staff_profiles));
$$;
REVOKE ALL ON FUNCTION public.bees_port_1130_work_evidence() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_work_evidence() TO service_role;
CREATE FUNCTION public.bees_port_1130_work_seed_balance(p_member_id uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM bees_port_trial_1130.member_card_credentials WHERE member_id=p_member_id AND created_by='409c01ce-5f32-4803-8cf6-147947063aa6') THEN RAISE EXCEPTION 'fixture mismatch'; END IF;
 INSERT INTO bees_port_trial_1130.point_transactions(member_id,store_id,staff_id,kind,delta)
 VALUES(p_member_id,'d1130a00-0000-4000-8000-000000000001','409c01ce-5f32-4803-8cf6-147947063aa6','earn',7);
 RETURN true;
END; $$;
REVOKE ALL ON FUNCTION public.bees_port_1130_work_seed_balance(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.bees_port_1130_work_seed_balance(uuid) TO service_role;
NOTIFY pgrst,'reload schema';
COMMIT;