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
async function save(step:string,result:unknown){await http("/rest/v1/port1130_work_results?on_conflict=run,step","POST",{run:RUN,step,result});}
async function call(actor:string,rpc:string,args:unknown={}){return http("/rest/v1/rpc/"+rpc,"POST",args,tokens[actor]||ANON,ANON);}
let n=0;
async function check(name:string,actor:string,rpc:string,args:unknown={},status=200,verify:(d:any)=>boolean=()=>true){
 const r=await call(actor,rpc,args);const passed=r.status===status&&verify(r.data);
 await save(String(++n).padStart(3,"0")+" "+name,{passed,actor,rpc,http_status:r.status,sqlstate:r.data?.code||null});
 if(!passed)throw new Error("assertion failed "+name+" "+r.status+" "+(r.data?.code||"contract"));return r.data;
}
const randomToken=()=>{const b=crypto.getRandomValues(new Uint8Array(32));return btoa(String.fromCharCode(...b)).replaceAll("+","-").replaceAll("/","_").replace(/=+$/,"");};
async function evidence(){const r=await http("/rest/v1/rpc/bees_port_1130_work_evidence","POST",{});if(r.status!==200)throw new Error("evidence unavailable "+r.status);return r.data;}
async function run(){
 try{
 for(const [label,id] of Object.entries(IDS)){
  const u=await http("/auth/v1/admin/users/"+id,"GET",undefined);
  if(u.status!==200||u.data.app_metadata?.bees_fixture_run!==RUN||u.data.email!==RUN+"-"+label+"@example.com")throw new Error("dedicated identity mismatch");
  const password=crypto.randomUUID()+"Aa!9";const update=await http("/auth/v1/admin/users/"+id,"PUT",{password});if(update.status!==200)throw new Error("dedicated password setup failed");
  const login=await http("/auth/v1/token?grant_type=password","POST",{email:u.data.email,password},ANON,ANON);
  if(login.status!==200||login.data.user?.id!==id||!login.data.access_token)throw new Error("real login failed "+label);
  tokens[label]=login.data.access_token;await save("auth "+label,{passed:true,method:"real password grant",id});
 }
 const denied=(d:any)=>d?.code==="42501";
 await check("manager explicit activation stores","manager","bees_port_1130_staff_authorized_activation_stores",{},200,d=>Array.isArray(d)&&d.length===2&&d.some((s:any)=>s.id===A)&&d.some((s:any)=>s.id===B));
 await check("staff own activation store","staff_a","bees_port_1130_staff_authorized_activation_stores",{},200,d=>d.length===1&&d[0].id===A);
 await check("manager cannot prepare stock","manager","bees_port_1130_prepare_member_cards_v3",{p_count:1,p_reserved_number:null},403,denied);
 const prep=await check("admin actual stock preparation","admin","bees_port_1130_prepare_member_cards_v3",{p_count:6,p_reserved_number:null},200,d=>d.count===6&&d.cards.length===6);
 const cards=prep.cards;
 const first=await check("staff actual single-profile activation","staff_a","bees_port_1130_activate_prepared_card_v3",{p_card_token:cards[0].card_token,p_display_name:"PortA",p_store_id:A},200,d=>d.status==="active"&&d.balance===0&&d.card_number===cards[0].card_number);
 const second=await check("manager actual second-store QR activation","manager","bees_port_1130_activate_card_with_qr_v1",{p_card_token:cards[1].card_token,p_display_name:"PortB",p_store_id:B},200,d=>d.status==="active");
 const ev=await evidence();await save("QR actual ciphertext",{passed:ev.cards.some((c:any)=>c.id===second.card_id&&c.qr===true)});
 await check("staff outside store activation denied","staff_a","bees_port_1130_activate_prepared_card_v3",{p_card_token:cards[2].card_token,p_display_name:"Denied",p_store_id:B},403,denied);
 await check("manager unassigned third store denied","manager","bees_port_1130_activate_card_with_qr_v1",{p_card_token:cards[2].card_token,p_display_name:"Denied",p_store_id:C},403,denied);
 await check("ungranted staff own store denied","staff_b","bees_port_1130_activate_prepared_card_v3",{p_card_token:cards[2].card_token,p_display_name:"Denied",p_store_id:B},403,denied);
 for(const actor of ["admin","manager","staff_a"]){
  await check("closed direct issue "+actor,actor,"bees_port_1130_issue_member_card",{p_member_id:first.member_id},403,denied);
  await check("closed old activation "+actor,actor,"bees_port_1130_activate_prepared_card",{p_card_token:cards[2].card_token,p_display_name:"Denied"},403,denied);
  await check("closed old preparation "+actor,actor,"bees_port_1130_prepare_member_cards",{p_count:1,p_store_id:A},403,denied);
 }
 await check("manager revoke staff issue through current setter","manager","bees_port_1130_work_set_permission",{p_staff_id:IDS.staff_a,p_permission:"card.issue",p_enabled:false},200,d=>d===true);
 await check("revoked issue rejects same real JWT","staff_a","bees_port_1130_activate_prepared_card_v3",{p_card_token:cards[2].card_token,p_display_name:"Denied",p_store_id:A},403,denied);
 const seed=await http("/rest/v1/rpc/bees_port_1130_work_seed_balance","POST",{p_member_id:first.member_id});if(seed.status!==200)throw new Error("balance fixture failed");
 const replacement=randomToken();
 await check("QR reissue uses card manage independently of revoked issue","staff_a","bees_port_1130_reissue_card_with_qr_v1",{p_card_id:first.card_id,p_card_token:replacement},200,d=>d.status==="reissued"&&d.replayed===false);
 await check("same QR reissue retry is idempotent","staff_a","bees_port_1130_reissue_card_with_qr_v1",{p_card_id:first.card_id,p_card_token:replacement},200,d=>d.status==="reissued"&&d.replayed===true);
 const after=await evidence(),old=after.cards.find((c:any)=>c.id===first.card_id),fresh=after.cards.find((c:any)=>c.id===old?.replaced_by);
 const retained=!!fresh&&fresh.member_id===first.member_id&&String(fresh.number).padStart(6,"0")===cards[0].card_number&&fresh.balance===7&&fresh.transactions===1&&fresh.qr&&old.revoked&&old.number===null&&!old.qr;
 await save("reissue exact persistent invariants",{passed:retained,member_preserved:fresh?.member_id===first.member_id,balance:fresh?.balance,transactions:fresh?.transactions,number_preserved:String(fresh?.number).padStart(6,"0")===cards[0].card_number,new_qr:!!fresh?.qr,old_qr_removed:!old?.qr});if(!retained)throw new Error("reissue invariants failed");
 const third=await check("admin third-store activation","admin","bees_port_1130_activate_prepared_card_v3",{p_card_token:cards[3].card_token,p_display_name:"PortC",p_store_id:C},200,d=>d.status==="active");
 await check("manager outside-store QR reissue denied","manager","bees_port_1130_reissue_card_with_qr_v1",{p_card_id:third.card_id,p_card_token:randomToken()},403,denied);
 await check("admin remove manager second-store grant","admin","bees_port_1130_test_grant",{p_staff_id:IDS.manager,p_store_id:B,p_enabled:false},200,d=>d===true);
 await check("removed store grant rejects same manager JWT","manager","bees_port_1130_activate_prepared_card_v3",{p_card_token:cards[4].card_token,p_display_name:"Denied",p_store_id:B},403,denied);
 const end=await evidence();const active=end.cards.filter((c:any)=>c.member_id&& !c.revoked);
 await save("failed attempts created no extra members",{passed:active.length===3,active_cards:active.length,expected:3});
 await save("completed",{passed:true,checks:n,authentic_accounts:5,scope:"Production-shaped issuance/QR port only; not full release"});
 }catch(e){await save("fatal",{passed:false,error:String(e).slice(0,300),completed_checks:n});}
 finally{for(const k of Object.keys(tokens))delete tokens[k];}
}
Deno.serve(async req=>{
 const secret=new URL(req.url).pathname.split("/").pop()||"";
 const digest=Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(secret)))).map(x=>x.toString(16).padStart(2,"0")).join("");
 if(digest!==HASH||req.method!=="GET")return new Response("denied",{status:403});
 const claim=await http("/rest/v1/port1130_work_results","POST",{run:RUN,step:"started",result:{scope:"one-shot dedicated real-auth issuance test"}});
 if(claim.status===409)return Response.json({status:"already started"});
 if(claim.status!==201)return Response.json({status:"claim failed",http_status:claim.status},{status:500});
 EdgeRuntime.waitUntil(run());return Response.json({status:"started"},{status:202});
});