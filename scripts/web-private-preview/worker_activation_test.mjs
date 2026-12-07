import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import vm from 'node:vm';
const generator=await readFile(new URL('./prepare_private_cache.cjs',import.meta.url),'utf8');
const policy=generator.match(/const policy=\x60([\s\S]*?)\x60;/)?.[1];
assert.ok(policy,'generated worker policy');
const origin='https://skolary-jstudios.pages.dev',version='a'.repeat(64),scope='/private-preview/';
const source={id:'handoff',type:'window',url:origin+scope+'update/?target='+version};
const nonce='a1234567-1234-4567-8123-a123456789ab';
const lock={name:'skolary-private-preview-v1',mode:'exclusive',clientId:'web-lock-client-id'};
const witness={name:'skolary-pwa-handoff:'+nonce,mode:'exclusive',clientId:lock.clientId};
async function request({sender=source,target=version,proof=nonce,locks=[lock,witness],windows=[source],queryFails=false,revoke=false}={}){
 const handlers={};let skips=0,reply,work,queries=0;
 const self={location:{origin},navigator:{locks:{async query(){if(queryFails)throw Error('lock API unavailable');return {held:revoke&&++queries>1?[]:locks}}}},clients:{async matchAll(){return windows}},async skipWaiting(){skips++},addEventListener(type,fn){handlers[type]=fn}};
 vm.runInNewContext(policy,{self,ASSETS:[],CACHE:'cache-'+version,PREFIX:'cache-',BUILD:'77',URL,Map});
 handlers.message({source:sender,data:{type:'SKOLARY_ACTIVATE_QUIESCENT',target,proof},ports:[{postMessage(data){reply=data.accepted}}],waitUntil(p){work=p}});
 await work;
 return {reply,skips};
}
test('exact inert handoff owns workspace and is sole scoped client',async()=>assert.deepEqual(await request(),{reply:true,skips:1}));
test('new handoff also owns portal lease',async()=>assert.deepEqual(await request({locks:[lock,witness,{name:'skolary-private-signature-portal-v1',mode:'exclusive',clientId:lock.clientId}]}),{reply:true,skips:1}));
for(const [name,opts] of [
 ['ordinary app',{sender:{...source,url:origin+scope}}],
 ['wrong target',{target:'b'.repeat(64)}],
 ['wrong URL target',{sender:{...source,url:origin+scope+'update/?target='+'b'.repeat(64)}}],
 ['external origin',{sender:{...source,url:'https://example.com'+scope+'update/?target='+version}}],
 ['missing lock',{locks:[]}],
 ['missing witness',{locks:[lock]}],
 ['mismatched lock owner',{locks:[lock,{...witness,clientId:'other'}]}],
 ['other portal owner',{locks:[lock,witness,{name:'skolary-private-signature-portal-v1',mode:'exclusive',clientId:'other'}]}],
 ['invalid proof',{proof:'invalid'}],
 ['different proof',{proof:'b1234567-1234-4567-8123-a123456789ab'}],
 ['other owner',{locks:[{...lock,clientId:'other'},witness]}],
 ['shared lock',{locks:[{...lock,mode:'shared'}]}],
 ['lock revoked',{revoke:true}],
 ['missing client',{windows:[]}],
 ['other app window',{windows:[source,{id:'other',type:'window',url:origin+scope}]}],
 ['lock API failure',{queryFails:true}]
])test('reject activation: '+name,async()=>assert.deepEqual(await request(opts),{reply:false,skips:0}));
