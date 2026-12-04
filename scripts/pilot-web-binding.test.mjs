import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createBindingSession,bindingSessionId,validBindingId} from './pilot-web-binding.mjs';
const tenant='44444444-4444-4444-8444-444444444444',oid='12345678-1234-4123-8123-123456789abc';
const base=1800000000000;
function fixture(){
 let time=base,row=null;
 const store={atomic:f=>f(),read:()=>row,write:v=>{row=structuredClone(v);},delete:()=>{row=null;}};
 const principal={tenant,oid,expires:base+3600000};
 return {principal,session:createBindingSession(store,()=>time),record:()=>row,time:t=>{time=t;}};
}
test('initial binding is one-time, private, principal-bound and purges transient credentials',async()=>{
 const f=fixture(),s=f.session,p=f.principal;
 assert.equal(s.create(p),base+300000);assert.equal(s.create(p),null);
 assert.deepEqual(s.take(p),{status:'pending'});
 const start=await s.start();assert.equal(await s.start(),null);
 assert.ok([start.state,start.browserSecret,start.challenge,start.nonce,bindingSessionId()].every(validBindingId));
 assert.equal(await s.consume(bindingSessionId(),start.browserSecret),null);
 assert.equal(await s.consume(start.state,bindingSessionId()),null);
 const exchange=await s.consume(start.state,start.browserSecret);
 assert.equal(exchange.oid,oid);assert.equal(exchange.nonce,start.nonce);
 assert.equal(Buffer.from(await crypto.subtle.digest('SHA-256',Buffer.from(exchange.verifier))).toString('base64url'),start.challenge);
 assert.equal(await s.consume(start.state,start.browserSecret),null);
 assert.equal(f.record().verifier,undefined);
 assert.equal(s.complete(exchange.exchangeId,{tenant,oid,login:'student@school.invalid'}),true);
 assert.equal(f.record().exchangeId,undefined);
 assert.deepEqual(s.take({...p,oid:'aaaaaaaa-1234-4123-8123-123456789abc'}),{status:'invalid'});
 assert.deepEqual(s.take(p),{status:'ready',login:'student@school.invalid'});
 assert.deepEqual(s.take(p),{status:'invalid'});assert.equal(f.record().login,undefined);
});
test('wrong verified browser identity and invalid login fail closed',async()=>{
 for(const bad of [{tenant,oid:'aaaaaaaa-1234-4123-8123-123456789abc',login:'student@school.invalid'},{tenant,oid,login:'invalid'},{tenant:'aaaaaaaa-1234-4123-8123-123456789abc',oid,login:'student@school.invalid'}]){
  const f=fixture(),s=f.session;s.create(f.principal);const a=await s.start();const e=await s.consume(a.state,a.browserSecret);
  assert.equal(s.complete(bindingSessionId(),bad),false);
  assert.equal(s.complete(e.exchangeId,bad),false);assert.deepEqual(s.take(f.principal),{status:'failed'});
  assert.equal(f.record().login,undefined);
 }
});
test('expired principal and transaction are not reusable; cleanup removes data',async()=>{
 const f=fixture(),s=f.session;assert.equal(s.create({...f.principal,expires:base}),null);
 s.create(f.principal);const a=await s.start();
 f.time(base+300001);
 assert.equal(await s.consume(a.state,a.browserSecret),null);
 assert.deepEqual(s.take(f.principal),{status:'invalid'});s.cleanup();assert.equal(f.record(),null);
});
test('competing callbacks and polls have exactly one winner',async()=>{
 const f=fixture(),s=f.session;s.create(f.principal);
 const starts=await Promise.all([s.start(),s.start()]);assert.equal(starts.filter(Boolean).length,1);
 const a=starts.find(Boolean),xs=await Promise.all([s.consume(a.state,a.browserSecret),s.consume(a.state,a.browserSecret)]);
 assert.equal(xs.filter(Boolean).length,1);
 assert.equal(s.complete(xs.find(Boolean).exchangeId,{tenant,oid,login:'student@school.invalid'}),true);
 assert.deepEqual([s.take(f.principal).status,s.take(f.principal).status],['ready','invalid']);
});

test('independent binding stores permit concurrent sessions without crossing account state',async()=>{
 const a=fixture(),b=fixture(),pa=a.principal,pb={...b.principal,oid:'aaaaaaaa-1234-4123-8123-123456789abc'};
 assert.equal(a.session.create(pa),base+300000);
 assert.equal(b.session.create(pb),base+300000);
 const [sa,sb]=await Promise.all([a.session.start(),b.session.start()]);
 assert.ok(sa&&sb);
 assert.equal(await a.session.consume(sb.state,sb.browserSecret),null);
 assert.equal(await b.session.consume(sa.state,sa.browserSecret),null);
 const [ea,eb]=await Promise.all([a.session.consume(sa.state,sa.browserSecret),b.session.consume(sb.state,sb.browserSecret)]);
 assert.equal(ea.oid,pa.oid);assert.equal(eb.oid,pb.oid);
 assert.equal(a.session.complete(eb.exchangeId,{tenant,oid:pb.oid,login:'other@school.invalid'}),false);
 assert.equal(b.session.complete(ea.exchangeId,{tenant,oid:pa.oid,login:'first@school.invalid'}),false);
 assert.equal(a.session.complete(ea.exchangeId,{tenant,oid:pa.oid,login:'first@school.invalid'}),true);
 assert.equal(b.session.complete(eb.exchangeId,{tenant,oid:pb.oid,login:'other@school.invalid'}),true);
 assert.deepEqual(a.session.take(pb),{status:'invalid'});
 assert.deepEqual(b.session.take(pa),{status:'invalid'});
 assert.deepEqual(a.session.take(pa),{status:'ready',login:'first@school.invalid'});
 assert.deepEqual(b.session.take(pb),{status:'ready',login:'other@school.invalid'});
 assert.deepEqual(a.session.take(pa),{status:'invalid'});
 assert.deepEqual(b.session.take(pb),{status:'invalid'});
});
test('expiration and cleanup of one store leave another binding intact',async()=>{
 const a=fixture(),b=fixture(),p=a.principal;
 a.session.create(p);b.session.create(p);
 const [sa,sb]=await Promise.all([a.session.start(),b.session.start()]);
 a.time(base+300001);a.session.cleanup();
 assert.equal(a.record(),null);
 assert.equal(await a.session.consume(sa.state,sa.browserSecret),null);
 const eb=await b.session.consume(sb.state,sb.browserSecret);
 assert.ok(eb);
 assert.equal(b.session.complete(eb.exchangeId,{tenant,oid,login:'student@school.invalid'}),true);
 assert.deepEqual(b.session.take(p),{status:'ready',login:'student@school.invalid'});
});
