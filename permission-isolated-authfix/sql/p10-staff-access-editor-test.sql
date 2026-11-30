-- New editor public entry points without a session; no profile fixture writes.
DO $$
DECLARE denied integer:=0;
BEGIN
 IF auth.uid() IS NOT NULL THEN RAISE EXCEPTION 'unauthenticated connection required'; END IF;
 BEGIN PERFORM public.bees_p10_trial_staff_access_editor_list_v1(); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 BEGIN PERFORM public.bees_p10_trial_save_staff_access_editor_v1(gen_random_uuid(),'store_admin',NULL,true,'{}'); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 IF denied<>2 THEN RAISE EXCEPTION 'unauthenticated editor entry accepted'; END IF;
END;
$$;
SELECT 'PASS: 2 new staff-access RPCs rejected without authentication; real super-admin acceptance pending' AS result;
