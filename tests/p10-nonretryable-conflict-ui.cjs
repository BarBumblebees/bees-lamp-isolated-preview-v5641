// New PT409 response path only; previously completed suites are not repeated.
const {JSDOM}=require('jsdom');
const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm'),assert=require('node:assert/strict');
const dir=path.resolve(__dirname,'../permission-isolated-authfix'),tick=()=>new Promise(r=>setImmediate(r));
async function test(kind,activeOnly=false){
 const store=kind==='store',access=kind==='access';const html=store?'store-editor-p10.html':access?'staff-access-p10.html':'staff-information-p10.html';const js=store?'store-editor-ui.js':access?'staff-access-ui.js':'staff-information-ui.js';const mount=store?'mountStoreEditorUI':access?'mountStaffAccessUI':'mountStaffInformationUI';
 const dom=new JSDOM(fs.readFileSync(path.join(dir,html),'utf8'),{runScripts:'outside-only'}),w=dom.window,$=id=>w.document.getElementById(id);
 const person={id:'fixture',role:'staff',store_id:'home',active:true,display_name:'Name',encounter_public_name:'Public',store_name:'Home'};
 const snapshot={id:'home',name:'Home',active:true,visit_points:5,links:[],profile:{address:'',phone:'',business_hours:'',closed_days:'',description:'',map_enabled:false},event:{event_name:'',event_date:null,event_hours:'',venue_name:'',venue_address:'',event_description:'',poster_path:null,published:false}};
 w.rpc=async(name)=>{
  if(name.includes('snapshot'))return structuredClone(snapshot);
  if(name.includes('list'))return store?{actor_role:'super_admin',stores:[{id:'home',name:'Home',active:true}]}:access?{actor_role:'super_admin',staff:[person],stores:[{id:'home',name:'Home',active:true}]}:[person];
  throw Object.assign(Error('conflict'),{code:'PT409'});
 };
 vm.runInContext(fs.readFileSync(path.join(dir,js),'utf8')+'\nwindow.testUI='+mount+'(document,rpc);',dom.getInternalVMContext());await w.testUI.load();
 if(activeOnly)$('store-active-toggle').click();
 else {const input=$(store?'store-name':access?'access-role':'staff-name');input.value=access?'store_admin':'Changed';input.dispatchEvent(new w.Event('change',{bubbles:true}));input.dispatchEvent(new w.Event('input',{bubbles:true}));$(store?'store-form':access?'access-form':'staff-info-form').dispatchEvent(new w.Event('submit',{cancelable:true}));}
 await tick();await tick();assert.match($(store?'store-result':access?'access-result':'staff-info-status').textContent,/他の操作で更新/);assert.equal($(store?'store-save':access?'access-save':'staff-info-save').disabled,true);
}
(async()=>{await test('information');await test('store');await test('store',true);await test('access');console.log(JSON.stringify({passed:4,kind:'New nonretryable PT409 UI paths'}));})().catch(e=>{console.error(e);process.exit(1)});
