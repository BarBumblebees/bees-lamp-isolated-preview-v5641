// Apply and roll back new definitions in disposable PostgreSQL. No auth/session simulation.
const {PGlite}=require('@electric-sql/pglite');
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict');
const dir=path.resolve(__dirname,'../permission-isolated-authfix/sql');
(async()=>{
 const db=new PGlite();await db.exec(`CREATE ROLE anon;CREATE ROLE authenticated;CREATE SCHEMA private;CREATE SCHEMA bees_p10_business_trial;
 CREATE TABLE public.stores(id uuid PRIMARY KEY,name text,active boolean);
 CREATE TABLE bees_p10_business_trial.stores(LIKE public.stores INCLUDING ALL);
 CREATE TABLE public.staff_profiles(id uuid PRIMARY KEY,role text,default_store_id uuid,active boolean,retired_at timestamptz);
 CREATE TABLE bees_p10_business_trial.staff_profiles(LIKE public.staff_profiles INCLUDING ALL,display_name text,encounter_public_name text,encounter_points_enabled boolean);
 INSERT INTO public.staff_profiles VALUES('f3000000-0000-4000-8000-000000000001','staff',NULL,false,NULL);
 INSERT INTO bees_p10_business_trial.staff_profiles VALUES('f3000000-0000-4000-8000-000000000001','staff',NULL,false,NULL,'Retain name','Retain public name',false);`);
 const state=async()=>(await db.query('SELECT (SELECT jsonb_agg(to_jsonb(t)) FROM public.staff_profiles t) public_rows,(SELECT jsonb_agg(to_jsonb(t)) FROM bees_p10_business_trial.staff_profiles t) trial_rows')).rows;
 const before=await state();
 await db.exec(fs.readFileSync(path.join(dir,'p10-profile-security-sync.sql'),'utf8'));
 await db.exec(fs.readFileSync(path.join(dir,'p10-staff-access-editor.sql'),'utf8'));
 assert.equal((await db.query("SELECT to_regprocedure('public.bees_p10_trial_staff_access_editor_list_v1()') IS NOT NULL present")).rows[0].present,true);
 await db.exec(fs.readFileSync(path.join(dir,'p10-staff-access-editor-rollback.sql'),'utf8'));
 await db.exec(fs.readFileSync(path.join(dir,'p10-profile-security-sync-rollback.sql'),'utf8'));
 const {rows}=await db.query("SELECT to_regprocedure('public.bees_p10_trial_staff_access_editor_list_v1()') IS NULL list_removed,to_regprocedure('public.bees_p10_trial_save_staff_access_editor_v1(uuid,text,uuid,boolean,jsonb)') IS NULL save_removed,to_regprocedure('private.p10_write_matching_staff_security_v1(uuid,boolean,text,uuid,timestamptz)') IS NULL writer_removed,(SELECT count(*)=3 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='bees_p10_business_trial' AND p.proname IN('admin_update_staff_access','admin_update_staff_access_v2','retire_staff_v1') AND strpos(p.prosrc,'p10_write_matching_staff_security_v1')=0) originals_restored");
 assert.deepEqual(rows[0],{list_removed:true,save_removed:true,writer_removed:true,originals_restored:true});assert.deepEqual(await state(),before);
 await db.close();console.log(JSON.stringify({passed:true,kind:'Disposable PostgreSQL definition rollback and fixture preservation; live operational rollback untested'}));
})().catch(e=>{console.error(e);process.exit(1)});
