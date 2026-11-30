-- DB trigger regression only; not an authentication/authorization acceptance test.
-- All synthetic rows roll back in the caught subtransaction, even on success.
DO $$
DECLARE sid uuid:=gen_random_uuid(); stid uuid:=gen_random_uuid(); other_store uuid:=gen_random_uuid();
BEGIN
 BEGIN
  INSERT INTO bees_p10_business_trial.stores(id,name,active) VALUES(stid,'P10_REVOCATION_ROLLBACK_ONLY',true),(other_store,'P10_REVOCATION_OTHER_ROLLBACK_ONLY',true);
  INSERT INTO bees_p10_business_trial.staff_profiles(id,role,active,default_store_id) VALUES(sid,'store_admin',true,stid);
  INSERT INTO bees_p10_business_trial.store_management_grants(staff_id,store_id) VALUES(sid,stid),(sid,other_store);
  UPDATE bees_p10_business_trial.staff_profiles SET role=role,active=active WHERE id=sid;
  IF (SELECT count(*) FROM bees_p10_business_trial.store_management_grants WHERE staff_id=sid)<>2 THEN RAISE EXCEPTION 'no-op cleared grants'; END IF;
  UPDATE bees_p10_business_trial.staff_profiles SET display_name='P10 cosmetic edit' WHERE id=sid;
  IF (SELECT count(*) FROM bees_p10_business_trial.store_management_grants WHERE staff_id=sid)<>2 THEN RAISE EXCEPTION 'cosmetic edit cleared grants'; END IF;
  UPDATE bees_p10_business_trial.staff_profiles SET role='staff' WHERE id=sid;
  IF EXISTS(SELECT 1 FROM bees_p10_business_trial.store_management_grants WHERE staff_id=sid) THEN RAISE EXCEPTION 'demotion retained grants'; END IF;
  UPDATE bees_p10_business_trial.staff_profiles SET role='store_admin' WHERE id=sid;
  IF EXISTS(SELECT 1 FROM bees_p10_business_trial.store_management_grants WHERE staff_id=sid) THEN RAISE EXCEPTION 'promotion restored grants'; END IF;
  INSERT INTO bees_p10_business_trial.store_management_grants(staff_id,store_id) VALUES(sid,stid);
  UPDATE bees_p10_business_trial.staff_profiles SET active=false WHERE id=sid;
  IF EXISTS(SELECT 1 FROM bees_p10_business_trial.store_management_grants WHERE staff_id=sid) THEN RAISE EXCEPTION 'deactivation retained grants'; END IF;
  UPDATE bees_p10_business_trial.staff_profiles SET active=true WHERE id=sid;
  IF EXISTS(SELECT 1 FROM bees_p10_business_trial.store_management_grants WHERE staff_id=sid) THEN RAISE EXCEPTION 'reactivation restored grants'; END IF;
  INSERT INTO bees_p10_business_trial.store_management_grants(staff_id,store_id) VALUES(sid,stid);
  UPDATE bees_p10_business_trial.staff_profiles SET default_store_id=other_store WHERE id=sid;
  IF EXISTS(SELECT 1 FROM bees_p10_business_trial.store_management_grants WHERE staff_id=sid) THEN RAISE EXCEPTION 'transfer retained grants'; END IF;
  INSERT INTO bees_p10_business_trial.store_management_grants(staff_id,store_id) VALUES(sid,stid);
  UPDATE bees_p10_business_trial.staff_profiles SET retired_at=now() WHERE id=sid;
  IF EXISTS(SELECT 1 FROM bees_p10_business_trial.store_management_grants WHERE staff_id=sid) THEN RAISE EXCEPTION 'retirement retained grants'; END IF;
  RAISE EXCEPTION USING ERRCODE='P1099',MESSAGE='successful test rollback';
 EXCEPTION WHEN SQLSTATE 'P1099' THEN NULL;
 END;
 IF EXISTS(SELECT 1 FROM bees_p10_business_trial.staff_profiles WHERE id=sid) OR EXISTS(SELECT 1 FROM bees_p10_business_trial.stores WHERE id IN(stid,other_store)) THEN RAISE EXCEPTION 'test fixture cleanup failed'; END IF;
END;
$$;
SELECT 'PASS: 8 grant lifecycle assertions; synthetic fixtures rolled back; no authentication spoofing' AS result;
