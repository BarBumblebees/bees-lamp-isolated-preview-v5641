-- ISOLATED PROJECT ONLY. Staff names already explicitly saved are retained.
DROP FUNCTION IF EXISTS public.bees_p10_trial_update_staff_information_v1(uuid,jsonb,jsonb);
DROP FUNCTION IF EXISTS public.bees_p10_trial_staff_information_list_v1();
DROP FUNCTION IF EXISTS bees_p10_business_trial.update_staff_information_v1(uuid,jsonb,jsonb);
DROP FUNCTION IF EXISTS bees_p10_business_trial.staff_information_list_v1();
DROP FUNCTION IF EXISTS bees_p10_business_trial.can_manage_staff_information_v1(uuid);
DROP FUNCTION IF EXISTS private.p10_staff_information_patch_valid_v1(jsonb);
DROP FUNCTION IF EXISTS private.p10_staff_information_policy_v1(text,text,boolean);
