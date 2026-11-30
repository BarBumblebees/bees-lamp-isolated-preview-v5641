const {JSDOM}=require('jsdom');
const vm=require('node:vm');
const fs=require('node:fs'),assert=require('node:assert/strict');
const dir=require('node:path').resolve(__dirname,'../permission-isolated-authfix')+'/';
const tick=()=>new Promise(r=>setImmediate(r));
async function setup(role,targetRole,fail=false){
 const dom=new JSDOM(fs.readFileSync(dir+'permission-p10-sync.html','utf8'),{runScripts:'outside-only'}),w=dom.window;
 w.eval=code=>vm.runInContext(code,dom.getInternalVMContext());
 const calls=[];let release,hold=false,saveFail=false;
 w.eval(`const el=id=>document.getElementById(id);let token='test-session';`);
 w.rpc=async(name,args)=>{calls.push([name,args]);if(name==='bees_permission_self_v1'){if(fail)throw Error('failed');return role?{role}:null;}if(name==='bees_permission_staff_list_v1')return [{id:'manager',role:targetRole},{id:'other',role:'staff'}];if(name==='bees_permission_list_v1')return {};if(name==='bees_p10_trial_store_management_list_v1')return [{store_id:'one',store_name:'One',active:true,granted:true},{store_id:'two',store_name:'Two',active:true,granted:false}];if(name==='bees_p10_trial_set_store_management_grant_v1'){if(hold)await new Promise(r=>release=r);if(saveFail)throw Error('network');return true;}throw Error(name);};
 for(const file of ['permission-client.js','permission-ui.js'])w.eval(fs.readFileSync(dir+file,'utf8'));
 w.eval('const ui=mountPermissionUI(document,rpc);');
 for(const file of ['store-management-ui.js','store-management-connect.js'])w.eval(fs.readFileSync(dir+file,'utf8'));
 await w.eval('ui.load()');return {w,calls,hold(){hold=true},release(){release()},failSave(){saveFail=true}};
}
(async()=>{
 let count=0;
 for(const actor of ['super_admin','store_admin','staff',null])for(const target of ['store_admin','staff','super_admin']){const {w,calls}=await setup(actor,target);assert.equal(w.document.getElementById('store-scope-panel').hidden,!(actor==='super_admin'&&target==='store_admin'));if(actor!=='super_admin'||target!=='store_admin'){await w.eval("scopeUI.load('manager')");assert.equal(calls.filter(c=>c[0].includes('store_management')).length,0);}count++;}
 const failed=await setup('super_admin','store_admin',true);assert.equal(failed.w.document.getElementById('store-scope-panel').hidden,true);count++;
 const s=await setup('super_admin','store_admin');await s.w.eval("scopeUI.load('manager')");const inputs=s.w.document.querySelectorAll('#store-scope input');assert.equal(inputs.length,2);assert.equal(inputs[0].checked,true);assert.equal(inputs[1].checked,false);count++;
 s.hold();inputs[1].checked=true;inputs[1].dispatchEvent(new s.w.Event('change'));await tick();assert.equal(s.w.document.getElementById('staff').disabled,true);assert.equal(s.w.document.getElementById('reload').disabled,true);assert.equal(s.w.document.getElementById('store-scope-load').disabled,true);inputs[1].dispatchEvent(new s.w.Event('change'));assert.equal(s.calls.filter(c=>c[0].includes('set_store_management')).length,1);s.release();await tick();await tick();assert.equal(s.w.document.getElementById('staff').disabled,false);assert.equal(s.calls.filter(c=>c[0]==='bees_p10_trial_store_management_list_v1').length,2);count++;
 const f=await setup('super_admin','store_admin');await f.w.eval("scopeUI.load('manager')");f.failSave();const box=f.w.document.querySelector('#store-scope input');box.checked=false;box.dispatchEvent(new f.w.Event('change'));await tick();assert.equal(box.checked,true);assert.equal(box.disabled,true);assert.match(f.w.document.getElementById('store-scope').textContent,/保存結果未確認/);count++;
 console.log(JSON.stringify({passed:count,kind:'DOM integration with mocked RPC; no authenticated DB claims'}));
})().catch(e=>{console.error(e);process.exit(1)});
