const {JSDOM}=require('jsdom');
const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm'),assert=require('node:assert/strict');
const dir=path.resolve(__dirname,'../permission-isolated-authfix'),tick=()=>new Promise(r=>setImmediate(r));
function setup(){
 const dom=new JSDOM(fs.readFileSync(path.join(dir,'staff-access-p10.html'),'utf8'),{runScripts:'outside-only'}),w=dom.window,calls=[];
 let data={actor_role:'super_admin',staff:[{id:'one',display_name:'First',role:'staff',store_id:'home',active:true},{id:'two',display_name:'Second',role:'staff',store_id:'home',active:false}],stores:[{id:'home',name:'Home',active:true},{id:'other',name:'Other',active:true},{id:'inactive',name:'Inactive',active:false}]},hold=false,release,saveError=null,saveValue=true,listError=false,refreshError=false;
 w.rpc=async(name,args)=>{
  calls.push({name,args:structuredClone(args)});
  if(name==='bees_p10_trial_staff_access_editor_list_v1'){if(listError)throw Error('offline');return structuredClone(data);}
  if(name==='bees_p10_trial_save_staff_access_editor_v1'){
   if(hold)await new Promise(r=>release=r);if(saveError)throw saveError;
   if(saveValue){const row=data.staff.find(r=>r.id===args.p_staff_id);Object.assign(row,{role:args.p_role,store_id:args.p_store_id,active:args.p_active});}
   if(refreshError)listError=true;return saveValue;
  }
  throw Error(name);
 };
 vm.runInContext(fs.readFileSync(path.join(dir,'staff-access-ui.js'),'utf8')+'\nwindow.testUI=mountStaffAccessUI(document,rpc);',dom.getInternalVMContext());
 const $=id=>w.document.getElementById(id),change=(id,value)=>{if(typeof value==='boolean')$(id).checked=value;else $(id).value=value;$(id).dispatchEvent(new w.Event('change',{bubbles:true}));},submit=()=>$('access-form').dispatchEvent(new w.Event('submit',{cancelable:true}));
 return {w,$,change,submit,calls,ui:w.testUI,data,hold(){hold=true},release(){hold=false;release()},failSave(error=Error('offline')){saveError=error},unconfirmed(){saveValue=false},failRefresh(){refreshError=true},failList(){listError=true}};
}
(async()=>{
 let passed=0;
 const a=setup();assert.equal(a.$('access-panel').hidden,true);await a.ui.load();assert.equal(a.$('access-panel').hidden,false);assert.equal(a.$('access-name').textContent,'First');assert.equal(a.$('access-save').disabled,true);passed++;
 const expected=structuredClone(a.data.staff[0]);a.change('access-role','store_admin');a.change('access-store','');assert.equal(a.$('access-save').disabled,false);a.hold();a.submit();assert.equal(a.$('access-target').disabled,true);assert.equal(a.$('access-reload').disabled,true);assert.equal(a.$('access-role').disabled,true);a.submit();assert.equal(a.calls.filter(c=>c.name.includes('save_staff_access')).length,1);a.release();await tick();await tick();assert.match(a.$('access-result').textContent,/保存・再取得完了/);assert.equal(a.$('access-role').value,'store_admin');assert.equal(a.$('access-save').disabled,true);assert.deepEqual(a.calls.find(c=>c.name.includes('save_staff_access')).args,{p_staff_id:'one',p_role:'store_admin',p_store_id:null,p_active:true,p_expected:expected});passed++;
 const b=setup();await b.ui.load();b.change('access-store','');assert.equal(b.$('access-save').disabled,true);b.submit();assert.equal(b.calls.filter(c=>c.name.includes('save_staff_access')).length,0);b.change('access-active',false);assert.equal(b.$('access-save').disabled,false);passed++;
 const c=setup();await c.ui.load();c.$('access-target').value='two';c.$('access-target').dispatchEvent(new c.w.Event('change'));c.change('access-store','other');c.submit();await tick();assert.equal(c.calls.find(c=>c.name.includes('save_staff_access')).args.p_staff_id,'two');assert.equal(c.$('access-store').value,'other');passed++;
 const d=setup();d.data.staff[0].store_id='inactive';await d.ui.load();assert.equal(d.$('access-store').value,'inactive');assert.equal(d.$('access-store').selectedOptions[0].disabled,true);d.change('access-role','store_admin');assert.equal(d.$('access-save').disabled,true);d.change('access-active',false);assert.equal(d.$('access-save').disabled,false);passed++;
 const e=setup();e.data.staff[0].store_id='missing';await e.ui.load();assert.equal(e.$('access-store').value,'missing');e.change('access-active',false);e.submit();await tick();assert.equal(e.calls.find(c=>c.name.includes('save_staff_access')).args.p_store_id,'missing');passed++;
 for(const mode of ['network','conflict','unconfirmed','refresh']){const f=setup();await f.ui.load();f.change('access-role','store_admin');if(mode==='network')f.failSave();if(mode==='conflict')f.failSave(Object.assign(Error('conflict'),{code:'40001'}));if(mode==='unconfirmed')f.unconfirmed();if(mode==='refresh')f.failRefresh();f.submit();await tick();assert.equal(f.$('access-panel').hidden,true);assert.equal(f.$('access-save').disabled,true);const n=f.calls.length;f.submit();assert.equal(f.calls.length,n);assert.match(f.$('access-result').textContent,mode==='refresh'?/保存済み・再取得失敗/:mode==='conflict'?/他の操作/:/保存結果未確認/);passed++;}
 for(const role of ['staff','store_admin']){const g=setup();g.data.actor_role=role;await g.ui.load();assert.equal(g.$('access-panel').hidden,true);assert.equal(g.$('access-save').disabled,true);passed++;}
 const h=setup();h.data.staff[0].role='super_admin';await h.ui.load();assert.equal(h.$('access-panel').hidden,true);assert.match(h.$('access-result').textContent,/取得失敗/);passed++;
 const i=setup();i.data.staff.push(i.data.staff[0]);await i.ui.load();assert.equal(i.$('access-panel').hidden,true);passed++;
 const j=setup();await j.ui.load();j.failList();await j.ui.load();assert.equal(j.$('access-panel').hidden,true);assert.equal(j.$('access-target').options.length,0);passed++;
 const k=setup();k.data.staff[0].display_name='<img src=x onerror=alert(1)>';await k.ui.load();assert.equal(k.w.document.querySelector('img'),null);assert.match(k.$('access-name').textContent,/<img/);passed++;
 console.log(JSON.stringify({passed,kind:'Super-admin editor DOM/RPC mocks; authenticated acceptance pending'}));
})().catch(e=>{console.error(e);process.exit(1)});
