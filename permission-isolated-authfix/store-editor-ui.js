'use strict';
function mountStoreEditorUI(root,rpc,onBusy=()=>{}){
 const $=id=>root.querySelector('#'+id);
 const profileFields={address:'store-address',phone:'store-phone',business_hours:'store-hours',description:'store-description'};
 const eventFields={event_name:'event-name',event_hours:'event-hours',venue_name:'event-venue',venue_address:'event-address',event_description:'event-description'};
 const kinds=['website','instagram','line','x','tiktok','youtube','reservation','other'];
 let busy=false,stale=true,snapshot=null,stores=[],actorRole=null;
 const canonical=value=>Array.isArray(value)?value.map(canonical):value&&typeof value==='object'?Object.fromEntries(Object.keys(value).sort().map(key=>[key,canonical(value[key])])):value;
 const same=(a,b)=>JSON.stringify(canonical(a))===JSON.stringify(canonical(b));
 const message=text=>{$('store-result').textContent=text;};
 const editable=data=>({name:data.name,visit_points:data.visit_points,links:data.links,profile:data.profile,event:data.event});
 function payload(){
  if(!snapshot)return null;
  const profile={...snapshot.profile},event={...snapshot.event};
  for(const [key,id] of Object.entries(profileFields))profile[key]=$(id).value.trim();
  for(const [key,id] of Object.entries(eventFields))event[key]=$(id).value.trim();
  event.event_date=$('event-date').value||null;event.published=$('event-published').checked;
  const links=Array.from($('store-links').children,row=>({kind:row.querySelector('select').value,label:row.querySelector('[data-label]').value.trim(),url:row.querySelector('[data-url]').value.trim()}));
  return {name:$('store-name').value.trim(),visit_points:Number($('store-points').value),links,profile,event};
 }
 function valid(data){
  if(!data||!data.name||data.name.length>80||/[\u0000-\u001f\u007f]/.test(data.name)||!Number.isInteger(data.visit_points)||data.visit_points<1||data.visit_points>100000||data.links.length>5)return false;
  if(data.links.some(l=>!kinds.includes(l.kind)||!l.label||l.label.length>24||l.url.length>2048||!/^https:\/\/[A-Za-z0-9][A-Za-z0-9.-]*(:[0-9]{1,5})?([/?#][^\s]*)?$/.test(l.url)))return false;
  return !Object.values(data.profile).some(v=>typeof v==='string'&&v.length>8000)&&!Object.values(data.event).some(v=>typeof v==='string'&&v.length>8000)&&(!data.event.published||!!data.event.event_date);
 }
 function render(){
  const locked=busy||stale||!snapshot;
  $('store-target').disabled=busy||!stores.length;$('store-reload').disabled=busy;
  for(const control of $('store-form').querySelectorAll('input,select,textarea,button'))control.disabled=locked;
  $('store-link-add').disabled=locked||$('store-links').children.length>=5;
  const data=payload(),dirty=!!snapshot&&!same(data,editable(snapshot));$('store-save').disabled=locked||!valid(data)||!dirty;
  $('store-active-panel').hidden=actorRole!=='super_admin'||!snapshot;
  $('store-active-toggle').disabled=locked||actorRole!=='super_admin'||dirty;
  $('store-active-state').textContent=snapshot?(snapshot.active?'有効':'無効'):'';
  $('store-active-toggle').textContent=snapshot?.active?'店舗を無効にする':'店舗を有効にする';
 }
 function lock(value){busy=value;onBusy(value);render();}
 function addLink(link={kind:'website',label:'',url:''}){
  if($('store-links').children.length>=5)return;
  const row=document.createElement('fieldset'),legend=document.createElement('legend');legend.textContent='店舗リンク';row.append(legend);
  const typeLabel=document.createElement('label'),type=document.createElement('select');typeLabel.textContent='リンクの種類';
  for(const kind of kinds){const option=document.createElement('option');option.value=kind;option.textContent=kind;type.append(option);}type.value=link.kind;typeLabel.append(type);row.append(typeLabel);
  for(const [attribute,text,value] of [['label','表示名',link.label],['url','https URL',link.url]]){const label=document.createElement('label'),input=document.createElement('input');label.textContent=text;input.dataset[attribute]='';input.value=value;input.type=attribute==='url'?'url':'text';input.maxLength=attribute==='url'?2048:24;label.append(input);row.append(label);}
  const remove=document.createElement('button');remove.type='button';remove.textContent='このリンクを削除';remove.addEventListener('click',()=>{if(!busy&&!stale){row.remove();render();}});row.append(remove);$('store-links').append(row);
 }
 function emptyFields(){
  for(const control of $('store-form').querySelectorAll('input,textarea')){if(control.type==='checkbox')control.checked=false;else control.value='';}
  $('store-links').replaceChildren();
 }
 function clear(){snapshot=null;stores=[];actorRole=null;stale=true;$('store-target').replaceChildren();emptyFields();render();}
 function checkSnapshot(data,id){
  if(!data||data.id!==id||typeof data.name!=='string'||typeof data.active!=='boolean'||!(data.visit_points===null||Number.isInteger(data.visit_points))||!Array.isArray(data.links)||data.links.length>5)throw Error('Invalid snapshot');
  for(const key of ['profile','event'])if(!data[key]||typeof data[key]!=='object'||Array.isArray(data[key]))throw Error('Invalid snapshot');
  for(const key of ['address','phone','business_hours','closed_days','description'])if(typeof data.profile[key]!=='string')throw Error('Invalid profile');
  for(const key of Object.keys(eventFields))if(typeof data.event[key]!=='string')throw Error('Invalid event');
  if(typeof data.profile.map_enabled!=='boolean'||typeof data.event.published!=='boolean'||!(data.event.event_date===null||typeof data.event.event_date==='string')||!(data.event.poster_path===null||typeof data.event.poster_path==='string')||data.links.some(l=>!l||!['kind','label','url'].every(k=>typeof l[k]==='string')||!kinds.includes(l.kind)))throw Error('Invalid snapshot');
 }
 async function read(id){
  snapshot=null;stale=true;emptyFields();render();
  if(!id)return;
  if(!stores.some(st=>st.id===id))throw Error('Unknown store');
  const data=await rpc('bees_p10_trial_store_editor_snapshot_v1',{p_store_id:id});checkSnapshot(data,id);snapshot=data;
  $('store-name').value=data.name;$('store-points').value=data.visit_points??'';
  for(const [key,field] of Object.entries(profileFields))$(field).value=data.profile[key];
  for(const [key,field] of Object.entries(eventFields))$(field).value=data.event[key];
  $('event-date').value=data.event.event_date||'';$('event-published').checked=data.event.published;
  for(const link of data.links)addLink(link);
  stale=false;render();
 }
 async function fetchAll(preferred){
  clear();const data=await rpc('bees_p10_trial_store_editor_list_v1',{});
  if(!data||!['staff','store_admin','super_admin'].includes(data.actor_role)||!Array.isArray(data.stores)||data.stores.some(st=>!st||typeof st.id!=='string'||typeof st.name!=='string'||typeof st.active!=='boolean')||new Set(data.stores.map(st=>st.id)).size!==data.stores.length)throw Error('Invalid list');
  stores=data.stores;actorRole=data.actor_role;
  for(const st of stores){const option=document.createElement('option');option.value=st.id;option.textContent=st.name+(st.active?'':'（無効）');$('store-target').append(option);}
  const id=preferred===undefined?stores[0]?.id:preferred;
  $('store-target').value=stores.some(st=>st.id===id)?id:'';
  await read($('store-target').value);
 }
 async function load(){
  if(busy)return;const preferred=snapshot?.id;lock(true);message('取得中');
  try{await fetchAll(preferred);message(snapshot?'取得完了':stores.length?'対象店舗を選んでください':'編集できる店舗がありません');}
  catch{clear();message('取得失敗。店舗管理の許可とログイン状態を確認して再読込してください。');}
  finally{lock(false);}
 }
 $('store-reload').addEventListener('click',load);
 $('store-target').addEventListener('change',async()=>{if(busy)return;const id=$('store-target').value;lock(true);try{await read(id);message(snapshot?'取得完了':'対象店舗を選んでください');}catch{snapshot=null;stale=true;emptyFields();message('店舗情報の取得失敗。再読込してください。');}finally{lock(false);}});
 $('store-link-add').addEventListener('click',()=>{if(!busy&&!stale&&snapshot){addLink();render();}});
 $('store-form').addEventListener('input',render);$('store-form').addEventListener('change',render);
 async function save(activeOnly){
  render();if(busy||stale||!snapshot||(activeOnly?actorRole!=='super_admin'||$('store-active-toggle').disabled:$('store-save').disabled))return;
  const id=snapshot.id,expected=snapshot,data=payload();lock(true);message('保存中');let saved=false;
  try{
   const result=activeOnly?await rpc('bees_p10_trial_set_store_editor_active_v1',{p_store_id:id,p_enabled:!expected.active,p_expected_active:expected.active}):await rpc('bees_p10_trial_save_store_editor_v1',{p_store_id:id,p_patch:data,p_expected:expected});
   if(result!==true)throw Error('Unconfirmed save');saved=true;
   await fetchAll(id);message(snapshot?'保存・再取得完了':'保存済み。対象店舗を再確認してください。');
  }catch(error){clear();message(saved?'保存済み・再取得失敗。再送せず再読込してください。':['PT409','40001'].includes(error.code)?'他の操作で更新されています。再読込して確認してください。':'保存結果未確認。再送せず再読込してください。');}
  finally{lock(false);}
 }
 $('store-form').addEventListener('submit',event=>{event.preventDefault();save(false);});
 $('store-active-toggle').addEventListener('click',()=>save(true));
 clear();return {load,clear,isBusy:()=>busy};
}
