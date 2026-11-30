'use strict';
function mountStaffInformationUI(root,rpc,onBusy=()=>{}){
 const $=id=>root.querySelector('#'+id);
 let busy=false,stale=true,rows=[],snapshot=null;
 function status(message){$('staff-info-status').textContent=message;}
 function patch(){return {display_name:$('staff-name').value.trim(),encounter_public_name:$('staff-public-name').value.trim()};}
 function render(){
  const p=patch();
  $('staff-info-target').disabled=busy||!rows.length;
  $('staff-info-reload').disabled=busy;
  $('staff-name').disabled=$('staff-public-name').disabled=busy||stale||!snapshot;
  $('staff-info-save').disabled=busy||stale||!snapshot||!p.display_name||p.display_name.length>100||p.encounter_public_name.length>100||JSON.stringify(p)===JSON.stringify(snapshot);
 }
 function pick(id){
  const row=rows.find(r=>r.id===id);
  snapshot=row?{display_name:row.display_name,encounter_public_name:row.encounter_public_name}:null;
  $('staff-info-target').value=row?.id||'';
  $('staff-name').value=snapshot?.display_name||'';
  $('staff-public-name').value=snapshot?.encounter_public_name||'';
  render();
 }
 function clear(){rows=[];snapshot=null;stale=true;$('staff-info-target').replaceChildren();pick('');}
 function lock(value){busy=value;onBusy(value);render();}
 async function fetchRows(preferred){
  clear();
  const data=await rpc('bees_p10_trial_staff_information_list_v1',{});
  if(!Array.isArray(data)||data.some(r=>!r||!['id','role','store_name','display_name','encounter_public_name'].every(k=>typeof r[k]==='string')||!['staff','store_admin','super_admin'].includes(r.role))||new Set(data.map(r=>r.id)).size!==data.length)throw Error('Invalid response');
  rows=data;
  for(const row of rows){const option=document.createElement('option');option.value=row.id;option.textContent=(row.store_name||'店舗未設定')+' / '+(row.display_name||row.id);$('staff-info-target').append(option);}
  stale=false;pick(preferred===undefined?rows[0]?.id:preferred);
 }
 async function load(){
  if(busy)return;
  const preferred=snapshot?$('staff-info-target').value:undefined;
  lock(true);status('取得中');
  try{await fetchRows(preferred);status(snapshot?'取得完了':rows.length?'対象スタッフを選んでください':'編集できるスタッフがいません');}
  catch{clear();status('取得失敗。スタッフ情報管理の許可とログイン状態を確認して再読込してください。');}
  finally{lock(false);}
 }
 $('staff-info-target').addEventListener('change',()=>{if(!busy){pick($('staff-info-target').value);status(snapshot?'取得完了':'対象スタッフを選んでください');}});
 for(const id of ['staff-name','staff-public-name'])$(id).addEventListener('input',render);
 $('staff-info-reload').addEventListener('click',load);
 $('staff-info-form').addEventListener('submit',async event=>{
  event.preventDefault();render();if($('staff-info-save').disabled)return;
  const id=$('staff-info-target').value,value=patch(),expected={...snapshot};
  if(!rows.some(r=>r.id===id))return;
  lock(true);status('保存中');let saved=false;
  try{
   const result=await rpc('bees_p10_trial_update_staff_information_v1',{p_staff_id:id,p_patch:value,p_expected:expected});
   if(result!==true)throw Error('Unconfirmed save');saved=true;
   await fetchRows(id);status(snapshot?'保存・再取得完了':'保存済み。対象スタッフを再確認してください。');
  }catch(error){
   clear();
   status(saved?'保存済み・再取得失敗。再送せず再読込してください。':['PT409','40001'].includes(error.code)?'他の操作で更新されています。再読込して確認してください。':'保存結果未確認。再送せず再読込してください。');
  }finally{lock(false);}
 });
 clear();return {load,clear,isBusy:()=>busy};
}
