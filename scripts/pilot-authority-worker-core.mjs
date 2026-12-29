// Production-target protocol core; no deployment or real keys in this file.
// Uses standard WebCrypto and a SQLite Durable Object storage interface.
import {createAnalytics, validatePreference} from './product-analytics.mjs';
export const CAPACITY = 100;
export const DOMAIN = 'skolary-pilot-admin-v1';
export const ISSUER = 'skolary-pilot-authority-v1';
const MAX_AGE_MS = 5 * 60 * 1000;
const RECEIPT_RETENTION_MS = 2 * MAX_AGE_MS;
const DAY_MS = 86400000;
const encoder = new TextEncoder();
const decoder = new TextDecoder('utf-8', { fatal: true });

class AuthorityError extends Error {
  constructor(status, code) { super(code); this.status = status; }
}
const fail = (status, code) => { throw new AuthorityError(status, code); };
export function publicFailure(error) {
  return error instanceof AuthorityError
    ? { status: error.status, body: { error: error.message } }
    : { status: 503, body: { error: 'authority_unavailable' } };
}
const b64 = (bytes) => {
  const view = new Uint8Array(bytes);
  const chunks = [];
  for (let offset=0;offset<view.length;offset+=8192) {
    chunks.push(String.fromCharCode(...view.subarray(offset,offset+8192)));
  }
  return btoa(chunks.join('')).replaceAll('+','-').replaceAll('/','_').replace(/=+$/,'');
};

function decode(value, maximum) {
  if (typeof value !== 'string' || value.length > maximum ||
      !/^[A-Za-z0-9_-]+$/.test(value)) fail(400, 'invalid_encoding');
  let raw;
  try {
    raw = Uint8Array.from(atob(value.replaceAll('-', '+').replaceAll('_', '/')), c => c.charCodeAt(0));
  } catch { fail(400, 'invalid_encoding'); }
  if (b64(raw) !== value) fail(400, 'invalid_encoding');
  return raw;
}

async function keys(env) {
  try {
    const ownerPin = env.SKOLARY_OWNER_PUBLIC_KEY;
    const authorityPin = env.SKOLARY_AUTHORITY_PUBLIC_KEY;
    const ownerBytes = decode(ownerPin, 43);
    const authorityBytes = decode(authorityPin, 43);
    const previousPins = env.SKOLARY_AUTHORITY_PREVIOUS_PUBLIC_KEYS === undefined || env.SKOLARY_AUTHORITY_PREVIOUS_PUBLIC_KEYS === ''
      ? [] : JSON.parse(env.SKOLARY_AUTHORITY_PREVIOUS_PUBLIC_KEYS);
    if (!Array.isArray(previousPins) || previousPins.length > 3 ||
        previousPins.some(pin => decode(pin,43).length !== 32) ||
        new Set([ownerPin,authorityPin,...previousPins]).size !== previousPins.length+2) throw new Error('invalid keyring');
    const tenant = env.SKOLARY_TENANT;
    if (ownerBytes.length !== 32 || authorityBytes.length !== 32 ||
        ownerPin === authorityPin || typeof tenant !== 'string' || tenant.length < 1 ||
        tenant.length > 128) throw new Error('invalid configuration');
    const ownerKey = await crypto.subtle.importKey('raw', ownerBytes, 'Ed25519', false, ['verify']);
    const authorityKey = await crypto.subtle.importKey('raw', authorityBytes, 'Ed25519', false, ['verify']);
    const signingKey = await crypto.subtle.importKey('pkcs8',
      decode(env.SKOLARY_AUTHORITY_PRIVATE_KEY_PKCS8, 1024), 'Ed25519', false, ['sign']);
    // Fail closed on a wrong secret or stale public pin. Private key never leaves the runtime.
    const challenge = encoder.encode('skolary-authority-key-self-test-v1');
    const signed = await crypto.subtle.sign('Ed25519', signingKey, challenge);
    if (!await crypto.subtle.verify('Ed25519', authorityKey, signed, challenge)) {
      throw new Error('invalid configuration');
    }
    const permanentApprovals=env.SKOLARY_ADMISSION_ENABLED==='true';
    const directoryApprovals=env.SKOLARY_ADMISSION_DIRECTORY_ENABLED==='true';
    if(directoryApprovals&&(!permanentApprovals||env.SKOLARY_ADMISSION_WEB_BINDING_ENABLED==='true')) throw new Error('incompatible admission configuration');
    return { tenant, ownerPin, authorityPin, previousPins, ownerKey, signingKey, requireLegacyBootstrap: env.SKOLARY_REQUIRE_LEGACY_BOOTSTRAP === 'true', permanentApprovals, directoryApprovals };
  } catch { throw new Error('authority_configuration_invalid'); }
}

async function parseCommand(envelope, config, now) {
  if (!envelope || typeof envelope !== 'object' || Array.isArray(envelope) ||
      Object.keys(envelope).length !== 2) fail(400, 'invalid_envelope');
  const raw = decode(envelope.payload, 2048);
  const sig = decode(envelope.signature, 86);
  if (sig.length !== 64 || !await crypto.subtle.verify('Ed25519', config.ownerKey, sig, raw)) {
    fail(403, 'unauthorized');
  }
  let command;
  try { command = JSON.parse(decoder.decode(raw)); }
  catch { fail(400, 'invalid_command'); }
  if (!Array.isArray(command) || command.length !== 8) fail(400, 'invalid_command');
  const [version, domain, tenant, op, id, timestamp, email, days] = command;
  if (version !== 1 || domain !== DOMAIN || tenant !== config.tenant ||
      !['issue', 'list', 'migrate', 'snapshot', 'erase', 'approval_list', 'approval_snapshot', 'approve', 'approve_directory', 'revoke', 'analytics_summary', 'analytics_accounts', 'analytics_devices', 'analytics_owner_choice', 'analytics_confirm_prior', 'analytics_owner_choice_v2', 'analytics_confirm_prior_v2', 'analytics_dashboard', 'analytics_roster', 'analytics_confirm_prior_v3', 'analytics_erase_confirmed', 'analytics_archive_status', 'analytics_archive_day', 'analytics_archive_keys'].includes(op) || decode(id, 22).length !== 16 ||
      !Number.isSafeInteger(timestamp) || Math.abs(now - timestamp) > MAX_AGE_MS) {
    fail(403, 'invalid_or_expired_command');
  }
  if (['approval_list','approval_snapshot','approve','approve_directory','revoke'].includes(op) && !config.permanentApprovals) fail(503,'admission_unavailable');
  if ((op==='approve_directory'&&!config.directoryApprovals)||(op==='approve'&&config.directoryApprovals)) fail(503,'admission_unavailable');
  let migratedExpiry = null, directoryOid = null, directoryRevision = null;
  if (['issue','migrate','erase','approve','approve_directory','revoke'].includes(op)) {
    if (typeof email !== 'string' || email.length > 254 ||
        email !== email.trim().toLowerCase() ||
        !/^[^\s@]+@[^\s@]+\.[^\s@]+$/u.test(email)) {
      fail(400, 'invalid_recipient_or_duration');
    }
    if (op === 'issue') {
      if (!Number.isInteger(days) || days < 1 || days > 365) fail(400, 'invalid_recipient_or_duration');
    } else if (op === 'migrate') {
      migratedExpiry = await verifyLegacy(days, config, email, now);
    } else if (op === 'approve_directory') {
      if(!Array.isArray(days)||days.length!==2||!Number.isSafeInteger(days[0])||days[0]<0||
        typeof days[1]!=='string'||!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(days[1])||
        days[1]==='00000000-0000-0000-0000-000000000000') fail(400,'invalid_directory_approval');
      [directoryRevision,directoryOid]=days;
    } else if (op === 'approve' || op === 'revoke') {
      if (!Number.isSafeInteger(days) || days < 0) fail(400,'invalid_approval_revision');
    } else if (decode(days,43).length !== 32) {
      fail(400, 'invalid_erasure_confirmation');
    }
  } else if(['analytics_devices','analytics_owner_choice','analytics_confirm_prior','analytics_owner_choice_v2','analytics_confirm_prior_v2','analytics_confirm_prior_v3','analytics_erase_confirmed'].includes(op)){
    const confirm=['analytics_confirm_prior','analytics_confirm_prior_v2','analytics_confirm_prior_v3','analytics_erase_confirmed'].includes(op);
    const rangeDevice=op==='analytics_devices'&&Array.isArray(days);
    if(rangeDevice&&(days.length!==2||![7,30,90].includes(days[1])))fail(400,'invalid_analytics_range');
    const oid=(confirm||rangeDevice)&&Array.isArray(days)?days[0]:days;
    if(confirm&&(!Array.isArray(days)||days.length!==2||
       !(days[1]===null||(typeof days[1]==='string'&&/^[a-f0-9]{32}$/.test(days[1])))))fail(400,'invalid_analytics_choice');
    if(typeof email!=='string'||email.length>254||email!==email.trim().toLowerCase()||!/^[^\s@]+@[^\s@]+\.[^\s@]+$/u.test(email)||
      typeof oid!=='string'||!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(oid))fail(400,'invalid_analytics_account');
  } else if(['analytics_archive_day','analytics_archive_keys'].includes(op)) {
    if(email!==null||!Number.isSafeInteger(days)||days<0)fail(400,'invalid_analytics_archive_day');
  } else if(['analytics_summary','analytics_accounts','analytics_dashboard'].includes(op)) {
    if(email!==null||!(days===null||[7,30,90].includes(days)))fail(400,'invalid_analytics_range');
  } else if (email !== null || days !== null) {
    fail(400, 'invalid_command');
  }
  const hash = b64(await crypto.subtle.digest('SHA-256', raw));
  return { op, id, timestamp, email, days, migratedExpiry, directoryOid, directoryRevision, hash };
}

// Migration is an explicit, owner-authorized enrollment, not a legacy
// verification fallback. The original signed validity is preserved.
async function verifyLegacy(code, config, email, now) {
  try {
    if (typeof code !== 'string' || code.length > 1200) throw new Error();
    const parts = code.split('.');
    if (parts.length !== 2) throw new Error();
    const raw = decode(parts[0], 1024);
    const signature = decode(parts[1], 86);
    if (signature.length !== 64 || !await crypto.subtle.verify('Ed25519', config.ownerKey, signature, raw)) throw new Error();
    const payload = JSON.parse(decoder.decode(raw));
    if (!payload || Object.keys(payload).length !== 6 || payload.v !== 1 ||
        payload.tenant !== config.tenant || payload.email !== email ||
        decode(payload.id, 22).length !== 16 || !Number.isSafeInteger(payload.issued) ||
        !Number.isSafeInteger(payload.expires) || payload.issued < 0 ||
        payload.issued > now || payload.expires <= now || payload.expires <= payload.issued ||
        payload.expires - payload.issued > 365 * DAY_MS) throw new Error();
    return payload.expires;
  } catch { fail(403, 'legacy_invitation_invalid'); }
}

export async function createRegistry(storage, env, clock = Date.now, scheduleReceiptCleanup = null) {
  const config = await keys(env);
  const sql = storage.sql;
  const rows = (query, ...values) => sql.exec(query, ...values).toArray();
  const history = JSON.stringify(config.previousPins);
  const requireCurrentConfiguration = () => {
    const pinned = rows('SELECT tenant, owner_pin, authority_pin, previous_pins FROM configuration WHERE id=1')[0];
    if (!pinned || pinned.tenant !== config.tenant || pinned.owner_pin !== config.ownerPin ||
        pinned.authority_pin !== config.authorityPin || pinned.previous_pins !== history) {
      fail(503, 'registry_configuration_mismatch');
    }
  };
  storage.transactionSync(() => {
    sql.exec("CREATE TABLE IF NOT EXISTS configuration (id INTEGER PRIMARY KEY CHECK(id=1), tenant TEXT NOT NULL, owner_pin TEXT NOT NULL, authority_pin TEXT NOT NULL, previous_pins TEXT NOT NULL DEFAULT '[]') STRICT");
    if (!rows('PRAGMA table_info(configuration)').some(column => column.name === 'previous_pins')) {
      sql.exec("ALTER TABLE configuration ADD COLUMN previous_pins TEXT NOT NULL DEFAULT '[]'");
    }
    if (!rows('PRAGMA table_info(configuration)').some(column => column.name === 'write_after')) {
      sql.exec('ALTER TABLE configuration ADD COLUMN write_after INTEGER NOT NULL DEFAULT -1');
    }
    if (!rows('PRAGMA table_info(configuration)').some(column => column.name === 'approval_revision')) {
      sql.exec('ALTER TABLE configuration ADD COLUMN approval_revision INTEGER NOT NULL DEFAULT -1');
    }
    // Legacy tombstones preserve allocation history; explicit new approvals may reuse them.
    sql.exec('CREATE TABLE IF NOT EXISTS recipients (seat INTEGER PRIMARY KEY CHECK(seat BETWEEN 1 AND 100), email TEXT NOT NULL UNIQUE, issued INTEGER NOT NULL, expires INTEGER NOT NULL CHECK(expires>issued), license TEXT NOT NULL) STRICT');
    // Additive table; the historical recipients schema remains rollback-compatible.
    sql.exec('CREATE TABLE IF NOT EXISTS permanent_approvals (seat INTEGER PRIMARY KEY CHECK(seat BETWEEN 1 AND 100)) STRICT');
    // Separate immutable account bindings. No new seat is created by login.
    sql.exec('CREATE TABLE IF NOT EXISTS account_bindings (seat INTEGER PRIMARY KEY CHECK(seat BETWEEN 1 AND 100), oid TEXT NOT NULL UNIQUE) STRICT');
    sql.exec('CREATE TABLE IF NOT EXISTS requests (id TEXT PRIMARY KEY NOT NULL, request_hash TEXT NOT NULL, result TEXT NOT NULL, created INTEGER NOT NULL DEFAULT 0) STRICT');
    if (!rows('PRAGMA table_info(requests)').some(column => column.name === 'created')) {
      sql.exec('ALTER TABLE requests ADD COLUMN created INTEGER NOT NULL DEFAULT 0');
    }
    const pinned = rows('SELECT * FROM configuration WHERE id=1')[0];
    if (!pinned) {
      if (config.previousPins.length !== 0) throw new Error('registry_configuration_mismatch');
      sql.exec('INSERT INTO configuration (id,tenant,owner_pin,authority_pin,previous_pins) VALUES (1,?,?,?,?)',
        config.tenant,config.ownerPin,config.authorityPin,history);
    } else {
      if (pinned.tenant !== config.tenant || pinned.owner_pin !== config.ownerPin) throw new Error('registry_configuration_mismatch');
      if (pinned.authority_pin === config.authorityPin) {
        if (pinned.previous_pins !== history) throw new Error('registry_configuration_mismatch');
      } else {
        // Only a management-plane staged rollover with exact append-only
        // continuity is allowed. Old records and seats are untouched.
        const previous = JSON.parse(pinned.previous_pins);
        if (!Array.isArray(previous) || previous.includes(config.authorityPin) ||
            JSON.stringify([...previous,pinned.authority_pin]) !== history) throw new Error('registry_configuration_mismatch');
        sql.exec('UPDATE configuration SET authority_pin=?, previous_pins=? WHERE id=1',
          config.authorityPin,history);
      }
    }
    requireCurrentConfiguration();
    // One-time additive migration: only live, non-erased legacy approvals.
    if(config.permanentApprovals && rows('SELECT approval_revision FROM configuration WHERE id=1')[0].approval_revision===-1){
      sql.exec("INSERT OR IGNORE INTO permanent_approvals SELECT seat FROM recipients WHERE expires>? AND license<>'' AND email NOT LIKE '!erased:%'",clock());
      sql.exec('UPDATE configuration SET approval_revision=0 WHERE id=1');
    }
  });
  await storage.sync();

  const writeAfter = () => rows('SELECT write_after FROM configuration WHERE id=1')[0].write_after;
  const approvalRevision = () => rows('SELECT approval_revision FROM configuration WHERE id=1')[0].approval_revision;
  const bumpApprovalRevision = () => sql.exec('UPDATE configuration SET approval_revision=approval_revision+1 WHERE id=1 AND approval_revision>=0');
  const requireApprovalRevision = revision => { if(!config.permanentApprovals || approvalRevision()!==revision) fail(409,'registry_changed'); };
  const legacyRecord = ({approved,...record}) => record;
  const approvalRecord = ({seat,approved,...record}) => ({...record,approved:approved===1});
  const allocation = () => {
    const records = rows('SELECT r.seat,r.email,r.issued,r.expires,r.license,CASE WHEN p.seat IS NULL THEN 0 ELSE 1 END AS approved FROM recipients r LEFT JOIN permanent_approvals p ON r.seat=p.seat ORDER BY r.seat');
    if (records.length > CAPACITY || records.some((r,i)=>r.seat!==i+1)) fail(503,'registry_integrity_failure');
    const erased = r => r.email === '!erased:'+r.seat && r.issued === 0 && r.expires === 1 && r.license === '';
    if (records.some(r => !erased(r) && (!r.license || r.email.startsWith('!erased:')))) fail(503,'registry_integrity_failure');
    return {records, erased};
  };
  const nextReceiptDeadline = () => {
    requireCurrentConfiguration();
    const first = rows('SELECT min(created) AS first FROM requests')[0].first;
    return first === null ? null : first + RECEIPT_RETENTION_MS;
  };

  const requireAnalyticsAdmission = principal => {
    if(!config.directoryApprovals||principal?.tenant!==config.tenant||principal.member!==true||
      !Number.isSafeInteger(principal.expires)||principal.expires<=clock()||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(principal.oid??''))fail(403,'admission_denied');
    const {records,erased}=allocation();
    const bound=rows('SELECT seat FROM account_bindings WHERE oid=?',principal.oid)[0];
    const record=bound?records[bound.seat-1]:null;
    if(!record||erased(record)||record.approved!==1)fail(403,'admission_denied');
    return record.seat;
  };
  const analytics=await createAnalytics(storage,env,clock,requireCurrentConfiguration,requireAnalyticsAdmission,scheduleReceiptCleanup);
  return {
    nextReceiptDeadline,
    async analyticsPreference(principal,request) {
      if(!analytics)fail(404,'analytics_disabled');
      try{validatePreference(request);return await analytics.preference(principal,request);}
      catch(error){
        if(error?.message==='invalid_analytics_preference')fail(400,'invalid_analytics_preference');
        if(error?.message==='analytics_choice_changed')fail(409,'analytics_choice_changed');
        if(error?.message==='analytics_disabled')fail(503,'analytics_disabled');
        throw error;
      }
    },
    async ingestAnalytics(principal,report) {
      if(!analytics?.enabled)fail(404,'analytics_disabled');
      try{return await analytics.ingest(principal,report);}
      catch(error){
        if(error?.message==='invalid_analytics_report')fail(400,'invalid_analytics_report');
        if(error?.message==='analytics_consent_required')fail(403,'analytics_consent_required');
        if(error?.message==='analytics_detail_disabled')fail(403,'analytics_detail_disabled');
        if(error?.message==='analytics_daily_capacity')fail(429,'analytics_daily_capacity');
        throw error;
      }
    },
    async pruneAnalytics(){if(analytics)await analytics.prune();},
    analyticsEnabled:analytics?.enabled===true,
    nextCleanupDeadline() {
      const deadlines=[nextReceiptDeadline(),analytics?.nextDeadline()??null].filter(d=>d!==null);
      return deadlines.length?Math.min(...deadlines):null;
    },
    // Internal only: verified dedicated API token. Directory mode accepts only
    // an existing owner-approved object binding and a verified member claim.
    // Legacy first-binding behavior remains separately configured.
    async admitAccount(principal, login = null) {
      const now=clock();
      if(principal?.tenant!==config.tenant||
        !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(principal.oid??'')||
        !Number.isSafeInteger(principal.expires)||principal.expires<=now||
        (config.directoryApprovals&&(login!==null||principal.member!==true))||
        (login!==null&&(typeof login!=='string'||login!==login.trim().toLowerCase()||login.length>254||
        !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(login)))) fail(403,'admission_denied');
      const find = () => {
        requireCurrentConfiguration();
        const {records,erased}=allocation();
        const bindings=rows('SELECT seat,oid FROM account_bindings');
        if(bindings.some(b=>!records[b.seat-1]||erased(records[b.seat-1]))) fail(503,'registry_integrity_failure');
        const bound=bindings.find(b=>b.oid===principal.oid);
        if(!bound&&login===null)fail(403,config.directoryApprovals?'admission_denied':'admission_binding_required');
        const record=bound?records[bound.seat-1]:records.find(r=>!erased(r)&&r.email===login);
        if(!record||(config.permanentApprovals?record.approved!==1:record.expires<=clock())||erased(record)||
          bindings.some(b=>b.seat===record.seat&&b.oid!==principal.oid)) fail(403,'admission_denied');
        return record;
      };
      const record=find();
      const expires=config.permanentApprovals?now+DAY_MS:Math.min(record.expires,now+DAY_MS);
      const raw=encoder.encode(JSON.stringify({
        v:3,issuer:'skolary-pilot-account-grant-v1',id:b64(crypto.getRandomValues(new Uint8Array(16))),
        tenant:config.tenant,oid:principal.oid,issued:now,expires,
      }));
      const signature=await crypto.subtle.sign('Ed25519',config.signingKey,raw);
      storage.transactionSync(()=>{
        if(principal.expires<=clock()||expires<=clock()) fail(403,'admission_denied');
        const current=find();
        if(current.seat!==record.seat||current.license!==record.license) fail(409,'registry_changed');
        const binding=rows('SELECT oid FROM account_bindings WHERE seat=?',current.seat)[0];
        if(!binding) sql.exec('INSERT INTO account_bindings (seat,oid) VALUES (?,?)',current.seat,principal.oid);
      });
      await storage.sync();
      // Erasure/renewal during durability acknowledgement must not return a stale grant.
      if(principal.expires<=clock()||expires<=clock()||find().license!==record.license) fail(409,'registry_changed');
      return {grant:b64(raw)+'.'+b64(signature)};
    },
    async pruneReceipts() {
      const now = clock();
      if (!Number.isSafeInteger(now) || now < 0) fail(503, 'authority_unavailable');
      storage.transactionSync(() => {
        requireCurrentConfiguration();
        sql.exec('DELETE FROM requests WHERE created <= ?', now - RECEIPT_RETENTION_MS);
      });
      await storage.sync();
      return nextReceiptDeadline();
    },
    async execute(envelope) {
      const now = clock();
      if (!Number.isSafeInteger(now) || now < 0) fail(503, 'authority_unavailable');
      const cmd = await parseCommand(envelope, config, now);
      if(['analytics_accounts','analytics_devices','analytics_owner_choice','analytics_confirm_prior','analytics_owner_choice_v2','analytics_confirm_prior_v2','analytics_confirm_prior_v3','analytics_erase_confirmed'].includes(cmd.op)){
        if(!analytics?.detailEnabled)fail(503,'analytics_detail_disabled');
        requireCurrentConfiguration();
        if(cmd.op==='analytics_accounts')return analytics.accounts(cmd.days??7);
        const {records,erased}=allocation();
        const account=records.find(r=>r.email===cmd.email&&!erased(r)&&r.approved===1);
        const binding=account?rows('SELECT oid FROM account_bindings WHERE seat=?',account.seat)[0]:null;
        const confirm=['analytics_confirm_prior','analytics_confirm_prior_v2','analytics_confirm_prior_v3','analytics_erase_confirmed'].includes(cmd.op);
        const rangeDevice=cmd.op==='analytics_devices'&&Array.isArray(cmd.days);
        const oid=confirm||rangeDevice?cmd.days[0]:cmd.days;
        if(!binding||binding.oid!==oid)fail(403,'analytics_account_denied');
        if(cmd.op==='analytics_owner_choice'||cmd.op==='analytics_owner_choice_v2')return analytics.ownerChoice(account.seat,cmd.op.endsWith('_v2')?2:1);
        if(confirm){
          try{
            if(cmd.op==='analytics_erase_confirmed')return await analytics.eraseConfirmed(account.seat,cmd.days[1]);
            return await analytics.confirmPriorConsent(account.seat,cmd.days[1],cmd.op==='analytics_confirm_prior'?30:90,cmd.op==='analytics_confirm_prior_v3');}
          catch(error){if(error?.message==='analytics_choice_changed')fail(409,'analytics_choice_changed');throw error;}
        }
        return analytics.devices(account.email,binding.oid,account.seat,rangeDevice?cmd.days[1]:7);
      }
      if(['analytics_archive_status','analytics_archive_day','analytics_archive_keys'].includes(cmd.op)){
        if(!analytics?.detailEnabled)fail(503,'analytics_detail_disabled');
        requireCurrentConfiguration();
        if(cmd.op==='analytics_archive_status')return analytics.archive.status();
        if(!analytics.archive.enabled)fail(503,'analytics_archive_disabled');
        if(cmd.op==='analytics_archive_keys')return analytics.archive.keys(cmd.days);
        return await analytics.archive.exportDay(cmd.days);
      }
      if(cmd.op==='analytics_dashboard'||cmd.op==='analytics_roster'){
        if(!analytics?.detailEnabled)fail(503,'analytics_detail_disabled');
        requireCurrentConfiguration();
        if(cmd.op==='analytics_roster')return analytics.roster();
        const days=cmd.days??7;
        return {...analytics.summary(days),...analytics.dashboard(days),v:2};
      }
      if (cmd.op === 'analytics_summary') {
        if(!analytics)fail(503,'analytics_disabled');
        return analytics.summary(cmd.days??7);
      }
      if (cmd.op === 'snapshot' || cmd.op === 'approval_snapshot') {
        const permanent=cmd.op==='approval_snapshot';
        requireCurrentConfiguration();
        // One synchronous ordered read captures the complete allocation.
        const {records,erased}=allocation();
        const bindings=rows('SELECT seat,oid FROM account_bindings ORDER BY seat');
        if(bindings.some(b=>!records[b.seat-1]||erased(records[b.seat-1]))) fail(503,'registry_integrity_failure');
        const bindingMap=new Map(bindings.map(b=>[b.seat,b.oid]));
        const cutoff=writeAfter(),revision=approvalRevision();
        const hasErased=records.some(erased);
        const snapshotRows=records.map(r=>{
          if(erased(r))return {seat:r.seat,erased:true};
          const record=legacyRecord(r);
          if(bindingMap.has(r.seat))record.oid=bindingMap.get(r.seat);
          if(permanent)record.approved=r.approved===1;
          return record;
        });
        const raw = encoder.encode(JSON.stringify({
          v:permanent?4:bindings.length?3:hasErased?2:1, domain:'skolary-pilot-registry-backup-v1', tenant:config.tenant,
          created:clock(), capacity:CAPACITY, request:cmd.id,
          signer:config.authorityPin, records:snapshotRows,
        }));
        if (raw.length > 384 * 1024) fail(503,'registry_integrity_failure');
        const signature = await crypto.subtle.sign('Ed25519',config.signingKey,raw);
        requireCurrentConfiguration();
        if (Math.abs(clock()-cmd.timestamp)>MAX_AGE_MS) fail(403,'invalid_or_expired_command');
        if (writeAfter()!==cutoff||approvalRevision()!==revision||JSON.stringify(allocation().records)!==JSON.stringify(records)||JSON.stringify(rows('SELECT seat,oid FROM account_bindings ORDER BY seat'))!==JSON.stringify(bindings)) fail(409,'registry_changed');
        return {payload:b64(raw),signature:b64(signature)};
      }
      if (cmd.op === 'approval_list') {
        requireCurrentConfiguration();
        const {records,erased}=allocation();
        const users=records.filter(r=>!erased(r)).map(r=>{
          const record=approvalRecord(r);
          if(config.directoryApprovals)record.oid=rows('SELECT oid FROM account_bindings WHERE seat=?',r.seat)[0]?.oid??null;
          return record;
        }).sort((a,b)=>a.email.localeCompare(b.email));
        return {capacity:CAPACITY,count:users.length,revision:approvalRevision(),users};
      }
      if (cmd.op === 'list') {
        requireCurrentConfiguration();
        const {records,erased}=allocation();
        const users=records.filter(r=>!erased(r)).map(({seat,approved,...r})=>r).sort((a,b)=>a.email.localeCompare(b.email));
        const result={capacity:CAPACITY,count:records.length,users};
        if(records.length!==users.length) result.erased=records.length-users.length;
        return result;
      }
      if (cmd.op === 'revoke') {
        const result=storage.transactionSync(()=>{
          requireCurrentConfiguration();requireApprovalRevision(cmd.days);
          if(Math.abs(clock()-cmd.timestamp)>MAX_AGE_MS)fail(403,'invalid_or_expired_command');
          const current=rows('SELECT seat FROM recipients WHERE email=?',cmd.email)[0];
          if(!current)return {revoked:false};
          analytics?.releaseSeat(current.seat);
          sql.exec('DELETE FROM account_bindings WHERE seat=?',current.seat);
          sql.exec('DELETE FROM permanent_approvals WHERE seat=?',current.seat);
          sql.exec('UPDATE recipients SET email=?,issued=0,expires=1,license=? WHERE seat=?','!erased:'+current.seat,'',current.seat);
          sql.exec('DELETE FROM requests');
          // Legacy clients retain their original cooldown; new revision-bound
          // commands can immediately approve another account or re-add this one.
          sql.exec('UPDATE configuration SET write_after=max(write_after,?) WHERE id=1',clock()+MAX_AGE_MS);
          bumpApprovalRevision();
          return {revoked:true};
        });
        await storage.sync();return result;
      }
      if (cmd.op === 'approve' || cmd.op === 'approve_directory') {
        const directory=cmd.op==='approve_directory';
        // The v2 signed record is retained for old clients and backups, but its
        // expiration is never used as the new account approval expiration.
        const expires=now+365*DAY_MS;
        const raw=encoder.encode(JSON.stringify({v:2,issuer:ISSUER,id:b64(crypto.getRandomValues(new Uint8Array(16))),tenant:config.tenant,email:cmd.email,issued:now,expires}));
        const sig=await crypto.subtle.sign('Ed25519',config.signingKey,raw);
        const candidate={email:cmd.email,issued:now,expires,license:b64(raw)+'.'+b64(sig),approved:true};
        if(scheduleReceiptCleanup)await scheduleReceiptCleanup(now+RECEIPT_RETENTION_MS);
        const result=storage.transactionSync(()=>{
          requireCurrentConfiguration();
          if(Math.abs(clock()-cmd.timestamp)>MAX_AGE_MS)fail(403,'invalid_or_expired_command');
          sql.exec('DELETE FROM requests WHERE created <= ?',clock()-RECEIPT_RETENTION_MS);
          const prior=rows('SELECT request_hash,result FROM requests WHERE id=?',cmd.id)[0];
          if(prior){if(prior.request_hash!==cmd.hash)fail(409,'request_id_conflict');return JSON.parse(prior.result);}
          requireApprovalRevision(directory?cmd.directoryRevision:cmd.days);
          const {records,erased}=allocation();
          const existing=records.find(r=>!erased(r)&&r.email===cmd.email);
          const existingBinding=directory&&existing?rows('SELECT oid FROM account_bindings WHERE seat=?',existing.seat)[0]:null;
          if(directory){
            const otherBinding=rows('SELECT seat FROM account_bindings WHERE oid=?',cmd.directoryOid)[0];
            if((existingBinding&&existingBinding.oid!==cmd.directoryOid)||
              (otherBinding&&otherBinding.seat!==existing?.seat)) fail(409,'registry_changed');
          }
          let accepted;
          if(existing?.approved===1){
            accepted=approvalRecord(existing);
            if(directory&&!existingBinding){
              sql.exec('INSERT INTO account_bindings (seat,oid) VALUES (?,?)',existing.seat,cmd.directoryOid);
              bumpApprovalRevision();
            }
          }
          else {
            const seat=existing?.seat??records.find(erased)?.seat??records.length+1;
            if(seat>CAPACITY)fail(409,'capacity_reached');
            if(seat<=records.length){
              analytics?.releaseSeat(seat);
              sql.exec('DELETE FROM account_bindings WHERE seat=?',seat);
              sql.exec('UPDATE recipients SET email=?,issued=?,expires=?,license=? WHERE seat=?',candidate.email,candidate.issued,candidate.expires,candidate.license,seat);
            }else{
              sql.exec('INSERT INTO recipients (seat,email,issued,expires,license) VALUES (?,?,?,?,?)',seat,candidate.email,candidate.issued,candidate.expires,candidate.license);
            }
            sql.exec('INSERT OR IGNORE INTO permanent_approvals VALUES (?)',seat);
            if(directory)sql.exec('INSERT INTO account_bindings (seat,oid) VALUES (?,?)',seat,cmd.directoryOid);
            bumpApprovalRevision();
            accepted=candidate;
          }
          if(directory)accepted={...accepted,oid:cmd.directoryOid};
          sql.exec('INSERT INTO requests (id,request_hash,result,created) VALUES (?,?,?,?)',cmd.id,cmd.hash,JSON.stringify(accepted),clock());
          return accepted;
        });
        await storage.sync();requireCurrentConfiguration();
        const current=rows('SELECT r.license,r.seat FROM recipients r JOIN permanent_approvals p ON r.seat=p.seat WHERE r.email=?',cmd.email)[0];
        if(!current||current.license!==result.license||
          (directory&&(result.oid!==cmd.directoryOid||
            rows('SELECT oid FROM account_bindings WHERE seat=?',current.seat)[0]?.oid!==cmd.directoryOid)))fail(409,'registry_changed');
        return result;
      }
      if (cmd.op === 'erase') {
        requireCurrentConfiguration();
        const existing=rows('SELECT seat,email,license FROM recipients WHERE email=?',cmd.email)[0];
        if (!existing) return {erased:false};
        // Bind confirmation to the exact current license; stale confirmations
        // cannot erase a newly issued or renewed record.
        const digest=b64(await crypto.subtle.digest('SHA-256',encoder.encode(existing.license)));
        if (digest!==cmd.days) fail(409,'erasure_record_changed');
        storage.transactionSync(()=>{
          requireCurrentConfiguration();
          if (Math.abs(clock()-cmd.timestamp)>MAX_AGE_MS) fail(403,'invalid_or_expired_command');
          const current=rows('SELECT seat,email,license FROM recipients WHERE email=?',cmd.email)[0];
          if (!current || current.seat!==existing.seat || current.license!==existing.license) fail(409,'erasure_record_changed');
          analytics?.releaseSeat(current.seat);
          sql.exec('DELETE FROM account_bindings WHERE seat=?',current.seat);
          sql.exec('DELETE FROM permanent_approvals WHERE seat=?',current.seat);
          sql.exec('UPDATE recipients SET email=?,issued=0,expires=1,license=? WHERE seat=?','!erased:'+current.seat,'',current.seat);
          bumpApprovalRevision();
          // Receipts may contain the old identifying license. Drop them all
          // atomically and reject every pre-erasure signed issuance command,
          // including commands with a tolerated future timestamp.
          sql.exec('DELETE FROM requests');
          sql.exec('UPDATE configuration SET write_after=max(write_after,?) WHERE id=1',clock()+MAX_AGE_MS);
        });
        await storage.sync();
        return {erased:true};
      }

      // Sign a candidate before opening the synchronous transaction. No await
      // between the authoritative capacity read and writes; an uncommitted
      // candidate is never returned, stored in logs or exposed to the caller.
      const expires = cmd.migratedExpiry ?? now + cmd.days * DAY_MS;
      const raw = encoder.encode(JSON.stringify({
        v: 2, issuer: ISSUER, id: b64(crypto.getRandomValues(new Uint8Array(16))),
        tenant: config.tenant, email: cmd.email, issued: now, expires,
      }));
      const signature = await crypto.subtle.sign('Ed25519', config.signingKey, raw);
      const candidate = { email: cmd.email, issued: now, expires, license: b64(raw) + '.' + b64(signature) };
      // Arm cleanup before committing a new receipt. A failed scheduler
      // denies the write, rather than leaving an unbounded receipt lifetime.
      if (scheduleReceiptCleanup) await scheduleReceiptCleanup(now + RECEIPT_RETENTION_MS);
      const result = storage.transactionSync(() => {
        // A stale runtime must not write after a staged rollover.
        requireCurrentConfiguration();
        // Recheck freshness after asynchronous cryptography.
        if (Math.abs(clock() - cmd.timestamp) > MAX_AGE_MS) fail(403, 'invalid_or_expired_command');
        if (cmd.timestamp <= writeAfter() || clock() <= writeAfter()) fail(409,'erasure_write_cooldown');
        if (cmd.op === 'migrate' && expires <= clock()) fail(403, 'legacy_invitation_invalid');
        sql.exec('DELETE FROM requests WHERE created <= ?', clock() - RECEIPT_RETENTION_MS);
        const prior = rows('SELECT request_hash, result FROM requests WHERE id=?', cmd.id)[0];
        if (prior) {
          if (prior.request_hash !== cmd.hash) fail(409, 'request_id_conflict');
          return JSON.parse(prior.result);
        }
        const existing = rows('SELECT email, issued, expires, license FROM recipients WHERE email=?', cmd.email)[0];
        let accepted;
        if (existing) {
          accepted = existing.expires >= expires ? existing : candidate;
          if (accepted === candidate) {
            sql.exec('UPDATE recipients SET issued=?, expires=?, license=? WHERE email=?',
              candidate.issued, candidate.expires, candidate.license, cmd.email);
          }
        } else {
          const totals = rows('SELECT count(*) AS n, coalesce(max(seat), 0) AS max_seat FROM recipients')[0];
          if (totals.n !== totals.max_seat || totals.n > CAPACITY) fail(503, 'registry_integrity_failure');
          if (totals.n === CAPACITY) fail(409, 'capacity_reached');
          if (config.requireLegacyBootstrap && totals.n === 0 && cmd.op !== 'migrate') fail(409, 'legacy_bootstrap_required');
          sql.exec('INSERT INTO recipients VALUES (?, ?, ?, ?, ?)',
            totals.n + 1, cmd.email, candidate.issued, candidate.expires, candidate.license);
          accepted = candidate;
        }
        if(config.permanentApprovals&&cmd.op==='migrate')sql.exec('INSERT OR IGNORE INTO permanent_approvals SELECT seat FROM recipients WHERE email=?',cmd.email);
        bumpApprovalRevision();
        sql.exec('INSERT INTO requests (id, request_hash, result, created) VALUES (?, ?, ?, ?)', cmd.id, cmd.hash, JSON.stringify(accepted), clock());
        return accepted;
      });
      // Explicit durability acknowledgement before returning a signed code.
      await storage.sync();
      requireCurrentConfiguration();
      if(cmd.timestamp<=writeAfter()) fail(409,'registry_changed');
      return result;
    },
  };
}

function reply(status, body) {
  return new Response(JSON.stringify(body), { status, headers: {
    'content-type': 'application/json; charset=utf-8',
    'cache-control': 'no-store',
    'pragma': 'no-cache',
    'x-content-type-options': 'nosniff',
  } });
}

async function readEnvelope(request) {
  const declared = request.headers.get('content-length');
  if (declared !== null && (!/^\d+$/.test(declared) || Number(declared) > 4096)) {
    fail(413, 'request_too_large');
  }
  if (!request.body) fail(400, 'invalid_envelope');
  const reader = request.body.getReader();
  const bytes = new Uint8Array(4096);
  let length = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      if (length + value.byteLength > bytes.length) {
        await reader.cancel();
        fail(413, 'request_too_large');
      }
      bytes.set(value, length);
      length += value.byteLength;
    }
  } finally { reader.releaseLock(); }
  try { return JSON.parse(decoder.decode(bytes.subarray(0, length))); }
  catch { fail(400, 'invalid_envelope'); }
}

// Native admin only. No CORS, no redirects, no public listing or health endpoint.
export async function handleRequest(request, execute) {
  try {
    const url = new URL(request.url);
    if (url.protocol !== 'https:' || url.pathname !== '/v1/admin/execute' ||
        url.search || request.method !== 'POST') fail(404, 'not_found');
    if (request.headers.has('origin')) fail(403, 'browser_admin_not_supported');
    if (request.headers.get('content-type')?.split(';')[0].trim().toLowerCase() !== 'application/json') {
      fail(415, 'unsupported_media_type');
    }
    const envelope = await readEnvelope(request);
    const response = await execute(envelope);
    if (!response || ![200, 400, 403, 409, 503].includes(response.status)) {
      fail(503, 'authority_unavailable');
    }
    return reply(response.status, response.body);
  } catch (error) {
    const safe = publicFailure(error);
    return reply(safe.status, safe.body);
  }
}
