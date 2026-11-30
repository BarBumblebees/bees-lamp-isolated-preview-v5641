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
async function save(step:string,result:unknown){await http("/rest/v1/port1130_work_results?on_conflict=run,step","POST",{run:RUN+'-business',step,result});}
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


const P="bees_port_1130_",denied=(d:any)=>d?.code==="42501";
const assert=async(name:string,passed:boolean,detail:unknown={})=>{await save(name,{passed,detail});if(!passed)throw new Error("invariant failed "+name);};
const state=async()=>{const r=await http("/rest/v1/rpc/"+P+"work_business_state","POST",{});if(r.status!==200)throw new Error("business evidence "+r.status);return r.data;};
const grant=async(target:string,key:string,value=true)=>check("prepare "+target+" "+key+" "+value,"admin",P+"bees_set_permission",{p_staff_id:IDS[target as keyof typeof IDS],p_permission:key,p_enabled:value},200,d=>d===true);
const scope=async(store:string)=>check("prepare manager explicit store "+store.slice(-1),"admin",P+"bees_set_managed_store",{p_staff_id:IDS.manager,p_store_id:store,p_enabled:true},200,d=>d===true);
const balance=(s:any,id:string)=>s.transactions.filter((t:any)=>t.member_id===id).reduce((sum:number,t:any)=>sum+t.delta,0);
for(const key of ["card.read","card.manage","point.visit.award","checkout.execute","point.encounter.award"])await grant("manager",key);
await scope(A);await scope(B);
for(const key of ["point.visit.award","checkout.execute","point.encounter.award","card.memo.write"])await grant("staff_a",key);
for(const key of ["card.read","card.manage","card.memo.write"])await grant("staff_c",key);
let s=await state();const cardA=s.cards.find((c:any)=>c.store_id===A&&!c.revoked&&c.member_id),cardB=s.cards.find((c:any)=>c.store_id===B&&!c.revoked&&c.member_id),cardC=s.cards.find((c:any)=>c.store_id===C&&!c.revoked&&c.member_id);
if(!cardA||!cardB||!cardC)throw new Error("business fixtures missing");
const qr=await check("recover fixture token through actual QR read","staff_a",P+"registered_card_qr_v1",{p_card_id:cardA.id,p_card_token:null},200,d=>d.status==="ready");
const token=qr.card_token;
await check("single-profile card detail and balance","staff_a",P+"staff_card_details_v3",{p_card_token:token},200,d=>d.status==="active"&&d.member_id===cardA.member_id&&Number(d.balance)===balance(s,cardA.member_id)&&Array.isArray(d.history));
await check("single-profile member lookup","staff_a",P+"staff_member_by_card",{p_card_token:token},200,d=>d.member_id===cardA.member_id);
const beforeVisit=balance(s,cardA.member_id);
await check("actual visit via current card wrapper","staff_a",P+"award_visit_point_for_card_v1",{p_member_id:cardA.member_id,p_store_id:A,p_card_token:token},200,d=>typeof d==="string");
s=await state();await assert("visit actual balance delta",balance(s,cardA.member_id)===beforeVisit+5);
await check("visit duplicate refused by unchanged business day rule","staff_a",P+"award_visit_point_for_card_v1",{p_member_id:cardA.member_id,p_store_id:A,p_card_token:token},400,d=>d.code==="P0001");
await check("legacy member-only visit cannot bypass reissued-card confirmation","staff_a",P+"award_visit_point",{p_member_id:cardA.member_id,p_store_id:A},400,d=>d.code==="BC001");
await check("member-only visit outside staff store denied","staff_a",P+"award_visit_point",{p_member_id:cardC.member_id,p_store_id:B},403,denied);
await check("manager assigned second-store directory visit actual update","manager",P+"manage_card_directory_points_v1",{p_card_id:cardB.id,p_action:"visit",p_store_id:B,p_request_id:null,p_total_yen:null,p_redeem_points:null},200,d=>typeof d==="string");
await check("actual encounter new permission route","staff_a",P+"award_encounter_point",{p_card_token:token},200,d=>typeof d==="string");
await check("encounter duplicate unchanged","staff_a",P+"award_encounter_point",{p_card_token:token},409,d=>d.code==="23505");
await check("directory select exposes explicit multiple operation stores","manager",P+"manage_card_directory_points_v1",{p_card_id:cardB.id,p_action:"select",p_store_id:null,p_request_id:null,p_total_yen:null,p_redeem_points:null},200,d=>d.member_id===cardB.member_id&&d.operation_stores.some((x:any)=>x.id===A)&&d.operation_stores.some((x:any)=>x.id===B)&&!d.operation_stores.some((x:any)=>x.id===C));
const req=crypto.randomUUID(),args={p_request_id:req,p_member_id:cardA.member_id,p_store_id:A,p_total_yen:1000,p_redeem_points:0,p_card_token:token};
s=await state();const preBalance=balance(s,cardA.member_id),preCount=s.transactions.filter((t:any)=>t.member_id===cardA.member_id).length;
const pair=await Promise.all([call("staff_a",P+"process_checkout_once_for_card_v1",args),call("staff_a",P+"process_checkout_once_for_card_v1",args)]);
await assert("parallel same request one apply one replay",pair.every(r=>r.status===200)&&pair.filter(r=>r.data.replayed===false).length===1&&pair.filter(r=>r.data.replayed===true).length===1,{statuses:pair.map(r=>r.status),replayed:pair.map(r=>r.data.replayed)});
s=await state();await assert("parallel checkout exact persistent delta",balance(s,cardA.member_id)===preBalance+50&&s.transactions.filter((t:any)=>t.member_id===cardA.member_id).length===preCount+1&&s.receipts.filter((r:any)=>r.request_id===req).length===1);
const redeemReq=crypto.randomUUID(),redeemArgs={...args,p_request_id:redeemReq,p_redeem_points:10};
await check("actual checkout redemption rate preserved","staff_a",P+"process_checkout_once_for_card_v1",redeemArgs,200,d=>d.redeemed_points===10&&d.earned_points===45&&d.paid_yen===990);
s=await state();const confirmed=balance(s,cardA.member_id);
await check("insufficient balance rolls back","staff_a",P+"process_checkout_once_for_card_v1",{...args,p_request_id:crypto.randomUUID(),p_redeem_points:1000},400,d=>d.code==="P0001");
await assert("insufficient attempt leaves balance",balance(await state(),cardA.member_id)===confirmed);
await grant("staff_a","checkout.execute",false);
await check("new checkout after permission removal denied","staff_a",P+"process_checkout_once_for_card_v1",{...args,p_request_id:crypto.randomUUID()},403,denied);
await check("completed request replay after permission removal preserved","staff_a",P+"process_checkout_once_for_card_v1",args,200,d=>d.replayed===true&&d.earned_points===50);
await check("completed result recovery after permission removal preserved","staff_a",P+"staff_checkout_result_by_request_v1",{p_request_id:req},200,d=>d.status==="confirmed"&&d.earned_points===50);
await check("other staff cannot retrieve receipt","staff_b",P+"staff_checkout_result_by_request_v1",{p_request_id:req},200,d=>d.status==="unconfirmed");
await check("request replay with changed amount rejected","staff_a",P+"process_checkout_once_for_card_v1",{...args,p_total_yen:1100},400,d=>d.code==="P0001");
await check("memo actual single-profile write","staff_a",P+"save_registered_card_note_v1",{p_card_id:cardA.id,p_note:"Port scoped memo"},200,d=>d==="Port scoped memo");
const listArgs={p_query:"",p_kind:"all",p_offset:0,p_status:"active"};
await check("v2 memo is null without read right","staff_a",P+"list_registered_cards_v2",listArgs,200,d=>d.cards.some((c:any)=>c.id===cardA.id&&c.customer_note===null)&&!d.cards.some((c:any)=>c.id===cardB.id));
await grant("staff_a","card.memo.read");
await check("v1 memo allowed on granted route","staff_a",P+"list_registered_cards_v1",{p_query:"",p_kind:"all",p_offset:0},200,d=>d.cards.some((c:any)=>c.id===cardA.id&&c.customer_note==="Port scoped memo"));
await check("manager list with nondefault assigned stores","manager",P+"list_registered_cards_v2",listArgs,200,d=>d.cards.some((c:any)=>c.id===cardA.id)&&d.cards.some((c:any)=>c.id===cardB.id)&&!d.cards.some((c:any)=>c.id===cardC.id));
await check("v2 card activity scoped route","manager",P+"registered_card_activity_v2",{p_card_id:cardB.id},200,d=>d&&typeof d==="object");
await check("v1 activity outside store denied","staff_a",P+"registered_card_activity_v1",{p_card_id:cardB.id},403,denied);
// A revoke must win before a queued new checkout is authorized.
await grant("staff_a","checkout.execute",true);
const held=http("/rest/v1/rpc/"+P+"work_hold_profile","POST",{p_staff_id:IDS.staff_a,p_milliseconds:3000});
async function gate(){const r=await http("/rest/v1/rpc/"+P+"work_gate_state","POST",{});if(r.status!==200)throw new Error("gate probe failed");return r.data;}
async function waitFor(key:string){for(let i=0;i<25;i++){const g=await gate();if(g[key]>0)return g;await new Promise(r=>setTimeout(r,30));}throw new Error("race harness did not observe "+key);}
await waitFor("holders");
const revoke=call("admin",P+"bees_set_permission",{p_staff_id:IDS.staff_a,p_permission:"checkout.execute",p_enabled:false});
await waitFor("revokes");
const raceReq=crypto.randomUUID(),racing=call("staff_a",P+"process_checkout_once_for_card_v1",{...args,p_request_id:raceReq});
const observed=await waitFor("business");const [h,rv,biz]=await Promise.all([held,revoke,racing]);
await assert("real HTTP revoke wins queued checkout",h.status===200&&rv.status===200&&biz.status===403&&biz.data.code==="42501",{observed,statuses:[h.status,rv.status,biz.status]});
s=await state();await assert("revocation race created no receipt or extra points",!s.receipts.some((r:any)=>r.request_id===raceReq)&&balance(s,cardA.member_id)===confirmed);
// Preserve super-admin editing and viewing of old inactive/unassigned issuance records.
await check("super admin disables fixture store","admin",P+"bees_set_store_editor_active_v1",{p_store_id:C,p_enabled:false,p_expected_active:true},200,d=>d===true);
await check("super admin edits inactive historical card","admin",P+"manage_registered_card_v1",{p_card_id:cardC.id,p_action:"rename",p_value:"PortOld"},200,d=>d.status==="renamed");
await check("staff cannot edit inactive card","staff_c",P+"save_registered_card_note_v1",{p_card_id:cardC.id,p_note:"Denied"},403,denied);
const nullStore=await http("/rest/v1/rpc/"+P+"work_set_card_store","POST",{p_card_id:cardC.id,p_store_id:null});if(nullStore.status!==200)throw new Error("historical null-store fixture setup failed");
await check("super admin v2 sees unassigned historical card","admin",P+"list_registered_cards_v2",listArgs,200,d=>d.cards.some((c:any)=>c.id===cardC.id));
await check("super admin v1 sees unassigned historical card","admin",P+"list_registered_cards_v1",{p_query:"",p_kind:"all",p_offset:0},200,d=>d.cards.some((c:any)=>c.id===cardC.id));
await check("super admin edits unassigned historical card","admin",P+"save_registered_card_note_v1",{p_card_id:cardC.id,p_note:"Port old memo"},200,d=>d==="Port old memo");
await check("staff cannot delete historical card","staff_c",P+"manage_registered_card_v1",{p_card_id:cardC.id,p_action:"delete",p_value:"confirm_permanent_deletion"},403,denied);
await check("super admin actual permanent deletion of own fixture","admin",P+"manage_registered_card_v1",{p_card_id:cardC.id,p_action:"delete",p_value:"confirm_permanent_deletion"},200,d=>d.status==="deleted"&&d.member_id===cardC.member_id);
s=await state();await assert("permanent deletion removed only fixture member",!s.members.some((m:any)=>m.id===cardC.member_id)&&s.members.some((m:any)=>m.id===cardA.member_id)&&s.members.some((m:any)=>m.id===cardB.member_id));
await save("completed",{passed:true,checks:n,method:"real Auth / real HTTP / actual point and checkout writes / observed concurrent lock queue",limits:"UI, complete package recovery and Android acceptance still pending"});
}catch(e){await save("fatal",{passed:false,error:String(e).slice(0,300),completed_checks:n});}
finally{for(const k of Object.keys(tokens))delete tokens[k];}
}
Deno.serve(async req=>{
 const secret=new URL(req.url).pathname.split("/").pop()||"";
 const digest=Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(secret)))).map(x=>x.toString(16).padStart(2,"0")).join("");
 if(digest!==HASH||req.method!=="GET")return new Response("denied",{status:403});
 const claim=await http("/rest/v1/port1130_work_results","POST",{run:RUN+'-business',step:"started",result:{scope:"one-shot dedicated real-auth issuance test"}});
 if(claim.status===409)return Response.json({status:"already started"});
 if(claim.status!==201)return Response.json({status:"claim failed",http_status:claim.status},{status:500});
 EdgeRuntime.waitUntil(run());return Response.json({status:"started"},{status:202});
});