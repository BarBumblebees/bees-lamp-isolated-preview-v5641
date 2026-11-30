// Exact trigger code in a disposable PostgreSQL engine with minimal fixture tables.
// Public/trial trigger and override deletion regression, not authenticated acceptance.
const {PGlite}=require('@electric-sql/pglite');
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict');
const sqlDir=path.resolve(__dirname,'../permission-isolated-authfix/sql');
(async()=>{
 const db=new PGlite();
 await db.exec(`CREATE ROLE anon;CREATE ROLE authenticated;CREATE SCHEMA private;CREATE SCHEMA bees_p10_business_trial;
 CREATE TABLE public.staff_profiles(id uuid PRIMARY KEY,role text,active boolean,retired_at timestamptz,default_store_id uuid);
 CREATE TABLE bees_p10_business_trial.staff_profiles(LIKE public.staff_profiles INCLUDING ALL,encounter_points_enabled boolean);
 CREATE TABLE private.bees_staff_permission_overrides(staff_id uuid REFERENCES public.staff_profiles(id),permission text,enabled boolean,PRIMARY KEY(staff_id,permission));
 CREATE TABLE bees_p10_business_trial.store_management_grants(staff_id uuid,store_id uuid);
 CREATE TABLE bees_p10_business_trial.card_activation_grants(staff_id uuid,store_id uuid,granted_by uuid);
 CREATE TABLE bees_p10_business_trial.directory_point_grants(staff_id uuid,store_id uuid);
 CREATE TABLE bees_p10_business_trial.card_activation_admin_denials(staff_id uuid PRIMARY KEY);`);
 await db.exec(fs.readFileSync(path.join(sqlDir,'p10-staff-permission-lifecycle.sql'),'utf8'));
 const old=fs.readFileSync(path.join(sqlDir,'p10-scope-revocation.sql'),'utf8');
 await db.exec(old.slice(old.indexOf('CREATE TRIGGER')));
 const sid='f1000000-0000-4000-8000-000000000001',store='f1000000-0000-4000-8000-000000000002',other='f1000000-0000-4000-8000-000000000003';
 await db.exec(`INSERT INTO public.staff_profiles VALUES('${sid}','store_admin',true,NULL,'${store}');INSERT INTO bees_p10_business_trial.staff_profiles VALUES('${sid}','store_admin',true,NULL,'${store}',false);INSERT INTO bees_p10_business_trial.card_activation_admin_denials VALUES('${sid}');`);
 const seed=async()=>{await db.exec(`INSERT INTO private.bees_staff_permission_overrides VALUES('${sid}','card.read',true),('${sid}','staff.permission.grant',true),('${sid}','store.manage',false);INSERT INTO bees_p10_business_trial.store_management_grants VALUES('${sid}','${store}');INSERT INTO bees_p10_business_trial.card_activation_grants VALUES('${sid}','${store}','${sid}');INSERT INTO bees_p10_business_trial.directory_point_grants VALUES('${sid}','${store}');UPDATE bees_p10_business_trial.staff_profiles SET encounter_points_enabled=true WHERE id='${sid}';`);};
 const counts=async()=>{const {rows}=await db.query(`SELECT (SELECT count(*)::int FROM private.bees_staff_permission_overrides) overrides,(SELECT count(*)::int FROM bees_p10_business_trial.store_management_grants) scopes,(SELECT count(*)::int FROM bees_p10_business_trial.card_activation_grants) cards,(SELECT count(*)::int FROM bees_p10_business_trial.directory_point_grants) directory,(SELECT encounter_points_enabled FROM bees_p10_business_trial.staff_profiles WHERE id='${sid}') encounter,(SELECT count(*)::int FROM bees_p10_business_trial.card_activation_admin_denials) denials`);return rows[0];};
 let passed=0;
 for(const schema of ['public','bees_p10_business_trial'])for(const change of ["role='staff'","active=false","retired_at=now()",`default_store_id='${other}'`]){
  await seed();await db.exec(`UPDATE ${schema}.staff_profiles SET role=role,active=active WHERE id='${sid}'`);
  assert.deepEqual(await counts(),{overrides:3,scopes:1,cards:1,directory:1,encounter:true,denials:1});
  await db.exec(`UPDATE ${schema}.staff_profiles SET ${change} WHERE id='${sid}'`);
  assert.deepEqual(await counts(),{overrides:0,scopes:0,cards:0,directory:0,encounter:false,denials:1});
  await db.exec(`UPDATE ${schema}.staff_profiles SET role='store_admin',active=true,retired_at=NULL,default_store_id='${store}' WHERE id='${sid}'`);
  assert.deepEqual(await counts(),{overrides:0,scopes:0,cards:0,directory:0,encounter:false,denials:1});passed++;
 }
 await db.close();console.log(JSON.stringify({passed,kind:'Disposable PostgreSQL; exact function and both triggers; authenticated acceptance pending'}));
})().catch(e=>{console.error(e);process.exit(1)});
