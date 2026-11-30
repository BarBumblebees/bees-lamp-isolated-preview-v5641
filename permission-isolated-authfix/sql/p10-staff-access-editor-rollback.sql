-- ISOLATED PROJECT ONLY. Retain explicit saved staff states.
DROP FUNCTION IF EXISTS public.bees_p10_trial_save_staff_access_editor_v1(uuid,text,uuid,boolean,jsonb);
DROP FUNCTION IF EXISTS public.bees_p10_trial_staff_access_editor_list_v1();
DROP FUNCTION IF EXISTS bees_p10_business_trial.save_staff_access_editor_v1(uuid,text,uuid,boolean,jsonb);
DROP FUNCTION IF EXISTS bees_p10_business_trial.staff_access_editor_list_v1();
DROP FUNCTION IF EXISTS private.p10_staff_security_snapshot_v1(uuid);
