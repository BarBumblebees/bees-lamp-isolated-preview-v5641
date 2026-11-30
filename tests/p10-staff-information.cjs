const {JSDOM}=require('jsdom');
const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm'),assert=require('node:assert/strict');
const dir=path.resolve(__dirname,'../permission-isolated-authfix');
const tick=()=>new Promise(r=>setImmediate(r));
function setup(){
 const dom=new JSDOM(fs.readFileSync(path.join(dir,'staff-information-p10.html'),'utf8'),{runScripts:'outside-only'}),w=dom.window;
 const initial=[{id:'one',role:'staff',store_name:'Store One',display_name:'One',encounter_public_name:'Public One'},{id:'two',role:'staff',store_name:'Store Two',display_name:'Two',encounter_public_name:''}];
 let rows=structuredClone(initial),release,hold=false,listFail=false,saveError=null,saveValue=true,refreshFail=false;
 const calls=[],locks=[];
 w.rpc=async(name,args)=>{
  calls.push({name,args:structuredClone(args)});
  if(name==='bees_p10_trial_staff_information_list_v1'){if(listFail)throw Error('offline');return structuredClone(rows);}
  if(name==='bees_p10_trial_update_staff_information_v1'){
   if(hold)await new Promise(r=>release=r);
   if(saveError)throw saveError;
   if(saveValue===true){const row=rows.find(r=>r.id===args.p_staff_id);Object.assign(row,args.p_patch);}
   if(refreshFail)listFail=true;
   return saveValue;
  }
  throw Error(name);
 };
 w.onBusy=value=>locks.push(value);
 vm.runInContext(fs.readFileSync(path.join(dir,'staff-information-ui.js'),'utf8')+'\nwindow.testUI=mountStaffInformationUI(document,rpc,onBusy);',dom.getInternalVMContext());
 const $=id=>w.document.getElementById(id);
 const edit=value=>{$('staff-name').value=value;$('staff-name').dispatchEvent(new w.Event('input'));};
 const submit=()=>$('staff-info-form').dispatchEvent(new w.Event('submit',{cancelable:true}));
 return {w,$,edit,submit,calls,locks,ui:w.testUI,hold(){hold=true},release(){release()},failSave(error=Error('offline')){saveError=error},unconfirmed(){saveValue=false},failRefresh(){refreshFail=true},badRows(){rows={unexpected:true}},failList(){listFail=true},xss(){rows[0].display_name='<img src=x onerror=alert(1)>'}};
}
(async()=>{
 let passed=0;
 const a=setup();assert.equal(a.$('staff-info-save').disabled,true);await a.ui.load();assert.equal(a.$('staff-name').value,'One');assert.equal(a.$('staff-info-save').disabled,true);passed++;
 a.edit('Updated');a.hold();a.submit();assert.equal(a.$('staff-info-target').disabled,true);assert.equal(a.$('staff-info-reload').disabled,true);assert.equal(a.$('staff-name').disabled,true);a.submit();assert.equal(a.calls.filter(c=>c.name.includes('update_staff')).length,1);a.release();await tick();await tick();assert.equal(a.$('staff-name').value,'Updated');assert.match(a.$('staff-info-status').textContent,/保存・再取得完了/);assert.equal(a.$('staff-info-save').disabled,true);assert.equal(a.calls.filter(c=>c.name.includes('list')).length,2);assert.deepEqual(a.calls.find(c=>c.name.includes('update_staff')).args,{p_staff_id:'one',p_patch:{display_name:'Updated',encounter_public_name:'Public One'},p_expected:{display_name:'One',encounter_public_name:'Public One'}});passed++;
 const b=setup();await b.ui.load();b.$('staff-info-target').value='two';b.$('staff-info-target').dispatchEvent(new b.w.Event('change'));assert.equal(b.$('staff-name').value,'Two');b.edit(' Second ');b.submit();await tick();assert.equal(b.calls.find(c=>c.name.includes('update_staff')).args.p_staff_id,'two');assert.equal(b.$('staff-name').value,'Second');passed++;
 for(const mode of ['network','conflict','unconfirmed','refresh']){const c=setup();await c.ui.load();c.edit('Changed');if(mode==='network')c.failSave();if(mode==='conflict')c.failSave(Object.assign(Error('conflict'),{code:'40001'}));if(mode==='unconfirmed')c.unconfirmed();if(mode==='refresh')c.failRefresh();c.submit();await tick();assert.equal(c.$('staff-info-save').disabled,true);assert.equal(c.$('staff-name').value,'');const n=c.calls.length;c.submit();assert.equal(c.calls.length,n);assert.match(c.$('staff-info-status').textContent,mode==='conflict'?/他の操作/:mode==='refresh'?/保存済み・再取得失敗/:/保存結果未確認/);passed++;}
 const d=setup();await d.ui.load();d.failList();await d.ui.load();assert.equal(d.$('staff-info-target').options.length,0);assert.equal(d.$('staff-name').value,'');assert.equal(d.$('staff-info-save').disabled,true);passed++;
 const e=setup();e.badRows();await e.ui.load();assert.equal(e.$('staff-info-save').disabled,true);assert.match(e.$('staff-info-status').textContent,/取得失敗/);passed++;
 const f=setup();f.xss();await f.ui.load();assert.equal(f.w.document.querySelector('img'),null);assert.match(f.$('staff-info-target').textContent,/<img/);passed++;
 const g=setup();await g.ui.load();g.edit(' ');assert.equal(g.$('staff-info-save').disabled,true);g.edit('a'.repeat(101));assert.equal(g.$('staff-info-save').disabled,true);g.submit();assert.equal(g.calls.filter(c=>c.name.includes('update_staff')).length,0);passed++;
 console.log(JSON.stringify({passed,kind:'DOM/RPC mock; no authenticated DB mutation claim'}));
})().catch(e=>{console.error(e);process.exit(1)});
