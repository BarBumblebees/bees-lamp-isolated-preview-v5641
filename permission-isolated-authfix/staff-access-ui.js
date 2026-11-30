'use strict';
function mountStaffAccessUI(root,rpc,onBusy=()=>{}){
 const $=id=>root.querySelector('#'+id);
 let busy=false,stale=true,authorized=false,staff=[],stores=[],snapshot=null;
 const message=text=>{$('access-result').textContent=text;};
 function value(){return {role:$('access-role').value,active:$('access-active').checked,store_id:$('access-store').value||null};}
 function render(){
  $('access-panel').hidden=!authorized;$('access-target').disabled=busy||!staff.length;$('access-reload').disabled=busy;
  const locked=busy||stale||!snapshot;for(const control of $('access-form').querySelectorAll('input,select,button'))control.disabled=locked;
  const state=value(),old=snapshot&&{role:snapshot.role,active:snapshot.active,store_id:snapshot.store_id};
  const valid=['staff','store_admin'].includes(state.role)&&(!state.active||state.role!=='staff'||!!state.store_id)&&(!state.active||!state.store_id||stores.some(st=>st.id===state.store_id&&st.active));
  $('access-save').disabled=locked||!valid||JSON.stringify(state)===JSON.stringify(old);
 }
 function lock(value){busy=value;onBusy(value);render();}
 function pick(id){
  snapshot=staff.find(row=>row.id===id)||null;$('access-target').value=snapshot?.id||'';$('access-name').textContent=snapshot?.display_name||'';
  $('access-store').replaceChildren();const none=document.createElement('option');none.value='';none.textContent='所属店舗なし';$('access-store').append(none);
  for(const store of stores){const option=document.createElement('option');option.value=store.id;option.textContent=store.name+(store.active?'':'（無効）');option.disabled=!store.active;$('access-store').append(option);}
  if(snapshot?.store_id&&!stores.some(st=>st.id===snapshot.store_id)){const option=document.createElement('option');option.value=snapshot.store_id;option.textContent='所属店舗（確認が必要）';option.disabled=true;$('access-store').append(option);}
  $('access-role').value=snapshot?.role||'staff';$('access-active').checked=snapshot?.active===true;$('access-store').value=snapshot?.store_id||'';render();
 }
 function clear(){authorized=false;stale=true;staff=[];stores=[];snapshot=null;$('access-target').replaceChildren();pick('');}
 async function fetchAll(preferred){
  clear();const data=await rpc('bees_p10_trial_staff_access_editor_list_v1',{});
  if(data?.actor_role!=='super_admin'||!Array.isArray(data.staff)||!Array.isArray(data.stores)||data.staff.some(row=>!row||typeof row.id!=='string'||!['staff','store_admin'].includes(row.role)||typeof row.active!=='boolean'||typeof row.display_name!=='string'||!(row.store_id===null||typeof row.store_id==='string'))||data.stores.some(st=>!st||typeof st.id!=='string'||typeof st.name!=='string'||typeof st.active!=='boolean')||new Set(data.staff.map(r=>r.id)).size!==data.staff.length||new Set(data.stores.map(r=>r.id)).size!==data.stores.length)throw Error('Invalid response');
  authorized=true;staff=data.staff;stores=data.stores;
  for(const row of staff){const option=document.createElement('option');option.value=row.id;option.textContent=(row.display_name||row.id)+' / '+(row.role==='store_admin'?'店舗管理者':'一般スタッフ')+(row.active?'':'（無効）');$('access-target').append(option);}
  stale=false;pick(preferred===undefined?staff[0]?.id:preferred);
 }
 async function load(){
  if(busy)return;const preferred=snapshot?.id;lock(true);message('取得中');
  try{await fetchAll(preferred);message(snapshot?'取得完了':staff.length?'対象スタッフを選んでください':'変更できるスタッフがいません');}
  catch{clear();message('取得失敗。最高管理責任者としてログインして再読込してください。');}
  finally{lock(false);}
 }
 $('access-reload').addEventListener('click',load);
 $('access-target').addEventListener('change',()=>{if(!busy){pick($('access-target').value);message(snapshot?'取得完了':'対象スタッフを選んでください');}});
 $('access-form').addEventListener('input',render);$('access-form').addEventListener('change',render);
 $('access-form').addEventListener('submit',async event=>{
  event.preventDefault();render();if($('access-save').disabled||busy||stale||!snapshot)return;
  const expected={...snapshot},state=value(),id=expected.id;lock(true);message('保存中');let saved=false;
  try{
   const result=await rpc('bees_p10_trial_save_staff_access_editor_v1',{p_staff_id:id,p_role:state.role,p_store_id:state.store_id,p_active:state.active,p_expected:expected});
   if(result!==true)throw Error('Unconfirmed save');saved=true;
   await fetchAll(id);message(snapshot?'保存・再取得完了':'保存済み。対象スタッフを再確認してください。');
  }catch(error){clear();message(saved?'保存済み・再取得失敗。再送せず再読込してください。':['PT409','40001'].includes(error.code)?'他の操作で更新されています。再読込して確認してください。':'保存結果未確認。再送せず再読込してください。');}
  finally{lock(false);}
 });
 clear();return {load,clear,isBusy:()=>busy};
}
