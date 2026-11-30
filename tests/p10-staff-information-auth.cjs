const {JSDOM}=require('jsdom');
const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm'),assert=require('node:assert/strict');
const dir=path.resolve(__dirname,'../permission-isolated-authfix'),tick=()=>new Promise(r=>setImmediate(r));
function setup(failLogin=false){
 const dom=new JSDOM(fs.readFileSync(path.join(dir,'staff-information-p10.html'),'utf8'),{runScripts:'outside-only'}),w=dom.window,calls=[];
 let failLogout=false;
 w.fetch=async(url,options)=>{calls.push({url,options});let ok=true,data;
 if(url.includes('/auth/v1/token')){ok=!failLogin;data=ok?{access_token:'mock-real-login-response'}:{code:'invalid_credentials'};}
 else if(url.endsWith('/auth/v1/logout')){ok=!failLogout;data={};}
 else if(url.endsWith('/rest/v1/rpc/bees_p10_trial_staff_information_list_v1'))data=[];
 else throw Error('Unexpected URL');
 return {ok,status:ok?200:400,json:async()=>data};};
 for(const file of ['staff-information-ui.js','staff-information-preview.js'])vm.runInContext(fs.readFileSync(path.join(dir,file),'utf8'),dom.getInternalVMContext());
 const $=id=>w.document.getElementById(id);
 return {w,$,calls,failLogout(){failLogout=true},login(){ $('info-email').value='test@example.com';$('info-password').value='mock-password';$('info-login').dispatchEvent(new w.Event('submit',{cancelable:true}));}};
}
(async()=>{
 let passed=0;
 const a=setup();assert.equal(a.$('info-logout').disabled,true);a.login();assert.equal(a.$('info-password').value,'');await tick();assert.match(a.$('info-auth-status').textContent,/ログイン成功/);assert.equal(a.$('info-login-submit').disabled,true);assert.equal(a.$('info-logout').disabled,false);assert.equal(a.calls.length,2);assert.equal(a.calls[1].options.headers.Authorization,'Bearer mock-real-login-response');assert.ok(a.calls.every(c=>c.url.startsWith('https://sjwitcwhjtznextxswbm.supabase.co/')));passed++;
 a.$('info-logout').click();await tick();assert.equal(a.$('info-logout').disabled,true);assert.equal(a.$('info-login-submit').disabled,false);assert.equal(a.$('staff-info-status').textContent,'');passed++;
 const b=setup(true);b.login();await tick();assert.match(b.$('info-auth-status').textContent,/ログイン失敗/);assert.equal(b.calls.length,1);assert.equal(b.$('info-login-submit').disabled,false);assert.equal(b.$('info-password').value,'');passed++;
 const c=setup();c.login();await tick();c.failLogout();c.$('info-logout').click();await tick();assert.match(c.$('info-auth-status').textContent,/この画面からログアウト/);assert.equal(c.$('info-login-submit').disabled,false);assert.equal(c.$('info-logout').disabled,true);passed++;
 console.log(JSON.stringify({passed,kind:'Mocked HTTP transport; no real credentials or authentication claims'}));
})().catch(e=>{console.error(e);process.exit(1)});
