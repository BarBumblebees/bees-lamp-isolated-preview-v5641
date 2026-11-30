-- Only changed management paths; not a repeat of the eight completed business authorization cycles.
DO $$
DECLARE target uuid:=gen_random_uuid();denied integer:=0;
BEGIN
 IF auth.uid() IS NOT NULL THEN RAISE EXCEPTION 'unauthenticated connection required'; END IF;
 IF private.p10_super_admin_current_v1() IS DISTINCT FROM false THEN RAISE EXCEPTION 'missing session accepted'; END IF;
 BEGIN PERFORM bees_p10_business_trial.admin_store_directory_details(target); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 BEGIN PERFORM bees_p10_business_trial.admin_save_store_profile(target,'{}'); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 BEGIN PERFORM bees_p10_business_trial.admin_save_store_upcoming_event(target,'{}'); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 BEGIN PERFORM bees_p10_business_trial.admin_store_update_details_v540(target,'P10','[]'); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 BEGIN PERFORM bees_p10_business_trial.manage_store_settings(target,5,true); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 BEGIN PERFORM bees_p10_business_trial.admin_update_staff_access(target,true,'staff',NULL); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 BEGIN PERFORM bees_p10_business_trial.admin_update_staff_access_v2(target,true,'staff',NULL,false); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 BEGIN PERFORM bees_p10_business_trial.retire_staff_v1(target,true); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 BEGIN PERFORM bees_p10_business_trial.admin_store_create_v540('P10',5,true,'[]'); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 IF denied<>9 THEN RAISE EXCEPTION 'management denial incomplete: %',denied; END IF;
END;
$$;
SELECT 'PASS: missing super-admin session rejected; 9 changed management paths denied without login; authenticated role/scope/concurrency acceptance pending' AS result;
