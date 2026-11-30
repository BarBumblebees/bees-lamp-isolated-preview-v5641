-- ISOLATED PROJECT ONLY sjwitcwhjtznextxswbm. Run after Android visibility acceptance.
-- Exact newly-created fixture only; never delete another account.
BEGIN;
DO $$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM auth.users WHERE id='a36cdded-d256-42cc-9b02-d2976cc714f8'::uuid AND email='p10work202611308a20b53bb7-manager@example.com' AND raw_user_meta_data->>'p10_work_fixture'='p10work202611308a20b53bb7' AND raw_user_meta_data->>'p10_fixture_label'='manager') THEN RAISE EXCEPTION 'display fixture identity mismatch'; END IF;
END; $$;
DELETE FROM private.bees_staff_permission_overrides WHERE staff_id='a36cdded-d256-42cc-9b02-d2976cc714f8'::uuid;
DELETE FROM bees_p10_business_trial.store_management_grants WHERE staff_id='a36cdded-d256-42cc-9b02-d2976cc714f8'::uuid;
DELETE FROM bees_p10_business_trial.card_activation_grants WHERE staff_id='a36cdded-d256-42cc-9b02-d2976cc714f8'::uuid;
DELETE FROM bees_p10_business_trial.card_activation_admin_denials WHERE staff_id='a36cdded-d256-42cc-9b02-d2976cc714f8'::uuid;
DELETE FROM bees_p10_business_trial.directory_point_grants WHERE staff_id='a36cdded-d256-42cc-9b02-d2976cc714f8'::uuid;
DELETE FROM auth.sessions WHERE user_id='a36cdded-d256-42cc-9b02-d2976cc714f8'::uuid;
DELETE FROM bees_p10_business_trial.staff_profiles WHERE id='a36cdded-d256-42cc-9b02-d2976cc714f8'::uuid;
DELETE FROM public.staff_profiles WHERE id='a36cdded-d256-42cc-9b02-d2976cc714f8'::uuid;
DELETE FROM auth.users WHERE id='a36cdded-d256-42cc-9b02-d2976cc714f8'::uuid AND email='p10work202611308a20b53bb7-manager@example.com';
COMMIT;
