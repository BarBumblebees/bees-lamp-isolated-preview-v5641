-- Predicate/field-boundary regression; authenticated business mutations remain pending.
DO $$
DECLARE r record; actual boolean; expected boolean; k text; denied integer:=0;
 valid jsonb:='{"display_name":"P10 Test","encounter_public_name":"P10 Public"}';
BEGIN
 FOR r IN SELECT a.role actor_role,t.role target_role,s.b in_scope
 FROM (VALUES('super_admin'),('store_admin'),('staff')) a(role)
 CROSS JOIN (VALUES('super_admin'),('store_admin'),('staff')) t(role)
 CROSS JOIN (VALUES(true),(false)) s(b) LOOP
  expected:=CASE r.actor_role WHEN 'super_admin' THEN true ELSE r.target_role='staff' AND r.in_scope END;
  actual:=private.p10_staff_information_policy_v1(r.actor_role,r.target_role,r.in_scope);
  IF actual IS DISTINCT FROM expected THEN RAISE EXCEPTION 'staff information policy failed: %',row_to_json(r); END IF;
 END LOOP;
 IF private.p10_staff_information_policy_v1(NULL,'staff',true) IS DISTINCT FROM false THEN RAISE EXCEPTION 'null role allowed'; END IF;
 IF private.p10_staff_information_patch_valid_v1(valid) IS DISTINCT FROM true THEN RAISE EXCEPTION 'valid name patch rejected'; END IF;
 FOREACH k IN ARRAY ARRAY['role','default_store_id','active','retired_at','permissions','staff.permission.grant','encounter_points_enabled','directory_points_allowed','id'] LOOP
 IF private.p10_staff_information_patch_valid_v1(valid||jsonb_build_object(k,true)) IS DISTINCT FROM false THEN RAISE EXCEPTION 'privilege field accepted: %',k; END IF;
 END LOOP;
 FOR r IN SELECT v FROM (VALUES(NULL::jsonb),('null'::jsonb),('[]'::jsonb),('{}'::jsonb),('{"display_name":"x"}'::jsonb),('{"display_name":"","encounter_public_name":""}'::jsonb),('{"display_name":"   ","encounter_public_name":""}'::jsonb),('{"display_name":true,"encounter_public_name":""}'::jsonb),('{"display_name":"x","encounter_public_name":null}'::jsonb),(jsonb_build_object('display_name',repeat('a',101),'encounter_public_name','')),(jsonb_build_object('display_name','x','encounter_public_name',repeat('a',101)))) cases(v) LOOP
 IF private.p10_staff_information_patch_valid_v1(r.v) IS DISTINCT FROM false THEN RAISE EXCEPTION 'invalid patch accepted: %',r.v; END IF;
 END LOOP;
 IF auth.uid() IS NOT NULL THEN RAISE EXCEPTION 'unauthenticated connection required'; END IF;
 BEGIN PERFORM public.bees_p10_trial_staff_information_list_v1(); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 BEGIN PERFORM public.bees_p10_trial_update_staff_information_v1(gen_random_uuid(),valid,valid); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 IF denied<>2 THEN RAISE EXCEPTION 'unauthenticated access accepted'; END IF;
END;
$$;
SELECT 'PASS: 18 role/scope cases; null role; valid patch; 9 forbidden privilege fields; 11 malformed/invalid patches; 2 unauthenticated public-RPC denials' AS result;
