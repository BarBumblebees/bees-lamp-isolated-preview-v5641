-- New store-editor boundary and underlying link-helper tests. No forged sessions.
DO $$
DECLARE base jsonb:='{"name":"P10","visit_points":5,"links":[],"profile":{"address":"","phone":"","business_hours":"","closed_days":"","description":"","map_enabled":false},"event":{"event_name":"","event_date":null,"event_hours":"","venue_name":"","venue_address":"","event_description":"","poster_path":null,"published":false}}';
 p jsonb;k text;r record;denied integer:=0;sid uuid:=gen_random_uuid();before_links text;after_links text;
BEGIN
 IF private.p10_store_editor_patch_valid_v1(base) IS DISTINCT FROM true THEN RAISE EXCEPTION 'valid patch rejected'; END IF;
 FOREACH k IN ARRAY ARRAY['active','role','staff_id','staff.permission.grant'] LOOP
 IF private.p10_store_editor_patch_valid_v1(base||jsonb_build_object(k,true)) IS DISTINCT FROM false THEN RAISE EXCEPTION 'forbidden field accepted: %',k; END IF;
 END LOOP;
 IF private.p10_store_editor_patch_valid_v1(jsonb_set(base,'{profile}',base->'profile'||'{"role":"super_admin"}'::jsonb)) IS DISTINCT FROM false THEN RAISE EXCEPTION 'nested role accepted'; END IF;
 IF private.p10_store_editor_patch_valid_v1(jsonb_set(base,'{event}',base->'event'||'{"active":true}'::jsonb)) IS DISTINCT FROM false THEN RAISE EXCEPTION 'nested state accepted'; END IF;
 FOR r IN SELECT value FROM jsonb_array_elements('[0,-1,100001,1.5,999999999999999999999,true,"5",null]') LOOP
 IF private.p10_store_editor_patch_valid_v1(jsonb_set(base,'{visit_points}',r.value)) IS DISTINCT FROM false THEN RAISE EXCEPTION 'invalid points accepted: %',r.value; END IF;
 END LOOP;
 FOR r IN SELECT v FROM (VALUES(NULL::jsonb),('null'::jsonb),('[]'::jsonb),('{}'::jsonb),(base-'name'),(jsonb_set(base,'{name}','""')),(jsonb_set(base,'{name}',to_jsonb(repeat('a',81)))),(jsonb_set(base,'{links}','{}')),(jsonb_set(base,'{profile}','[]')),(jsonb_set(base,'{event}','null')),(jsonb_set(base,'{profile,map_enabled}','"true"')),(jsonb_set(base,'{event,published}','"false"')),(jsonb_set(base,'{event,event_date}','true'))) cases(v) LOOP
 IF private.p10_store_editor_patch_valid_v1(r.v) IS DISTINCT FROM false THEN RAISE EXCEPTION 'malformed patch accepted'; END IF;
 END LOOP;
 p:=jsonb_set(base,'{links}','[{"kind":"website","label":"Home","url":"https://example.com"}]');
 IF private.p10_store_editor_patch_valid_v1(p) IS DISTINCT FROM true THEN RAISE EXCEPTION 'valid link rejected'; END IF;
 IF private.p10_store_editor_patch_valid_v1(jsonb_set(p,'{links,0,url}','"javascript:alert(1)"')) IS DISTINCT FROM false THEN RAISE EXCEPTION 'unsafe link accepted'; END IF;
 IF private.p10_store_editor_patch_valid_v1(jsonb_set(p,'{links,0,active}','true')) IS DISTINCT FROM false THEN RAISE EXCEPTION 'link unknown key accepted'; END IF;
 IF private.p10_store_editor_patch_valid_v1(jsonb_set(p,'{links}',(SELECT jsonb_agg(p->'links'->0) FROM generate_series(1,6)))) IS DISTINCT FROM false THEN RAISE EXCEPTION 'six links accepted'; END IF;
 IF auth.uid() IS NOT NULL THEN RAISE EXCEPTION 'unauthenticated connection required'; END IF;
 BEGIN PERFORM public.bees_p10_trial_store_editor_list_v1(); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 BEGIN PERFORM public.bees_p10_trial_store_editor_snapshot_v1(sid); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 BEGIN PERFORM public.bees_p10_trial_save_store_editor_v1(sid,base,'{}'); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 BEGIN PERFORM public.bees_p10_trial_set_store_editor_active_v1(sid,false,true); EXCEPTION WHEN insufficient_privilege THEN denied:=denied+1; END;
 IF denied<>4 THEN RAISE EXCEPTION 'new RPC denial incomplete'; END IF;
 SELECT md5(coalesce(jsonb_agg(to_jsonb(t) ORDER BY id)::text,'')) INTO before_links FROM bees_p10_business_trial.store_links t;
 BEGIN
  INSERT INTO bees_p10_business_trial.stores(id,name,active,visit_points) VALUES(sid,'P10_STORE_EDITOR_ROLLBACK_ONLY',true,5);
  PERFORM bees_p10_business_trial.replace_store_links_v540(sid,p->'links');
  IF NOT EXISTS(SELECT 1 FROM bees_p10_business_trial.store_links WHERE store_id=sid AND kind='website' AND label='Home' AND url='https://example.com' AND sort_order=1 AND id IS NOT NULL) THEN RAISE EXCEPTION 'link creation failed'; END IF;
  BEGIN
   PERFORM bees_p10_business_trial.replace_store_links_v540(sid,'[{"kind":"website","label":"Bad","url":"javascript:alert(1)"}]');
   RAISE EXCEPTION 'invalid link not rejected';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  IF (SELECT count(*) FROM bees_p10_business_trial.store_links WHERE store_id=sid AND label='Home')<>1 THEN RAISE EXCEPTION 'invalid save lost prior link'; END IF;
  PERFORM bees_p10_business_trial.replace_store_links_v540(sid,'[]');
  IF EXISTS(SELECT 1 FROM bees_p10_business_trial.store_links WHERE store_id=sid) THEN RAISE EXCEPTION 'link removal failed'; END IF;
  RAISE EXCEPTION USING ERRCODE='P1099',MESSAGE='successful fixture rollback';
 EXCEPTION WHEN SQLSTATE 'P1099' THEN NULL;
 END;
 IF EXISTS(SELECT 1 FROM bees_p10_business_trial.stores WHERE id=sid) THEN RAISE EXCEPTION 'fixture remained'; END IF;
 SELECT md5(coalesce(jsonb_agg(to_jsonb(t) ORDER BY id)::text,'')) INTO after_links FROM bees_p10_business_trial.store_links t;
 IF before_links IS DISTINCT FROM after_links THEN RAISE EXCEPTION 'existing links changed'; END IF;
END;
$$;
SELECT 'PASS: 32 patch boundary cases; 4 unauthenticated new RPC denials; underlying link create/reject-preserve/remove verified with rolled-back fixtures; authenticated editor acceptance pending' AS result;
