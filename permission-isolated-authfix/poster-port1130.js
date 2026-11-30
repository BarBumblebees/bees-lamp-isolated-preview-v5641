'use strict';
(()=>{
 const $=id=>document.getElementById(id),cfg=Port1130RPC;
 let token=null,busy=false,stale=true,rows=[],preview=null;
 const message=text=>{$('poster-result').textContent=text;};
 const selected=()=>rows.find(r=>r.id===$('poster-target').value);
 function clearFile(){if(preview)URL.revokeObjectURL(preview);preview=null;$('poster-file').value='';$('poster-preview').removeAttribute('src');$('poster-preview').hidden=true;}
 function render(){
  $('poster-login-submit').disabled=busy||!!token;$('poster-logout').disabled=busy||!token;
  $('poster-target').disabled=busy||!token||!rows.length;$('poster-reload').disabled=busy||!token;
  $('poster-file').disabled=busy||!token||stale||!selected();$('poster-save').disabled=busy||!token||stale||!selected()||!$('poster-file').files.length;
  $('poster-current').textContent=selected()?(selected().poster_path?'現在の画像：設定済み':'現在の画像：未設定'):'';
 }
 async function request(path,body,auth=true,raw=false){
  const controller=new AbortController(),timer=setTimeout(()=>controller.abort(),25000);
  try{
   const response=await fetch(cfg.origin+path,{method:'POST',redirect:'error',cache:'no-store',signal:controller.signal,headers:{apikey:cfg.key,...(auth?{Authorization:'Bearer '+token}:{}),...(!raw?{'Content-Type':'application/json'}:{'Content-Type':body.type})},body:raw?body:JSON.stringify(body)});
   const data=await response.json();if(!response.ok)throw Object.assign(Error('HTTP '+response.status),{code:data?.code||String(data?.statusCode||'')});return data;
  }finally{clearTimeout(timer);}
 }
 async function rpc(name,args){if(!token)throw Error('Not signed in');return cfg.unwrap(name,await request('/rest/v1/rpc/'+cfg.name(name),args));}
 async function load(preferred){
  rows=[];stale=true;$('poster-target').replaceChildren();clearFile();
  const data=await rpc('bees_poster_store_list_v1',{});
  if(!data||!['super_admin','store_admin'].includes(data.actor_role)||!Array.isArray(data.stores)||data.stores.some(r=>!r||typeof r.id!=='string'||typeof r.name!=='string'||typeof r.active!=='boolean'||!(r.poster_path===null||typeof r.poster_path==='string')))throw Error('Invalid response');
  rows=data.stores;
  for(const row of rows){const option=document.createElement('option');option.value=row.id;option.textContent=row.name+(row.active?'':'（無効）');$('poster-target').append(option);}
  if(rows.some(r=>r.id===preferred))$('poster-target').value=preferred;stale=false;
 }
 $('poster-login').addEventListener('submit',async event=>{
  event.preventDefault();if(busy||token)return;const password=$('poster-password').value;$('poster-password').value='';busy=true;render();
  try{const data=await request('/auth/v1/token?grant_type=password',{email:$('poster-email').value.trim(),password},false);if(typeof data.access_token!=='string')throw Error('No token');token=data.access_token;await load();message(rows.length?'店舗と画像を選んでください。':'設定できる店舗がありません。');}
  catch{token=null;rows=[];stale=true;$('poster-target').replaceChildren();message('ログインまたは対象店舗の取得に失敗しました。');}
  finally{busy=false;render();}
 });
 $('poster-reload').addEventListener('click',async()=>{if(busy||!token)return;const id=selected()?.id;busy=true;render();try{await load(id);message('再取得しました。');}catch{rows=[];stale=true;$('poster-target').replaceChildren();message('取得失敗。権限と通信状態を確認してください。');}finally{busy=false;render();}});
 $('poster-target').addEventListener('change',()=>{if(busy)return;clearFile();message('画像を選んでください。');render();});
 $('poster-file').addEventListener('change',()=>{
  if(busy)return;if(preview)URL.revokeObjectURL(preview);preview=null;
  const file=$('poster-file').files[0];if(!file){render();return;}
  if(!['image/jpeg','image/png','image/webp'].includes(file.type)||file.size===0||file.size>cfg.maxUploadBytes){clearFile();message('5MB以下のJPEG・PNG・WebP画像を選んでください。');render();return;}
  preview=URL.createObjectURL(file);$('poster-preview').src=preview;$('poster-preview').hidden=false;message('この画像を店舗に設定できます。');render();
 });
 $('poster-save').addEventListener('click',async()=>{
  if(busy||!token||stale||!selected()||!$('poster-file').files[0])return;
  const row=selected(),file=$('poster-file').files[0],ext={'image/jpeg':'jpg','image/png':'png','image/webp':'webp'}[file.type];
  if(!ext||file.size===0||file.size>cfg.maxUploadBytes)return;
  const path=row.id+'/'+crypto.randomUUID()+'.'+ext;let uploaded=false;
  busy=true;render();message('画像をアップロードしています。');
  try{
   await request('/storage/v1/object/'+cfg.bucket+'/'+path,file,true,true);uploaded=true;
   const result=await rpc('bees_set_store_poster_v1',{p_store_id:row.id,p_poster_path:path,p_expected_path:row.poster_path});
   if(result!==true)throw Error('Unconfirmed save');await load(row.id);
   if(selected()?.poster_path!==path)throw Error('Saved value not confirmed');
   message('アップロード・設定・再取得が完了しました。');
  }catch(error){
   stale=true;clearFile();
   message(error.code==='PT409'?'別の操作で画像が変更されています。再送せず再読込してください。':uploaded?'画像はアップロード済みです。設定結果を再読込して確認してください。':'アップロード結果を確認できません。再送せず再読込してください。');
  }finally{busy=false;render();}
 });
 $('poster-logout').addEventListener('click',async()=>{
  if(busy||!token)return;busy=true;render();
  try{await request('/auth/v1/logout',{});}catch{}
  finally{token=null;rows=[];stale=true;clearFile();$('poster-target').replaceChildren();busy=false;message('ログアウトしました。');render();}
 });
 render();
})();
