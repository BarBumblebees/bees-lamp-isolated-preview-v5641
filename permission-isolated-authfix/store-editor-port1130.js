'use strict';
const storeOrigin='https://sjwitcwhjtznextxswbm.supabase.co';
const storeKey='sb_publishable_htnEJer6o6tsPW71AHWzUA_JdOO_1MM';
const storeRPCs=new Set(['bees_p10_trial_store_editor_list_v1','bees_p10_trial_store_editor_snapshot_v1','bees_p10_trial_save_store_editor_v1','bees_p10_trial_set_store_editor_active_v1']);
let storeToken=null,storeAuthBusy=false;
const storeEl=id=>document.getElementById(id);
async function storeRequest(path,body,authenticated){
 const response=await fetch(storeOrigin+path,{method:'POST',redirect:'error',cache:'no-store',headers:{'Content-Type':'application/json',apikey:storeKey,...(authenticated?{Authorization:'Bearer '+storeToken}:{})},body:JSON.stringify(body)});
 const data=await response.json();
 if(!response.ok)throw Object.assign(Error('HTTP '+response.status),{code:data?.code});
 if(path==='/rest/v1/rpc/'+Port1130RPC.name('bees_p10_trial_store_editor_list_v1'))storeEl('nav-poster').hidden=!['super_admin','store_admin'].includes(data.actor_role);
 return data;
}
function storeAuthControls(){storeEl('store-login-submit').disabled=storeAuthBusy||!!storeToken;storeEl('store-logout').disabled=storeAuthBusy||!storeToken||storeEditorUI.isBusy();}
const storeEditorUI=mountStoreEditorUI(document,async(name,args)=>{
 if(!storeToken||!storeRPCs.has(name))throw Error('Not authorized');
 return storeRequest('/rest/v1/rpc/'+Port1130RPC.name(name),args,true).then(data=>Port1130RPC.unwrap(name,data));
},()=>storeAuthControls());
storeEl('store-login').addEventListener('submit',async event=>{
 event.preventDefault();if(storeToken||storeAuthBusy)return;
 const email=storeEl('store-email').value.trim(),password=storeEl('store-password').value;
 storeEl('store-password').value='';storeAuthBusy=true;storeAuthControls();
 try{
  const data=await storeRequest('/auth/v1/token?grant_type=password',{email,password},false);
  if(typeof data.access_token!=='string'||!data.access_token)throw Error('No token');
  storeToken=data.access_token;storeEl('store-auth-status').textContent='隔離DBログイン成功';await storeEditorUI.load();
 }catch{storeToken=null;storeEditorUI.clear();storeEl('store-auth-status').textContent='ログイン失敗';}
 finally{storeAuthBusy=false;storeAuthControls();}
});
storeEl('store-logout').addEventListener('click',async()=>{
 if(storeAuthBusy||!storeToken||storeEditorUI.isBusy())return;
 storeAuthBusy=true;storeAuthControls();
 try{await storeRequest('/auth/v1/logout',{},true);storeEl('store-auth-status').textContent='ログアウトしました';}
 catch{storeEl('store-auth-status').textContent='この画面からログアウトしました。通信状態をご確認ください。';}
 finally{storeToken=null;storeAuthBusy=false;storeEditorUI.clear();storeEl('store-result').textContent='';storeAuthControls();}
});
storeAuthControls();
