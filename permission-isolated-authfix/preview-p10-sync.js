'use strict';
const origin='https://sjwitcwhjtznextxswbm.supabase.co';
const names=new Set(['bees_permission_self_v1','bees_permission_staff_list_v1','bees_permission_list_v1','bees_permission_set_v1']);
let token=null,key=null,ui=null,authBusy=false;
const el=id=>document.getElementById(id);
async function request(path,body,auth){const r=await fetch(origin+path,{method:'POST',redirect:'error',cache:'no-store',headers:{'Content-Type':'application/json',apikey:key,...(auth?{Authorization:'Bearer '+token}:{})},body:JSON.stringify(body)});if(!r.ok)throw Error('HTTP '+r.status);return r.json();}
async function rpc(name,args){if(!token||!names.has(name))throw Error('Not authorized');return request('/rest/v1/rpc/'+({bees_permission_staff_list_v1:'bees_permission_trial_staff_list_v1',bees_permission_set_v1:'bees_permission_trial_set_v1'}[name]||name),args,true);}
function validateKey(k){if(k.startsWith('sb_publishable_'))return true;try{const v=JSON.parse(atob(k.split('.')[1].replace(/-/g,'+').replace(/_/g,'/')));return v.role==='anon'&&v.ref==='sjwitcwhjtznextxswbm';}catch{return false;}}
el('login').addEventListener('submit',async e=>{e.preventDefault();if(token||authBusy)return;const k='sb_publishable_htnEJer6o6tsPW71AHWzUA_JdOO_1MM';if(!validateKey(k)){el('authstatus').textContent='隔離DBの公開キーのみ使用可能';return;}key=k;const password=el('password').value;el('password').value='';const button=e.target.querySelector('button');authBusy=true;button.disabled=true;el('logout').disabled=true;try{const data=await request('/auth/v1/token?grant_type=password',{email:el('email').value,password},false);if(!data.access_token)throw Error('No token');token=data.access_token;el('authstatus').textContent='隔離DBログイン成功';await ui.load();}catch{token=null;key=null;button.disabled=false;el('authstatus').textContent='ログイン失敗';}finally{authBusy=false;el('logout').disabled=!token;}});
el('logout').addEventListener('click',async()=>{if(authBusy||!token||ui.isBusy())return;authBusy=true;el('logout').disabled=true;try{if(token)await request('/auth/v1/logout',{},true);}finally{token=null;key=null;location.reload();}});
ui=mountPermissionUI(document,rpc);el('logout').disabled=true;
