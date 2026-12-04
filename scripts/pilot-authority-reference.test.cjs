// Synthetic keys and addresses only. Never pass production key material.
'use strict';
const assert = require('node:assert/strict');
const { test } = require('node:test');
const { generateKeyPairSync, randomBytes, sign, verify, createPrivateKey, createPublicKey } = require('node:crypto');
const { mkdtempSync, rmSync } = require('node:fs');
const { tmpdir } = require('node:os');
const { join } = require('node:path');
const { Worker, isMainThread, parentPort, workerData } = require('node:worker_threads');
const { PilotAuthority, CAPACITY, DOMAIN, ISSUER, MAX_AGE_MS } = require('./pilot-authority-reference.cjs');

const TENANT = 'synthetic-tenant';
const NOW = 1800000000000;
const DAY = 86400000;
const id = () => randomBytes(16).toString('base64url');

function command(key, { op = 'issue', email = 'fixture@example.invalid', days = 30, timestamp = NOW,
  requestId = id(), tenant = TENANT, domain = DOMAIN } = {}) {
  const raw = Buffer.from(JSON.stringify([1, domain, tenant, op, requestId, timestamp,
    op === 'list' ? null : email, op === 'list' ? null : days]));
  return { payload: raw.toString('base64url'), signature: sign(null, raw, key).toString('base64url') };
}

if (!isMainThread) {
  const a = new PilotAuthority({
    filename: workerData.filename,
    tenant: TENANT,
    adminPublicKey: createPublicKey(workerData.adminPublic),
    authorityPrivateKey: createPrivateKey(workerData.authorityPrivate),
    clock: () => NOW,
  });
  parentPort.postMessage({ ready: true });
  parentPort.once('message', () => {
    try { parentPort.postMessage({ result: a.execute(workerData.envelope) }); }
    catch (error) { parentPort.postMessage({ error: error.message }); }
    finally { a.close(); parentPort.close(); }
  });
} else {
  function fixture(t) {
    const dir = mkdtempSync(join(tmpdir(), 'skolary-synthetic-authority-'));
    const filename = join(dir, 'fixture.db');
    const admin = generateKeyPairSync('ed25519');
    const service = generateKeyPairSync('ed25519');
    let now = NOW;
    const options = { filename, tenant: TENANT, adminPublicKey: admin.publicKey,
      authorityPrivateKey: service.privateKey, clock: () => now };
    const a = new PilotAuthority(options);
    t.after(() => { a.close(); rmSync(dir, { recursive: true, force: true }); });
    return { a, admin, service, options, filename, advance: (delta) => { now += delta; },
      issue: (email, days = 30) => a.execute(command(admin.privateKey, { email, days, timestamp: now })),
      list: () => a.execute(command(admin.privateKey, { op: 'list', timestamp: now })) };
  }

  test('authority requires signed, fresh, tenant- and purpose-bound admin commands', (t) => {
    const f = fixture(t);
    const attacker = generateKeyPairSync('ed25519');
    assert.throws(() => f.a.execute(command(attacker.privateKey)), /unauthorized/);
    assert.throws(() => f.a.execute(command(attacker.privateKey, { op: 'list' })), /unauthorized/);
    const valid = command(f.admin.privateKey);
    assert.throws(() => f.a.execute({ ...valid, signature: Buffer.alloc(64).toString('base64url') }), /unauthorized/);
    for (const change of [{ tenant: 'another-tenant' }, { domain: 'other-purpose' },
      { timestamp: NOW - MAX_AGE_MS - 1 }, { timestamp: NOW + MAX_AGE_MS + 1 },
      { requestId: 'invalid' }, { email: 'UPPER@example.invalid' }, { days: 0 }, { days: 366 }]) {
      assert.throws(() => f.a.execute(command(f.admin.privateKey, change)));
    }
    assert.equal(f.list().count, 0);
  });

  test('atomic idempotency, exact replay, request ID conflict and reopen', (t) => {
    const f = fixture(t);
    const requestId = id();
    const envelope = command(f.admin.privateKey, { requestId });
    const first = f.a.execute(envelope);
    assert.deepEqual(f.a.execute(envelope), first);
    assert.throws(() => f.a.execute(command(f.admin.privateKey, {
      requestId, email: 'different@example.invalid',
    })), /request_id_conflict/);
    const secondConnection = new PilotAuthority(f.options);
    try {
      assert.deepEqual(secondConnection.execute(envelope), first);
      assert.equal(secondConnection.execute(command(f.admin.privateKey, { op: 'list' })).count, 1);
    } finally { secondConnection.close(); }
  });

  test('separate authority signature, no locally signed v1 authorization', (t) => {
    const f = fixture(t);
    const record = f.issue('fixture@example.invalid');
    const [payload, signature] = record.license.split('.');
    const raw = Buffer.from(payload, 'base64url');
    const decoded = JSON.parse(raw.toString('utf8'));
    assert.equal(decoded.v, 2);
    assert.equal(decoded.issuer, ISSUER);
    assert.equal(decoded.tenant, TENANT);
    assert.equal(decoded.email, record.email);
    assert.equal(decoded.expires, NOW + 30 * DAY);
    assert.ok(verify(null, raw, f.service.publicKey, Buffer.from(signature, 'base64url')));
    assert.ok(!verify(null, raw, f.admin.publicKey, Buffer.from(signature, 'base64url')));
    assert.ok(!verify(null, raw, f.service.publicKey, sign(null, raw, f.admin.privateKey)));
    assert.throws(() => new PilotAuthority({
      ...f.options, authorityPrivateKey: f.admin.privateKey,
    }), /authority_key_must_be_separate/);
    assert.throws(() => new PilotAuthority({
      ...f.options, tenant: 'wrong-tenant',
    }), /registry_configuration_mismatch/);
    assert.throws(() => new PilotAuthority({
      ...f.options, authorityPrivateKey: generateKeyPairSync('ed25519').privateKey,
    }), /registry_configuration_mismatch/);
  });

  test('renewal is monotonic, deduplicated and retains historical seats', (t) => {
    const f = fixture(t);
    const first = f.issue('fixture@example.invalid', 90);
    assert.deepEqual(f.issue('fixture@example.invalid', 30), first);
    f.advance(DAY);
    const renewed = f.issue('fixture@example.invalid', 90);
    assert.equal(renewed.expires, first.expires + DAY);
    assert.equal(f.list().count, 1);
    f.advance(100 * DAY);
    assert.equal(f.list().count, 1);
    assert.ok(f.issue('fixture@example.invalid', 30).expires > renewed.expires);
  });

  test('storage failure rolls back both seat and idempotency receipt', (t) => {
    const f = fixture(t);
    f.a.db.exec("CREATE TRIGGER synthetic_fault BEFORE INSERT ON requests BEGIN SELECT RAISE(ABORT, 'synthetic_fault'); END;");
    const envelope = command(f.admin.privateKey);
    assert.throws(() => f.a.execute(envelope), /synthetic_fault/);
    assert.equal(f.list().count, 0);
    f.a.db.exec('DROP TRIGGER synthetic_fault');
    assert.equal(f.a.execute(envelope).email, 'fixture@example.invalid');
    assert.equal(f.list().count, 1);
  });

  test('two independent SQLite writers compete for the last global slot', async (t) => {
    const f = fixture(t);
    for (let i = 0; i < CAPACITY - 1; i++) f.issue('fixture' + i + '@example.invalid');
    const workers = ['left@example.invalid', 'right@example.invalid'].map((email) =>
      new Worker(__filename, { workerData: {
        filename: f.filename, envelope: command(f.admin.privateKey, { email }),
        adminPublic: f.admin.publicKey.export({ type: 'spki', format: 'pem' }),
        authorityPrivate: f.service.privateKey.export({ type: 'pkcs8', format: 'pem' }),
      } }));
    const states = workers.map((worker) => {
      let onReady, onResult, rejectReady, rejectResult;
      const ready = new Promise((resolve, reject) => { onReady = resolve; rejectReady = reject; });
      const result = new Promise((resolve, reject) => { onResult = resolve; rejectResult = reject; });
      worker.on('message', (message) => message.ready ? onReady() : onResult(message));
      worker.on('error', (err) => { rejectReady(err); rejectResult(err); });
      worker.on('exit', (code) => {
        if (code !== 0) { const e = new Error('worker exited ' + code); rejectReady(e); rejectResult(e); }
      });
      return { ready, result };
    });
    try {
      await Promise.all(states.map(s => s.ready));
      for (const worker of workers) worker.postMessage('go');
      const outcomes = await Promise.all(states.map(s => s.result));
      assert.equal(outcomes.filter(x => x.result).length, 1);
      assert.equal(outcomes.filter(x => x.error === 'capacity_reached').length, 1);
      assert.equal(f.list().count, CAPACITY);
      assert.throws(() => f.issue('overflow@example.invalid'), /capacity_reached/);
      assert.ok(f.issue('fixture0@example.invalid', 120).expires > NOW + 30 * DAY);
      assert.equal(f.list().count, CAPACITY);
    } finally {
      await Promise.all(workers.map(worker => worker.terminate()));
    }
  });
}
