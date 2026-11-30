import os,json,importlib.util,concurrent.futures,threading
from pathlib import Path
root=Path(os.environ.get('P10_REAL_AUTH_OUTPUT_DIR',str(Path(os.environ['P10_FIXTURE_CONFIG']).parent)));spec=importlib.util.spec_from_file_location('p10_live',Path(__file__).resolve().parent/'p10-real-auth-client.py');m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
def pair(cases,kind):
 barrier=threading.Barrier(2)
 def run(case):
  name,actor,rpc,args=case;barrier.wait();return case,m.request(actor,rpc,args)
 with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:out=list(pool.map(run,cases))
 statuses=sorted(result[0] for _,result in out);assert statuses==[200,409],(kind,statuses)
 winner=None
 for (name,actor,rpc,args),(status,data,elapsed) in out:
  ok=status==200 and data is True or status==409 and data.get('code')=='PT409';assert ok
  row={'case':name,'actor':actor,'rpc':rpc,'http_status':status,'sqlstate':data.get('code') if isinstance(data,dict) else None,'passed':True,'seconds':elapsed};m.results.append(row);print(json.dumps(row),flush=True)
  if status==200:winner=args
 return winner

def main():
 m.results=json.loads((root/'real-auth-results.json').read_text())['results'];A=m.A;S=m.S
 original=m.editor_snapshot('admin','a');first=m.patch(original);second=m.patch(original);first['name']='P10 '+m.c['run']+' race admin';first['profile']['address']='P10 race admin address';second['name']='P10 '+m.c['run']+' race manager';second['profile']['address']='P10 race manager address'
 rpc='bees_p10_trial_save_store_editor_v1';winner=pair([('concurrent store admin result','admin',rpc,{'p_store_id':S['a'],'p_patch':first,'p_expected':original}),('concurrent store manager result','manager',rpc,{'p_store_id':S['a'],'p_patch':second,'p_expected':original})],'store')
 m.check('concurrent store final state matches exactly one writer','admin','bees_p10_trial_store_editor_snapshot_v1',{'p_store_id':S['a']},verify=lambda d:m.patch(d)==winner['p_patch'])
 info=m.check('peer data before concurrent staff update','admin','bees_p10_trial_staff_information_list_v1',verify=lambda d:any(r['id']==A['staff_b']['id'] for r in d));row=next(r for r in info if r['id']==A['staff_b']['id']);old={k:row[k] for k in ['display_name','encounter_public_name']};rpc='bees_p10_trial_update_staff_information_v1';p1={'display_name':'P10 race admin B','encounter_public_name':'P10 admin public B'};p2={'display_name':'P10 race staff B','encounter_public_name':'P10 staff public B'}
 winner=pair([('concurrent staff-info admin result','admin',rpc,{'p_staff_id':A['staff_b']['id'],'p_patch':p1,'p_expected':old}),('concurrent staff-info staff result','staff_a',rpc,{'p_staff_id':A['staff_b']['id'],'p_patch':p2,'p_expected':old})],'staff-info')
 m.check('concurrent staff final state matches exactly one writer','admin','bees_p10_trial_staff_information_list_v1',verify=lambda d:any(r['id']==A['staff_b']['id'] and all(r[k]==v for k,v in winner['p_patch'].items()) for r in d))
 stale={'id':A['staff_c']['id'],'display_name':'P10 fixture staff_c','role':'staff','store_id':S['c'],'active':True}
 m.check('account editor stale snapshot returns nonretryable 409','admin','bees_p10_trial_save_staff_access_editor_v1',{'p_staff_id':A['staff_c']['id'],'p_role':'store_admin','p_store_id':S['c'],'p_active':True,'p_expected':stale},status=409,code='PT409')
 current=m.access_snapshot('staff_b')
 m.check('account editor cannot grant super-admin role','admin','bees_p10_trial_save_staff_access_editor_v1',{'p_staff_id':A['staff_b']['id'],'p_role':'super_admin','p_store_id':S['a'],'p_active':True,'p_expected':current},status=400,code='22023')
 m.check('account editor cannot mutate own admin account','admin','bees_p10_trial_save_staff_access_editor_v1',{'p_staff_id':A['admin']['id'],'p_role':'staff','p_store_id':S['a'],'p_active':True,'p_expected':{}},status=400,code='22023')
 m.check('admin retirement synchronizes both profiles and invalidates rights','admin',m.c['legacy_rpc'],{'p_action':'retire','p_staff_id':A['staff_c']['id'],'p_role':None,'p_store_id':S['c'],'p_active':False,'p_directory_allowed':False},verify=lambda d:d is True)
 m.check('retired manager old real session immediately denied','staff_c',m.c['probe_rpc'],status=403,code='42501')
 m.check('retired manager cannot be reactivated through old API','admin',m.c['legacy_rpc'],{'p_action':'access','p_staff_id':A['staff_c']['id'],'p_role':'store_admin','p_store_id':S['c'],'p_active':True,'p_directory_allowed':False},status=403,code='42501')
 m.check('retired manager excluded from editable staff list','admin','bees_p10_trial_staff_access_editor_list_v1',verify=lambda d:all(r['id']!=A['staff_c']['id'] for r in d['staff']))
 # One powerless manager is intentionally reserved for Android visibility acceptance.
 m.save_access('manager','store_admin',None,name='prepare powerless Android visibility-only fixture')
 rows=m.check('display fixture name baseline','admin','bees_p10_trial_staff_information_list_v1',verify=lambda d:any(r['id']==A['manager']['id'] for r in d));row=next(r for r in rows if r['id']==A['manager']['id']);old={k:row[k] for k in ['display_name','encounter_public_name']};name={'display_name':'P10 Android表示確認用（店舗管理者）','encounter_public_name':''}
 m.check('label Android visibility-only fixture','admin','bees_p10_trial_update_staff_information_v1',{'p_staff_id':A['manager']['id'],'p_patch':name,'p_expected':old},verify=lambda d:d is True)
 m.check('Android fixture has no effective feature permissions','manager','bees_permission_self_v1',verify=lambda d:d['role']=='store_admin' and not any(d['permissions'].values()))
 m.check('Android fixture has zero store or card grants','manager',m.c['probe_rpc'],verify=lambda d:d['card_store_ids']==[] and d['management_store_ids']==[])
if __name__=='__main__':
 try:main()
 finally:(root/'real-auth-results.json').write_text(json.dumps({'run':m.c['run'],'project_id':'sjwitcwhjtznextxswbm','results':m.results},indent=2))
