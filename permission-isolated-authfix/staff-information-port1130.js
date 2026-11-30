'use strict';
const infoOrigin='https://sjwitcwhjtznextxswbm.supabase.co';
const infoKey='sb_publishable_htnEJer6o6tsPW71AHWzUA_JdOO_1MM';
const infoRPCs=new Set(['bees_p10_trial_staff_information_list_v1','bees_p10_trial_update_staff_information_v1']);
let infoToken=null,infoAuthBusy=false;
const infoEl=id=>document.getElementById(id);
async function infoRequest(path,body,authenticated){
 const response=await fetch(infoOrigin+path,{method:'POST',redirect:'error',cache:'no-store',headers:{'Content-Type':'application/json',apikey:infoKey,...(authenticated?{Authorization:'Bearer '+infoToken}:{})},body:JSON.stringify(body)});
 const data=await response.json();
 if(!response.ok)throw Object.assign(Error('HTTP '+response.status),{code:data?.code});
 return data;
}
function infoAuthControls(){infoEl('info-login-submit').disabled=infoAuthBusy||!!infoToken;infoEl('info-logout').disabled=infoAuthBusy||!infoToken||staffInfoUI.isBusy();}
const staffInfoUI=mountStaffInformationUI(document,async(name,args)=>{
 if(!infoToken||!infoRPCs.has(name))throw Error('Not authorized');
 return infoRequest('/rest/v1/rpc/'+Port1130RPC.name(name),args,true).then(data=>Port1130RPC.unwrap(name,data));
},()=>infoAuthControls());
infoEl('info-login').addEventListener('submit',async event=>{
 event.preventDefault();if(infoToken||infoAuthBusy)return;
 const email=infoEl('info-email').value.trim(),password=infoEl('info-password').value;
 infoEl('info-password').value='';infoAuthBusy=true;infoAuthControls();
 try{
  const data=await infoRequest('/auth/v1/token?grant_type=password',{email,password},false);
  if(typeof data.access_token!=='string'||!data.access_token)throw Error('No token');
  infoToken=data.access_token;const actor=await infoRequest('/rest/v1/rpc/'+Port1130RPC.name('bees_permission_self_v1'),{},true);infoEl('nav-poster').hidden=!['super_admin','store_admin'].includes(actor.role);infoEl('info-auth-status').textContent='隔離DBログイン成功';await staffInfoUI.load();
 }catch{infoToken=null;staffInfoUI.clear();infoEl('info-auth-status').textContent='ログイン失敗';}
 finally{infoAuthBusy=false;infoAuthControls();}
});
infoEl('info-logout').addEventListener('click',async()=>{
 if(infoAuthBusy||!infoToken||staffInfoUI.isBusy())return;
 infoAuthBusy=true;infoAuthControls();
 try{await infoRequest('/auth/v1/logout',{},true);infoEl('info-auth-status').textContent='ログアウトしました';}
 catch{infoEl('info-auth-status').textContent='この画面からログアウトしました。通信状態をご確認ください。';}
 finally{infoToken=null;infoAuthBusy=false;staffInfoUI.clear();infoEl('staff-info-status').textContent='';infoAuthControls();}
});
infoAuthControls();
