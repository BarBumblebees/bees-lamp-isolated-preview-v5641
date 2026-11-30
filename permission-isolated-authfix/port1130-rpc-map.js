'use strict';
// Isolated Android fixture adapter only. Server authorization remains authoritative.
const Port1130RPC=(()=>{
 const names=Object.freeze({"bees_permission_self_v1":"bees_permission_self_v1","bees_permission_staff_list_v1":"bees_permission_staff_list_v1","bees_permission_list_v1":"bees_permission_list_v1","bees_permission_set_v1":"bees_set_permission","bees_p10_trial_store_management_list_v1":"bees_managed_store_list","bees_p10_trial_set_store_management_grant_v1":"bees_set_managed_store","bees_p10_trial_staff_information_list_v1":"bees_staff_information_list_v1","bees_p10_trial_update_staff_information_v1":"bees_update_staff_information_v1","bees_p10_trial_store_editor_list_v1":"bees_store_editor_list_v1","bees_p10_trial_store_editor_snapshot_v1":"bees_store_editor_snapshot_v1","bees_p10_trial_save_store_editor_v1":"bees_save_store_editor_v1","bees_p10_trial_set_store_editor_active_v1":"bees_set_store_editor_active_v1","bees_p10_trial_staff_access_editor_list_v1":"bees_staff_access_editor_list_v1","bees_p10_trial_save_staff_access_editor_v1":"bees_save_staff_access_editor_v1","bees_poster_store_list_v1":"bees_poster_store_list_v1","bees_set_store_poster_v1":"bees_set_store_poster_v1"});
 const stores=new Set(['ed113000-0000-4000-8000-000000000011','ed113000-0000-4000-8000-000000000012']);
 const staff=new Set(['ed113000-0000-4000-8000-000000000001','ed113000-0000-4000-8000-000000000002']);
 function name(value){if(!Object.hasOwn(names,value))throw Error('Unsupported RPC');return 'bees_port_1130_'+names[value];}
 function unwrap(rpc,data){
  if(rpc==='bees_p10_trial_store_management_list_v1'){
   if(!Array.isArray(data)||data.some(r=>!r||typeof r.id!=='string'||typeof r.name!=='string'||typeof r.enabled!=='boolean'))throw Error('Invalid store scope response');
   return data.filter(r=>stores.has(r.id)).map(r=>({store_id:r.id,store_name:r.name,active:r.active!==false,granted:r.enabled}));
  }
  if(['bees_permission_staff_list_v1','bees_p10_trial_staff_information_list_v1'].includes(rpc)){
   if(!Array.isArray(data))throw Error('Invalid staff response');return data.filter(r=>staff.has(r.id));
  }
  if(['bees_p10_trial_store_editor_list_v1','bees_poster_store_list_v1'].includes(rpc)){
   if(!data||!Array.isArray(data.stores))throw Error('Invalid store list');return {...data,stores:data.stores.filter(r=>stores.has(r.id))};
  }
  if(rpc==='bees_p10_trial_staff_access_editor_list_v1'){
   if(!data||!Array.isArray(data.staff)||!Array.isArray(data.stores))throw Error('Invalid access list');
   return {...data,staff:data.staff.filter(r=>staff.has(r.id)),stores:data.stores.filter(r=>stores.has(r.id))};
  }
  return data;
 }
 return Object.freeze({origin:'https://sjwitcwhjtznextxswbm.supabase.co',key:'sb_publishable_htnEJer6o6tsPW71AHWzUA_JdOO_1MM',bucket:'bees-port-1130-posters',maxUploadBytes:5242880,name,unwrap});
})();
if(typeof module!=='undefined')module.exports=Port1130RPC;
