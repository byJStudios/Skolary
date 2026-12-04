import { DatabaseSync } from 'node:sqlite';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createRegistry, handleRequest, publicFailure, DOMAIN } from './pilot-authority-worker-core.mjs';

const encode = bytes => Buffer.from(bytes).toString('base64url');
const tenant = 'synthetic-tenant';
const now = 1800000000000;
async function fixture() {
  const owner = await crypto.subtle.generateKey('Ed25519', true, ['sign','verify']);
  const authority = await crypto.subtle.generateKey('Ed25519', true, ['sign','verify']);
  const env = {
    SKOLARY_TENANT: tenant,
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
    const raw = Buffer.from(JSON.stringify([1, DOMAIN, options.tenant ?? tenant, op,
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
