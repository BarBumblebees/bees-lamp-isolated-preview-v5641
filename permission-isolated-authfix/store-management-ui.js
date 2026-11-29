'use strict';
// Isolated preview component. RPC adapter must return unwrapped data or throw.
function mountStoreManagementUI(root,rpc){
 let generation=0;
 async function load(staffId){
  const g=++generation;
  root.replaceChildren();
  if(!staffId)return;
  const status=document.createElement('p');root.append(status);
  try{
   const rows=await rpc('bees_p10_trial_store_management_list_v1',{p_staff_id:staffId});
   if(g!==generation)return;
   if(!Array.isArray(rows))throw Error('invalid response');
   for(const row of rows){
    const label=document.createElement('label'), input=document.createElement('input');
    input.type='checkbox';input.checked=row.granted===true;input.disabled=!row.active&&!row.granted;
    input.addEventListener('change',async()=>{
     if(g!==generation)return;
     const enabled=input.checked;
     for(const el of root.querySelectorAll('input'))el.disabled=true;
     try{
      const result=await rpc('bees_p10_trial_set_store_management_grant_v1',{p_staff_id:staffId,p_store_id:row.store_id,p_enabled:enabled});
      if(result!==true)throw Error('unconfirmed save');
      if(g===generation)await load(staffId);
     }catch(e){if(g===generation)status.textContent='保存結果未確認。再読込してください。';}
    });
    label.append(input,document.createTextNode(row.store_name+(row.active?'':'（無効）')));
    root.append(label,document.createElement('br'));
   }
   status.textContent='管理対象店舗';
  }catch(e){if(g===generation)status.textContent='店舗一覧取得失敗。再読込してください。';}
 }
 return {load,clear(){generation++;root.replaceChildren();}};
}
