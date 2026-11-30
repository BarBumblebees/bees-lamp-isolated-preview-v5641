import json,urllib.request,urllib.error,os,time,sys,copy,datetime,ssl,httpx
from pathlib import Path
CONFIG=Path(os.environ['P10_FIXTURE_CONFIG']);ROOT=Path(os.environ.get('P10_REAL_AUTH_OUTPUT_DIR',str(CONFIG.parent)));ROOT.mkdir(parents=True,exist_ok=True);c=json.loads(CONFIG.read_text());assert c['run'].startswith('p10work') and len(c['accounts'])==5
ORIGIN='https://sjwitcwhjtznextxswbm.supabase.co';KEY='sb_publishable_htnEJer6o6tsPW71AHWzUA_JdOO_1MM'
A=c['accounts'];S=c['stores'];results=[]
CLIENTS={}
def request(label,name,args=None,method='POST',schema=None):
 if label not in CLIENTS:
  CLIENTS[label]=httpx.Client(proxy=urllib.request.getproxies().get('https'),trust_env=False,verify=ssl.create_default_context(),timeout=httpx.Timeout(60,connect=30),headers={'Content-Type':'application/json','apikey':KEY,'Authorization':'Bearer '+A[label]['login_response']['access_token']})
 headers={}
 if schema:headers['Content-Profile']=schema;headers['Accept-Profile']=schema
 started=time.time();response=CLIENTS[label].request(method,ORIGIN+'/rest/v1/rpc/'+name,json=args or {},headers=headers)
 return response.status_code,response.json(),round(time.time()-started,3)
def check(name,label,rpc,args=None,status=200,code=None,verify=None,schema=None):
 actual,data,elapsed=request(label,rpc,args,schema=schema)
 ok=actual==status and (code is None or isinstance(data,dict) and data.get('code')==code)
 if ok and verify:
  try:ok=bool(verify(data))
  except Exception:ok=False
 row={'case':name,'actor':label,'rpc':rpc,'http_status':actual,'sqlstate':data.get('code') if isinstance(data,dict) else None,'passed':ok,'seconds':elapsed}
 if not ok:row['error']=data.get('message') if isinstance(data,dict) else 'response contract mismatch'
 results.append(row);(ROOT/'real-auth-results.json').write_text(json.dumps({'run':c['run'],'project_id':'sjwitcwhjtznextxswbm','results':results},indent=2))
 print(json.dumps(row),flush=True)
 if not ok:raise RuntimeError('CASE FAILED: '+name)
 return data
def grant(target,key,value=True):
 return check('fixture permission '+target+' '+key+' '+str(value),'admin','bees_permission_trial_set_v1',{'p_staff_id':A[target]['id'],'p_permission':key,'p_enabled':value},verify=lambda d:d is True)
def scope(target,store,value):
 return check('scope '+target+' '+store+' '+str(value),'admin','bees_p10_trial_set_store_management_grant_v1',{'p_staff_id':A[target]['id'],'p_store_id':S[store],'p_enabled':value},verify=lambda d:d is True)
def scoped_list(target):
 return check('read scope '+target,'admin','bees_p10_trial_store_management_list_v1',{'p_staff_id':A[target]['id']},verify=lambda d:isinstance(d,list))
def editor_snapshot(actor,store):
 return check('store snapshot '+actor+' '+store,actor,'bees_p10_trial_store_editor_snapshot_v1',{'p_store_id':S[store]},verify=lambda d:d['id']==S[store])
def patch(snapshot):return {key:copy.deepcopy(snapshot[key]) for key in ['name','visit_points','links','profile','event']}
def save_store(actor,store,data,expected,name='save store'):
 return check(name,actor,'bees_p10_trial_save_store_editor_v1',{'p_store_id':S[store],'p_patch':data,'p_expected':expected},verify=lambda d:d is True)
def access_snapshot(target):
 data=check('access list admin','admin','bees_p10_trial_staff_access_editor_list_v1',verify=lambda d:d['actor_role']=='super_admin')
 return next(row for row in data['staff'] if row['id']==A[target]['id'])
def save_access(target,role,store,active=True,name='save account security'):
 old=access_snapshot(target)
 return check(name,'admin','bees_p10_trial_save_staff_access_editor_v1',{'p_staff_id':A[target]['id'],'p_role':role,'p_store_id':S[store] if store else None,'p_active':active,'p_expected':old},verify=lambda d:d is True)
def main():
 check('admin genuine session','admin','bees_permission_self_v1',verify=lambda d:d['role']=='super_admin')
 rows=scoped_list('manager');assert all(not row['granted'] for row in rows)
 scope('manager','a',True);scope('manager','b',True)
 rows=scoped_list('manager');assert {row['store_id'] for row in rows if row['granted']}=={S['a'],S['b']}
 scope('manager','b',False);rows=scoped_list('manager');assert {row['store_id'] for row in rows if row['granted']}=={S['a']}
 scope('manager','b',True)
 for actor in ['manager','staff_a']:
  check('non-super scope list denied '+actor,actor,'bees_p10_trial_store_management_list_v1',{'p_staff_id':A['manager']['id']},status=403,code='42501')
  check('non-super direct scope grant denied '+actor,actor,'bees_p10_trial_set_store_management_grant_v1',{'p_staff_id':A['manager']['id'],'p_store_id':S['c'],'p_enabled':True},status=403,code='42501')
 check('scope wrong target staff denied','admin','bees_p10_trial_set_store_management_grant_v1',{'p_staff_id':A['staff_a']['id'],'p_store_id':S['a'],'p_enabled':True},status=403,code='42501')
 for key in ['store.manage','staff.manage','staff.permission.grant','card.read']:grant('manager',key)
 for key in ['store.manage','staff.manage','staff.permission.grant']:grant('staff_a',key)
 data=check('manager multiple-store staff list','manager','bees_permission_trial_staff_list_v1',verify=lambda d:isinstance(d,list))
 assert {row['id'] for row in data}=={A['staff_a']['id'],A['staff_b']['id']}
 for target in ['staff_a','staff_b']:
  check('manager delegate '+target,'manager','bees_permission_trial_set_v1',{'p_staff_id':A[target]['id'],'p_permission':'card.read','p_enabled':True},verify=lambda d:d is True)
  check('manager read granted '+target,'manager','bees_permission_list_v1',{'p_staff_id':A[target]['id']},verify=lambda d:d.get('card.read') is True)
 check('manager revoke subordinate','manager','bees_permission_trial_set_v1',{'p_staff_id':A['staff_b']['id'],'p_permission':'card.read','p_enabled':False},verify=lambda d:d is True)
 check('manager read revoked subordinate','manager','bees_permission_list_v1',{'p_staff_id':A['staff_b']['id']},verify=lambda d:d.get('card.read') is False)
 for target in ['staff_c','manager','admin']:
  check('manager forbidden delegation '+target,'manager','bees_permission_trial_set_v1',{'p_staff_id':A[target]['id'],'p_permission':'card.read','p_enabled':True},status=403,code='42501')
 check('manager cannot delegate unowned permission','manager','bees_permission_trial_set_v1',{'p_staff_id':A['staff_a']['id'],'p_permission':'card.memo.write','p_enabled':True},status=403,code='42501')
 check('staff cannot delegate despite grant flag','staff_a','bees_permission_trial_set_v1',{'p_staff_id':A['staff_b']['id'],'p_permission':'store.manage','p_enabled':True},status=403,code='42501')
 check('staff cannot change own permissions','staff_a','bees_permission_trial_set_v1',{'p_staff_id':A['staff_a']['id'],'p_permission':'store.manage','p_enabled':True},status=403,code='42501')
 check('manager store list reflects assigned stores','manager','bees_p10_trial_store_editor_list_v1',verify=lambda d:{row['id'] for row in d['stores']}=={S['a'],S['b']})
 check('staff store list reflects home only','staff_a','bees_p10_trial_store_editor_list_v1',verify=lambda d:{row['id'] for row in d['stores']}=={S['a']})
 original=editor_snapshot('manager','b');data=patch(original);data.update(name='P10 '+c['run']+' edited B',visit_points=17,links=[{'kind':'website','label':'Fixture home','url':'https://example.com/p10'}]);data['profile'].update(address='P10 fixture address',phone='000-0000-0000',business_hours='10:00-20:00',description='P10 fixture description');data['event'].update(event_name='P10 fixture event',event_date=(datetime.date.today()+datetime.timedelta(days=7)).isoformat(),event_hours='12:00',venue_name='P10 fixture venue',venue_address='P10 fixture venue address',event_description='P10 event description',published=True)
 save_store('manager','b',data,original,'manager all eight store categories actual save')
 check('manager persisted all store fields','manager','bees_p10_trial_store_editor_snapshot_v1',{'p_store_id':S['b']},verify=lambda d:patch(d)==data)
 check('stale store save rejected','manager','bees_p10_trial_save_store_editor_v1',{'p_store_id':S['b'],'p_patch':data,'p_expected':original},status=409,code='PT409')
 snapshot=editor_snapshot('manager','b');bad=patch(snapshot);bad['name']='P10 '+c['run']+' must rollback';bad['profile']['address']='must rollback';bad['event']['published']=True;bad['event']['event_date']='2000-01-01'
 check('late event validation rolls back earlier fields','manager','bees_p10_trial_save_store_editor_v1',{'p_store_id':S['b'],'p_patch':bad,'p_expected':snapshot},status=400,code='22023')
 check('rollback preserved whole store snapshot','manager','bees_p10_trial_store_editor_snapshot_v1',{'p_store_id':S['b']},verify=lambda d:d==snapshot)
 for actor,store in [('manager','c'),('staff_a','b')]:
  check('out-of-scope store read denied '+actor,actor,'bees_p10_trial_store_editor_snapshot_v1',{'p_store_id':S[store]},status=403,code='42501')
  check('out-of-scope store mutation denied '+actor,actor,'bees_p10_trial_save_store_editor_v1',{'p_store_id':S[store],'p_patch':data,'p_expected':{}},status=403,code='42501')
 for actor in ['manager','staff_a']:
  check('non-super active toggle denied '+actor,actor,'bees_p10_trial_set_store_editor_active_v1',{'p_store_id':S['a'],'p_enabled':False,'p_expected_active':True},status=403,code='42501')
 check('staff information scope','staff_a','bees_p10_trial_staff_information_list_v1',verify=lambda d:{r['id'] for r in d}=={A['staff_a']['id']})
 info=check('manager information scope','manager','bees_p10_trial_staff_information_list_v1',verify=lambda d:{r['id'] for r in d}=={A['staff_a']['id'],A['staff_b']['id']})
 row=next(r for r in info if r['id']==A['staff_b']['id']);old={k:row[k] for k in ['display_name','encounter_public_name']};new={'display_name':'P10 updated fixture B','encounter_public_name':'P10 public updated B'}
 check('manager staff information actual save','manager','bees_p10_trial_update_staff_information_v1',{'p_staff_id':row['id'],'p_patch':new,'p_expected':old},verify=lambda d:d is True)
 check('manager staff information persisted','manager','bees_p10_trial_staff_information_list_v1',verify=lambda d:any(r['id']==row['id'] and all(r[k]==v for k,v in new.items()) for r in d))
 check('staff information stale save rejected','manager','bees_p10_trial_update_staff_information_v1',{'p_staff_id':row['id'],'p_patch':new,'p_expected':old},status=409,code='PT409')
 self_rows=check('staff own information refresh','staff_a','bees_p10_trial_staff_information_list_v1',verify=lambda d:len(d)==1);self_row=self_rows[0];old_self={k:self_row[k] for k in ['display_name','encounter_public_name']};new_self={'display_name':'P10 staff own fixture','encounter_public_name':'P10 staff own public'}
 check('staff authorized information actual save','staff_a','bees_p10_trial_update_staff_information_v1',{'p_staff_id':A['staff_a']['id'],'p_patch':new_self,'p_expected':old_self},verify=lambda d:d is True)
 for extra in ['role','default_store_id','active','retired_at','permissions']:
  check('staff indirect privilege field rejected '+extra,'staff_a','bees_p10_trial_update_staff_information_v1',{'p_staff_id':A['staff_a']['id'],'p_patch':{**new_self,extra:True},'p_expected':new_self},status=400,code='22023')
 check('staff outside-store information mutation denied','staff_a','bees_p10_trial_update_staff_information_v1',{'p_staff_id':A['staff_b']['id'],'p_patch':new,'p_expected':new},status=403,code='42501')
 check('manager outside-store information mutation denied','manager','bees_p10_trial_update_staff_information_v1',{'p_staff_id':A['staff_c']['id'],'p_patch':new,'p_expected':old},status=403,code='42501')
 for actor in ['manager','staff_a']:
  check('non-super account list denied '+actor,actor,'bees_p10_trial_staff_access_editor_list_v1',status=403,code='42501')
  check('non-super account mutation denied '+actor,actor,'bees_p10_trial_save_staff_access_editor_v1',{'p_staff_id':A['staff_b']['id'],'p_role':'store_admin','p_store_id':S['a'],'p_active':True,'p_expected':{}},status=403,code='42501')
 # Check each non-super role cannot access the legacy raw API through an exposed schema.
 for actor in ['manager','staff_a']:
  actual,data,elapsed=request(actor,'admin_update_staff_access',{'p_staff_id':A['staff_b']['id'],'p_role':'store_admin','p_store_id':S['a'],'p_active':True},schema='bees_p10_business_trial')
  row={'case':'legacy direct schema account mutation rejected '+actor,'actor':actor,'rpc':'admin_update_staff_access','http_status':actual,'sqlstate':data.get('code'),'passed':actual in(403,406) and data.get('code') in('42501','PGRST106'),'seconds':elapsed};results.append(row);print(json.dumps(row),flush=True)
  if not row['passed']:raise RuntimeError('direct schema path unexpectedly accessible')
 check('fixture phase complete','admin','bees_permission_self_v1',verify=lambda d:d['role']=='super_admin')
if __name__=='__main__':
 try:main()
 finally:(ROOT/'real-auth-results.json').write_text(json.dumps({'run':c['run'],'project_id':'sjwitcwhjtznextxswbm','results':results},indent=2))
