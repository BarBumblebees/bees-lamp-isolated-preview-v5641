-- Changed authenticated admin entry points only; real logged-in acceptance remains pending.
DO $$
DECLARE target uuid:=gen_random_uuid();denied integer:=0;
BEGIN
 IF auth.uid() IS NOT NULL THEN RAISE EXCEPTION 'unauthenticated connection required'; END IF;
 BEGIN PERFORM bees_p10_business_trial.admin_update_staff_access(target,true,'staff',NULL); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 BEGIN PERFORM bees_p10_business_trial.admin_update_staff_access_v2(target,true,'store_admin',NULL,false); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 BEGIN PERFORM bees_p10_business_trial.retire_staff_v1(target,true); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 IF denied<>3 THEN RAISE EXCEPTION 'unauthenticated admin entry accepted'; END IF;
 IF has_function_privilege('authenticated','private.p10_write_matching_staff_security_v1(uuid,boolean,text,uuid,timestamptz)','EXECUTE') OR has_function_privilege('anon','private.p10_write_matching_staff_security_v1(uuid,boolean,text,uuid,timestamptz)','EXECUTE') THEN RAISE EXCEPTION 'private writer exposed'; END IF;
END;
$$;
SELECT 'PASS: 3 unauthenticated admin denials and private-writer ACL; no existing profile mutations; authenticated acceptance pending' AS result;
