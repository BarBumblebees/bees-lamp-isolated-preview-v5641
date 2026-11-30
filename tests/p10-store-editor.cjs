const {JSDOM}=require('jsdom');
const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm'),assert=require('node:assert/strict');
const dir=path.resolve(__dirname,'../permission-isolated-authfix'),tick=()=>new Promise(r=>setImmediate(r));
const sorted=value=>Array.isArray(value)?value.map(sorted):value&&typeof value==='object'?Object.fromEntries(Object.keys(value).sort().map(k=>[k,sorted(value[k])])):value;
const initial=id=>sorted({id,name:id==='one'?'First':'Second',visit_points:5,active:true,links:[{kind:'website',label:'Home',url:'https://example.com'}],profile:{address:'Address',phone:'Phone',business_hours:'Hours',closed_days:'Preserve closed days',description:'Description',map_enabled:true},event:{event_name:'Event',event_date:null,event_hours:'Hours',venue_name:'Venue',venue_address:'Venue address',event_description:'Info',poster_path:'one/existing.webp',published:false}});
function setup(role='super_admin'){
 const dom=new JSDOM(fs.readFileSync(path.join(dir,'store-editor-p10.html'),'utf8'),{runScripts:'outside-only'}),w=dom.window,calls=[];
 const data={one:initial('one'),two:initial('two')};let hold=false,release,saveError=null,saveValue=true,listError=false,refreshError=false,badDetail=false;
 w.rpc=async(name,args)=>{
  calls.push({name,args:structuredClone(args)});
  if(name==='bees_p10_trial_store_editor_list_v1'){if(listError)throw Error('offline');return {actor_role:role,stores:Object.values(data).map(r=>({id:r.id,name:r.name,active:r.active}))};}
  if(name==='bees_p10_trial_store_editor_snapshot_v1')return badDetail?{id:args.p_store_id}:structuredClone(data[args.p_store_id]);
  if(name==='bees_p10_trial_save_store_editor_v1'||name==='bees_p10_trial_set_store_editor_active_v1'){
   if(hold)await new Promise(r=>release=r);
   if(saveError)throw saveError;
   if(saveValue){if(name.includes('set_store_editor_active'))data[args.p_store_id].active=args.p_enabled;else Object.assign(data[args.p_store_id],structuredClone(args.p_patch));}
   if(refreshError)listError=true;return saveValue;
  }
  throw Error(name);
 };
 vm.runInContext(fs.readFileSync(path.join(dir,'store-editor-ui.js'),'utf8')+'\nwindow.editor=mountStoreEditorUI(document,rpc);',dom.getInternalVMContext());
 const $=id=>w.document.getElementById(id),edit=(id,value)=>{$(id).value=value;$(id).dispatchEvent(new w.Event('input',{bubbles:true}));},submit=()=>$('store-form').dispatchEvent(new w.Event('submit',{cancelable:true}));
 return {w,$,edit,submit,calls,ui:w.editor,data,hold(){hold=true},release(){hold=false;release()},failSave(error=Error('offline')){saveError=error},unconfirmed(){saveValue=false},failRefresh(){refreshError=true},failList(){listError=true},badDetail(){badDetail=true}};
}
(async()=>{
 let passed=0;
 const a=setup();assert.equal(a.$('store-save').disabled,true);await a.ui.load();assert.equal(a.$('store-name').value,'First');assert.equal(a.$('store-points').value,'5');assert.equal(a.$('store-address').value,'Address');assert.equal(a.$('event-description').value,'Info');assert.equal(a.$('store-save').disabled,true);assert.equal(a.$('store-active-panel').hidden,false);passed++;
 a.edit('store-name','Edited');assert.equal(a.$('store-active-toggle').disabled,true);a.hold();a.submit();assert.equal(a.$('store-target').disabled,true);assert.equal(a.$('store-reload').disabled,true);assert.equal(a.$('store-link-add').disabled,true);assert.equal(a.$('store-name').disabled,true);a.submit();assert.equal(a.calls.filter(c=>c.name.includes('save_store_editor')).length,1);a.release();await tick();await tick();assert.match(a.$('store-result').textContent,/保存・再取得完了/);assert.equal(a.$('store-save').disabled,true);const saved=a.calls.find(c=>c.name.includes('save_store_editor')).args;assert.equal(saved.p_patch.active,undefined);assert.equal(saved.p_patch.profile.closed_days,'Preserve closed days');assert.equal(saved.p_patch.profile.map_enabled,true);assert.equal(saved.p_patch.event.poster_path,'one/existing.webp');assert.deepEqual(saved.p_expected,initial('one'));passed++;
 a.$('store-active-toggle').click();await tick();await tick();assert.equal(a.data.one.active,false);assert.equal(a.$('store-active-state').textContent,'無効');assert.ok(a.calls.some(c=>c.name==='bees_p10_trial_set_store_editor_active_v1'&&c.args.p_enabled===false&&c.args.p_expected_active===true));passed++;
 for(const role of ['staff','store_admin']){const b=setup(role);await b.ui.load();assert.equal(b.$('store-active-panel').hidden,true);b.$('store-active-toggle').click();assert.equal(b.calls.filter(c=>c.name.includes('set_store_editor_active')).length,0);passed++;}
 const c=setup();await c.ui.load();c.$('store-target').value='two';c.$('store-target').dispatchEvent(new c.w.Event('change'));await tick();assert.equal(c.$('store-name').value,'Second');c.edit('store-phone','New phone');c.submit();await tick();assert.equal(c.calls.find(x=>x.name.includes('save_store_editor')).args.p_store_id,'two');passed++;
 const d=setup();await d.ui.load();for(let i=0;i<7;i++)d.$('store-link-add').click();assert.equal(d.$('store-links').children.length,5);assert.equal(d.$('store-link-add').disabled,true);d.$('store-links').querySelector('button').click();assert.equal(d.$('store-links').children.length,4);assert.equal(d.$('store-link-add').disabled,false);passed++;
 const e=setup();await e.ui.load();const input=e.$('store-links').querySelector('[data-url]');input.value='javascript:alert(1)';input.dispatchEvent(new e.w.Event('input',{bubbles:true}));assert.equal(e.$('store-save').disabled,true);e.submit();assert.equal(e.calls.filter(x=>x.name.includes('save_store_editor')).length,0);passed++;
 const f=setup();await f.ui.load();f.edit('store-points','0');assert.equal(f.$('store-save').disabled,true);f.edit('store-points','100001');assert.equal(f.$('store-save').disabled,true);f.edit('store-points','1.5');assert.equal(f.$('store-save').disabled,true);passed++;
 for(const mode of ['network','conflict','unconfirmed','refresh']){const g=setup();await g.ui.load();g.edit('store-name','Changed');if(mode==='network')g.failSave();if(mode==='conflict')g.failSave(Object.assign(Error('conflict'),{code:'40001'}));if(mode==='unconfirmed')g.unconfirmed();if(mode==='refresh')g.failRefresh();g.submit();await tick();assert.equal(g.$('store-name').value,'');assert.equal(g.$('store-save').disabled,true);const n=g.calls.length;g.submit();assert.equal(g.calls.length,n);assert.match(g.$('store-result').textContent,mode==='refresh'?/保存済み・再取得失敗/:mode==='conflict'?/他の操作/:/保存結果未確認/);passed++;}
 const h=setup();await h.ui.load();h.failList();await h.ui.load();assert.equal(h.$('store-name').value,'');assert.equal(h.$('store-active-panel').hidden,true);assert.equal(h.$('store-save').disabled,true);passed++;
 const i=setup();i.badDetail();await i.ui.load();assert.match(i.$('store-result').textContent,/取得失敗/);assert.equal(i.$('store-save').disabled,true);passed++;
 const j=setup();j.data.one.name='<img src=x onerror=alert(1)>';await j.ui.load();assert.equal(j.w.document.querySelector('img'),null);assert.match(j.$('store-target').textContent,/<img/);passed++;
 console.log(JSON.stringify({passed,kind:'Store editor DOM/RPC mocks; real authenticated save and mobile rendering pending'}));
})().catch(e=>{console.error(e);process.exit(1)});
