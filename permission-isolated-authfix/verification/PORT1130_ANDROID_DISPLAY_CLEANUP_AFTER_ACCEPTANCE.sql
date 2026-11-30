-- ISOLATED ONLY. DO NOT RUN before Android acceptance.
-- Display profiles have no Auth accounts. Existing admin Auth/public profile must never be deleted.
-- Keep the port-schema existing-admin binding for subsequent integration testing.
BEGIN;
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM auth.users WHERE id IN('ed113000-0000-4000-8000-000000000001','ed113000-0000-4000-8000-000000000002')) THEN RAISE EXCEPTION 'display profile acquired Auth identity; review required'; END IF;
 IF EXISTS(SELECT 1 FROM bees_port_trial_1130.member_card_credentials WHERE issued_store_id IN('ed113000-0000-4000-8000-000000000011','ed113000-0000-4000-8000-000000000012') OR prepared_store_id IN('ed113000-0000-4000-8000-000000000011','ed113000-0000-4000-8000-000000000012')) OR EXISTS(SELECT 1 FROM bees_port_trial_1130.point_transactions WHERE store_id IN('ed113000-0000-4000-8000-000000000011','ed113000-0000-4000-8000-000000000012')) THEN RAISE EXCEPTION 'business fixture data present; do not use display cleanup'; END IF;
 IF EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='bees-port-1130-posters' AND split_part(name,'/',1) IN('ed113000-0000-4000-8000-000000000011','ed113000-0000-4000-8000-000000000012')) THEN RAISE EXCEPTION 'remove only these display-store images through Storage API first'; END IF;
END $$;
DELETE FROM bees_port_trial_1130.bees_store_management_grants WHERE staff_id IN('ed113000-0000-4000-8000-000000000001','ed113000-0000-4000-8000-000000000002');
DELETE FROM bees_port_trial_1130.staff_permission_overrides WHERE staff_id IN('ed113000-0000-4000-8000-000000000001','ed113000-0000-4000-8000-000000000002');
DELETE FROM bees_port_trial_1130.card_activation_grants WHERE staff_id IN('ed113000-0000-4000-8000-000000000001','ed113000-0000-4000-8000-000000000002');
DELETE FROM bees_port_trial_1130.card_activation_admin_denials WHERE staff_id IN('ed113000-0000-4000-8000-000000000001','ed113000-0000-4000-8000-000000000002');
DELETE FROM bees_port_trial_1130.directory_point_grants WHERE staff_id IN('ed113000-0000-4000-8000-000000000001','ed113000-0000-4000-8000-000000000002');
DELETE FROM bees_port_trial_1130.staff_profiles WHERE id IN('ed113000-0000-4000-8000-000000000001','ed113000-0000-4000-8000-000000000002');
DELETE FROM bees_port_trial_1130.store_upcoming_events WHERE store_id IN('ed113000-0000-4000-8000-000000000011','ed113000-0000-4000-8000-000000000012');
DELETE FROM bees_port_trial_1130.store_profiles WHERE store_id IN('ed113000-0000-4000-8000-000000000011','ed113000-0000-4000-8000-000000000012');
DELETE FROM bees_port_trial_1130.store_links WHERE store_id IN('ed113000-0000-4000-8000-000000000011','ed113000-0000-4000-8000-000000000012');
DELETE FROM bees_port_trial_1130.stores WHERE id IN('ed113000-0000-4000-8000-000000000011','ed113000-0000-4000-8000-000000000012');
COMMIT;
