import {test} from 'node:test';
import assert from 'node:assert/strict';
import {verifyAdmissionToken,resolveAdmissionLogin,handleAdmissionRequest} from './pilot-admission.mjs';
const tenant='44444444-4444-4444-8444-444444444444';
const audience='11111111-1111-4111-8111-111111111111';
const oid='22222222-2222-4222-8222-222222222222';
const now=1800000000000;
const b64=x=>Buffer.from(x).toString('base64url');
const key=await crypto.subtle.generateKey({name:'RSASSA-PKCS1-v1_5',modulusLength:2048,publicExponent:new Uint8Array([1,0,1]),hash:'SHA-256'},true,['sign','verify']);
const jwk={...await crypto.subtle.exportKey('jwk',key.publicKey),kid:'fixture',use:'sig'};
const config={tenant,audience,clientId:'33333333-3333-4333-8333-333333333333',secret:'synthetic-secret'};
const keys=async(url)=>{assert.equal(url,'https://login.microsoftonline.com/'+tenant+'/discovery/v2.0/keys');return Response.json({keys:[jwk]});};
async function token(overrides={},header={}){
 const h=b64(JSON.stringify({alg:'RS256',kid:'fixture',...header}));
 const p=b64(JSON.stringify({ver:'2.0',iss:'https://login.microsoftonline.com/'+tenant+'/v2.0',aud:audience,tid:tenant,oid,sub:'fixture',azp:'33333333-3333-4333-8333-333333333333',scp:'Pilot.Access',iat:now/1000-60,nbf:now/1000-60,exp:now/1000+600,...overrides}));
 const sig=await crypto.subtle.sign('RSASSA-PKCS1-v1_5',key.privateKey,Buffer.from(h+'.'+p));
 return h+'.'+p+'.'+b64(sig);
}
test('only signed delegated token for dedicated audience and expected client',async()=>{
 const good=await token();
 assert.equal((await verifyAdmissionToken(good,config,keys,now)).oid,oid);
 await assert.rejects(verifyAdmissionToken(good,{...config,clientId:undefined},keys,now));
 await assert.rejects(verifyAdmissionToken(good,{...config,clientId:audience},keys,now));
 for(const override of [{aud:'https://graph.microsoft.com'},{tid:oid},{iss:'https://evil.invalid'},{azp:oid},{scp:'User.Read'},{idtyp:'app'},{exp:now/1000},{nbf:now/1000+1000},{oid:'fake'},{ver:'1.0'}]){
  await assert.rejects(verifyAdmissionToken(await token(override),config,keys,now));
 }
 await assert.rejects(verifyAdmissionToken(await token({}, {alg:'none'}),config,keys,now));
 const pieces=good.split('.');pieces[2]=b64(new Uint8Array(256));await assert.rejects(verifyAdmissionToken(pieces.join('.'),config,keys,now));
});
test('initial login resolved from Graph, never claims or request email',async()=>{
 const principal={tenant,oid};let calls=0;
 const fetcher=async(url,options)=>{
  if(++calls===1){assert.equal(url,'https://login.microsoftonline.com/'+tenant+'/oauth2/v2.0/token');assert.equal(options.body.get('scope'),'https://graph.microsoft.com/User.Read');assert.equal(options.body.get('assertion'),'fixture-token');return Response.json({access_token:'fixture-graph'});}
  assert.equal(options.headers.Authorization,'Bearer fixture-graph');
  return Response.json({id:oid,userType:'Member',userPrincipalName:'Student@school.invalid'});
 };
 assert.equal(await resolveAdmissionLogin('fixture-token',principal,config,fetcher),'student@school.invalid');
 calls=0;
 await assert.rejects(resolveAdmissionLogin('fixture-token',{tenant,oid:audience},config,fetcher));
});

test('admission endpoint only accepts own origin and bearer token; no caller identity',async()=>{
 const url='https://authority.invalid/v1/admission/claim',origin='https://skolary-jstudios.pages.dev';
 let calls=0;
 const admit=async(token)=>{calls++;assert.equal(token,'a.b.c');return {status:200,body:{result:{grant:'fixture-grant'}}};};
 const request=(opts={})=>new Request(url,{method:'POST',headers:{Origin:origin,Authorization:'Bearer a.b.c'},...opts});
 assert.equal((await handleAdmissionRequest(request(),false,admit)).status,503);
 assert.equal((await handleAdmissionRequest(request({headers:{Origin:'https://evil.invalid',Authorization:'Bearer a.b.c'}}),true,admit)).status,403);
 assert.equal((await handleAdmissionRequest(request({body:JSON.stringify({email:'fake@school.invalid'})}),true,admit)).status,400);
 assert.equal(calls,0);
 const preflight=await handleAdmissionRequest(new Request(url,{method:'OPTIONS',headers:{Origin:origin,'Access-Control-Request-Method':'POST','Access-Control-Request-Headers':'authorization, content-type'}}),true,admit);
 assert.equal(preflight.status,204);
 assert.equal(preflight.headers.get('access-control-allow-origin'),origin);
 const response=await handleAdmissionRequest(request(),true,admit);
 assert.equal(response.status,200);assert.deepEqual(await response.json(),{result:{grant:'fixture-grant'}});
 assert.equal(response.headers.get('cache-control'),'no-store');assert.equal(calls,1);
});

test('Web binding extension accepts only a fixed challenge and opaque session header',async()=>{
 const url='https://authority.invalid/v1/admission/claim',origin='https://skolary-jstudios.pages.dev';
 const id='A'.repeat(43),binding={session:id,url:'https://skolary-auth-probe.julianschmitz19.workers.dev/bind/'+id,until:Date.now()+240000};
 let calls=0;
 const req=(session=null)=>new Request(url,{method:'POST',headers:{Origin:origin,Authorization:'Bearer a.b.c',...(session===null?{}:{'X-Skolary-Binding-Session':session})}});
 const admit=async(token,session)=>{calls++;assert.equal(token,'a.b.c');assert.equal(session,null);return {status:202,body:{result:{binding:{...binding,private:'never returned'}}}};};
 assert.equal((await handleAdmissionRequest(req(id),true,admit,false)).status,400);
 assert.equal((await handleAdmissionRequest(req('invalid'),true,admit,true)).status,400);
 assert.equal(calls,0);
 const response=await handleAdmissionRequest(req(),true,admit,true);
 assert.equal(response.status,202);assert.deepEqual(await response.json(),{result:{binding}});
 const pending=await handleAdmissionRequest(req(id),true,async(t,s)=>{assert.equal(s,id);return {status:202,body:{result:{pending:true,private:'never returned'}}};},true);
 assert.equal(pending.status,202);assert.deepEqual(await pending.json(),{result:{pending:true}});
 assert.equal((await handleAdmissionRequest(req(),true,async()=>({status:202,body:{result:{binding:{...binding,url:'https://other.invalid/'}}}}),true)).status,503);
 assert.equal((await handleAdmissionRequest(req(id),true,async()=>({status:202,body:{result:{binding}}}),true)).status,503);
 const preflight=new Request(url,{method:'OPTIONS',headers:{Origin:origin,'Access-Control-Request-Method':'POST','Access-Control-Request-Headers':'authorization, x-skolary-binding-session'}});
 const cors=await handleAdmissionRequest(preflight,true,admit,true);
 assert.equal(cors.status,204);assert.match(cors.headers.get('access-control-allow-headers'),/x-skolary-binding-session/);
});

test('directory admission requires signed member classification in dedicated API token',async()=>{
 const required={...config,requireMember:true};
 for(const value of [0,'0']){
  const p=await verifyAdmissionToken(await token({acct:value}),required,keys,now);
  assert.equal(p.member,true);assert.equal(p.oid,oid);
 }
 for(const value of [undefined,1,'1',false,null,'00','member']){
  await assert.rejects(verifyAdmissionToken(await token({acct:value}),required,keys,now),/admission_unauthorized/);
 }
 assert.equal((await verifyAdmissionToken(await token(),config,keys,now)).member,undefined);
});
