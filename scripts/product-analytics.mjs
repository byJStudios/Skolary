// Development-only until separately approved and configured.
// No raw event payload, IP, token, OID, email or school content stored.
// v2 device metadata requires the separate detail activation gate.
import { createAnalyticsArchive } from './product-analytics-archive.mjs';
const DAY=86400000;
export const METRICS=Object.freeze(['opens','calendar','grades','absences','syncOk','syncError','updateOk','updateError']);
const platforms=['android','windows','web'];
const channels=['owner','public','windows','pwa','local'];
const validDevice=(device)=>typeof device==='string'&&/^[A-Za-z0-9][A-Za-z0-9 ._()+/-]{0,79}$/.test(device)&&device===device.trim();
const validChannel=(platform,channel)=>channels.includes(channel)&&(
 platform==='web'?channel==='pwa':platform==='windows'?['windows','local','owner'].includes(channel):['owner','public','local'].includes(channel));
const hex=bytes=>Array.from(new Uint8Array(bytes),b=>b.toString(16).padStart(2,'0')).join('');
const encoder=new TextEncoder();
export const utcDay=now=>Math.floor(now/DAY);
export function validateReport(report,now) {
 const detail=report?.v===2;
 const keys=['v','day','installation','platform','build','counts',...(detail?['device','channel']:[]),...(report&&Object.hasOwn(report,'consent')?['consent']:[])];
 if(!report||Array.isArray(report)||typeof report!=='object'||
   Object.keys(report).length!==keys.length||keys.some(k=>!Object.hasOwn(report,k))||
   (Object.hasOwn(report,'consent')&&(typeof report.consent!=='string'||!/^[a-f0-9]{32}$/.test(report.consent)))||![1,2].includes(report.v)||(detail&&(!validDevice(report.device)||!validChannel(report.platform,report.channel)))||!Number.isSafeInteger(report.day)||report.day<utcDay(now)-1||report.day>utcDay(now)||
   typeof report.installation!=='string'||!/^[a-f0-9]{32}$/.test(report.installation)||/^0+$/.test(report.installation)||
   !platforms.includes(report.platform)||!Number.isSafeInteger(report.build)||report.build<1||report.build>999999||
   !report.counts||Array.isArray(report.counts)||typeof report.counts!=='object'||
   Object.keys(report.counts).length!==METRICS.length||
   METRICS.some(k=>!Object.hasOwn(report.counts,k)||!Number.isSafeInteger(report.counts[k])||report.counts[k]<0||report.counts[k]>1000))
   throw new Error('invalid_analytics_report');
 return report;
}
export async function createAnalytics(storage,env,clock,requireCurrent,requireAdmitted,scheduleCleanup=null) {
 const enabled=env.SKOLARY_ANALYTICS_ENABLED==='true'&&
   env.SKOLARY_ADMISSION_ENABLED==='true'&&env.SKOLARY_ADMISSION_DIRECTORY_ENABLED==='true';
 const detailEnabled=enabled&&env.SKOLARY_ANALYTICS_DETAIL_ENABLED==='true';
 const sql=storage.sql,rows=(q,...v)=>sql.exec(q,...v).toArray();
 const exists=rows("SELECT name FROM sqlite_master WHERE type='table' AND name='product_daily_v1'").length===1;
 // No table creation or persistent data when disabled. After future
 // activation, retain cleanup/erasure even when ingestion is disabled.
 if(!enabled&&!exists)return null;
 const columns=METRICS.join(',');
 const consentExists=()=>rows("SELECT name FROM sqlite_master WHERE type='table' AND name='product_analytics_choice_v1'").length===1;
 const hasColumn=(table,column)=>rows('PRAGMA table_info('+table+')').some(c=>c.name===column);
 const choiceFor=seat=>rows('SELECT enabled,revision,coalesce(generation,revision) AS generation,changed,'+(hasColumn('product_analytics_choice_v1','retention_days')?'retention_days':'30 AS retention_days')+' FROM product_analytics_choice_v1 WHERE seat=?',seat)[0]??{enabled:0,revision:null,retention_days:30};
 const expiry=()=>hasColumn('product_daily_v1','retention_days')?'day+retention_days':'day+30';
 const preferenceResult=(c,v)=>({v,available:detailEnabled,enabled:c.enabled===1,revision:c.revision,...(v>=2?{retentionDays:c.retention_days}:{}),...(v===3?{generation:c.generation??null}:{})});
 const archive=createAnalyticsArchive({storage,enabled:detailEnabled&&env.SKOLARY_ANALYTICS_ARCHIVE_ENABLED==='true',clock,requireCurrent,scheduleCleanup,METRICS});
 const hasHistory=seat=>rows('SELECT 1 FROM product_daily_v1 WHERE seat=? LIMIT 1',seat).length||archive.hasData(seat);
 const deleteReports=seat=>{sql.exec('DELETE FROM product_daily_v1 WHERE seat=?',seat);archive.erase(seat);};
 const prune=()=>{sql.exec('DELETE FROM product_daily_v1 WHERE '+expiry()+'<=?',utcDay(clock()));archive.prune();};
 if(enabled)storage.transactionSync(()=>{
   requireCurrent();
   // Seat is an internal foreign reference to the existing registry, not
   // another account registry. It exists solely for capacity and erasure.
   // No extra secret/key lifecycle is needed for random installation IDs.
   sql.exec('CREATE TABLE IF NOT EXISTS product_daily_v1 (day INTEGER NOT NULL, seat INTEGER NOT NULL CHECK(seat BETWEEN 1 AND 100), installation_tag TEXT NOT NULL, platform TEXT NOT NULL, build INTEGER NOT NULL, '+METRICS.map(k=>k+' INTEGER NOT NULL CHECK('+k+' BETWEEN 0 AND 1000)').join(',')+', PRIMARY KEY(day,seat,installation_tag,platform,build)) STRICT');

   // Consent is a separate, minimal account-level record. Neither an
   // admission approval nor the owner analytics flag grants collection.
   sql.exec("CREATE TABLE IF NOT EXISTS product_analytics_choice_v1 (seat INTEGER PRIMARY KEY CHECK(seat BETWEEN 1 AND 100), enabled INTEGER NOT NULL CHECK(enabled IN (0,1)), revision TEXT NOT NULL, notice INTEGER NOT NULL CHECK(notice=1), changed INTEGER NOT NULL CHECK(changed>=0)) STRICT");
   if(!hasColumn('product_analytics_choice_v1','generation'))sql.exec('ALTER TABLE product_analytics_choice_v1 ADD COLUMN generation TEXT');
   const choiceColumns=new Set(rows('PRAGMA table_info(product_analytics_choice_v1)').map(c=>c.name));
   if(!choiceColumns.has('source'))sql.exec("ALTER TABLE product_analytics_choice_v1 ADD COLUMN source TEXT NOT NULL DEFAULT 'account' CHECK(source IN ('account','owner_attested'))");
   if(!choiceColumns.has('retention_days'))sql.exec('ALTER TABLE product_analytics_choice_v1 ADD COLUMN retention_days INTEGER NOT NULL DEFAULT 30 CHECK(retention_days IN (30,90))');
   if(!hasColumn('product_daily_v1','retention_days'))sql.exec('ALTER TABLE product_daily_v1 ADD COLUMN retention_days INTEGER NOT NULL DEFAULT 30 CHECK(retention_days IN (30,90))');
   if(detailEnabled){
     const columns=new Set(rows('PRAGMA table_info(product_daily_v1)').map(c=>c.name));
     if(!columns.has('upload_epoch'))sql.exec('ALTER TABLE product_daily_v1 ADD COLUMN upload_epoch TEXT');
     if(!columns.has('base_counts'))sql.exec('ALTER TABLE product_daily_v1 ADD COLUMN base_counts TEXT');
     if(!columns.has('device'))sql.exec("ALTER TABLE product_daily_v1 ADD COLUMN device TEXT NOT NULL DEFAULT ''");
     if(!columns.has('channel'))sql.exec("ALTER TABLE product_daily_v1 ADD COLUMN channel TEXT NOT NULL DEFAULT ''");
   }
   archive.initialize();
   prune();
 });
 await storage.sync();
 return {
   enabled,detailEnabled,archive,
   async preference(principal,request) {
     if(!consentExists())throw new Error('analytics_disabled');
     const result=storage.transactionSync(()=>{
       requireCurrent();
       const seat=requireAdmitted(principal);
       const current=choiceFor(seat);
       if(request.action==='get')return preferenceResult(current,request.v);
       if(request.action==='initialize'){
         // Owner confirmed prior basic consent for the existing users only.
         // No approval by inference for later admissions or reused seats.
         if(detailEnabled&&current.revision===null){
           const cutoff=Date.parse('2026-12-28T18:14:00Z');
           const member=rows('SELECT issued FROM recipients WHERE seat=?',seat)[0];
           if(member?.issued>0&&member.issued<=cutoff){
             const revision=hex(crypto.getRandomValues(new Uint8Array(16)));
             sql.exec("INSERT INTO product_analytics_choice_v1(seat,enabled,revision,notice,changed,source,retention_days) VALUES (?,1,?,1,?,'owner_attested',30)",seat,revision,clock());
           }
         }
         return preferenceResult(choiceFor(seat),request.v);
       }
       if(request.revision!==current.revision)throw new Error('analytics_choice_changed');
       if(request.enabled&&!detailEnabled)throw new Error('analytics_disabled');
       // Both legacy set and toggle control future collection only.
       if(current.revision===null){
         const revision=hex(crypto.getRandomValues(new Uint8Array(16)));
         sql.exec("INSERT INTO product_analytics_choice_v1(seat,enabled,revision,notice,changed,retention_days,source) VALUES (?,?,?,1,?,?,'account')",seat,Number(request.enabled),revision,clock(),request.enabled&&request.v>=2?90:30);
       }else if(current.enabled!==Number(request.enabled)){
         const next=hex(crypto.getRandomValues(new Uint8Array(16)));
         sql.exec("UPDATE product_analytics_choice_v1 SET generation=coalesce(generation,revision),enabled=?,revision=? WHERE seat=?",Number(request.enabled),next,seat);
       }else if(request.action==='set'&&request.enabled&&request.v>=2&&current.retention_days===30){
         // Explicit detail upgrade affects future days only.
         sql.exec("UPDATE product_analytics_choice_v1 SET retention_days=90,changed=?,source='account' WHERE seat=?",clock(),seat);
       }
       return preferenceResult(choiceFor(seat),request.v);
     });
     await storage.sync();
     return result;
   },
   ownerChoice(seat,v=1) {
     requireCurrent();
     if(!detailEnabled||!consentExists())throw new Error('analytics_disabled');
     const c=choiceFor(seat);
     return preferenceResult(c,v);
   },
   async confirmPriorConsent(seat,expectedRevision,retention=30,archiveRequested=false) {
     if(!detailEnabled||!consentExists()||(archiveRequested&&!archive.enabled))throw new Error('analytics_disabled');
     const result=storage.transactionSync(()=>{
       requireCurrent();
       const current=choiceFor(seat);
       // A fresh, explicit owner attestation of the account holder's request
       // is required. Compare the revision seen before confirmation, so a
       // concurrent or subsequent withdrawal always defeats stale commands.
       if(current.revision!==expectedRevision)throw new Error('analytics_choice_changed');
       if(current.enabled===1){
         const extended=retention>current.retention_days;
         if(extended)sql.exec("UPDATE product_analytics_choice_v1 SET retention_days=?,changed=?,source='owner_attested' WHERE seat=?",retention,clock(),seat);
         const archived=archiveRequested&&archive.grant(seat,current.generation);
         return {v:1,recorded:extended||archived,enabled:true};
       }
       const revision=hex(crypto.getRandomValues(new Uint8Array(16)));

       retention=Math.max(current.retention_days,retention);
       sql.exec("INSERT INTO product_analytics_choice_v1(seat,enabled,revision,notice,changed,source,retention_days) VALUES (?,1,?,1,?,'owner_attested',?) ON CONFLICT(seat) DO UPDATE SET generation=coalesce(generation,revision),enabled=1,revision=excluded.revision,notice=1,changed=excluded.changed,source='owner_attested',retention_days=excluded.retention_days",seat,revision,clock(),retention);
       if(archiveRequested)archive.grant(seat,current.generation??revision);
       return {v:1,recorded:true,enabled:true};
     });
     await storage.sync();
     return result;
   },
   async ingest(principal,report) {
     if(!enabled)throw new Error('analytics_disabled');
     validateReport(report,clock());
     if(!detailEnabled)throw new Error('analytics_detail_disabled');
     // A cryptographically random 128-bit client installation ID is the
     // high-entropy input. No raw ID, OID, email or IP enters SQLite.
     const installation=hex(await crypto.subtle.digest('SHA-256',encoder.encode(JSON.stringify(['skolary-analytics-v1',principal.tenant,principal.oid,report.installation]))));
     if(scheduleCleanup)await scheduleCleanup((report.day+30)*DAY);
     storage.transactionSync(()=>{
       requireCurrent();const seat=requireAdmitted(principal);validateReport(report,clock());
       const choice=choiceFor(seat);
       if(choice.enabled!==1||choice.revision!==report.consent)throw new Error('analytics_consent_required');
       prune();
       const args=[report.day,seat,installation,report.platform,report.build];
       const present=rows('SELECT * FROM product_daily_v1 WHERE day=? AND seat=? AND installation_tag=? AND platform=? AND build=?',...args)[0];
       if(!present&&rows('SELECT count(*) AS n FROM product_daily_v1 WHERE day=? AND seat=?',report.day,seat)[0].n>=24)
         throw new Error('analytics_daily_capacity');
       // Monotonic totals make retransmission and out-of-order arrival idempotent.
       const extra=report.v===2;
       // An older v1 retry cannot erase reported metadata.
       // A fresh revision starts an empty queue. Count only new events on
       // top of the last accepted totals for this installation/day/build.
       const baseline=present && (present.upload_epoch??choice.generation)!==choice.revision
         ? METRICS.map(k=>present[k]) : JSON.parse(present?.base_counts??'null');
       const totals=METRICS.map((k,i)=>Math.min(1000,(baseline?.[i]??0)+report.counts[k]));
       const fields=columns+',upload_epoch,base_counts,retention_days'+(extra?',device,channel':'');
       const updates='upload_epoch=excluded.upload_epoch,base_counts=excluded.base_counts,'+METRICS.map(k=>k+'=max('+k+',excluded.'+k+')').join(',')+
          (extra?',device=excluded.device,channel=excluded.channel':'');
       sql.exec('INSERT INTO product_daily_v1(day,seat,installation_tag,platform,build,'+fields+') VALUES ('+Array(8+METRICS.length+(extra?2:0)).fill('?').join(',')+') ON CONFLICT(day,seat,installation_tag,platform,build) DO UPDATE SET '+updates,...args,...totals,choice.revision,JSON.stringify(baseline),(choice.retention_days===90&&report.day>utcDay(choice.changed)?90:30),...(extra?[report.device,report.channel]:[]));
     });
     await storage.sync();
     return {accepted:true};
   },
   dashboard(days=7) {
     requireCurrent();
     if(!detailEnabled)throw new Error('analytics_detail_disabled');
     const day=utcDay(clock()),from=day-days+1;
     const filter=' FROM product_daily_v1 WHERE day BETWEEN ? AND ? AND '+expiry()+'>?';
     const activeAccounts=rows('SELECT count(DISTINCT seat) AS n'+filter,from,day,day)[0].n;
     const dailyRows=rows('SELECT day,count(DISTINCT seat) AS users,coalesce(sum(opens),0) AS opens'+filter+' GROUP BY day ORDER BY day',from,day,day);
     const byDay=new Map(dailyRows.map(r=>[r.day,r]));
     const daily=Array.from({length:days},(_,i)=>({... (byDay.get(from+i)??{day:from+i,users:0,opens:0})}));
     return {activeAccounts,daily};
   },
   roster() {
     requireCurrent();
     if(!detailEnabled)throw new Error('analytics_detail_disabled');
     return {v:1,accounts:rows('SELECT r.email,b.oid,coalesce(c.enabled,0) AS enabled,c.revision,coalesce(c.retention_days,30) AS retentionDays FROM recipients r JOIN permanent_approvals p ON p.seat=r.seat JOIN account_bindings b ON b.seat=r.seat LEFT JOIN product_analytics_choice_v1 c ON c.seat=r.seat ORDER BY r.email').map(({email,oid,enabled,revision,retentionDays})=>({email,oid,v:2,available:true,enabled:enabled===1,revision,retentionDays}))};
   },
   summary(days=7) {
     requireCurrent();
     const day=utcDay(clock()),from=day-days+1;
     const sums=METRICS.map(k=>'coalesce(sum('+k+'),0) AS '+k).join(',');
     const filter=' FROM product_daily_v1 WHERE day>=? AND day<=? AND '+expiry()+'>?';
     const aggregate=rows('SELECT count(DISTINCT installation_tag) AS installations,'+sums+filter,from,day,day)[0];
     const {installations,...counts}=aggregate;
     const byPlatform=rows('SELECT platform,count(DISTINCT installation_tag) AS installations'+filter+' GROUP BY platform ORDER BY platform',from,day,day);
     const byBuild=rows('SELECT build,count(DISTINCT installation_tag) AS installations'+filter+' GROUP BY build ORDER BY installations DESC,build DESC LIMIT 20',from,day,day);
     const distinctBuilds=rows('SELECT count(DISTINCT build) AS n'+filter,from,day,day)[0].n;
     return {v:1,days,installations,counts,byPlatform,byBuild,otherBuilds:Math.max(0,distinctBuilds-20)};
   },
   accounts(days=7) {
     requireCurrent();
     if(!detailEnabled)throw new Error('analytics_detail_disabled');
     const day=utcDay(clock());
     // Join current registry identity at read time. No identity duplicate.
     const accounts=rows('SELECT r.email,b.oid,count(DISTINCT d.installation_tag) AS installations,max(d.day) AS lastDay,sum(d.opens) AS opens FROM product_daily_v1 d JOIN recipients r ON r.seat=d.seat JOIN permanent_approvals p ON p.seat=d.seat JOIN account_bindings b ON b.seat=d.seat WHERE d.day BETWEEN ? AND ? AND d.day+d.retention_days>? GROUP BY d.seat,r.email,b.oid ORDER BY lastDay DESC,r.email',day-days+1,day,day);
     return {v:1,days,accounts};
   },
   devices(email,oid,seat,days=7) {
     requireCurrent();
     if(!detailEnabled)throw new Error('analytics_detail_disabled');
     const day=utcDay(clock());
     const sums=METRICS.map(k=>'sum('+k+') AS '+k).join(',');
     const data=rows('WITH recent AS (SELECT *,row_number() OVER (PARTITION BY installation_tag,platform ORDER BY day DESC,build DESC) AS rank FROM product_daily_v1 WHERE seat=? AND day BETWEEN ? AND ? AND day+retention_days>?), totals AS (SELECT installation_tag,platform,max(day) AS lastDay,'+sums+' FROM recent GROUP BY installation_tag,platform) SELECT t.platform,t.lastDay,r.build,r.device,r.channel,'+METRICS.map(k=>'t.'+k).join(',')+' FROM totals t JOIN recent r ON t.installation_tag=r.installation_tag AND t.platform=r.platform AND r.rank=1 ORDER BY t.lastDay DESC,t.platform,r.device,r.build DESC',seat,day-days+1,day,day);
     // No installation hashes in response. Identical models may appear twice.
     return {v:1,days,email,oid,devices:data.map(({platform,lastDay,build,device,channel,...counts})=>({platform,lastDay,build,device:device||null,channel:channel||null,counts}))};
   },
   releaseSeat(seat) {
     // Reusing a seat must neither destroy history nor transfer it.
     if(hasHistory(seat))throw new Error('analytics_history_present');
     if(consentExists())sql.exec('DELETE FROM product_analytics_choice_v1 WHERE seat=?',seat);
   },
   async eraseConfirmed(seat,expected) {
     const next=hex(crypto.getRandomValues(new Uint8Array(16)));
     const verify=()=>{
       const c=choiceFor(seat);
       if(c.enabled!==0||c.revision!==next||c.generation!==next||hasHistory(seat))throw new Error('analytics_erasure_unverified');
     };
     storage.transactionSync(()=>{
       requireCurrent();
       if(!expected||choiceFor(seat).revision!==expected)throw new Error('analytics_choice_changed');
       deleteReports(seat);
       sql.exec("UPDATE product_analytics_choice_v1 SET enabled=0,generation=?,revision=?,changed=?,retention_days=30,source='account' WHERE seat=?",next,next,clock(),seat);
       verify();
     });
     await storage.sync();
     verify();
     return {v:1,erased:true,enabled:false};
   },
   nextDeadline() {
     const first=rows('SELECT min('+expiry()+') AS first FROM product_daily_v1')[0].first;
     const deadlines=[first===null?null:first*DAY,archive.nextDeadline()].filter(d=>d!==null);
     return deadlines.length?Math.min(...deadlines):null;
   },
   async prune() {storage.transactionSync(()=>{requireCurrent();prune();});await storage.sync();},
 };
}
// HTTP boundary is deliberately separate from the admin and admission paths.
export function validatePreference(request){
 if(!request||typeof request!=='object'||Array.isArray(request)||![1,2,3].includes(request.v))throw new Error('invalid_analytics_preference');
 if((request.action==='get'||(request.v>=2&&request.action==='initialize'))&&Object.keys(request).length===2)return request;
 if((request.action==='set'||request.action==='toggle')&&Object.keys(request).length===4&&typeof request.enabled==='boolean'&&
    Object.hasOwn(request,'revision')&&(request.revision===null||(typeof request.revision==='string'&&/^[a-f0-9]{32}$/.test(request.revision))))return request;
 throw new Error('invalid_analytics_preference');
}
export async function handleAnalyticsRequest(request,enabled,ingest,clock=Date.now,preference=false) {
 const origin=request.headers.get('origin'),canonical='https://skolary-jstudios.pages.dev';
 const headers={'cache-control':'no-store','content-type':'application/json','x-content-type-options':'nosniff','vary':'Origin'};
 if(origin===canonical)headers['access-control-allow-origin']=canonical;
 const reply=(status,body)=>new Response(JSON.stringify(body),{status,headers});
 const url=new URL(request.url);
 if(url.protocol!=='https:'||url.pathname!==(preference?'/v1/analytics/preference':'/v1/analytics/daily')||url.search||(origin!==null&&origin!==canonical))return reply(403,{error:'analytics_denied'});
 if(!enabled)return reply(404,{error:'not_found'});
 if(request.method==='OPTIONS'&&origin===canonical&&request.headers.get('access-control-request-method')==='POST'&&
   (request.headers.get('access-control-request-headers')??'').split(',').map(s=>s.trim().toLowerCase()).every(s=>['authorization','content-type'].includes(s)))
   return new Response(null,{status:204,headers:{...headers,'access-control-allow-methods':'POST','access-control-allow-headers':'authorization, content-type'}});
 if(request.method!=='POST'||request.headers.get('content-type')?.split(';')[0].trim().toLowerCase()!=='application/json')return reply(400,{error:'invalid_analytics_report'});
 const auth=request.headers.get('authorization')??'';
 if(auth.length>16391||!/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(auth))return reply(403,{error:'analytics_denied'});
 if(!request.body)return reply(400,{error:'invalid_analytics_report'});
 const reader=request.body.getReader(),buffer=new Uint8Array(2048);let length=0,report;
 try {
   for(;;){const {done,value}=await reader.read();if(done)break;if(length+value.length>buffer.length){await reader.cancel();return reply(413,{error:'invalid_analytics_report'});}buffer.set(value,length);length+=value.length;}
   report=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(buffer.subarray(0,length)));
 }catch{return reply(400,{error:'invalid_analytics_report'});}finally{reader.releaseLock();}
 try{if(preference)validatePreference(report);else validateReport(report,clock());}
 catch{return reply(400,{error:preference?'invalid_analytics_preference':'invalid_analytics_report'});}
 try{
   const result=await ingest(auth.slice(7),report);
   return reply(result.status,result.body);
 }catch{return reply(503,{error:'analytics_unavailable'});}
}
