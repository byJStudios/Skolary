import test from 'node:test';
import assert from 'node:assert/strict';
import {handleOwnerOta,isOwnerOtaPath} from './owner-ota-worker.mjs';
const owner='11111111-1111-4111-8111-111111111111';
const tenant='22222222-2222-4222-8222-222222222222';
const origin='https://owner.example.invalid';
const path='/channels/owner/manifest.json';
const apk='/releases/owner/64/android/arm64/'+'a'.repeat(64)+'.apk';
const token='fixture.payload.signature';
function fixture(overrides={}){
 let reads=0;
 const env={SKOLARY_OWNER_OTA_ENABLED:'true',SKOLARY_OWNER_OTA_OID:owner,SKOLARY_TENANT:tenant,
 SKOLARY_CLIENT_ID:'33333333-3333-4333-8333-333333333333',SKOLARY_ADMISSION_AUDIENCE:'44444444-4444-4444-8444-444444444444',
 OWNER_OTA_BUCKET:{async get(key){reads++;return {size:2,body:'{}'};}},...overrides};
 const verify=async(t,c)=>{assert.equal(t,token);assert.equal(c.requireMember,true);return {tenant,oid:owner,member:true,expires:Date.now()+60000};};
 return {env,verify,reads:()=>reads};
}
const req=(p=path,options={})=>new Request(origin+p,{headers:{authorization:'Bearer '+token},...options});
test('owner catalog and exact Android artifact only after authentication',async()=>{
 const f=fixture();
 for(const p of [path,apk]){
  const r=await handleOwnerOta(req(p),f.env,f.verify);
  assert.equal(r.status,200);assert.equal(await r.text(),'{}');
  assert.match(r.headers.get('cache-control'),/no-store/);
  assert.equal(r.headers.get('location'),null);
 }
 assert.equal(f.reads(),2);
 assert.equal(isOwnerOtaPath(path),true);assert.equal(isOwnerOtaPath('/channels/pilot/manifest.json'),false);
});
test('missing token, other member, guest, expired token, invalid signature never access bucket',async()=>{
 const f=fixture();
 const cases=[
 [req(path,{headers:{}}),f.verify],
 [req(),async()=>({tenant,oid:'55555555-5555-4555-8555-555555555555',member:true,expires:Date.now()+60000})],
 [req(),async()=>({tenant,oid:owner,member:false,expires:Date.now()+60000})],
 [req(),async()=>({tenant,oid:owner,member:true,expires:Date.now()-1})],
 [req(),async()=>{throw new Error('invalid signature');}]
 ];
 for(const [request,verify] of cases)assert.equal((await handleOwnerOta(request,f.env,verify)).status,403);
 assert.equal(f.reads(),0);
});
test('unconfigured or disabled owner service is fail closed',async()=>{
 for(const patch of [{SKOLARY_OWNER_OTA_ENABLED:'false'},{SKOLARY_OWNER_OTA_OID:''},{OWNER_OTA_BUCKET:null}]){
  const f=fixture(patch);assert.equal((await handleOwnerOta(req(),f.env,f.verify)).status,503);assert.equal(f.reads(),0);
 }
});
test('reject noncanonical paths, redirects, query strings, browser and partial requests',async()=>{
 const f=fixture();
 for(const request of [req(path+'?x=1'),req('/releases/owner/64/windows/x64/'+'a'.repeat(64)+'.exe'),
 req('/releases/owner/064/android/arm64/'+'a'.repeat(64)+'.apk'),req(path,{method:'POST'}),
 req(path,{headers:{authorization:'Bearer '+token,range:'bytes=0-1'}}),
 req(path,{headers:{authorization:'Bearer '+token,origin:'https://example.invalid'}})]){
  assert.equal((await handleOwnerOta(request,f.env,f.verify)).status,403);
 }
 assert.equal(f.reads(),0);
});
test('missing and oversized objects are not served',async()=>{
 for(const [object,status] of [[null,404],[{size:131073,body:'{}'},503]]){
 const f=fixture({OWNER_OTA_BUCKET:{async get(){return object;}}});
 assert.equal((await handleOwnerOta(req(),f.env,f.verify)).status,status);
 }
});
