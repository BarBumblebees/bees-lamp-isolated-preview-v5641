'use strict';
const origin=Port1130RPC.origin,names=new Set(['bees_permission_self_v1','bees_permission_staff_list_v1','bees_permission_list_v1','bees_permission_set_v1','bees_p10_trial_store_management_list_v1','bees_p10_trial_set_store_management_grant_v1']);
let token=null,key=Port1130RPC.key,ui=null,authBusy=false,cachedSelf=null;
const el=id=>document.getElementById(id);
async function request(path,body,auth){
 const r=await fetch(origin+path,{method:'POST',redirect:'error',cache:'no-store',headers:{'Content-Type':'application/json',apikey:key,...(auth?{Authorization:'Bearer '+token}:{})},body:JSON.stringify(body)});
 const data=await r.json();if(!r.ok)throw Object.assign(Error('HTTP '+r.status),{code:data?.code});return data;
}
async function rpc(name,args){
 if(!token||!names.has(name))throw Error('Not authorized');
 if(name==='bees_permission_self_v1'&&cachedSelf){const data=cachedSelf;cachedSelf=null;return data;}
 return Port1130RPC.unwrap(name,await request('/rest/v1/rpc/'+Port1130RPC.name(name),args,true));
}
function navigation(actor){
 const p=actor?.permissions||{},canDelegate=actor?.role==='super_admin'||actor?.role==='store_admin'&&p['staff.permission.grant']===true;
 el('staff').closest('section').hidden=!canDelegate;
 el('permissions').closest('section').hidden=!canDelegate;
 el('nav-info').hidden=p['staff.manage']!==true;el('nav-store').hidden=p['store.manage']!==true;
 el('nav-access').hidden=actor?.role!=='super_admin';el('nav-poster').hidden=!['super_admin','store_admin'].includes(actor?.role);
}
el('login').addEventListener('submit',async event=>{
 event.preventDefault();if(token||authBusy)return;
 const password=el('password').value;el('password').value='';const button=event.target.querySelector('button');
 authBusy=true;button.disabled=true;el('logout').disabled=true;
 try{
  const data=await request('/auth/v1/token?grant_type=password',{email:el('email').value.trim(),password},false);
  if(typeof data.access_token!=='string'||!data.access_token)throw Error('No token');token=data.access_token;
  const actor=await rpc('bees_permission_self_v1',{});navigation(actor);
  const canDelegate=actor.role==='super_admin'||actor.role==='store_admin'&&actor.permissions?.['staff.permission.grant']===true;
  if(canDelegate){cachedSelf=actor;await ui.load();}
  el('authstatus').textContent='ログインしました。許可されている管理機能を選んでください。';
 }catch(error){token=null;cachedSelf=null;button.disabled=false;navigation(null);el('authstatus').textContent='ログインまたは権限の取得に失敗しました。';}
 finally{authBusy=false;el('logout').disabled=!token;}
});
el('logout').addEventListener('click',async()=>{
 if(authBusy||!token||ui.isBusy())return;authBusy=true;el('logout').disabled=true;
 try{await request('/auth/v1/logout',{},true);}finally{token=null;cachedSelf=null;location.reload();}
});
ui=mountPermissionUI(document,rpc);ui.subscribe(c=>{if(c.actor)navigation(c.actor);});
navigation(null);el('logout').disabled=true;
