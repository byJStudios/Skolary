import {test} from 'node:test';
import assert from 'node:assert/strict';
import {claimVerifiedWebAccount,validWebBinding,webBindingOrigin} from './pilot-web-admission.mjs';
import {bindingSessionId,createBindingSession} from './pilot-web-binding.mjs';
const now=1800000000000;
const principal={tenant:'44444444-4444-4444-8444-444444444444',oid:'12345678-1234-4123-8123-123456789abc',expires:now+3600000};
const login='student@school.invalid';
function fixture({bound=false,approved=true}={}){
 let time=now,row=null,beginCalls=0,takeCalls=0,grants=0;
 const id=bindingSessionId();
 const session=createBindingSession({atomic:f=>f(),read:()=>row,write:v=>{row=structuredClone(v);},delete:()=>{row=null;}},()=>time);
 const registry={async admitAccount(p,provided=null){
  assert.deepEqual(p,principal);
  if(!bound&&provided===null)throw Error('admission_binding_required');
  if(!approved||(!bound&&provided!==login))throw Error('admission_denied');
  bound=true;grants++;return {grant:'fixture-grant'};
 }};
 const broker={
  async begin(p){beginCalls++;const until=session.create(p);return until?{session:id,url:webBindingOrigin+'/bind/'+id,until}:null;},
  async take(p,key){takeCalls++;return key===id?session.take(p):{status:'invalid'};}
 };
 return {id,session,registry,broker,run:(s=null)=>claimVerifiedWebAccount(principal,{registry,broker,session:s,clock:()=>time}),time:t=>{time=t;},revoke:()=>{approved=false;},counts:()=>({beginCalls,takeCalls,grants})};
}
test('already bound account renews directly; browser service never called',async()=>{
 const f=fixture({bound:true});
 assert.deepEqual(await f.run(),{status:200,body:{result:{grant:'fixture-grant'}}});
 assert.deepEqual(f.counts(),{beginCalls:0,takeCalls:0,grants:1});
});
test('unbound account receives challenge, waits, then gets grant after verified callback',async()=>{
 const f=fixture(),first=await f.run();
 assert.equal(first.status,202);assert.equal(first.body.result.binding.session,f.id);
 assert.deepEqual(await f.run(f.id),{status:202,body:{result:{pending:true}}});
 const s=await f.session.start(),e=await f.session.consume(s.state,s.browserSecret);
 assert.equal(f.session.complete(e.exchangeId,{tenant:principal.tenant,oid:principal.oid,login}),true);
 const final=await f.run(f.id);
 assert.deepEqual(final,{status:200,body:{result:{grant:'fixture-grant'}}});
 assert.ok(!JSON.stringify(final).includes(login));
 assert.deepEqual(f.counts(),{beginCalls:1,takeCalls:2,grants:1});
 assert.equal((await f.run()).status,200);
 assert.equal(f.counts().beginCalls,1);
});
test('approval revocation during browser round trip fails without issuing grant',async()=>{
 const f=fixture();await f.run();const s=await f.session.start(),e=await f.session.consume(s.state,s.browserSecret);
 f.session.complete(e.exchangeId,{tenant:principal.tenant,oid:principal.oid,login});f.revoke();
 await assert.rejects(f.run(f.id),/admission_denied/);
 assert.equal(f.counts().grants,0);
});
test('expired, wrong or failed session never returns a grant',async()=>{
 const f=fixture();await f.run();
 assert.equal((await f.run(bindingSessionId())).status,403);
 f.time(now+300001);
 assert.equal((await f.run(f.id)).status,403);
 assert.equal(f.counts().grants,0);
});
test('binding URL and expiry are fixed and strictly bounded',()=>{
 const id=bindingSessionId(),good={session:id,url:webBindingOrigin+'/bind/'+id,until:now+300000};
 assert.equal(validWebBinding(good,now,principal.expires),true);
 for(const bad of [{...good,url:'https://example.invalid/bind/'+id},{...good,url:good.url+'?x=1'},{...good,until:now+300001},{...good,until:now},{...good,session:'bad'}])assert.equal(validWebBinding(bad,now,principal.expires),false);
 assert.equal(validWebBinding(good,now,now+1000),false);
});
test('missing broker and invalid principal cannot start Web binding',async()=>{
 const f=fixture();
 assert.equal((await claimVerifiedWebAccount(principal,{registry:f.registry,broker:null,clock:()=>now})).status,503);
 assert.equal((await claimVerifiedWebAccount({...principal,expires:now},{registry:f.registry,broker:f.broker,clock:()=>now})).status,403);
 assert.equal((await claimVerifiedWebAccount(principal,{registry:f.registry,broker:f.broker,session:'invalid',clock:()=>now})).status,403);
 assert.deepEqual(f.counts(),{beginCalls:0,takeCalls:0,grants:0});
});
