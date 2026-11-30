'use strict';
// RPC adapter returns unwrapped data or throws. Unknown saves require fresh loading.
function mountStoreManagementUI(root,rpc,options={}){
 let generation=0,busy=false;
 const permitted=id=>options.canLoad?.(id)===true;
 function lock(value){busy=value;options.onBusy?.(value);}
 async function load(staffId){
  if(busy||!permitted(staffId))return;
  const g=++generation;
  root.replaceChildren();
  const status=document.createElement('p');root.append(status);
  lock(true);
  try{
   const rows=await rpc('bees_p10_trial_store_management_list_v1',{p_staff_id:staffId});
   if(g!==generation||!permitted(staffId))return;
   if(!Array.isArray(rows)||rows.some(r=>!r||typeof r.store_id!=='string'||typeof r.store_name!=='string'||typeof r.active!=='boolean'||typeof r.granted!=='boolean')||new Set(rows.map(r=>r.store_id)).size!==rows.length)throw Error('invalid response');
   for(const row of rows){
    const label=document.createElement('label'),input=document.createElement('input');
    input.type='checkbox';input.checked=row.granted;input.disabled=!row.active&&!row.granted;
    input.addEventListener('change',async()=>{
     if(busy||g!==generation||!permitted(staffId))return;
     const enabled=input.checked;
     lock(true);
     for(const control of root.querySelectorAll('input'))control.disabled=true;
     let saved=false;
     try{
      const result=await rpc('bees_p10_trial_set_store_management_grant_v1',{p_staff_id:staffId,p_store_id:row.store_id,p_enabled:enabled});
      if(result!==true)throw Error('unconfirmed save');
      saved=true;
     }catch(e){if(g===generation){input.checked=row.granted;status.textContent='保存結果未確認。再送せず店舗一覧を再取得してください。';}}
     finally{lock(false);}
     if(saved&&g===generation&&permitted(staffId))await load(staffId);
    });
    label.append(input,document.createTextNode(row.store_name+(row.active?'':'（無効）')));
    root.append(label);
   }
   status.textContent=rows.length?'管理対象店舗（変更ごとに保存）':'対象店舗なし';
  }catch(e){if(g===generation){root.replaceChildren(status);status.textContent='店舗一覧取得失敗。店舗一覧を再取得してください。';}}
  finally{lock(false);}
 }
 return {load,isBusy:()=>busy,clear(){generation++;root.replaceChildren();}};
}
