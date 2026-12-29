// Offline widget bridge. Only synthetic keys, accounts and a temporary SQLite file.
import { DatabaseSync } from 'node:sqlite';
import { existsSync,readFileSync,writeFileSync } from 'node:fs';
import { join } from 'node:path';
import assert from 'node:assert/strict';
import { createRegistry,DOMAIN } from './pilot-authority-worker-core.mjs';
import { handleAnalyticsRequest, METRICS,utcDay } from './product-analytics.mjs';
import { verifyAdmissionToken } from './pilot-admission.mjs';
const [dir,encoded]=process.argv.slice(2);
const encode=b=>Buffer.from(b).toString('base64url');
const tenant='44444444-4444-4444-8444-444444444444';
const oid='11111111-1111-4111-8111-111111111111';
const clientId='22222222-2222-4222-8222-222222222222',audience='33333333-3333-4333-8333-333333333333';
const now=1800000000000;
let clock=now;
const file=join(dir,'fixture.json');
const db=new DatabaseSync(join(dir,'fixture.sqlite'));
  const storage = {
    sql: { exec(query, ...values) {
      const stmt = db.prepare(query);
      const rows = stmt.columns().length ? stmt.all(...values) : (stmt.run(...values), []);
      return {toArray: () => rows};
    }},
    transactionSync(fn) {
      db.exec('BEGIN IMMEDIATE');
      try { const result = fn(); db.exec('COMMIT'); return result; }
      catch (error) { db.exec('ROLLBACK'); throw error; }
    },
    async sync() {},
  };

if(!existsSync(file)){
 const owner=await crypto.subtle.generateKey('Ed25519',true,['sign','verify']);
 const authority=await crypto.subtle.generateKey('Ed25519',true,['sign','verify']);
 const env={SKOLARY_TENANT:tenant,SKOLARY_ADMISSION_ENABLED:'true',SKOLARY_ADMISSION_DIRECTORY_ENABLED:'true',
  SKOLARY_ANALYTICS_ENABLED:'true',SKOLARY_ANALYTICS_DETAIL_ENABLED:'true',SKOLARY_ANALYTICS_ARCHIVE_ENABLED:'true',
  SKOLARY_OWNER_PUBLIC_KEY:encode(await crypto.subtle.exportKey('raw',owner.publicKey)),
  SKOLARY_AUTHORITY_PUBLIC_KEY:encode(await crypto.subtle.exportKey('raw',authority.publicKey)),
  SKOLARY_AUTHORITY_PRIVATE_KEY_PKCS8:encode(await crypto.subtle.exportKey('pkcs8',authority.privateKey))};
 const registry=await createRegistry(storage,env,()=>clock);
 async function admin(op,email,arg){
  const payload=Buffer.from(JSON.stringify([1,DOMAIN,tenant,op,encode(crypto.getRandomValues(new Uint8Array(16))),clock,email,arg]));
  return registry.execute({payload:encode(payload),signature:encode(await crypto.subtle.sign('Ed25519',owner.privateKey,payload))});
 }
 for(const [index,id] of [oid,clientId].entries()){
  const email='fixture'+index+'@example.invalid';
  await admin('approve_directory',email,[index,id]);
  await admin('analytics_confirm_prior_v3',email,[id,null]);
 }
 clock+=86400000;
 const day=utcDay(clock);
 for(const id of [oid,clientId]){
  const principal={tenant,oid:id,member:true,expires:clock+60000};
  const consent=(await registry.analyticsPreference(principal,{v:3,action:'get'})).revision;
  for(const [i,platform] of ['android','windows','web'].entries()){
   await registry.ingestAnalytics(principal,{v:2,consent,platform,day,installation:String(i+1).repeat(32),build:104+i,channel:['owner','windows','pwa'][i],device:'Synthetic',counts:Object.fromEntries(METRICS.map(k=>[k,k.length]))});
  }
 }
 clock+=2*86400000;
 await admin('analytics_archive_day',null,day);
 const rsa=await crypto.subtle.generateKey({name:'RSASSA-PKCS1-v1_5',modulusLength:2048,publicExponent:new Uint8Array([1,0,1]),hash:'SHA-256'},true,['sign','verify']);
 const jwk={...await crypto.subtle.exportKey('jwk',rsa.publicKey),kid:'synthetic',use:'sig'};
 const header=encode(Buffer.from(JSON.stringify({alg:'RS256',kid:'synthetic'})));
 const claims=encode(Buffer.from(JSON.stringify({ver:'2.0',iss:'https://login.microsoftonline.com/'+tenant+'/v2.0',aud:audience,tid:tenant,oid,sub:'synthetic',azp:clientId,scp:'Pilot.Access',acct:0,iat:clock/1000-60,nbf:clock/1000-60,exp:clock/1000+600})));
 const token=header+'.'+claims+'.'+encode(await crypto.subtle.sign('RSASSA-PKCS1-v1_5',rsa.privateKey,Buffer.from(header+'.'+claims)));
 writeFileSync(file,JSON.stringify({env,clock,jwk}));
 console.log(token);
}else{
 const config=JSON.parse(readFileSync(file));
 clock=config.clock;
 const snapshot=()=>['product_daily_v1','product_archive_grants_v1','product_archive_keys_v1'].map(t=>db.prepare('SELECT * FROM '+t+' ORDER BY rowid').all());
 const before=snapshot();
 assert.deepEqual(before.map(x=>x.length),[6,2,2]);
 const registry=await createRegistry(storage,config.env,()=>clock);
 const {url,method,headers,body}=JSON.parse(Buffer.from(encoded,'base64'));
 const response=await handleAnalyticsRequest(new Request(url,{method,headers,body}),true,async(token,choice)=>{
   const user=await verifyAdmissionToken(token,{tenant,audience,clientId,requireMember:true},async()=>Response.json({keys:[config.jwk]}),clock);
   const result=await registry.analyticsPreference(user,choice);
   return {status:200,body:{result}};
 },()=>clock,true);
 assert.equal(response.status,200);
 assert.deepEqual(snapshot(),before);
 console.log(await response.text());
}
db.close();
