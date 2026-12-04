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
    modules: [{type:'ESModule',path:path.join(root,'pilot-authority-worker.mjs'),contents:fixtureWrapper},{type:'ESModule',path:path.join(root,'pilot-authority-worker-core.mjs')},{type:'ESModule',path:path.join(root,'pilot-admission.mjs')},{type:'ESModule',path:path.join(root,'pilot-web-binding.mjs')},{type:'ESModule',path:path.join(root,'pilot-web-admission.mjs')}],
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
