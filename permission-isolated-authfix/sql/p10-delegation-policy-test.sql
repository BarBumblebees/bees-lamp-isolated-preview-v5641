-- Pure policy regression and genuinely unauthenticated RPC calls.
-- These do not replace acceptance tests with real logged-in sessions.
DO $$
DECLARE actor_id uuid:=gen_random_uuid(); target_id uuid:=gen_random_uuid(); r record; actual boolean; expected boolean; n integer:=0; denied integer:=0;
BEGIN
 FOR r IN SELECT a.role actor_role,t.role target_role,s.b in_scope,d.b delegate,h.b own,x.b self_target
 FROM (VALUES('super_admin'),('store_admin'),('staff')) a(role)
 CROSS JOIN (VALUES('super_admin'),('store_admin'),('staff')) t(role)
 CROSS JOIN (VALUES(true),(false)) s(b) CROSS JOIN (VALUES(true),(false)) d(b)
 CROSS JOIN (VALUES(true),(false)) h(b) CROSS JOIN (VALUES(true),(false)) x(b)
 LOOP
  actual:=private.p10_delegation_policy_v1(actor_id,CASE WHEN r.self_target THEN actor_id ELSE target_id END,r.actor_role,r.target_role,r.in_scope,r.delegate,r.own);
  expected:=false;
  IF NOT r.self_target THEN
   IF r.actor_role='super_admin' AND r.target_role IN('store_admin','staff') THEN expected:=true;
   ELSIF r.actor_role='store_admin' AND r.target_role='staff' AND r.in_scope AND r.delegate AND r.own THEN expected:=true;
   END IF;
  END IF;
  IF actual IS DISTINCT FROM expected THEN RAISE EXCEPTION 'policy case failed: %',row_to_json(r); END IF;
  n:=n+1;
 END LOOP;
 IF n<>144 THEN RAISE EXCEPTION 'matrix incomplete'; END IF;
 IF private.p10_delegation_policy_v1(NULL,target_id,'super_admin','staff',true,true,true) IS DISTINCT FROM false THEN RAISE EXCEPTION 'null actor allowed'; END IF;
 IF private.p10_delegation_policy_v1(actor_id,target_id,NULL,'staff',true,true,true) IS DISTINCT FROM false THEN RAISE EXCEPTION 'unknown role allowed'; END IF;
 IF private.p10_can_delegate_v1(actor_id,target_id,'card.read') IS DISTINCT FROM false THEN RAISE EXCEPTION 'missing profiles allowed'; END IF;
 IF auth.uid() IS NOT NULL THEN RAISE EXCEPTION 'expected genuinely unauthenticated connection'; END IF;
 BEGIN PERFORM public.bees_permission_set_v1(target_id,'card.read',true); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 BEGIN PERFORM public.bees_permission_staff_list_v1(); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 BEGIN PERFORM public.bees_permission_list_v1(target_id); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 BEGIN PERFORM bees_p10_business_trial.set_staff_work_permission_v1(target_id,'card_registration',true); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 IF denied<>4 THEN RAISE EXCEPTION 'unauthenticated endpoint rejection incomplete: %',denied; END IF;
END;
$$;
SELECT 'PASS: 144 policy cases, 3 null/missing-profile cases, 4 unauthenticated endpoint denials; authenticated acceptance pending' AS result;
