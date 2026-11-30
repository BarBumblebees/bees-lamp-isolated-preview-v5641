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
async function save(step:string,result:unknown){await http("/rest/v1/port1130_work_results?on_conflict=run,step","POST",{run:RUN+'-cleanup',step,result});}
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
const paths=["d1130a00-0000-4000-8000-000000000001/9ea74fd6-05d5-491a-aadf-1f522ff89dc3.png","d1130a00-0000-4000-8000-000000000002/0a67c8ff-c5ae-4e5b-a373-db1023db6488.png","d1130a00-0000-4000-8000-000000000003/ae3218d6-4bdb-4f03-8e09-50e8ac81e9f7.png"];
for(const [label,id] of Object.entries(IDS)){
 const u=await http("/auth/v1/admin/users/"+id,"GET",undefined);
 if(u.status!==200||u.data.app_metadata?.bees_fixture_run!==RUN||u.data.email!==RUN+"-"+label+"@example.com")throw new Error("new fixture identity mismatch "+label);
}
const objects=await http("/storage/v1/object/bees-port-1130-posters","DELETE",{prefixes:paths});
if(objects.status!==200)throw new Error("dedicated object cleanup "+objects.status);
await save("Storage exact 3 object paths removed",{passed:true,http_status:objects.status,paths,bucket_retained_for_android:true});
const db=await http("/rest/v1/rpc/bees_port_1130_work_cleanup","POST",{});
if(db.status!==200||db.data.fixture_profiles!==0||db.data.fixture_stores!==0||db.data.fixture_credentials!==0)throw new Error("database fixture cleanup failed "+db.status);
await save("database cleanup verified by function",{passed:true,result:db.data});
for(const [label,id] of Object.entries(IDS)){
 const u=await http("/auth/v1/admin/users/"+id,"GET",undefined);
 if(u.status!==200||u.data.app_metadata?.bees_fixture_run!==RUN||u.data.email!==RUN+"-"+label+"@example.com")throw new Error("cleanup identity changed "+label);
 const r=await http("/auth/v1/admin/users/"+id,"DELETE",undefined);
 if(![200,204].includes(r.status))throw new Error("Auth fixture delete failed "+label+" "+r.status);
 await save("delete own new Auth "+label,{passed:true,id,http_status:r.status});
}
await save("completed",{passed:true,scope:"Only 5 new Auth users, 3 synthetic stores and their own fixture data. Earlier Android account untouched. SQL count/fingerprint verification still required."});
}catch(e){await save("fatal",{passed:false,error:String(e).slice(0,300)});}
}
Deno.serve(async req=>{
 const secret=new URL(req.url).pathname.split("/").pop()||"";
 const digest=Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(secret)))).map(x=>x.toString(16).padStart(2,"0")).join("");
 if(digest!==HASH||req.method!=="GET")return new Response("denied",{status:403});
 const claim=await http("/rest/v1/port1130_work_results","POST",{run:RUN+'-cleanup',step:"started",result:{scope:"one-shot dedicated real-auth issuance test"}});
 if(claim.status===409)return Response.json({status:"already started"});
 if(claim.status!==201)return Response.json({status:"claim failed",http_status:claim.status},{status:500});
 EdgeRuntime.waitUntil(run());return Response.json({status:"started"},{status:202});
});