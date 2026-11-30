-- Captured verification query executed after the isolated migration.
-- Helper checks only; not a logged-in issuance or cross-store acceptance test.
select jsonb_build_object(
 'unauthenticated_no_stores',(auth.uid() IS NULL AND NOT EXISTS(SELECT 1 FROM bees_p10_business_trial.allowed_card_activation_stores())),
 'unknown_role_denied',bees_p10_business_trial.card_activation_is_allowed(gen_random_uuid(),'unknown',gen_random_uuid()) IS FALSE,
 'super_admin_full_access',bees_p10_business_trial.card_activation_is_allowed(gen_random_uuid(),'super_admin',gen_random_uuid()) IS TRUE,
 'authenticated_direct_execute',has_function_privilege('authenticated','bees_p10_business_trial.allowed_card_activation_stores()','EXECUTE')) verification;
