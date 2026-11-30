-- Actual isolated DB trigger regression, no spoofed auth/session, rollback-only dedicated fixtures.
DO $$
DECLARE sid uuid:=gen_random_uuid(); stid uuid:=gen_random_uuid(); other_store uuid:=gen_random_uuid(); i integer; before_overrides text; after_overrides text;
BEGIN
 SELECT md5(coalesce(jsonb_agg(to_jsonb(t) ORDER BY staff_id,permission)::text,'')) INTO before_overrides FROM private.bees_staff_permission_overrides t;
 BEGIN
  INSERT INTO bees_p10_business_trial.stores(id,name,active) VALUES(stid,'P10_LIFECYCLE_ROLLBACK_ONLY',true),(other_store,'P10_LIFECYCLE_OTHER_ROLLBACK_ONLY',true);
  INSERT INTO bees_p10_business_trial.staff_profiles(id,role,active,default_store_id,encounter_points_enabled) VALUES(sid,'store_admin',true,stid,true);
  INSERT INTO bees_p10_business_trial.card_activation_admin_denials(staff_id) VALUES(sid);
  FOR i IN 1..4 LOOP
   UPDATE bees_p10_business_trial.staff_profiles SET role='store_admin',active=true,retired_at=NULL,default_store_id=stid WHERE id=sid;
   UPDATE bees_p10_business_trial.staff_profiles SET encounter_points_enabled=true WHERE id=sid;
   INSERT INTO bees_p10_business_trial.store_management_grants(staff_id,store_id) VALUES(sid,stid);
   INSERT INTO bees_p10_business_trial.card_activation_grants(staff_id,store_id,granted_by) VALUES(sid,stid,sid);
   INSERT INTO bees_p10_business_trial.directory_point_grants(staff_id,store_id) VALUES(sid,stid);
   IF i=1 THEN
    UPDATE bees_p10_business_trial.staff_profiles SET role=role,active=active,display_name='P10 cosmetic change' WHERE id=sid;
    IF (SELECT count(*) FROM bees_p10_business_trial.store_management_grants WHERE staff_id=sid)<>1 OR (SELECT count(*) FROM bees_p10_business_trial.card_activation_grants WHERE staff_id=sid)<>1 OR (SELECT count(*) FROM bees_p10_business_trial.directory_point_grants WHERE staff_id=sid)<>1 OR (SELECT encounter_points_enabled FROM bees_p10_business_trial.staff_profiles WHERE id=sid) IS DISTINCT FROM true THEN RAISE EXCEPTION 'no-op/cosmetic change revoked permissions'; END IF;
   END IF;
   IF i=1 THEN UPDATE bees_p10_business_trial.staff_profiles SET role='staff' WHERE id=sid;
   ELSIF i=2 THEN UPDATE bees_p10_business_trial.staff_profiles SET active=false WHERE id=sid;
   ELSIF i=3 THEN UPDATE bees_p10_business_trial.staff_profiles SET retired_at=now() WHERE id=sid;
   ELSE UPDATE bees_p10_business_trial.staff_profiles SET default_store_id=other_store WHERE id=sid;
   END IF;
   IF EXISTS(SELECT 1 FROM bees_p10_business_trial.store_management_grants WHERE staff_id=sid) OR EXISTS(SELECT 1 FROM bees_p10_business_trial.card_activation_grants WHERE staff_id=sid) OR EXISTS(SELECT 1 FROM bees_p10_business_trial.directory_point_grants WHERE staff_id=sid) OR (SELECT encounter_points_enabled FROM bees_p10_business_trial.staff_profiles WHERE id=sid) IS DISTINCT FROM false THEN RAISE EXCEPTION 'stale legacy permission retained: case %',i; END IF;
   IF NOT EXISTS(SELECT 1 FROM bees_p10_business_trial.card_activation_admin_denials WHERE staff_id=sid) THEN RAISE EXCEPTION 'negative denial lost'; END IF;
   UPDATE bees_p10_business_trial.staff_profiles SET role='store_admin',active=true,retired_at=NULL,default_store_id=stid WHERE id=sid;
   IF EXISTS(SELECT 1 FROM bees_p10_business_trial.card_activation_grants WHERE staff_id=sid) OR EXISTS(SELECT 1 FROM bees_p10_business_trial.directory_point_grants WHERE staff_id=sid) OR (SELECT encounter_points_enabled FROM bees_p10_business_trial.staff_profiles WHERE id=sid) IS DISTINCT FROM false THEN RAISE EXCEPTION 'permission revived: case %',i; END IF;
  END LOOP;
  RAISE EXCEPTION USING ERRCODE='P1099',MESSAGE='successful fixture rollback';
 EXCEPTION WHEN SQLSTATE 'P1099' THEN NULL;
 END;
 IF EXISTS(SELECT 1 FROM bees_p10_business_trial.staff_profiles WHERE id=sid) OR EXISTS(SELECT 1 FROM bees_p10_business_trial.stores WHERE id IN(stid,other_store)) OR EXISTS(SELECT 1 FROM bees_p10_business_trial.card_activation_admin_denials WHERE staff_id=sid) THEN RAISE EXCEPTION 'test fixture remained'; END IF;
 SELECT md5(coalesce(jsonb_agg(to_jsonb(t) ORDER BY staff_id,permission)::text,'')) INTO after_overrides FROM private.bees_staff_permission_overrides t;
 IF before_overrides IS DISTINCT FROM after_overrides THEN RAISE EXCEPTION 'existing permission overrides changed'; END IF;
END;
$$;
SELECT 'PASS: 4 lifecycle transitions with legacy grant removal, encounter reset, retained denials and no resurrection; no-op preserved; fixtures rolled back; existing override fingerprint unchanged' AS result;
