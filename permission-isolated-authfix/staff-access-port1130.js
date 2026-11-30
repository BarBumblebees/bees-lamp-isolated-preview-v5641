'use strict';
const accessOrigin='https://sjwitcwhjtznextxswbm.supabase.co';
const accessKey='sb_publishable_htnEJer6o6tsPW71AHWzUA_JdOO_1MM';
const accessRPCs=new Set(['bees_p10_trial_staff_access_editor_list_v1','bees_p10_trial_save_staff_access_editor_v1']);
let accessToken=null,accessAuthBusy=false;
const accessEl=id=>document.getElementById(id);
async function accessRequest(path,body,authenticated){
 const response=await fetch(accessOrigin+path,{method:'POST',redirect:'error',cache:'no-store',headers:{'Content-Type':'application/json',apikey:accessKey,...(authenticated?{Authorization:'Bearer '+accessToken}:{})},body:JSON.stringify(body)});
 const data=await response.json();
 if(!response.ok)throw Object.assign(Error('HTTP '+response.status),{code:data?.code});
 if(path==='/rest/v1/rpc/'+Port1130RPC.name('bees_p10_trial_staff_access_editor_list_v1'))accessEl('nav-poster').hidden=!['super_admin','store_admin'].includes(data.actor_role);
 return data;
}
function accessAuthControls(){accessEl('access-login-submit').disabled=accessAuthBusy||!!accessToken;accessEl('access-logout').disabled=accessAuthBusy||!accessToken||staffAccessUI.isBusy();}
const staffAccessUI=mountStaffAccessUI(document,async(name,args)=>{
 if(!accessToken||!accessRPCs.has(name))throw Error('Not authorized');
 return accessRequest('/rest/v1/rpc/'+Port1130RPC.name(name),args,true).then(data=>Port1130RPC.unwrap(name,data));
},()=>accessAuthControls());
accessEl('access-login').addEventListener('submit',async event=>{
 event.preventDefault();if(accessToken||accessAuthBusy)return;
 const email=accessEl('access-email').value.trim(),password=accessEl('access-password').value;
 accessEl('access-password').value='';accessAuthBusy=true;accessAuthControls();
 try{
  const data=await accessRequest('/auth/v1/token?grant_type=password',{email,password},false);
  if(typeof data.access_token!=='string'||!data.access_token)throw Error('No token');
  accessToken=data.access_token;accessEl('access-auth-status').textContent='隔離DBログイン成功';await staffAccessUI.load();
 }catch{accessToken=null;staffAccessUI.clear();accessEl('access-auth-status').textContent='ログイン失敗';}
 finally{accessAuthBusy=false;accessAuthControls();}
});
accessEl('access-logout').addEventListener('click',async()=>{
 if(accessAuthBusy||!accessToken||staffAccessUI.isBusy())return;
 accessAuthBusy=true;accessAuthControls();
 try{await accessRequest('/auth/v1/logout',{},true);accessEl('access-auth-status').textContent='ログアウトしました';}
 catch{accessEl('access-auth-status').textContent='この画面からログアウトしました。通信状態をご確認ください。';}
 finally{accessToken=null;accessAuthBusy=false;staffAccessUI.clear();accessEl('access-result').textContent='';accessAuthControls();}
});
accessAuthControls();
