import { DatabaseSync } from 'node:sqlite';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createRegistry, handleRequest, publicFailure, DOMAIN } from './pilot-authority-worker-core.mjs';

const encode = bytes => Buffer.from(bytes).toString('base64url');
const tenant = 'synthetic-tenant';
const now = 1800000000000;
async function fixture(fixtureTenant=tenant) {
  const owner = await crypto.subtle.generateKey('Ed25519', true, ['sign','verify']);
  const authority = await crypto.subtle.generateKey('Ed25519', true, ['sign','verify']);
  const env = {
    SKOLARY_TENANT: fixtureTenant,
    SKOLARY_OWNER_PUBLIC_KEY: encode(await crypto.subtle.exportKey('raw', owner.publicKey)),
    SKOLARY_AUTHORITY_PUBLIC_KEY: encode(await crypto.subtle.exportKey('raw', authority.publicKey)),
    SKOLARY_AUTHORITY_PRIVATE_KEY_PKCS8: encode(await crypto.subtle.exportKey('pkcs8', authority.privateKey)),
  };
  const db = new DatabaseSync(':memory:');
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
  const registry = await createRegistry(storage, env, () => now);
  async function command(op, email = null, days = null, options = {}) {
    const raw = Buffer.from(JSON.stringify([1, DOMAIN, options.tenant ?? fixtureTenant, op,
      options.id ?? encode(crypto.getRandomValues(new Uint8Array(16))),
      options.time ?? now, email, days]));
    return {payload: encode(raw), signature: encode(await crypto.subtle.sign('Ed25519',
      options.key ?? owner.privateKey, raw))};
  }
  return { db, storage, env, owner, authority, registry, command };
}

test('actual worker core atomically fills final seat, deduplicates and renews at capacity', async () => {
  const f = await fixture();
  try {
    for(let i=0;i<99;i++) await f.registry.execute(await f.command('issue','user'+i+'@example.invalid',30));
    const commands = await Promise.all(['last','overflow'].map(x=>f.command('issue',x+'@example.invalid',30)));
    const race = await Promise.allSettled(commands.map(x=>f.registry.execute(x)));
    assert.equal(race.filter(x=>x.status==='fulfilled').length,1);
    assert.equal(race.filter(x=>x.status==='rejected' && x.reason.message==='capacity_reached').length,1);
    const list = await f.registry.execute(await f.command('list'));
    assert.equal(list.count,100);
    const first = list.users.find(x=>x.email==='user0@example.invalid');
    const renewed = await f.registry.execute(await f.command('issue',first.email,90));
    assert.ok(renewed.expires>first.expires);
    const shorter = await f.registry.execute(await f.command('issue',first.email,1));
    assert.equal(shorter.license,renewed.license);
    const [payload,signature] = renewed.license.split('.');
    assert.ok(await crypto.subtle.verify('Ed25519',f.authority.publicKey,Buffer.from(signature,'base64url'),Buffer.from(payload,'base64url')));
    assert.equal(JSON.parse(Buffer.from(payload,'base64url')).v,2);
    assert.equal((await f.registry.execute(await f.command('list'))).count,100);
  } finally {f.db.close();}
});

test('wrong signer, wrong tenant, stale command, idempotency and conflicting replay', async () => {
  const f=await fixture();
  try {
    for(const options of [{key:f.authority.privateKey},{tenant:'wrong'},{time:now-301000}])
      await assert.rejects(f.registry.execute(await f.command('issue','one@example.invalid',30,options)));
    const id=encode(crypto.getRandomValues(new Uint8Array(16)));
    const original=await f.command('issue','one@example.invalid',30,{id});
    const result=await f.registry.execute(original);
    assert.deepEqual(await f.registry.execute(original),result);
    await assert.rejects(f.registry.execute(await f.command('issue','two@example.invalid',30,{id})),/request_id_conflict/);
    const reopened=await createRegistry(f.storage,f.env,()=>now);
    assert.equal((await reopened.execute(await f.command('list'))).count,1);
    await assert.rejects(createRegistry(f.storage,{...f.env,SKOLARY_TENANT:'wrong'},()=>now),/registry_configuration_mismatch/);
  } finally {f.db.close();}
});

test('receipt failure rolls back seat allocation', async () => {
  const f=await fixture();
  try {
    f.db.exec("CREATE TRIGGER reject_receipt BEFORE INSERT ON requests BEGIN SELECT RAISE(ABORT, 'fixture failure'); END");
    await assert.rejects(f.registry.execute(await f.command('issue','one@example.invalid',30)));
    assert.equal((await f.registry.execute(await f.command('list'))).count,0);
    f.db.exec('DROP TRIGGER reject_receipt');
    await f.registry.execute(await f.command('issue','one@example.invalid',30));
    assert.equal((await f.registry.execute(await f.command('list'))).count,1);
  } finally {f.db.close();}
});

test('HTTP boundary rejects non-native, malformed and oversized requests; no cache or diagnostics', async () => {
  const f=await fixture();
  try {
    const url='https://authority.example.invalid/v1/admin/execute';
    const send=(request)=>handleRequest(request,async envelope=>{
      try{return {status:200,body:{result:await f.registry.execute(envelope)}};}
      catch(error){return publicFailure(error);}
    });
    const envelope=JSON.stringify(await f.command('list'));
    const req=(body=envelope,headers={},path=url)=>new Request(path,{method:'POST',headers:{'content-type':'application/json',...headers},body});
    assert.equal((await send(new Request(url))).status,404);
    assert.equal((await send(req(envelope,{origin:'https://example.invalid'}))).status,403);
    assert.equal((await send(req(envelope,{},url+'?x=1'))).status,404);
    assert.equal((await send(req(envelope,{'content-type':'text/plain'}))).status,415);
    assert.equal((await send(req('x'.repeat(4097)))).status,413);
    assert.equal((await send(req('{'))).status,400);
    const good=await send(req());
    assert.equal(good.status,200);
    assert.equal(good.headers.get('cache-control'),'no-store');
    assert.equal((await good.json()).result.count,0);
    const bad=await handleRequest(req(),()=>{throw new Error('fixture confidential diagnostics');});
    assert.equal(bad.status,503);
    assert.deepEqual(await bad.json(),{error:'authority_unavailable'});
  } finally {f.db.close();}
});

test('legacy bootstrap verifies the old signature, preserves expiry, and reserves one seat', async () => {
  const f=await fixture();
  try {
    const registry=await createRegistry(f.storage,{...f.env,SKOLARY_REQUIRE_LEGACY_BOOTSTRAP:'true'},()=>now);
    const email='legacy@example.invalid';
    const expiry=now+123456789;
    const raw=Buffer.from(JSON.stringify({v:1,id:encode(new Uint8Array(16).fill(3)),tenant,email,issued:now-86400000,expires:expiry}));
    const code=encode(raw)+'.'+encode(await crypto.subtle.sign('Ed25519',f.owner.privateKey,raw));
    await assert.rejects(registry.execute(await f.command('issue','new@example.invalid',30)),/legacy_bootstrap_required/);
    await assert.rejects(registry.execute(await f.command('migrate','wrong@example.invalid',code)),/legacy_invitation_invalid/);
    const bad=encode(raw)+'.'+encode(await crypto.subtle.sign('Ed25519',f.authority.privateKey,raw));
    await assert.rejects(registry.execute(await f.command('migrate',email,bad)),/legacy_invitation_invalid/);
    assert.equal((await registry.execute(await f.command('list'))).count,0);
    const result=await registry.execute(await f.command('migrate',email,code));
    assert.equal(result.expires,expiry);
    assert.equal(JSON.parse(Buffer.from(result.license.split('.')[0],'base64url')).v,2);
    assert.deepEqual({...await registry.execute(await f.command('migrate',email,code))},result);
    assert.equal((await registry.execute(await f.command('list'))).count,1);
    const renewed=await registry.execute(await f.command('issue',email,30));
    assert.ok(renewed.expires>expiry);
    assert.deepEqual({...await registry.execute(await f.command('migrate',email,code))},renewed);
    await registry.execute(await f.command('issue','new@example.invalid',30));
    assert.equal((await registry.execute(await f.command('list'))).count,2);
  } finally {f.db.close();}
});

test('old idempotency receipts are pruned on the next authorized write', async () => {
  const f=await fixture();
  try {
    await f.registry.execute(await f.command('issue','first@example.invalid',30));
    f.db.exec('UPDATE requests SET created=0');
    await f.registry.execute(await f.command('issue','second@example.invalid',30));
    assert.equal(f.db.prepare('SELECT count(*) AS n FROM requests').get().n,1);
    assert.equal((await f.registry.execute(await f.command('list'))).count,2);
  } finally {f.db.close();}
});

test('planned rotation preserves old records and rejects stale writer or missing history', async () => {
  const f=await fixture();
  try {
    const first=await f.registry.execute(await f.command('issue','legacy@example.invalid',30));
    const successor=await crypto.subtle.generateKey('Ed25519',true,['sign','verify']);
    const nextPin=encode(await crypto.subtle.exportKey('raw',successor.publicKey));
    const nextEnv={...f.env,SKOLARY_AUTHORITY_PUBLIC_KEY:nextPin,
      SKOLARY_AUTHORITY_PRIVATE_KEY_PKCS8:encode(await crypto.subtle.exportKey('pkcs8',successor.privateKey))};
    await assert.rejects(createRegistry(f.storage,nextEnv,()=>now),/registry_configuration_mismatch/);
    await assert.rejects(createRegistry(f.storage,{...nextEnv,SKOLARY_AUTHORITY_PREVIOUS_PUBLIC_KEYS:JSON.stringify([nextPin])},()=>now),/authority_configuration_invalid/);
    await assert.rejects(createRegistry(f.storage,{...nextEnv,SKOLARY_AUTHORITY_PREVIOUS_PUBLIC_KEYS:JSON.stringify([f.env.SKOLARY_OWNER_PUBLIC_KEY])},()=>now),/authority_configuration_invalid/);
    assert.equal((await f.registry.execute(await f.command('list'))).count,1);
    const history=JSON.stringify([f.env.SKOLARY_AUTHORITY_PUBLIC_KEY]);
    const next=await createRegistry(f.storage,{...nextEnv,SKOLARY_AUTHORITY_PREVIOUS_PUBLIC_KEYS:history},()=>now);
    assert.equal((await next.execute(await f.command('list'))).users[0].license,first.license);
    await assert.rejects(f.registry.execute(await f.command('list')),/registry_configuration_mismatch/);
    await assert.rejects(f.registry.execute(await f.command('issue','stale@example.invalid',30)),/registry_configuration_mismatch/);
    await assert.rejects(createRegistry(f.storage,f.env,()=>now),/registry_configuration_mismatch/);
    await assert.rejects(createRegistry(f.storage,{...nextEnv,SKOLARY_AUTHORITY_PREVIOUS_PUBLIC_KEYS:'[]'},()=>now),/registry_configuration_mismatch/);
    const second=await next.execute(await f.command('issue','new@example.invalid',30));
    const [raw,sig]=second.license.split('.');
    assert.ok(await crypto.subtle.verify('Ed25519',successor.publicKey,Buffer.from(sig,'base64url'),Buffer.from(raw,'base64url')));
    assert.equal((await next.execute(await f.command('issue',first.email,1))).license,first.license);
    const renewed=await next.execute(await f.command('issue',first.email,90));
    assert.ok(renewed.expires>first.expires);
    assert.equal((await next.execute(await f.command('list'))).count,2);
  } finally {f.db.close();}
});

test('additive schema migration retains a previous-format registry', async () => {
  const f=await fixture();
  try {
    const first=await f.registry.execute(await f.command('issue','legacy@example.invalid',30));
    f.db.exec('ALTER TABLE configuration DROP COLUMN previous_pins');
    const reopened=await createRegistry(f.storage,f.env,()=>now);
    const list=await reopened.execute(await f.command('list'));
    assert.equal(list.count,1);
    assert.equal(list.users[0].license,first.license);
  } finally {f.db.close();}
});

test('receipt alarm is armed before commit and pruning never removes recipients', async () => {
  const f=await fixture();
  try {
    let time=now, denySchedule=true;
    const scheduled=[];
    const registry=await createRegistry(f.storage,f.env,()=>time,async deadline=>{
      if(denySchedule)throw new Error('fixture scheduler failure');
      scheduled.push(deadline);
    });
    await assert.rejects(registry.execute(await f.command('issue','first@example.invalid',30)),/fixture scheduler failure/);
    assert.equal((await registry.execute(await f.command('list'))).count,0);
    denySchedule=false;
    await registry.execute(await f.command('issue','first@example.invalid',30));
    assert.deepEqual(scheduled,[now+600000]);
    time=now+120000;
    await registry.execute(await f.command('issue','second@example.invalid',30,{time}));
    assert.equal(registry.nextReceiptDeadline(),now+600000);
    time=now+600000;
    assert.equal(await registry.pruneReceipts(),now+720000);
    assert.equal(f.db.prepare('SELECT count(*) AS n FROM requests').get().n,1);
    time=now+720000;
    assert.equal(await registry.pruneReceipts(),null);
    assert.equal(await registry.pruneReceipts(),null);
    assert.equal(f.db.prepare('SELECT count(*) AS n FROM requests').get().n,0);
    assert.equal((await registry.execute(await f.command('list',null,null,{time}))).count,2);
  } finally {f.db.close();}
});

test('signed snapshot binds request and exact complete seat allocation without writes', async () => {
  const f=await fixture();
  try {
    for(let i=0;i<100;i++) await f.registry.execute(await f.command('issue','user'+i+'@example.invalid',30));
    const receipts=f.db.prepare('SELECT count(*) AS n FROM requests').get().n;
    const command=await f.command('snapshot');
    const snapshot=await f.registry.execute(command);
    const raw=Buffer.from(snapshot.payload,'base64url');
    const signature=Buffer.from(snapshot.signature,'base64url');
    assert.ok(await crypto.subtle.verify('Ed25519',f.authority.publicKey,signature,raw));
    const data=JSON.parse(raw);
    assert.equal(data.domain,'skolary-pilot-registry-backup-v1');
    assert.equal(data.tenant,tenant);
    assert.equal(data.signer,f.env.SKOLARY_AUTHORITY_PUBLIC_KEY);
    assert.equal(data.request,JSON.parse(Buffer.from(command.payload,'base64url'))[4]);
    assert.deepEqual(data.records.map(r=>r.seat),Array.from({length:100},(_,i)=>i+1));
    assert.equal(data.records.length,100);
    assert.equal(f.db.prepare('SELECT count(*) AS n FROM requests').get().n,receipts);
    await assert.rejects(f.registry.execute(await f.command('snapshot',null,null,{key:f.authority.privateKey})),/unauthorized/);
    await assert.rejects(f.registry.execute(await f.command('snapshot','unexpected@example.invalid',null)),/invalid_command/);
  } finally {f.db.close();}
});

test('erasure removes identifying fields and receipts without releasing capacity or allowing stale writes', async () => {
  const f=await fixture();
  try {
    let time=now;
    const registry=await createRegistry(f.storage,f.env,()=>time);
    const email='erase@example.invalid';
    const initial=await f.command('issue',email,30);
    const old=await registry.execute(initial);
    const digest=async code=>encode(await crypto.subtle.digest('SHA-256',Buffer.from(code)));
    const wrong=await f.command('erase',email,await digest('wrong'));
    await assert.rejects(registry.execute(wrong),/erasure_record_changed/);
    const signed=await f.command('erase',email,await digest(old.license));
    await assert.rejects(registry.execute(await f.command('erase',email,await digest(old.license),{key:f.authority.privateKey})),/unauthorized/);
    // Concurrent renewal invalidates the displayed confirmation.
    const renewal=await registry.execute(await f.command('issue',email,90));
    await assert.rejects(registry.execute(signed),/erasure_record_changed/);
    const other=await registry.execute(await f.command('issue','keep@example.invalid',30));
    const future=await f.command('issue',email,30,{time:now+300000});
    const erase=await f.command('erase',email,await digest(renewal.license));
    assert.deepEqual(await registry.execute(erase),{erased:true});
    assert.deepEqual(await registry.execute(erase),{erased:false});
    const list=await registry.execute(await f.command('list'));
    assert.equal(list.count,2);
    assert.equal(list.erased,1);
    assert.deepEqual(list.users,[other]);
    assert.deepEqual({...f.db.prepare('SELECT * FROM recipients WHERE seat=1').get()},{seat:1,email:'!erased:1',issued:0,expires:1,license:''});
    assert.equal(f.db.prepare('SELECT count(*) AS n FROM requests').get().n,0);
    const backup=await registry.execute(await f.command('snapshot'));
    const snapshot=JSON.parse(Buffer.from(backup.payload,'base64url'));
    assert.equal(snapshot.v,2);
    assert.deepEqual(snapshot.records[0],{seat:1,erased:true});
    assert.ok(!JSON.stringify(snapshot).includes(email));
    await assert.rejects(registry.execute(initial),/erasure_write_cooldown/);
    time=now+300001;
    await assert.rejects(registry.execute(future),/erasure_write_cooldown/);
    const reopened=await createRegistry(f.storage,f.env,()=>time);
    for(let i=0;i<98;i++) await reopened.execute(await f.command('issue','new'+i+'@example.invalid',30,{time}));
    const full=await reopened.execute(await f.command('list',null,null,{time}));
    assert.equal(full.count,100);
    assert.equal(full.users.length,99);
    await assert.rejects(reopened.execute(await f.command('issue',email,30,{time})),/capacity_reached/);
    assert.equal((await reopened.execute(await f.command('issue','keep@example.invalid',90,{time}))).email,other.email);
  } finally {f.db.close();}
});

test('erasure rolls back all changes when a storage transaction fails', async () => {
  const f=await fixture();
  try {
    const email='rollback@example.invalid';
    const issued=await f.registry.execute(await f.command('issue',email,30));
    const digest=encode(await crypto.subtle.digest('SHA-256',Buffer.from(issued.license)));
    f.db.exec("CREATE TRIGGER reject_cleanup BEFORE DELETE ON requests BEGIN SELECT RAISE(ABORT, 'fixture failure'); END");
    await assert.rejects(f.registry.execute(await f.command('erase',email,digest)));
    assert.equal((await f.registry.execute(await f.command('list'))).users[0].license,issued.license);
    assert.equal(f.db.prepare('SELECT count(*) AS n FROM requests').get().n,1);
  } finally {f.db.close();}
});

test('account admission binds one existing seat, survives rename, and removes binding on erase',async()=>{
 const f=await fixture();
 const oid='11111111-1111-4111-8111-111111111111',other='22222222-2222-4222-8222-222222222222';
 const principal={tenant,oid,expires:now+600000};
 try {
  await assert.rejects(f.registry.admitAccount(principal,'one@example.invalid'),/admission_denied/);
  const rec=await f.registry.execute(await f.command('issue','one@example.invalid',30));
  const result=await f.registry.admitAccount(principal,'one@example.invalid');
  const [raw,sig]=result.grant.split('.');
  assert.ok(await crypto.subtle.verify('Ed25519',f.authority.publicKey,Buffer.from(sig,'base64url'),Buffer.from(raw,'base64url')));
  const grant=JSON.parse(Buffer.from(raw,'base64url'));
  assert.equal(grant.v,3);assert.equal(grant.oid,oid);assert.equal(grant.expires,now+86400000);
  assert.equal((await f.registry.execute(await f.command('list'))).count,1);
  await f.registry.admitAccount(principal,'renamed@example.invalid');
  await assert.rejects(f.registry.admitAccount({...principal,oid:other},'one@example.invalid'),/admission_denied/);
  const snapshot=await f.registry.execute(await f.command('snapshot'));
  const decoded=JSON.parse(Buffer.from(snapshot.payload,'base64url'));
  assert.equal(decoded.v,3);assert.equal(decoded.records[0].oid,oid);
  assert.equal(decoded.records[0].expires,rec.expires);
  const digest=encode(await crypto.subtle.digest('SHA-256',Buffer.from(rec.license)));
  await f.registry.execute(await f.command('erase',rec.email,digest));
  assert.equal(f.db.prepare('SELECT count(*) AS n FROM account_bindings').get().n,0);
  await assert.rejects(f.registry.admitAccount(principal,'renamed@example.invalid'),/admission_denied/);
  assert.equal((await f.registry.execute(await f.command('list'))).count,1);
 }finally{f.db.close();}
});
test('concurrent first claims cannot bind one address to two objects',async()=>{
 const f=await fixture();
 try{
  await f.registry.execute(await f.command('issue','race@example.invalid',30));
  const results=await Promise.allSettled(['11111111-1111-4111-8111-111111111111','22222222-2222-4222-8222-222222222222'].map(oid=>f.registry.admitAccount({tenant,oid,expires:now+600000},'race@example.invalid')));
  assert.equal(results.filter(r=>r.status==='fulfilled').length,1);
  assert.equal(f.db.prepare('SELECT count(*) AS n FROM account_bindings').get().n,1);
  assert.equal((await f.registry.execute(await f.command('list'))).count,1);
 }finally{f.db.close();}
});

test('permanent approvals migrate only active records once and outlive old licenses', async()=>{
  const f=await fixture();
  try {
    const active=await f.registry.execute(await f.command('issue','active@example.invalid',30));
    await f.registry.execute(await f.command('issue','expired@example.invalid',1));
    const erased=await f.registry.execute(await f.command('issue','erased@example.invalid',30));
    const digest=encode(await crypto.subtle.digest('SHA-256',Buffer.from(erased.license)));
    await f.registry.execute(await f.command('erase',erased.email,digest));
    await assert.rejects(f.registry.execute(await f.command('approval_list')), /admission_unavailable/);
    let time=now+2*86400000;
    const env={...f.env,SKOLARY_ADMISSION_ENABLED:'true'};
    let r=await createRegistry(f.storage,env,()=>time);
    const command=(op,email=null,arg=null)=>f.command(op,email,arg,{time});
    let state=await r.execute(await command('approval_list'));
    assert.equal(state.count,2);
    assert.deepEqual(state.users.map(x=>[x.email,x.approved]),[['active@example.invalid',true],['expired@example.invalid',false]]);
    const principal=()=>({tenant,oid:'12345678-1234-1234-1234-123456789abc',expires:time+3600000});
    await assert.rejects(r.admitAccount(principal()),/admission_binding_required/);
    await assert.rejects(r.admitAccount(principal(),'expired@example.invalid'),/admission_denied/);
    await r.admitAccount(principal(),active.email);
    time=now+31*86400000;
    assert.ok(await r.admitAccount(principal()));
    await r.execute(await command('issue','late@example.invalid',30));
    r=await createRegistry(f.storage,env,()=>time);
    state=await r.execute(await command('approval_list'));
    assert.equal(state.users.find(x=>x.email==='late@example.invalid').approved,false);
    const snap=await r.execute(await command('approval_snapshot'));
    const payload=JSON.parse(Buffer.from(snap.payload,'base64url'));
    assert.equal(payload.v,4);
    assert.equal(payload.records[0].approved,true);
    assert.equal(payload.records[1].approved,false);
    assert.equal(payload.records[2].erased,true);
    const legacy=await r.execute(await command('snapshot'));
    assert.notEqual(JSON.parse(Buffer.from(legacy.payload,'base64url')).v,4);
  }finally{f.db.close();}
});

test('permanent approval revocation frees capacity and prevents stale replay',async()=>{
  const f=await fixture();
  try {
    const r=await createRegistry(f.storage,{...f.env,SKOLARY_ADMISSION_ENABLED:'true'},()=>now);
    const email='one@example.invalid';
    const list=()=>f.command('approval_list').then(c=>r.execute(c));
    const first=await f.command('approve',email,(await list()).revision);
    assert.equal((await r.execute(first)).approved,true);
    assert.equal((await r.execute(first)).approved,true);
    const principal={tenant,oid:'12345678-1234-1234-1234-123456789abc',expires:now+3600000};
    await r.admitAccount(principal,email);
    const revoke=await f.command('revoke',email,(await list()).revision);
    assert.equal((await r.execute(revoke)).revoked,true);
    assert.equal((await list()).count,0);
    await assert.rejects(r.admitAccount(principal,email),/admission_denied/);
    await assert.rejects(r.execute(first),/registry_changed/);
    const again=await f.command('approve',email,(await list()).revision);
    await r.execute(again);
    assert.equal((await list()).count,1);
    assert.equal(f.db.prepare('SELECT count(*) AS n FROM recipients').get().n,1);
    await assert.rejects(r.execute(revoke),/registry_changed/);
    await assert.rejects(r.admitAccount(principal),/admission_binding_required/);
    await r.admitAccount({...principal,oid:'aaaaaaaa-1234-1234-1234-123456789abc'},email);
    await assert.rejects(r.admitAccount(principal,email),/admission_denied/);
  }finally{f.db.close();}
});
test('directory approvals bind only an explicitly owner-approved object ID',async()=>{
 const f=await fixture();
 const oid='12345678-1234-4234-8234-123456789abc',other='22345678-1234-4234-8234-123456789abc';
 const email='one@example.invalid';
 const env={...f.env,SKOLARY_ADMISSION_ENABLED:'true',SKOLARY_ADMISSION_DIRECTORY_ENABLED:'true'};
 try{
  const r=await createRegistry(f.storage,env,()=>now);
  const principal=(id=oid)=>({tenant,oid:id,expires:now+3600000,member:true});
  const list=()=>f.command('approval_list').then(c=>r.execute(c));
  const cmd=async(mail,id,revision)=>
    f.command('approve_directory',mail,[revision,id]);
  await assert.rejects(r.admitAccount(principal()),/admission_denied/);
  await assert.rejects(r.admitAccount(principal(),email),/admission_denied/);
  await assert.rejects(r.execute(await f.command('approve',email,0)),/admission_unavailable/);
  await assert.rejects(r.execute(await f.command('approve_directory',email,[0,oid],{key:f.authority.privateKey})),/unauthorized/);
  for(const arg of [0,[0],[0,'invalid'],[0,oid,1],[-1,oid],[0,'00000000-0000-0000-0000-000000000000']]){
   await assert.rejects(r.execute(await f.command('approve_directory',email,arg)));
  }
  assert.equal((await list()).count,0);
  const first=await cmd(email,oid,0);
  const granted=await r.execute(first);
  assert.equal(granted.approved,true);assert.equal(granted.oid,oid);
  assert.deepEqual(await r.execute(first),granted);
  assert.equal((await list()).revision,1);
  assert.equal((await list()).users[0].oid,oid);
  assert.ok(await r.admitAccount(principal()));
  await assert.rejects(r.admitAccount({...principal(),member:false}),/admission_denied/);
  await assert.rejects(r.admitAccount(principal(other)),/admission_denied/);
  await assert.rejects(r.execute(await cmd(email,other,1)),/registry_changed/);
  await assert.rejects(r.execute(await cmd('two@example.invalid',oid,1)),/registry_changed/);
  assert.deepEqual(await r.execute(await cmd(email,oid,1)),granted);
  assert.equal((await list()).revision,1);
  assert.equal((await r.execute(await f.command('revoke',email,1))).revoked,true);
  await assert.rejects(r.admitAccount(principal()),/admission_denied/);
  await assert.rejects(r.execute(first),/registry_changed/);
  const next=await r.execute(await cmd(email,other,2));
  assert.equal(next.oid,other);
  assert.ok(await r.admitAccount(principal(other)));
  assert.equal(f.db.prepare('SELECT count(*) AS n FROM recipients').get().n,1);
  await assert.rejects(r.admitAccount(principal()),/admission_denied/);
 }finally{f.db.close();}
});
test('directory migration retains old codes and requires explicit binding of pending approvals',async()=>{
 const f=await fixture();
 const oid='12345678-1234-4234-8234-123456789abc';
 try{
  const old=await f.registry.execute(await f.command('issue','active@example.invalid',30));
  await f.registry.execute(await f.command('issue','expired@example.invalid',1));
  const time=now+2*86400000;
  const r=await createRegistry(f.storage,{...f.env,SKOLARY_ADMISSION_ENABLED:'true',SKOLARY_ADMISSION_DIRECTORY_ENABLED:'true'},()=>time);
  const command=(op,email=null,arg=null)=>f.command(op,email,arg,{time});
  const state=()=>command('approval_list').then(c=>r.execute(c));
  const initial=await state();
  assert.deepEqual(initial.users.map(x=>[x.email,x.approved,x.oid]),[
    ['active@example.invalid',true,null],['expired@example.invalid',false,null]]);
  const principal={tenant,oid,expires:time+3600000,member:true};
  await assert.rejects(r.admitAccount(principal),/admission_denied/);
  const record=await r.execute(await command('approve_directory',old.email,[initial.revision,oid]));
  assert.equal(record.license,old.license);
  assert.equal(record.oid,oid);assert.ok(await r.admitAccount(principal));
  assert.equal((await state()).users.find(x=>x.email==='expired@example.invalid').approved,false);
  const snapshot=await r.execute(await command('approval_snapshot'));
  const payload=JSON.parse(Buffer.from(snapshot.payload,'base64url'));
  assert.equal(payload.v,4);assert.equal(payload.records[0].oid,oid);
  assert.equal(payload.records[0].license,old.license);
  assert.equal(payload.records[1].approved,false);
 }finally{f.db.close();}
});
test('directory mode is opt-in and mutually exclusive with browser binding',async()=>{
 const f=await fixture();
 try{
  await assert.rejects(f.registry.execute(await f.command('approve_directory','one@example.invalid',[0,'12345678-1234-4234-8234-123456789abc'])),/admission_unavailable/);
  for(const config of [{SKOLARY_ADMISSION_DIRECTORY_ENABLED:'true'},
    {SKOLARY_ADMISSION_ENABLED:'true',SKOLARY_ADMISSION_DIRECTORY_ENABLED:'true',SKOLARY_ADMISSION_WEB_BINDING_ENABLED:'true'}]){
   await assert.rejects(createRegistry(f.storage,{...f.env,...config},()=>now),/authority_configuration_invalid/);
  }
 }finally{f.db.close();}
});

test('synthetic analytics uses actual HTTP, verified token, registry and owner signing', async()=>{
 const testTenant='44444444-4444-4444-8444-444444444444';
 const f=await fixture(testTenant);
 try{
  const {METRICS,utcDay,handleAnalyticsRequest}=await import('./product-analytics.mjs');
  const {verifyAdmissionToken}=await import('./pilot-admission.mjs');
  const {readFileSync,writeFileSync}=await import('node:fs');
  const oid='11111111-1111-4111-8111-111111111111';
  const clientId='22222222-2222-4222-8222-222222222222',audience='33333333-3333-4333-8333-333333333333';
  const principal={tenant:testTenant,oid,member:true,expires:now+60000};
  const counts=Object.fromEntries(METRICS.map(k=>[k,k==='opens'?3:0]));
  const report={v:1,day:utcDay(now),installation:'a'.repeat(32),platform:'android',build:85,counts};
  assert.equal(f.registry.analyticsEnabled,false);
  assert.equal(f.db.prepare("SELECT count(*) AS n FROM sqlite_master WHERE name='product_daily_v1'").get().n,0);
  await assert.rejects(f.registry.ingestAnalytics(principal,report));
  await assert.rejects(f.registry.execute(await f.command('analytics_summary')));
  const env={...f.env,SKOLARY_ADMISSION_ENABLED:'true',SKOLARY_ADMISSION_DIRECTORY_ENABLED:'true',SKOLARY_ANALYTICS_ENABLED:'true',SKOLARY_ANALYTICS_DETAIL_ENABLED:'true'};
  let clock=now;const deadlines=[];
  const registry=await createRegistry(f.storage,env,()=>clock,async d=>deadlines.push(d));
  const admin=async(op,email=null,arg=null,options={})=>registry.execute(await f.command(op,email,arg,options));
  await assert.rejects(registry.ingestAnalytics(principal,report),/admission_denied/);
  await admin('approve_directory','synthetic@example.invalid',[0,oid]);
  await assert.rejects(registry.ingestAnalytics(principal,report),/analytics_consent_required/);
  const preference=await registry.analyticsPreference(principal,{v:1,action:'set',enabled:true,revision:null});
  await assert.rejects(registry.ingestAnalytics({...principal,member:false},report),/admission_denied/);
  await assert.rejects(registry.ingestAnalytics({...principal,expires:now},report),/admission_denied/);
  await assert.rejects(registry.ingestAnalytics(principal,{...report,email:'synthetic@example.invalid'}),/invalid_analytics_report/);
  await assert.rejects(registry.ingestAnalytics(principal,{...report,counts:{...counts,notes:'private'}}),/invalid_analytics_report/);
  const incoming=process.env.SKOLARY_SYNTHETIC_ANALYTICS_REPORT;
  const synthetic={...(incoming?JSON.parse(readFileSync(incoming,'utf8')):report),consent:preference.revision};
  assert.equal(synthetic.day,utcDay(now),'exact Dart wire day (no rewriting)');
  const rsa=await crypto.subtle.generateKey({name:'RSASSA-PKCS1-v1_5',modulusLength:2048,publicExponent:new Uint8Array([1,0,1]),hash:'SHA-256'},true,['sign','verify']);
  const jwk={...await crypto.subtle.exportKey('jwk',rsa.publicKey),kid:'synthetic',use:'sig'};
  const issueToken=async(overrides={})=>{
   const header=encode(Buffer.from(JSON.stringify({alg:'RS256',kid:'synthetic'})));
   const claims=encode(Buffer.from(JSON.stringify({ver:'2.0',iss:'https://login.microsoftonline.com/'+testTenant+'/v2.0',aud:audience,tid:testTenant,oid,sub:'synthetic',azp:clientId,scp:'Pilot.Access',acct:0,iat:now/1000-60,nbf:now/1000-60,exp:now/1000+600,...overrides})));
   return header+'.'+claims+'.'+encode(await crypto.subtle.sign('RSASSA-PKCS1-v1_5',rsa.privateKey,Buffer.from(header+'.'+claims)));
  };
  const token=await issueToken();
  const api='https://authority.example.invalid/v1/analytics/daily';
  const req=(body,headers={})=>new Request(api,{method:'POST',headers:{authorization:'Bearer '+token,'content-type':'application/json',...headers},body:JSON.stringify(body)});
  const handle=(request,enabled=true)=>handleAnalyticsRequest(request,enabled,async(bearer,body)=>{
    let verified;
    try{verified=await verifyAdmissionToken(bearer,{tenant:testTenant,audience,clientId,requireMember:true},async()=>Response.json({keys:[jwk]}),clock);}
    catch{return {status:403,body:{error:'analytics_denied'}};}
    try{return {status:200,body:{result:await registry.ingestAnalytics(verified,body)}};}
    catch(error){return publicFailure(error);}
  },()=>clock);
  assert.equal((await handle(req(synthetic),false)).status,404);
  assert.equal((await handle(req(synthetic,{origin:'http://localhost:8765'}))).status,403);
  assert.equal((await handle(req({...synthetic,email:'synthetic@example.invalid'}))).status,400);
  assert.equal((await handle(req({...synthetic,oversize:'x'.repeat(3000)}))).status,413);
  assert.equal((await handle(req(synthetic,{authorization:'Bearer '+await issueToken({acct:1})}))).status,403);
  assert.equal((await handle(req(synthetic,{authorization:'Bearer '+await issueToken({aud:clientId})}))).status,403);
  assert.equal((await handle(req(synthetic,{origin:'https://skolary-jstudios.pages.dev'}))).status,200);
  assert.equal((await handle(req(synthetic))).status,200);
  await registry.ingestAnalytics(principal,{...synthetic,counts:Object.fromEntries(METRICS.map(k=>[k,0]))});
  const summary=await admin('analytics_summary');
  assert.equal(summary.installations,1);
  assert.deepEqual(summary.counts,synthetic.counts);
  assert.equal(summary.byPlatform[0].platform,synthetic.platform);
  assert.equal(summary.byBuild[0].build,synthetic.build);
  await assert.rejects(admin('analytics_summary',null,null,{key:f.authority.privateKey}),/unauthorized/);
  const persisted=JSON.stringify(f.db.prepare('SELECT * FROM product_daily_v1').all());
  assert.ok(!persisted.includes(oid)&&!persisted.includes(synthetic.installation)&&!persisted.includes('synthetic@example.invalid'));
  assert.ok(deadlines.includes((utcDay(now)+30)*86400000));
  if(process.env.SKOLARY_SYNTHETIC_ANALYTICS_SUMMARY)writeFileSync(process.env.SKOLARY_SYNTHETIC_ANALYTICS_SUMMARY,JSON.stringify(summary));
  // Cap the number of daily installation/build rows; retransmission still works.
  for(let i=1;i<=23;i++)await registry.ingestAnalytics(principal,{...synthetic,installation:i.toString(16).padStart(32,'0')});
  await assert.rejects(registry.ingestAnalytics(principal,{...synthetic,installation:'f'.repeat(32)}),/analytics_daily_capacity/);
  assert.equal(f.db.prepare('SELECT count(*) AS n FROM product_daily_v1').get().n,24);
  // Expiry and revocation also work after collection is turned off.
  f.db.exec('UPDATE product_daily_v1 SET day=day-30 WHERE installation_tag=(SELECT min(installation_tag) FROM product_daily_v1)');
  const disabled=await createRegistry(f.storage,{...env,SKOLARY_ANALYTICS_ENABLED:'false'},()=>clock);
  assert.equal(disabled.analyticsEnabled,false);
  await disabled.pruneAnalytics();
  assert.equal(f.db.prepare('SELECT count(*) AS n FROM product_daily_v1').get().n,23);
  const roster=await admin('approval_list');
  const revoke=await f.command('revoke','synthetic@example.invalid',roster.revision);
  await assert.rejects(disabled.execute(revoke),/analytics_history_present/);
  assert.equal(f.db.prepare('SELECT count(*) AS n FROM product_daily_v1').get().n,23);
  await admin('analytics_erase_confirmed','synthetic@example.invalid',[oid,preference.revision]);
  await disabled.execute(revoke);
  assert.equal(f.db.prepare('SELECT count(*) AS n FROM product_daily_v1').get().n,0);
  await assert.rejects(registry.ingestAnalytics(principal,synthetic),/admission_denied/);
 }finally{f.db.close();}
});

test('named device analytics joins current approved identity, rejects disabled and stale bindings',async()=>{
 const tenantId='44444444-4444-4444-8444-444444444444',f=await fixture(tenantId);
 try{
  const {METRICS,utcDay}=await import('./product-analytics.mjs');
  const oid='11111111-1111-4111-8111-111111111111',other='22222222-2222-4222-8222-222222222222';
  const email='one@example.invalid',email2='two@example.invalid';
  const principal={tenant:tenantId,oid,member:true,expires:now+60000};
  const counts=Object.fromEntries(METRICS.map(k=>[k,k==='opens'?3:0]));
  const {readFileSync,writeFileSync}=await import('node:fs');
  const input=process.env.SKOLARY_NAMED_SYNTHETIC_REPORT;
  const report=input?JSON.parse(readFileSync(input,'utf8')):{v:2,day:utcDay(now),installation:'a'.repeat(32),platform:'android',build:87,counts,device:'Samsung SM-S938B',channel:'public'};
  assert.equal(report.day,utcDay(now));
  assert.deepEqual(report.counts,counts);
  const env={...f.env,SKOLARY_ADMISSION_ENABLED:'true',SKOLARY_ADMISSION_DIRECTORY_ENABLED:'true',SKOLARY_ANALYTICS_ENABLED:'true'};
  const legacy=await createRegistry(f.storage,env,()=>now);
  const admin=(registry,op,e=null,arg=null,options={})=>f.command(op,e,arg,options).then(c=>registry.execute(c));
  await admin(legacy,'approve_directory',email,[0,oid]);
  await assert.rejects(legacy.ingestAnalytics(principal,report),/analytics_detail_disabled/);
  await assert.rejects(admin(legacy,'analytics_accounts'),/analytics_detail_disabled/);
  const {device,channel,...old}=report;
  await assert.rejects(legacy.analyticsPreference(principal,{v:1,action:'set',enabled:true,revision:null}),/analytics_disabled/);
  const registry=await createRegistry(f.storage,{...env,SKOLARY_ANALYTICS_DETAIL_ENABLED:'true'},()=>now);
  await admin(registry,'approve_directory',email2,[1,other]);
  await assert.rejects(registry.ingestAnalytics(principal,report),/analytics_consent_required/);
  await assert.rejects(admin(registry,'analytics_confirm_prior',email,[other,null]),/analytics_account_denied/);
  await assert.rejects(admin(registry,'analytics_confirm_prior',email,[oid,null],{key:f.authority.privateKey}),/unauthorized/);
  assert.deepEqual(await admin(registry,'analytics_owner_choice',email,oid),{v:1,available:true,enabled:false,revision:null});
  assert.deepEqual(await admin(registry,'analytics_confirm_prior',email,[oid,null]),{v:1,recorded:true,enabled:true});
  await assert.rejects(admin(registry,'analytics_confirm_prior',email,[oid,null]),/analytics_choice_changed/);
  assert.equal(f.db.prepare('SELECT source FROM product_analytics_choice_v1 WHERE seat=1').get().source,'owner_attested');
  const consent=(await registry.analyticsPreference(principal,{v:1,action:'get'})).revision;
  const consent2=(await registry.analyticsPreference({...principal,oid:other},{v:1,action:'set',enabled:true,revision:null})).revision;
  await registry.ingestAnalytics(principal,{...report,consent});
  await registry.ingestAnalytics(principal,{...old,v:1,consent});
  await registry.ingestAnalytics(principal,{...report,consent,installation:'b'.repeat(32),platform:'web',device:'Chrome / Windows',channel:'pwa'});
  await registry.ingestAnalytics({...principal,oid:other},{...report,consent:consent2,installation:'c'.repeat(32),platform:'windows',device:'Windows-PC',channel:'windows'});
  await assert.rejects(registry.ingestAnalytics(principal,{...report,device:'owner@example.invalid'}),/invalid_analytics_report/);
  await assert.rejects(registry.ingestAnalytics(principal,{...report,channel:'pwa'}),/invalid_analytics_report/);
  await assert.rejects(registry.ingestAnalytics(principal,{...report,name:'Someone'}),/invalid_analytics_report/);
  const dashboard=await admin(registry,'analytics_dashboard',null,7);
  assert.equal(dashboard.v,2);
  assert.equal(dashboard.activeAccounts,2);
  assert.equal(dashboard.daily.length,7);
  assert.deepEqual(dashboard.daily.at(-1),{day:utcDay(now),users:2,opens:9});
  assert.equal(dashboard.daily[0].opens,0);
  const roster=await admin(registry,'analytics_roster');
  assert.equal(roster.accounts.length,2);
  assert.equal(roster.accounts.find(a=>a.email===email).enabled,true);
  await assert.rejects(admin(registry,'analytics_roster',null,null,{key:f.authority.privateKey}),/unauthorized/);
  const accounts=await admin(registry,'analytics_accounts');
  assert.equal(accounts.accounts.length,2);
  assert.equal(accounts.accounts.find(x=>x.email===email).installations,2);
  assert.equal(accounts.accounts.find(x=>x.email===email).opens,6);
  const details=await admin(registry,'analytics_devices',email,oid);
  assert.equal(details.devices.length,2);
  assert.equal(details.devices.find(x=>x.platform==='android').device,device);
  assert.equal(details.devices.find(x=>x.platform==='web').channel,'pwa');
  assert.equal(details.devices.find(x=>x.platform==='android').counts.opens,3);
  assert.ok(!JSON.stringify(details).includes(report.installation));
  if(process.env.SKOLARY_NAMED_SYNTHETIC_ACCOUNTS)writeFileSync(process.env.SKOLARY_NAMED_SYNTHETIC_ACCOUNTS,JSON.stringify(accounts));
  if(process.env.SKOLARY_NAMED_SYNTHETIC_DEVICES)writeFileSync(process.env.SKOLARY_NAMED_SYNTHETIC_DEVICES,JSON.stringify(details));
  await assert.rejects(admin(registry,'analytics_accounts',null,null,{key:f.authority.privateKey}),/unauthorized/);
  await assert.rejects(admin(registry,'analytics_devices',email,other),/analytics_account_denied/);
  const withdrawn=await registry.analyticsPreference(principal,{v:1,action:'set',enabled:false,revision:consent});
  assert.equal(withdrawn.enabled,false);
  assert.notEqual(withdrawn.revision,consent);
  await assert.rejects(admin(registry,'analytics_confirm_prior',email,[oid,consent]),/analytics_choice_changed/);
  assert.equal(f.db.prepare('SELECT source FROM product_analytics_choice_v1 WHERE seat=1').get().source,'owner_attested');
  await assert.rejects(registry.ingestAnalytics(principal,{...report,consent}),/analytics_consent_required/);
  await assert.rejects(registry.analyticsPreference(principal,{v:1,action:'set',enabled:true,revision:consent}),/analytics_choice_changed/);
  assert.deepEqual(await admin(registry,'analytics_owner_choice',email,oid),withdrawn);
  assert.deepEqual(await admin(registry,'analytics_confirm_prior',email,[oid,withdrawn.revision]),{v:1,recorded:true,enabled:true});
  const renewed=await registry.analyticsPreference(principal,{v:1,action:'get'});
  assert.notEqual(renewed.revision,withdrawn.revision);
  await assert.rejects(admin(registry,'analytics_confirm_prior',email,[oid,withdrawn.revision]),/analytics_choice_changed/);
  assert.equal(f.db.prepare('SELECT source FROM product_analytics_choice_v1 WHERE seat=1').get().source,'owner_attested');
  await assert.rejects(registry.ingestAnalytics(principal,{...report,consent}),/analytics_consent_required/);
  await registry.ingestAnalytics(principal,{...report,consent:renewed.revision});
  await assert.rejects(admin(registry,'revoke',email,2),/analytics_history_present/);
  await admin(registry,'analytics_erase_confirmed',email,[oid,renewed.revision]);
  await admin(registry,'revoke',email,2);
  await assert.rejects(admin(registry,'analytics_devices',email,oid),/analytics_account_denied/);
  assert.equal((await admin(registry,'analytics_accounts')).accounts.length,1);
  assert.equal(f.db.prepare('SELECT count(*) AS n FROM product_daily_v1').get().n,1);
 }finally{f.db.close();}
});

test('90-day consent scope preserves old expiry and supports bounded ranges',async()=>{
 const tenant='44444444-4444-4444-8444-444444444444',f=await fixture(tenant);
 try{
  const {METRICS,utcDay}=await import('./product-analytics.mjs');
  const oid='11111111-1111-4111-8111-111111111111',email='retention@example.invalid';
  let clock=now;
  const registry=await createRegistry(f.storage,{...f.env,SKOLARY_ADMISSION_ENABLED:'true',SKOLARY_ADMISSION_DIRECTORY_ENABLED:'true',SKOLARY_ANALYTICS_ENABLED:'true',SKOLARY_ANALYTICS_DETAIL_ENABLED:'true'},()=>clock);
  const admin=(op,e=null,a=null,opts={})=>f.command(op,e,a,{time:clock,...opts}).then(c=>registry.execute(c));
  const principal=()=>({tenant,oid,member:true,expires:clock+60000});
  const report=()=>({v:2,day:utcDay(clock),installation:'a'.repeat(32),platform:'android',build:90,device:'Synthetic Android',channel:'owner',counts:Object.fromEntries(METRICS.map(k=>[k,k==='opens'?1:0]))});
  await admin('approve_directory',email,[0,oid]);
  assert.deepEqual(await admin('analytics_owner_choice_v2',email,oid),{v:2,available:true,enabled:false,revision:null,retentionDays:30});
  const old=await registry.analyticsPreference(principal(),{v:1,action:'set',enabled:true,revision:null});
  await registry.ingestAnalytics(principal(),{...report(),consent:old.revision});
  await assert.rejects(admin('analytics_confirm_prior_v2',email,[oid,null]),/analytics_choice_changed/);
  assert.deepEqual(await admin('analytics_confirm_prior_v2',email,[oid,old.revision]),{v:1,recorded:true,enabled:true});
  const extended=await registry.analyticsPreference(principal(),{v:2,action:'get'});
  assert.equal(extended.retentionDays,90);
  assert.deepEqual(await registry.analyticsPreference(principal(),{v:1,action:'get'}),old);
  await registry.ingestAnalytics(principal(),{...report(),consent:old.revision});
  assert.equal(f.db.prepare('SELECT retention_days FROM product_daily_v1').get().retention_days,30);
  clock+=86400000;
  await registry.ingestAnalytics(principal(),{...report(),consent:old.revision});
  assert.deepEqual(f.db.prepare('SELECT retention_days FROM product_daily_v1 ORDER BY day').all().map(r=>r.retention_days),[30,90]);
  // Use real pruning and a long window on the registry read path.
  clock+=30*86400000;
  assert.equal((await admin('analytics_summary',null,7)).counts.opens,0);
  assert.equal((await admin('analytics_summary',null,90)).counts.opens,1);
  assert.equal((await admin('analytics_accounts',null,30)).accounts.length,0);
  assert.equal((await admin('analytics_accounts',null,90)).accounts[0].opens,1);
  assert.equal((await admin('analytics_devices',email,[oid,90])).devices[0].counts.opens,1);
  await registry.pruneAnalytics();
  assert.deepEqual(f.db.prepare('SELECT retention_days FROM product_daily_v1').all().map(r=>r.retention_days),[90]);
  await assert.rejects(admin('analytics_summary',null,365),/invalid_analytics_range/);
  await assert.rejects(admin('analytics_devices',email,[oid,365]),/invalid_analytics_range/);
  clock+=60*86400000;
  await registry.pruneAnalytics();
  assert.equal(f.db.prepare('SELECT count(*) AS n FROM product_daily_v1').get().n,0);
 }finally{f.db.close();}
});

test('dashboard counts two identical models as separate installations and one account across builds',async()=>{
 const tenant='44444444-4444-4444-8444-444444444444',f=await fixture(tenant);
 try{
  const {METRICS,utcDay}=await import('./product-analytics.mjs');
  const oid='11111111-1111-4111-8111-111111111111',email='devices@example.invalid';
  const env={...f.env,SKOLARY_ADMISSION_ENABLED:'true',SKOLARY_ADMISSION_DIRECTORY_ENABLED:'true',SKOLARY_ANALYTICS_ENABLED:'true',SKOLARY_ANALYTICS_DETAIL_ENABLED:'true'};
  const registry=await createRegistry(f.storage,env,()=>now);
  const admin=(op,e=null,a=null,opts={})=>f.command(op,e,a,opts).then(c=>registry.execute(c));
  const principal={tenant,oid,member:true,expires:now+60000};
  await admin('approve_directory',email,[0,oid]);
  assert.equal((await admin('analytics_roster')).accounts[0].enabled,false);
  assert.equal((await admin('analytics_roster')).accounts[0].revision,null);
  assert.equal((await admin('analytics_dashboard',null,7)).activeAccounts,0);
  const choice=await registry.analyticsPreference(principal,{v:2,action:'set',enabled:true,revision:null});
  const report={v:2,day:utcDay(now),installation:'a'.repeat(32),platform:'android',build:89,counts:Object.fromEntries(METRICS.map(k=>[k,k==='opens'?2:0])),device:'Samsung SM-S938B',channel:'owner',consent:choice.revision};
  await registry.ingestAnalytics(principal,report);
  await registry.ingestAnalytics(principal,{...report,build:90});
  await registry.ingestAnalytics(principal,{...report,installation:'b'.repeat(32),build:90});
  const dashboard=await admin('analytics_dashboard',null,30);
  assert.equal(dashboard.activeAccounts,1);
  assert.equal(dashboard.installations,2);
  assert.equal(dashboard.daily.length,30);
  assert.equal(dashboard.counts.opens,6);
  assert.deepEqual(dashboard.daily.at(-1),{day:utcDay(now),users:1,opens:6});
  const devices=await admin('analytics_devices',email,[oid,30]);
  assert.equal(devices.devices.length,2);
  assert.ok(devices.devices.every(d=>d.device===report.device&&d.build===90));
  assert.deepEqual(devices.devices.map(d=>d.counts.opens).sort(),[2,4]);
  assert.equal((await admin('analytics_roster')).accounts[0].retentionDays,90);
  assert.equal((await admin('analytics_summary')).v,1);
  await assert.rejects(admin('analytics_dashboard',null,365),/invalid_analytics_range/);
  await assert.rejects(admin('analytics_dashboard',null,7,{key:f.authority.privateKey}),/unauthorized/);
  await registry.analyticsPreference(principal,{v:2,action:'set',enabled:false,revision:choice.revision});
  assert.equal((await admin('analytics_dashboard',null,90)).activeAccounts,1);
  assert.equal((await admin('analytics_roster')).accounts[0].enabled,false);
  assert.ok((await admin('analytics_roster')).accounts[0].revision);
 }finally{f.db.close();}
});

test('owner OneDrive archive is separately granted, sealed, selectively revocable and expires at 365 days',async()=>{
 const tenant='44444444-4444-4444-8444-444444444444',f=await fixture(tenant);
 try{
  const {METRICS,utcDay}=await import('./product-analytics.mjs');
  const env={...f.env,SKOLARY_ADMISSION_ENABLED:'true',SKOLARY_ADMISSION_DIRECTORY_ENABLED:'true',SKOLARY_ANALYTICS_ENABLED:'true',SKOLARY_ANALYTICS_DETAIL_ENABLED:'true'};
  let clock=now;
  let registry=await createRegistry(f.storage,env,()=>clock);
  const admin=(op,e=null,a=null,opts={})=>f.command(op,e,a,{time:clock,...opts}).then(c=>registry.execute(c));
  const owner='archive-first@example.invalid',other='archive-second@example.invalid';
  const oid='11111111-1111-4111-8111-111111111111',oid2='22222222-2222-4222-8222-222222222222';
  const principal=id=>({tenant,oid:id,member:true,expires:clock+60000});
  const report=(consent,install='a'.repeat(32))=>({v:2,day:utcDay(clock),installation:install,platform:'android',build:92,device:'Synthetic Android',channel:'owner',counts:Object.fromEntries(METRICS.map(k=>[k,k==='opens'?3:0])),consent});
  await admin('approve_directory',owner,[0,oid]);
  await admin('approve_directory',other,[1,oid2]);
  const old=await registry.analyticsPreference(principal(oid),{v:2,action:'set',enabled:true,revision:null});
  const old2=await registry.analyticsPreference(principal(oid2),{v:2,action:'set',enabled:true,revision:null});
  await registry.ingestAnalytics(principal(oid),report(old.revision));
  assert.equal((await admin('analytics_archive_status')).enabled,false);
  assert.equal(f.db.prepare("SELECT count(*) AS n FROM sqlite_master WHERE name='product_archive_keys_v1'").get().n,0);
  await assert.rejects(admin('analytics_confirm_prior_v3',owner,[oid,old.revision]),/analytics_disabled/);
  registry=await createRegistry(f.storage,{...env,SKOLARY_ANALYTICS_ARCHIVE_ENABLED:'true'},()=>clock);
  await assert.rejects(admin('analytics_confirm_prior_v3',owner,[oid,null]),/analytics_choice_changed/);
  assert.equal((await admin('analytics_confirm_prior_v3',owner,[oid,old.revision])).recorded,true);
  assert.equal((await admin('analytics_confirm_prior_v3',owner,[oid,old.revision])).recorded,false);
  await admin('analytics_confirm_prior_v3',other,[oid2,old2.revision]);
  assert.deepEqual(await registry.analyticsPreference(principal(oid),{v:2,action:'get'}),old);
  clock+=86400000;
  const day=utcDay(clock);
  await registry.ingestAnalytics(principal(oid),report(old.revision));
  await registry.ingestAnalytics(principal(oid),{...report(old.revision,'b'.repeat(32)),platform:'windows',channel:'windows',build:106,counts:Object.fromEntries(METRICS.map(k=>[k,2]))});
  await registry.ingestAnalytics(principal(oid2),report(old2.revision));
  await assert.rejects(admin('analytics_archive_day',null,day),/analytics_archive_day/);
  clock+=2*86400000;
  assert.deepEqual((await admin('analytics_archive_status')).availableDays,[day]);
  await assert.rejects(admin('analytics_archive_day',null,day,{key:f.authority.privateKey}),/unauthorized/);
  const encrypted=await admin('analytics_archive_day',null,day);
  const keyset=await admin('analytics_archive_keys',null,day);
  assert.equal(encrypted.blocks.length,2);
  assert.equal(keyset.keys.length,2);
  assert.ok(!JSON.stringify(encrypted).includes('@'));
  const decoded=[];
  for(const block of encrypted.blocks){
   const key=keyset.keys.find(k=>k.id===block.id);
   const aes=await crypto.subtle.importKey('raw',Buffer.from(key.secret,'hex'),'AES-GCM',false,['decrypt']);
   const clear=await crypto.subtle.decrypt({name:'AES-GCM',iv:Buffer.from(block.nonce,'hex'),additionalData:Buffer.from(JSON.stringify(['skolary-analytics-archive-v1',day,block.id]))},aes,Buffer.from(block.ciphertext,'hex'));
   decoded.push(JSON.parse(Buffer.from(clear)));
  }
  assert.equal(decoded.find(v=>v.oid===oid).reports.length,2);
  assert.equal(decoded.find(v=>v.oid===oid2).reports.length,1);
  assert.deepEqual((await admin('analytics_archive_day',null,day)).blocks.map(v=>v.id),encrypted.blocks.map(v=>v.id));
  const file=process.env.SKOLARY_SYNTHETIC_ARCHIVE_FIXTURE;
  if(file){const {writeFileSync}=await import('node:fs');writeFileSync(file,JSON.stringify({status:await admin('analytics_archive_status'),encrypted,keyset}));}
  const snapshot=()=>['product_daily_v1','product_archive_grants_v1','product_archive_keys_v1'].map(t=>f.db.prepare('SELECT * FROM '+t+' ORDER BY rowid').all());
  const before=snapshot();
  const preference=(action,enabled,revision,v)=>registry.analyticsPreference(principal(oid),{v,action,enabled,revision});
  let revision=old.revision;
  for(const v of [1,2,3])for(const action of ['toggle','set']){
    const paused=await preference(action,false,revision,v);
    assert.equal(paused.enabled,false);
    assert.deepEqual(snapshot(),before);
    await assert.rejects(registry.ingestAnalytics(principal(oid),report(revision)),/analytics_consent_required/);
    await assert.rejects(registry.ingestAnalytics(principal(oid),report(paused.revision)),/analytics_consent_required/);
    assert.equal((await admin('analytics_devices',owner,oid)).devices.length,2);
    assert.deepEqual(await admin('analytics_archive_keys',null,day),keyset);
    assert.deepEqual(await preference('set',false,paused.revision,v),paused);
    registry=await createRegistry(f.storage,{...env,SKOLARY_ANALYTICS_ARCHIVE_ENABLED:'true'},()=>clock);
    const remote=await registry.analyticsPreference(principal(oid),{v:3,action:'get'});
    assert.equal(remote.generation,old.revision);
    assert.equal(remote.enabled,false);
    const resumed=await preference(action,true,paused.revision,v);
    assert.equal(resumed.enabled,true);
    assert.notEqual(resumed.revision,revision);
    revision=resumed.revision;
    assert.deepEqual(snapshot(),before);
  }
  const op='analytics_erase_confirmed';
  await assert.rejects(admin(op,owner,[oid,revision],{key:f.authority.privateKey}),/unauthorized/);
  await assert.rejects(admin(op,other,[oid,revision]),/analytics_account_denied/);
  await assert.rejects(admin(op,owner,[oid,old.revision]),/analytics_choice_changed/);
  await assert.rejects(registry.analyticsPreference(principal(oid),{v:2,action:op,enabled:false,revision}),/invalid_analytics_preference/);
  assert.deepEqual(snapshot(),before);
  await registry.ingestAnalytics(principal(oid),report(revision));
  assert.equal(snapshot()[0].length,before[0].length+1);
  const sameDay=()=>f.db.prepare('SELECT opens FROM product_daily_v1 WHERE seat=1 AND day=?').get(utcDay(clock)).opens;
  const off=await preference('set',false,revision,1);
  revision=(await preference('toggle',true,off.revision,3)).revision;
  assert.equal(sameDay(),3);
  await registry.ingestAnalytics(principal(oid),report(revision));
  await registry.ingestAnalytics(principal(oid),report(revision));
  assert.equal(sameDay(),6);
  const command=await f.command(op,owner,[oid,revision],{time:clock});
  assert.deepEqual(await registry.execute(command),{v:1,erased:true,enabled:false});
  await assert.rejects(registry.execute(command),/analytics_choice_changed/);
  assert.deepEqual(snapshot(),before.map(table=>table.filter(row=>row.seat===2)));
  assert.equal((await registry.analyticsPreference(principal(oid),{v:2,action:'initialize'})).enabled,false);
  const remaining=await admin('analytics_archive_keys',null,day);
  assert.equal(remaining.keys.length,1);
  assert.equal(remaining.keys[0].id,keyset.keys.find(k=>k.id===remaining.keys[0].id).id);
  assert.equal(f.db.prepare('SELECT count(*) AS n FROM product_archive_grants_v1').get().n,1);
  await assert.rejects(admin('analytics_confirm_prior_v3',owner,[oid,old.revision]),/analytics_choice_changed/);
  clock=(day+90)*86400000;
  await registry.pruneAnalytics();
  assert.equal(f.db.prepare('SELECT count(*) AS n FROM product_daily_v1').get().n,0);
  assert.equal((await admin('analytics_archive_keys',null,day)).keys.length,1);
  clock=(day+365)*86400000;
  await registry.pruneAnalytics();
  assert.equal(f.db.prepare('SELECT count(*) AS n FROM product_archive_keys_v1').get().n,0);
  await assert.rejects(admin('analytics_archive_keys',null,day),/analytics_archive_day/);
 }finally{f.db.close();}
});

test('b105 prior basic consent only for existing admissions, never for a withdrawal or a later admission',async()=>{
 const tid='44444444-4444-4444-8444-444444444444',f=await fixture(tid);
 try{
  let time=Date.parse('2026-12-28T17:00:00Z');
  const registry=await createRegistry(f.storage,{...f.env,SKOLARY_ADMISSION_ENABLED:'true',SKOLARY_ADMISSION_DIRECTORY_ENABLED:'true',SKOLARY_ANALYTICS_ENABLED:'true',SKOLARY_ANALYTICS_DETAIL_ENABLED:'true'},()=>time);
  const oid='11111111-1111-4111-8111-111111111111', other='22222222-2222-4222-8222-222222222222';
  const user={tenant:tid,oid,member:true,expires:now+60000};
  await registry.execute(await f.command('approve_directory','old@example.invalid',[0,oid],{time}));
  time=now;
  const init={v:2,action:'initialize'};
  const a=await registry.analyticsPreference(user,init);
  assert.equal(a.enabled,true);
  assert.equal(a.retentionDays,30);
  assert.deepEqual(await registry.analyticsPreference(user,init),a);
  const off=await registry.analyticsPreference(user,{v:2,action:'set',enabled:false,revision:a.revision});
  assert.deepEqual(await registry.analyticsPreference(user,init),off);
  await registry.execute(await f.command('approve_directory','new@example.invalid',[1,other]));
  assert.equal((await registry.analyticsPreference({...user,oid:other},init)).revision,null);
 }finally{f.db.close();}
});
