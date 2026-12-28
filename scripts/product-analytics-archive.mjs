// Owner-only archive, separate from 30/90-day live analytics.
// Per-account/day keys remain at the authority; OneDrive receives ciphertext.
// A withdrawal removes the active decryption capability even while owner
// devices are offline. Recovery history is subject to provider retention.
const DAY=86400000;
const hex=b=>Array.from(new Uint8Array(b),v=>v.toString(16).padStart(2,'0')).join('');
const bytes=s=>Uint8Array.from(s.match(/../g),v=>parseInt(v,16));
const random=n=>hex(crypto.getRandomValues(new Uint8Array(n)));
const encoder=new TextEncoder();
const domain='skolary-analytics-archive-v1';
export function createAnalyticsArchive({storage,enabled,clock,requireCurrent,scheduleCleanup,METRICS}) {
 const sql=storage.sql,rows=(q,...v)=>sql.exec(q,...v).toArray(),today=()=>Math.floor(clock()/DAY);
 const exists=()=>rows("SELECT name FROM sqlite_master WHERE type='table' AND name='product_archive_keys_v1'").length===1;
 const active=' JOIN product_archive_grants_v1 g ON g.seat=k.seat AND g.revision=k.revision JOIN product_analytics_choice_v1 c ON c.seat=k.seat AND c.revision=g.revision';
 const eligible=' FROM product_daily_v1 d JOIN product_archive_grants_v1 g ON g.seat=d.seat AND d.day>=g.first_day JOIN product_analytics_choice_v1 c ON c.seat=d.seat AND c.revision=g.revision JOIN account_bindings b ON b.seat=d.seat JOIN recipients r ON r.seat=d.seat JOIN permanent_approvals p ON p.seat=d.seat WHERE d.retention_days=90 AND d.day+d.retention_days>?';
 function initialize(){
  if(!enabled)return;
  sql.exec('CREATE TABLE IF NOT EXISTS product_archive_grants_v1 (seat INTEGER PRIMARY KEY CHECK(seat BETWEEN 1 AND 100), revision TEXT NOT NULL, first_day INTEGER NOT NULL) STRICT');
  sql.exec('CREATE TABLE IF NOT EXISTS product_archive_keys_v1 (seat INTEGER NOT NULL CHECK(seat BETWEEN 1 AND 100), day INTEGER NOT NULL, revision TEXT NOT NULL, id TEXT NOT NULL UNIQUE, secret TEXT NOT NULL, PRIMARY KEY(seat,day,revision)) STRICT');
 }
 function erase(seat){if(exists()){sql.exec('DELETE FROM product_archive_keys_v1 WHERE seat=?',seat);sql.exec('DELETE FROM product_archive_grants_v1 WHERE seat=?',seat);}}
 // A pause rotates upload authority without changing the historical grant.
 function rotate(seat,previous,next){
   if(!exists()||!previous)return;
   sql.exec('UPDATE product_archive_keys_v1 SET revision=? WHERE seat=? AND revision=?',next,seat,previous);
   sql.exec('UPDATE product_archive_grants_v1 SET revision=? WHERE seat=? AND revision=?',next,seat,previous);
 }
 function prune(){if(exists())sql.exec('DELETE FROM product_archive_keys_v1 WHERE day+365<=?',today());}
 function nextDeadline(){if(!exists())return null;const day=rows('SELECT min(day+365) AS n FROM product_archive_keys_v1')[0].n;return day===null?null:day*DAY;}
 function grant(seat,revision){
  if(!enabled)throw new Error('analytics_archive_disabled');
  const current=rows('SELECT revision,first_day FROM product_archive_grants_v1 WHERE seat=?',seat)[0];
  if(current?.revision===revision)return false;
  erase(seat);
  sql.exec('INSERT INTO product_archive_grants_v1(seat,revision,first_day) VALUES (?,?,?)',seat,revision,today()+1);
  return true;
 }
 function check(){requireCurrent();if(!enabled||!exists())throw new Error('analytics_archive_disabled');}
 function status(){
  requireCurrent();
  if(!enabled||!exists())return {v:1,enabled:false,today:today(),availableDays:[],keyDays:[],grants:[]};
  const day=today();
  return {v:1,enabled:true,today:day,
   availableDays:rows('SELECT DISTINCT d.day'+eligible+' AND d.day BETWEEN ? AND ? ORDER BY d.day',day,day-89,day-2).map(r=>r.day),
   keyDays:rows('SELECT DISTINCT k.day FROM product_archive_keys_v1 k'+active+' WHERE k.day+365>? ORDER BY k.day',day).map(r=>r.day),
   grants:rows('SELECT b.oid,g.revision,g.first_day AS firstDay FROM product_archive_grants_v1 g JOIN product_analytics_choice_v1 c ON c.seat=g.seat AND c.revision=g.revision JOIN account_bindings b ON b.seat=g.seat JOIN permanent_approvals p ON p.seat=g.seat ORDER BY b.oid')};
 }
 function validDay(day,maximumAge){return Number.isSafeInteger(day)&&day>=today()-maximumAge+1&&day<=today()-2;}
 function keys(day){
  check();
  if(!validDay(day,365))throw new Error('analytics_archive_day');
  return {v:1,day,keys:rows('SELECT k.id,k.secret FROM product_archive_keys_v1 k'+active+' WHERE k.day=? AND k.day+365>? ORDER BY k.id',day,today())};
 }
 async function exportDay(day){
  check();if(!validDay(day,90))throw new Error('analytics_archive_day');
  // The ingestion window is today/yesterday. A closed day cannot change
  // except for account erasure, which removes its encryption key.
  if(scheduleCleanup)await scheduleCleanup((day+365)*DAY);
  const items=storage.transactionSync(()=>{
   check();if(!validDay(day,90))throw new Error('analytics_archive_day');
   const found=rows('SELECT d.seat,g.revision,r.email,b.oid,d.installation_tag AS installation,d.platform,d.build,d.device,d.channel,'+METRICS.map(k=>'d.'+k).join(',')+eligible+' AND d.day=? ORDER BY d.seat,d.installation_tag,d.platform,d.build',today(),day);
   const grouped=new Map();
   for(const {seat,revision,email,oid,...report} of found){
    if(!grouped.has(seat))grouped.set(seat,{seat,revision,email,oid,reports:[]});
    grouped.get(seat).reports.push(report);
   }
   return [...grouped.values()].map(({seat,revision,email,oid,reports})=>{
    let key=rows('SELECT id,secret FROM product_archive_keys_v1 WHERE seat=? AND day=? AND revision=?',seat,day,revision)[0];
    if(!key){key={id:random(16),secret:random(32)};sql.exec('INSERT INTO product_archive_keys_v1(seat,day,revision,id,secret) VALUES (?,?,?,?,?)',seat,day,revision,key.id,key.secret);}
    return {key,plain:{v:1,day,email,oid,reports}};
   });
  });
  await storage.sync();
  const blocks=[];
  for(const {key,plain} of items){
   const nonce=crypto.getRandomValues(new Uint8Array(12));
   const secret=await crypto.subtle.importKey('raw',bytes(key.secret),'AES-GCM',false,['encrypt']);
   const ciphertext=await crypto.subtle.encrypt({name:'AES-GCM',iv:nonce,additionalData:encoder.encode(JSON.stringify([domain,day,key.id]))},secret,encoder.encode(JSON.stringify(plain)));
   blocks.push({id:key.id,nonce:hex(nonce),ciphertext:hex(ciphertext)});
  }
  check();
  const current=new Set(keys(day).keys.map(k=>k.id));
  // Do not return blocks for a withdrawal that raced the export.
  return {v:1,day,blocks:blocks.filter(b=>current.has(b.id)).sort((a,b)=>a.id.localeCompare(b.id))};
 }
 return {initialize,erase,rotate,prune,nextDeadline,grant,status,keys,exportDay,enabled};
}
