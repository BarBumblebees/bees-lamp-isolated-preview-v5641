const RUN="port1130wfcdcf681e1", HASH="REPLACE_WITH_ONE_TIME_CONTROL_SHA256";
const BASE=Deno.env.get("SUPABASE_URL")!, SERVICE=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, ANON=Deno.env.get("SUPABASE_ANON_KEY")!;
const IDS={admin:"409c01ce-5f32-4803-8cf6-147947063aa6",manager:"065166a4-3f7c-4296-91cf-a59d01f759a2",staff_a:"799dc50a-63c9-4499-9801-70a5f241bb39",staff_b:"cd8ee65f-3415-4fd2-a814-8ffe0a6b433a",staff_c:"f197ca73-b362-4b5b-b7b8-b2d9ea192fd2"};
const A="d1130a00-0000-4000-8000-000000000001", B="d1130a00-0000-4000-8000-000000000002", C="d1130a00-0000-4000-8000-000000000003";
const tokens:Record<string,string>={};
async function http(path:string,method:string,body:unknown,token:string=SERVICE,api:string=SERVICE){
 const r=await fetch(BASE+path,{method,headers:{apikey:api,Authorization:"Bearer "+token,"Content-Type":"application/json"},body:body===undefined?undefined:JSON.stringify(body),signal:AbortSignal.timeout(25000)});
 const text=await r.text();let data:any;try{data=JSON.parse(text)}catch{data={code:"NON_JSON"}}
 return {status:r.status,data};
}
async function save(step:string,result:unknown){await http("/rest/v1/port1130_work_results?on_conflict=run,step","POST",{run:RUN+'-storage-remainder',step,result});}
async function call(actor:string,rpc:string,args:unknown={}){return http("/rest/v1/rpc/"+rpc,"POST",args,tokens[actor]||ANON,ANON);}
let n=0;
async function check(name:string,actor:string,rpc:string,args:unknown={},status=200,verify:(d:any)=>boolean=()=>true){
 const r=await call(actor,rpc,args);const passed=r.status===status&&verify(r.data);
 await save(String(++n).padStart(3,"0")+" "+name,{passed,actor,rpc,http_status:r.status,sqlstate:r.data?.code||null,error:passed?null:String(r.data?.message||'contract').slice(0,180)});
 if(!passed)throw new Error("assertion failed "+name+" "+r.status+" "+(r.data?.code||"contract"));return r.data;
}
const randomToken=()=>{const b=crypto.getRandomValues(new Uint8Array(32));return btoa(String.fromCharCode(...b)).replaceAll("+","-").replaceAll("/","_").replace(/=+$/,"");};
async function evidence(){const r=await http("/rest/v1/rpc/bees_port_1130_work_evidence","POST",{});if(r.status!==200)throw new Error("evidence unavailable "+r.status);return r.data;}
async function run(){try{
 for(const [label,id] of Object.entries(IDS)){
  const u=await http("/auth/v1/admin/users/"+id,"GET",undefined);
  if(u.status!==200||u.data.app_metadata?.bees_fixture_run!==RUN||u.data.email!==RUN+"-"+label+"@example.com")throw new Error("dedicated identity mismatch");
  const password=crypto.randomUUID()+"Aa!9";const update=await http("/auth/v1/admin/users/"+id,"PUT",{password});if(update.status!==200)throw new Error("dedicated password setup failed");
  const login=await http("/auth/v1/token?grant_type=password","POST",{email:u.data.email,password},ANON,ANON);
  if(login.status!==200||login.data.user?.id!==id||!login.data.access_token)throw new Error("real login failed "+label);
  tokens[label]=login.data.access_token;await save("auth "+label,{passed:true,method:"real password grant",id});
 }


const denied=(d:any)=>d?.code==="42501";const P="bees_port_1130_";let ps:any[];
const profiles=async()=>{const r=await http("/rest/v1/rpc/"+P+"work_profiles","POST",{});if(r.status!==200)throw new Error("profiles evidence "+r.status);return r.data;};
const snapshot=async(actor:string,store:string)=>check("store snapshot "+actor+" "+store.slice(-1),actor,P+"bees_store_editor_snapshot_v1",{p_store_id:store});
const initial=await snapshot("manager",B);const change=Object.fromEntries(["name","visit_points","links","profile","event"].map(k=>[k,initial[k]]));
// Genuine Storage API: private dedicated bucket, real user JWTs, actual PNG bytes.
const create=await http("/storage/v1/bucket","POST",{id:"bees-port-1130-posters",name:"bees-port-1130-posters",public:false,file_size_limit:1024,allowed_mime_types:["image/png"]});
if(![200,201].includes(create.status))throw new Error("create bucket "+create.status);
await save("Storage dedicated bucket created",{passed:true,http_status:create.status});
const png=Uint8Array.from(atob("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/lS8AAAAASUVORK5CYII="),c=>c.charCodeAt(0));
async function upload(actor:string,store:string,allowed:boolean){
 const path=store+"/"+crypto.randomUUID()+".png";
 const r=await fetch(BASE+"/storage/v1/object/bees-port-1130-posters/"+path,{method:"POST",headers:{apikey:ANON,Authorization:"Bearer "+tokens[actor],"Content-Type":"image/png"},body:png,signal:AbortSignal.timeout(25000)});
 const d=await r.json();const passed=allowed?[200,201].includes(r.status):[400,403].includes(r.status)&&String(d.statusCode||r.status)==="403";
 await save("Storage "+actor+" "+store.slice(-1),{passed,http_status:r.status,storage_status:d.statusCode||null,path,expected_allowed:allowed});
 if(!passed)throw new Error("Storage assertion "+actor+" "+r.status+" "+(d.error||""));return path;
}
await upload("manager",A,true);const posterB=await upload("manager",B,true);await upload("admin",C,true);
await upload("staff_a",A,false);await upload("manager",C,false);
const posterSnap=await snapshot("manager",B),posterPatch={...change,event:{...change.event,poster_path:posterB}};
await check("event save verifies actual Storage object","manager",P+"bees_save_store_editor_v1",{p_store_id:B,p_patch:posterPatch,p_expected:posterSnap},200,d=>d===true);
const qrEv=await evidence();const bCard=qrEv.cards.find((c:any)=>c.issued_store_id===B&&!c.revoked);
await check("QR read assigned second store","manager",P+"registered_card_qr_v1",{p_card_id:bCard.id,p_card_token:null},200,d=>d.status==="ready"&&typeof d.card_token==="string");
await check("QR read outside store denied","staff_a",P+"registered_card_qr_v1",{p_card_id:bCard.id,p_card_token:null},403,denied);
// Home-store reassignment exercises the new production trigger branch absent from old port triggers.
await check("admin reassign manager home store","admin",P+"admin_update_staff_access",{p_staff_id:IDS.manager,p_active:true,p_role:"store_admin",p_store_id:C},200,d=>d===true);
ps=await profiles();const manager=ps.find((p:any)=>p.id===IDS.manager);
const reset=manager.default_store_id===C&&manager.overrides===0&&manager.managed_stores===0&&manager.encounter_points_enabled===false;
await save("single-profile reassignment revoked feature and multi-store grants",{passed:reset});if(!reset)throw new Error("new production revocation branch failed");
await check("old manager JWT loses store editing immediately","manager",P+"bees_store_editor_snapshot_v1",{p_store_id:A},403,denied);
await save("completed",{passed:true,checks:n,authentic_accounts:5,storage:"actual private bucket and user-JWT uploads",limits:"Pre-existing port revocation triggers still enabled; role/disable cases not independent new-trigger proof"});

}catch(e){await save("fatal",{passed:false,error:String(e).slice(0,300),completed_checks:n});}
finally{for(const k of Object.keys(tokens))delete tokens[k];}
}
Deno.serve(async req=>{
 const secret=new URL(req.url).pathname.split("/").pop()||"";
 const digest=Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(secret)))).map(x=>x.toString(16).padStart(2,"0")).join("");
 if(digest!==HASH||req.method!=="GET")return new Response("denied",{status:403});
 const claim=await http("/rest/v1/port1130_work_results","POST",{run:RUN+'-storage-remainder',step:"started",result:{scope:"one-shot dedicated real-auth issuance test"}});
 if(claim.status===409)return Response.json({status:"already started"});
 if(claim.status!==201)return Response.json({status:"claim failed",http_status:claim.status},{status:500});
 EdgeRuntime.waitUntil(run());return Response.json({status:"started"},{status:202});
});