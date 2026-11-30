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
async function save(step:string,result:unknown){await http("/rest/v1/port1130_work_results?on_conflict=run,step","POST",{run:RUN+'-authcleanup',step,result});}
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
const proof=await http("/rest/v1/port1130_work_results?run=eq.port1130-work-cleanup&step=eq.database%20cleanup&select=result","GET",undefined);
if(proof.status!==200||proof.data.length!==1||proof.data[0].result.fixture_profiles!==0||proof.data[0].result.fixture_stores!==0)throw new Error("database cleanup not verified");
for(const [label,id] of Object.entries(IDS)){
 const u=await http("/auth/v1/admin/users/"+id,"GET",undefined);
 if(u.status!==200||u.data.app_metadata?.bees_fixture_run!==RUN||u.data.email!==RUN+"-"+label+"@example.com")throw new Error("exact own Auth identity mismatch "+label);
 const r=await http("/auth/v1/admin/users/"+id,"DELETE",undefined);
 if(![200,204].includes(r.status))throw new Error("Auth cleanup failed "+label+" "+r.status);
 await save("deleted "+label,{passed:true,id,http_status:r.status});
}
await save("completed",{passed:true,deleted:5,scope:"Only exact newly-created run users; no older account deletion repeated"});
}catch(e){await save("fatal",{passed:false,error:String(e).slice(0,300)});}
}
Deno.serve(async req=>{
 const secret=new URL(req.url).pathname.split("/").pop()||"";
 const digest=Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(secret)))).map(x=>x.toString(16).padStart(2,"0")).join("");
 if(digest!==HASH||req.method!=="GET")return new Response("denied",{status:403});
 const claim=await http("/rest/v1/port1130_work_results","POST",{run:RUN+'-authcleanup',step:"started",result:{scope:"one-shot dedicated real-auth issuance test"}});
 if(claim.status===409)return Response.json({status:"already started"});
 if(claim.status!==201)return Response.json({status:"claim failed",http_status:claim.status},{status:500});
 EdgeRuntime.waitUntil(run());return Response.json({status:"started"},{status:202});
});