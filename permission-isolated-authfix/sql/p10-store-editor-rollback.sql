-- ISOLATED PROJECT ONLY. Remove the new editor API, retaining saved store data and original APIs.
DROP FUNCTION IF EXISTS public.bees_p10_trial_set_store_editor_active_v1(uuid,boolean,boolean);
DROP FUNCTION IF EXISTS public.bees_p10_trial_save_store_editor_v1(uuid,jsonb,jsonb);
DROP FUNCTION IF EXISTS public.bees_p10_trial_store_editor_snapshot_v1(uuid);
DROP FUNCTION IF EXISTS public.bees_p10_trial_store_editor_list_v1();
DROP FUNCTION IF EXISTS bees_p10_business_trial.set_store_editor_active_v1(uuid,boolean,boolean);
DROP FUNCTION IF EXISTS bees_p10_business_trial.save_store_editor_v1(uuid,jsonb,jsonb);
DROP FUNCTION IF EXISTS bees_p10_business_trial.store_editor_list_v1();
DROP FUNCTION IF EXISTS bees_p10_business_trial.store_editor_snapshot_v1(uuid);
DROP FUNCTION IF EXISTS private.p10_store_editor_patch_valid_v1(jsonb);
