// Opt-in local workerd integration. No Cloudflare credentials, network deployment
// or persistent live data. Pass an existing Miniflare installation explicitly.
const assert = require('node:assert/strict');
const { test } = require('node:test');
const path = require('node:path');
const fs = require('node:fs');
const { Miniflare, convertV4MiniflareOptions } = require(process.env.SKOLARY_LOCAL_MINIFLARE || 'miniflare');
const encode = bytes => Buffer.from(bytes).toString('base64url');

test('local jurisdiction-free fixture + SQLite Durable Object: signed HTTP commands, global cap and renewals', async () => {
  const tenant = 'synthetic-tenant';
  const owner = await crypto.subtle.generateKey('Ed25519', true, ['sign','verify']);
  const authority = await crypto.subtle.generateKey('Ed25519', true, ['sign','verify']);
  const root = process.env.SKOLARY_WORKER_ROOT || __dirname;
  const wrapper = fs.readFileSync(path.join(root,'pilot-authority-worker.mjs'),'utf8');
  // workerd cannot emulate EU jurisdiction. Only the in-memory test module is adapted.
  const fixtureWrapper = wrapper.replaceAll(".jurisdiction('eu')", '');
  assert.notEqual(fixtureWrapper,wrapper);
  const options = {
    modules: [{type:'ESModule',path:path.join(root,'pilot-authority-worker.mjs'),contents:fixtureWrapper},{type:'ESModule',path:path.join(root,'pilot-authority-worker-core.mjs')},{type:'ESModule',path:path.join(root,'pilot-admission.mjs')},{type:'ESModule',path:path.join(root,'pilot-web-binding.mjs')},{type:'ESModule',path:path.join(root,'pilot-web-admission.mjs')},{type:'ESModule',path:path.join(root,'owner-ota-worker.mjs')},{type:'ESModule',path:path.join(root,'product-analytics.mjs')},{type:'ESModule',path:path.join(root,'product-analytics-archive.mjs')}],
    modulesRoot: process.env.SKOLARY_WORKER_ROOT || __dirname,
    compatibilityDate: '2026-11-27',
    durableObjects: { PILOT_REGISTRY: { className:'PilotRegistry', useSQLite:true } },
    bindings: {
      SKOLARY_TENANT: tenant,
      SKOLARY_OWNER_PUBLIC_KEY: encode(await crypto.subtle.exportKey('raw',owner.publicKey)),
      SKOLARY_AUTHORITY_PUBLIC_KEY: encode(await crypto.subtle.exportKey('raw',authority.publicKey)),
      SKOLARY_AUTHORITY_PRIVATE_KEY_PKCS8: encode(await crypto.subtle.exportKey('pkcs8',authority.privateKey)),
    },
  };
  const mf = new Miniflare(convertV4MiniflareOptions ? convertV4MiniflareOptions(options) : options);
  const url = 'https://authority.example.invalid/v1/admin/execute';
  async function send(op,email=null,days=null,key=owner.privateKey) {
    const payload = Buffer.from(JSON.stringify([1,'skolary-pilot-admin-v1',tenant,op,
      encode(crypto.getRandomValues(new Uint8Array(16))),Date.now(),email,days]));
    const signature = await crypto.subtle.sign('Ed25519',key,payload);
    const response=await mf.dispatchFetch(url,{method:'POST',headers:{'content-type':'application/json'},
      body:JSON.stringify({payload:encode(payload),signature:encode(signature)})});
    return {status:response.status,body:await response.json()};
  }
  try {
    assert.equal((await send('list',null,null,authority.privateKey)).status,403);
    const initial=await send('list');
    assert.equal(initial.status,200,JSON.stringify(initial.body));
    assert.equal(initial.body.result.count,0);
    assert.equal((await send('analytics_summary')).status,503);
    const disabled=await mf.dispatchFetch('https://authority.example.invalid/v1/analytics/daily',{method:'POST'});
    assert.equal(disabled.status,404);
    for(let i=0;i<99;i++) {
      const result=await send('issue','user'+i+'@example.invalid',30);
      assert.equal(result.status,200);
    }
    const race=await Promise.all(['last','overflow'].map(x=>send('issue',x+'@example.invalid',30)));
    assert.deepEqual(race.map(x=>x.status).sort(),[200,409]);
    const list=await send('list');
    assert.equal(list.body.result.count,100);
    const first=list.body.result.users.find(x=>x.email==='user0@example.invalid');
    const renewed=await send('issue',first.email,90);
    assert.equal(renewed.status,200);
    assert.ok(renewed.body.result.expires>first.expires);
    const [payload,signature]=renewed.body.result.license.split('.');
    assert.ok(await crypto.subtle.verify('Ed25519',authority.publicKey,Buffer.from(signature,'base64url'),Buffer.from(payload,'base64url')));
    assert.equal((await send('list')).body.result.count,100);
    const backup=await send('snapshot');
    assert.equal(backup.status,200);
    const raw=Buffer.from(backup.body.result.payload,'base64url');
    assert.ok(await crypto.subtle.verify('Ed25519',authority.publicKey,Buffer.from(backup.body.result.signature,'base64url'),raw));
    const snapshot=JSON.parse(raw.toString('utf8'));
    assert.equal(snapshot.records.length,100);
    assert.equal(snapshot.capacity,100);
    assert.equal(snapshot.records.find(x=>x.email===first.email).license,renewed.body.result.license);
    assert.equal((await send('snapshot',null,null,authority.privateKey)).status,403);
    assert.equal((await send('list')).body.result.count,100);
  } finally {await mf.dispose();}
});

test('active synthetic analytics via actual Worker, JWT, SQLite, signed owner and revoke',async()=>{
 const tenant='11111111-1111-4111-8111-111111111111',oid='22222222-2222-4222-8222-222222222222';
 const audience='33333333-3333-4333-8333-333333333333',client='44444444-4444-4444-8444-444444444444';
 const owner=await crypto.subtle.generateKey('Ed25519',true,['sign','verify']);
 const authority=await crypto.subtle.generateKey('Ed25519',true,['sign','verify']);
 const rsa=await crypto.subtle.generateKey({name:'RSASSA-PKCS1-v1_5',modulusLength:2048,publicExponent:new Uint8Array([1,0,1]),hash:'SHA-256'},true,['sign','verify']);
 const jwk={...await crypto.subtle.exportKey('jwk',rsa.publicKey),kid:'fixture',use:'sig'};
 // V4 conversion discards fetchMock; an explicit local outbound service keeps JWKS synthetic.
 const fixtureOutbound=async request=>{if(request.method==='GET'&&request.url==='https://login.microsoftonline.com/'+tenant+'/discovery/v2.0/keys')return new Response(JSON.stringify({keys:[jwk]}),{headers:{'content-type':'application/json'}});return new Response('Unexpected fixture outbound request',{status:403});};
 const root=process.env.SKOLARY_WORKER_ROOT||__dirname;
 const wrapper=fs.readFileSync(path.join(root,'pilot-authority-worker.mjs'),'utf8').replaceAll(".jurisdiction('eu')",'');
 const options={modules:[{type:'ESModule',path:path.join(root,'pilot-authority-worker.mjs'),contents:wrapper},...['pilot-authority-worker-core.mjs','pilot-admission.mjs','pilot-web-binding.mjs','pilot-web-admission.mjs','owner-ota-worker.mjs','product-analytics.mjs','product-analytics-archive.mjs'].map(x=>({type:'ESModule',path:path.join(root,x)}))],modulesRoot:root,compatibilityDate:'2026-11-27',durableObjects:{PILOT_REGISTRY:{className:'PilotRegistry',useSQLite:true}},outboundService:fixtureOutbound,bindings:{
 SKOLARY_TENANT:tenant,SKOLARY_CLIENT_ID:client,SKOLARY_ADMISSION_AUDIENCE:audience,SKOLARY_ADMISSION_ENABLED:'true',SKOLARY_ADMISSION_DIRECTORY_ENABLED:'true',SKOLARY_ANALYTICS_ENABLED:'true',SKOLARY_ANALYTICS_DETAIL_ENABLED:'true',SKOLARY_ANALYTICS_ARCHIVE_ENABLED:'true',
 SKOLARY_OWNER_PUBLIC_KEY:encode(await crypto.subtle.exportKey('raw',owner.publicKey)),
 SKOLARY_AUTHORITY_PUBLIC_KEY:encode(await crypto.subtle.exportKey('raw',authority.publicKey)),
 SKOLARY_AUTHORITY_PRIVATE_KEY_PKCS8:encode(await crypto.subtle.exportKey('pkcs8',authority.privateKey))}};
 const mf=new Miniflare(convertV4MiniflareOptions?convertV4MiniflareOptions(options):options);
 const base='https://authority.invalid',canonical='https://skolary-jstudios.pages.dev';
 async function admin(op,email=null,arg=null,key=owner.privateKey){
  const payload=Buffer.from(JSON.stringify([1,'skolary-pilot-admin-v1',tenant,op,encode(crypto.getRandomValues(new Uint8Array(16))),Date.now(),email,arg]));
  const signature=await crypto.subtle.sign('Ed25519',key,payload);
  const response=await mf.dispatchFetch(base+'/v1/admin/execute',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({payload:encode(payload),signature:encode(signature)})});
  return {status:response.status,body:await response.json()};
 }
 async function token(overrides={}){
  const now=Math.floor(Date.now()/1000),h=encode(Buffer.from(JSON.stringify({alg:'RS256',kid:jwk.kid})));
  const p=encode(Buffer.from(JSON.stringify({ver:'2.0',iss:'https://login.microsoftonline.com/'+tenant+'/v2.0',aud:audience,tid:tenant,oid,sub:'synthetic',azp:client,scp:'Pilot.Access',iat:now-5,nbf:now-5,exp:now+600,acct:0,...overrides})));
  return h+'.'+p+'.'+encode(await crypto.subtle.sign('RSASSA-PKCS1-v1_5',rsa.privateKey,Buffer.from(h+'.'+p)));
 }
 let report={v:2,day:Math.floor(Date.now()/86400000),installation:'c'.repeat(32),platform:'web',build:87,device:'Chrome / Windows',channel:'pwa',counts:{opens:2,calendar:1,grades:0,absences:0,syncOk:1,syncError:0,updateOk:1,updateError:0}};
 async function ingest(overrides={},origin=canonical,body=report){
  const response=await mf.dispatchFetch(base+'/v1/analytics/daily',{method:'POST',headers:{origin,authorization:'Bearer '+await token(overrides),'content-type':'application/json'},body:JSON.stringify(body)});
  return {status:response.status,body:await response.json(),cors:response.headers.get('access-control-allow-origin')};
 }
 async function preference(body,overrides={},origin=canonical){
  const res=await mf.dispatchFetch(base+'/v1/analytics/preference',{method:'POST',headers:{origin,authorization:'Bearer '+await token(overrides),'content-type':'application/json'},body:JSON.stringify(body)});
  return {status:res.status,body:await res.json()};
 }
 try{
  assert.equal((await ingest()).status,403);
  assert.equal((await preference({v:1,action:'get'})).status,403);
  const roster=await admin('approval_list');assert.equal(roster.status,200);
  assert.equal((await admin('approve_directory','synthetic@example.invalid',[roster.body.result.revision,oid])).status,200);
  const preflight=await mf.dispatchFetch(base+'/v1/analytics/daily',{method:'OPTIONS',headers:{origin:canonical,'access-control-request-method':'POST','access-control-request-headers':'authorization,content-type'}});
  assert.equal(preflight.status,204);assert.equal(preflight.headers.get('access-control-allow-origin'),canonical);
  assert.equal((await ingest({acct:1})).status,403);
  assert.equal((await ingest({},'http://localhost:8765')).status,403);
  assert.equal((await ingest({},canonical,{...report,email:'synthetic@example.invalid'})).status,400);
  assert.equal((await ingest()).status,403);
  const initial=await preference({v:1,action:'get'});
  assert.equal(initial.body.result.enabled,false);
  assert.equal((await preference({v:1,action:'set',enabled:true,revision:null},{acct:1})).status,403);
  const grant=await preference({v:1,action:'set',enabled:true,revision:null});
  assert.equal(grant.status,200);
  report={...report,consent:grant.body.result.revision};
  const good=await ingest();assert.equal(good.status,200,JSON.stringify(good.body));assert.equal(good.cors,canonical);
  const scope=await admin('analytics_owner_choice_v2','synthetic@example.invalid',oid);
  assert.equal(scope.body.result.retentionDays,30);
  assert.equal((await admin('analytics_confirm_prior_v2','synthetic@example.invalid',[oid,report.consent])).status,200);
  assert.equal((await preference({v:2,action:'get'})).body.result.retentionDays,90);
  assert.deepEqual((await preference({v:1,action:'get'})).body.result,grant.body.result);
  const archiveStatus=await admin('analytics_archive_status');
  assert.equal(archiveStatus.status,200);assert.equal(archiveStatus.body.result.enabled,true);
  assert.equal((await admin('analytics_archive_status',null,null,authority.privateKey)).status,403);
  assert.equal((await admin('analytics_confirm_prior_v3','synthetic@example.invalid',[oid,report.consent])).status,200);
  const archiveGrant=await admin('analytics_archive_status');assert.equal(archiveGrant.body.result.grants.length,1);
  assert.equal(archiveGrant.body.result.availableDays.length,0);
  const dashboard=await admin('analytics_dashboard',null,90);
  assert.equal(dashboard.status,200);
  assert.equal(dashboard.body.result.v,2);
  assert.equal(dashboard.body.result.activeAccounts,1);
  assert.equal(dashboard.body.result.installations,1);
  assert.equal(dashboard.body.result.daily.length,90);
  const analyticsRoster=await admin('analytics_roster');
  assert.equal(analyticsRoster.status,200);
  assert.equal(analyticsRoster.body.result.accounts[0].enabled,true);
  assert.equal(analyticsRoster.body.result.accounts[0].retentionDays,90);
  assert.equal((await admin('analytics_summary',null,90)).body.result.days,90);
  assert.equal((await admin('analytics_accounts',null,30)).body.result.days,30);
  assert.equal((await admin('analytics_devices','synthetic@example.invalid',[oid,90])).body.result.days,90);
  assert.equal((await admin('analytics_summary',null,365)).status,400);
  assert.equal((await ingest()).status,200);
  assert.equal((await admin('analytics_summary',null,null,authority.privateKey)).status,403);
  const summary=await admin('analytics_summary');assert.equal(summary.status,200);
  assert.equal(summary.body.result.installations,1);assert.deepEqual(summary.body.result.counts,report.counts);
  const accounts=await admin('analytics_accounts');
  assert.equal(accounts.status,200);
  assert.equal(accounts.body.result.accounts[0].email,'synthetic@example.invalid');
  const details=await admin('analytics_devices','synthetic@example.invalid',oid);
  assert.equal(details.status,200);
  assert.equal(details.body.result.devices[0].device,'Chrome / Windows');
  assert.equal((await admin('analytics_devices','synthetic@example.invalid',client)).status,403);
  assert.equal((await admin('analytics_accounts',null,null,authority.privateKey)).status,403);
  const withdrawn=await preference({v:1,action:'set',enabled:false,revision:report.consent});
  assert.equal(withdrawn.status,200);
  assert.equal((await admin('analytics_archive_status')).body.result.grants.length,1);
  assert.equal((await ingest()).status,403);
  assert.equal((await admin('analytics_summary')).body.result.installations,1);
  assert.equal((await preference({v:1,action:'set',enabled:true,revision:report.consent})).status,409);
  const current=await admin('analytics_owner_choice','synthetic@example.invalid',oid);
  assert.equal(current.status,200);
  assert.deepEqual(current.body.result,withdrawn.body.result);
  assert.equal((await admin('analytics_confirm_prior','synthetic@example.invalid',[oid,report.consent])).status,409);
  assert.equal((await admin('analytics_confirm_prior','synthetic@example.invalid',[oid,current.body.result.revision],authority.privateKey)).status,403);
  const grantAgain=await admin('analytics_confirm_prior','synthetic@example.invalid',[oid,current.body.result.revision]);
  assert.equal(grantAgain.status,200);
  assert.equal(grantAgain.body.result.recorded,true);
  assert.equal((await ingest()).status,403);
  const renewed=await preference({v:1,action:'get'});
  assert.equal(renewed.body.result.enabled,true);
  report={...report,consent:renewed.body.result.revision};
  assert.equal((await ingest()).status,200);
  const revision=(await admin('approval_list')).body.result.revision;
  const erase=[oid,renewed.body.result.revision];
  assert.equal((await admin('analytics_erase_confirmed','synthetic@example.invalid',erase,authority.privateKey)).status,403);
  assert.equal((await admin('analytics_erase_confirmed','synthetic@example.invalid',erase)).body.result.erased,true);
  assert.equal((await admin('revoke','synthetic@example.invalid',revision)).status,200);
  assert.equal((await ingest()).status,403);
  assert.equal((await admin('analytics_summary')).body.result.installations,0);
  assert.equal((await admin('analytics_accounts')).body.result.accounts.length,0);
  assert.equal((await admin('analytics_devices','synthetic@example.invalid',oid)).status,403);
 }finally{await mf.dispose();}
});
