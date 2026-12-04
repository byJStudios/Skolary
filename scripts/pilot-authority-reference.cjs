// Isolated reference authority. No HTTP listener, production keys or live data.
// Node 24 built-ins only. Not imported by Flutter or deployed by Pages.
'use strict';
const { DatabaseSync } = require('node:sqlite');
const { createPublicKey, randomBytes, sign, verify } = require('node:crypto');

const CAPACITY = 100;
const DOMAIN = 'skolary-pilot-admin-v1';
const ISSUER = 'skolary-pilot-authority-v1';
const MAX_AGE_MS = 5 * 60 * 1000;
const DAY_MS = 86400000;
const b64 = (bytes) => Buffer.from(bytes).toString('base64url');

function bytes(encoded, maxLength) {
  if (typeof encoded !== 'string' || encoded.length > maxLength ||
      !/^[A-Za-z0-9_-]+$/.test(encoded)) throw new Error('invalid_encoding');
  const raw = Buffer.from(encoded, 'base64url');
  if (b64(raw) !== encoded) throw new Error('invalid_encoding');
  return raw;
}

function publicDer(key) {
  return createPublicKey(key).export({ type: 'spki', format: 'der' });
}

function parseCommand(envelope, { adminPublicKey, tenant, now }) {
  if (!envelope || typeof envelope !== 'object') throw new Error('unauthorized');
  const raw = bytes(envelope.payload, 2048);
  const signature = bytes(envelope.signature, 100);
  if (signature.length !== 64 || !verify(null, raw, adminPublicKey, signature)) {
    throw new Error('unauthorized');
  }
  let command;
  try { command = JSON.parse(raw.toString('utf8')); }
  catch { throw new Error('invalid_command'); }
  if (!Array.isArray(command) || command.length !== 8 ||
      !Buffer.from(JSON.stringify(command)).equals(raw)) {
    throw new Error('invalid_command');
  }
  const [version, domain, targetTenant, op, id, timestamp, email, days] = command;
  if (version !== 1 || domain !== DOMAIN || targetTenant !== tenant ||
      !['issue', 'list'].includes(op) || bytes(id, 22).length !== 16 ||
      !Number.isSafeInteger(timestamp) || Math.abs(now - timestamp) > MAX_AGE_MS) {
    throw new Error('invalid_or_expired_command');
  }
  if (op === 'issue') {
    if (typeof email !== 'string' || email.length > 254 ||
        email !== email.trim().toLowerCase() ||
        !/^[^\s@]+@[^\s@]+\.[^\s@]+$/u.test(email) ||
        !Number.isInteger(days) || days < 1 || days > 365) {
      throw new Error('invalid_recipient_or_duration');
    }
  } else if (email !== null || days !== null) {
    throw new Error('invalid_command');
  }
  return { op, id, email, days, payload: envelope.payload };
}

class PilotAuthority {
  constructor({ filename, adminPublicKey, authorityPrivateKey, tenant, clock = Date.now }) {
    if (adminPublicKey?.type !== 'public' || adminPublicKey.asymmetricKeyType !== 'ed25519' ||
        authorityPrivateKey?.type !== 'private' || authorityPrivateKey.asymmetricKeyType !== 'ed25519') {
      throw new Error('invalid_key_configuration');
    }
    const adminDer = adminPublicKey.export({ type: 'spki', format: 'der' });
    const authorityDer = publicDer(authorityPrivateKey);
    if (adminDer.equals(authorityDer)) throw new Error('authority_key_must_be_separate');
    if (typeof tenant !== 'string' || !tenant.length) throw new Error('invalid_tenant');
    this.adminPublicKey = adminPublicKey;
    this.authorityPrivateKey = authorityPrivateKey;
    this.tenant = tenant;
    this.clock = clock;
    this.db = new DatabaseSync(filename);
    try {
      this.db.exec('PRAGMA busy_timeout = 15000; PRAGMA synchronous = FULL;');
      this.db.exec(
        'CREATE TABLE IF NOT EXISTS configuration (id INTEGER PRIMARY KEY CHECK(id=1), tenant TEXT NOT NULL, admin_pin TEXT NOT NULL, authority_pin TEXT NOT NULL) STRICT;' +
        'CREATE TABLE IF NOT EXISTS recipients (email TEXT PRIMARY KEY NOT NULL, issued INTEGER NOT NULL, expires INTEGER NOT NULL CHECK(expires>issued), license TEXT NOT NULL) STRICT;' +
        'CREATE TABLE IF NOT EXISTS requests (id TEXT PRIMARY KEY NOT NULL, payload TEXT NOT NULL, result TEXT NOT NULL) STRICT;' +
        'CREATE TRIGGER IF NOT EXISTS recipients_capacity BEFORE INSERT ON recipients WHEN (SELECT count(*) FROM recipients) >= 100 BEGIN SELECT RAISE(ABORT, \'capacity_reached\'); END;'
      );
      this.db.prepare('INSERT OR IGNORE INTO configuration VALUES (1, ?, ?, ?)').run(tenant, b64(adminDer), b64(authorityDer));
      const config = this.db.prepare('SELECT * FROM configuration WHERE id=1').get();
      if (config.tenant !== tenant || config.admin_pin !== b64(adminDer) ||
          config.authority_pin !== b64(authorityDer)) throw new Error('registry_configuration_mismatch');
    } catch (error) {
      this.db.close();
      throw error;
    }
  }

  close() { this.db.close(); }

  execute(envelope) {
    const now = this.clock();
    if (!Number.isSafeInteger(now) || now < 0) throw new Error('invalid_clock');
    const command = parseCommand(envelope, {
      adminPublicKey: this.adminPublicKey, tenant: this.tenant, now,
    });
    if (command.op === 'list') {
      // One SQL statement yields a consistent snapshot. Never trust a client count.
      const users = this.db.prepare('SELECT email, issued, expires, license FROM recipients ORDER BY email').all();
      return { capacity: CAPACITY, count: users.length, users };
    }
    // BEGIN IMMEDIATE obtains a database writer lock, including other processes.
    // The trigger is an independent backstop. No signed token leaves before COMMIT.
    this.db.exec('BEGIN IMMEDIATE');
    try {
      const prior = this.db.prepare('SELECT payload, result FROM requests WHERE id=?').get(command.id);
      if (prior) {
        if (prior.payload !== command.payload) throw new Error('request_id_conflict');
        const result = JSON.parse(prior.result);
        this.db.exec('COMMIT');
        return result;
      }
      const existing = this.db.prepare('SELECT issued, expires, license FROM recipients WHERE email=?').get(command.email);
      const count = this.db.prepare('SELECT count(*) AS n FROM recipients').get().n;
      if (!existing && count >= CAPACITY) throw new Error('capacity_reached');
      const expires = Math.max(existing?.expires ?? 0, now + command.days * DAY_MS);
      let result;
      // Do not shorten a valid invitation. If no extension is necessary,
      // return the current license and record this idempotent request.
      if (existing && existing.expires === expires) {
        result = { email: command.email, issued: existing.issued, expires, license: existing.license };
      } else {
        const payload = {
          v: 2, issuer: ISSUER, id: b64(randomBytes(16)), tenant: this.tenant,
          email: command.email, issued: now, expires,
        };
        const raw = Buffer.from(JSON.stringify(payload));
        const license = b64(raw) + '.' + b64(sign(null, raw, this.authorityPrivateKey));
        result = { email: command.email, issued: now, expires, license };
        if (existing) {
          this.db.prepare('UPDATE recipients SET issued=?, expires=?, license=? WHERE email=?')
            .run(now, expires, license, command.email);
        } else {
          this.db.prepare('INSERT INTO recipients VALUES (?, ?, ?, ?)')
            .run(command.email, now, expires, license);
        }
      }
      this.db.prepare('INSERT INTO requests VALUES (?, ?, ?)').run(command.id, command.payload, JSON.stringify(result));
      this.db.exec('COMMIT');
      return result;
    } catch (error) {
      this.db.exec('ROLLBACK');
      throw error;
    }
  }
}

module.exports = { PilotAuthority, CAPACITY, DOMAIN, ISSUER, MAX_AGE_MS };
