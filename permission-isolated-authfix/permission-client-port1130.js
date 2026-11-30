'use strict';
// Isolated integration adapter; caller supplies authenticated RPC transport.
const PermissionClient = (() => {
 const keys = Object.freeze(['card.read','point.visit.award','point.encounter.award','checkout.execute','card.memo.read','card.memo.write','card.issue','card.manage','store.manage','staff.manage','staff.permission.grant']);
 const allowed = (actor,target,key) => !!(actor && target && !(target.role==='staff'&&key==='staff.permission.grant') && keys.includes(key) && (actor.role==='super_admin' && ['staff','store_admin'].includes(target.role) || actor.role==='store_admin' && target.role==='staff' && actor.permissions?.['staff.permission.grant']===true && actor.permissions?.[key]===true));
 function create(rpc){
  let actor=null, targets=[], busy=false, stale=false;
  return Object.freeze({
   async load(){actor=null;targets=[];const a=await rpc('bees_permission_self_v1',{});const t=await rpc('bees_permission_staff_list_v1',{});if(!a || !Array.isArray(t))throw Error('Invalid response');actor=a;targets=t;stale=false;return {actor,targets};},
   async read(id){if(!targets.some(t=>t.id===id))throw Error('Invalid target');return rpc('bees_permission_list_v1',{p_staff_id:id});},
   canEdit(id,key){return !busy && !stale && allowed(actor,targets.find(t=>t.id===id),key);},
   async save(id,key,value){if(busy || stale || typeof value!=='boolean' || !allowed(actor,targets.find(t=>t.id===id),key))throw Error('Permission denied');busy=true;try{let result;try{result=await rpc('bees_permission_set_v1',{p_staff_id:id,p_permission:key,p_enabled:value});}catch(e){stale=true;throw Object.assign(Error('Save outcome unknown; reload required'),{code:'SAVE_UNKNOWN'});}if(result!==true){stale=true;throw Object.assign(Error('Save not confirmed; reload required'),{code:'SAVE_UNKNOWN'});}try{return await rpc('bees_permission_list_v1',{p_staff_id:id});}catch(e){stale=true;throw Object.assign(Error('Saved; refresh failed; reload required'),{code:'SAVED_REFRESH_FAILED'});}}finally{busy=false;}}
  });
 }
 return Object.freeze({keys,create});
})();
if(typeof module!=='undefined')module.exports=PermissionClient;
