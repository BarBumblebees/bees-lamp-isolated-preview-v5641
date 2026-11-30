-- ISOLATED ONLY. Display profiles have no new Auth accounts. Existing Auth/password/public profile is untouched.
BEGIN;
DO $$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM auth.users u JOIN public.staff_profiles p ON p.id=u.id WHERE u.id='69fa6111-a079-456b-8e99-0bbf146610c6' AND u.email='permission-admin-test@example.com' AND p.role='super_admin' AND p.active AND p.retired_at IS NULL) THEN RAISE EXCEPTION 'existing isolated admin not verified'; END IF;
END $$;
INSERT INTO bees_port_trial_1130.stores(id,name,active,visit_points) VALUES
('ed113000-0000-4000-8000-000000000011','PORT1130 表示確認店A',true,5),
('ed113000-0000-4000-8000-000000000012','PORT1130 表示確認店B',true,5);
INSERT INTO bees_port_trial_1130.staff_profiles(id,display_name,role,default_store_id,active) VALUES
('69fa6111-a079-456b-8e99-0bbf146610c6','PORT1130 実機管理者','super_admin',NULL,true),
('ed113000-0000-4000-8000-000000000001','PORT1130 表示確認・一般スタッフ','staff','ed113000-0000-4000-8000-000000000012',true),
('ed113000-0000-4000-8000-000000000002','PORT1130 表示確認・店舗管理者','store_admin','ed113000-0000-4000-8000-000000000011',true);
COMMIT;