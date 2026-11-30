-- ISOLATED PROJECT ONLY. Removed grants must be explicitly reapproved, never restored implicitly.
DROP TRIGGER IF EXISTS p10_reset_store_management_grants_v1 ON bees_p10_business_trial.staff_profiles;
DROP TRIGGER IF EXISTS p10_reset_trial_store_management_grants_v1 ON public.staff_profiles;
DROP FUNCTION IF EXISTS bees_p10_business_trial.reset_store_management_grants_v1();
