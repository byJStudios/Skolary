/// Independent reader for the documented encrypted backup format v1.
/// Included in the portable export so it survives shutdown of every server.
/// No app credentials, remote calls, imports or writes to Skolary.
const offlineBackupReaderHtml = r'''<!doctype html>
<html lang="de">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; connect-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<title>Skolary - Offline-Sicherungsleser</title>
<style>
body{font:16px system-ui,sans-serif;max-width:720px;margin:2rem auto;padding:1rem;background:#fff;color:#152033}h1{font-size:1.75rem}label{display:block;margin:1rem 0}input,button{font:inherit;max-width:100%;padding:.55rem}button{background:#234e92;color:#fff;border:0;border-radius:6px;cursor:pointer;margin:.25rem}button:disabled{opacity:.5;cursor:default}#status{white-space:pre-wrap;overflow-wrap:anywhere}small{color:#495364}
</style>
<h1>Skolary - Offline-Sicherungsleser</h1>
<p>Eine mit Skolary erstellte verschl&uuml;sselte Sicherung kann hier ohne Microsoft-Konto, App-Installation oder Internetzugriff ge&ouml;ffnet werden. Das Sicherungskennwort ist erforderlich.</p>
<p>Die entschl&uuml;sselte JSON-Datei enth&auml;lt pers&ouml;nliche Schuldaten. Speichere sie nur an einem sicheren Ort. Dieses Werkzeug ver&auml;ndert keine Daten in Skolary.</p>
<label>Sicherungsdatei (.skolarybackup)<br><input type="file" id="file" accept=".skolarybackup,application/octet-stream"></label>
<label>Sicherungskennwort<br><input type="password" id="password" autocomplete="off" maxlength="1024"></label>
<button id="open">Entschl&uuml;sseln und pr&uuml;fen</button>
<button id="save" disabled>JSON speichern</button>
<button id="clear">Daten aus Ansicht entfernen</button>
<p id="status" role="status" aria-live="polite"></p>
<small>Format v1 &middot; AES-256-GCM / PBKDF2-HMAC-SHA-256 (600000 Iterationen) &middot; Alle Verarbeitung lokal im Browser.</small>
<script id="backup-core">
const FORMAT='skolary-school-backup-v1';
const MAX=16*1024*1024, MAX_PLAIN=11*1024*1024;
const TABLES=['subjects','grades','report_grades','attendance','school_schedule_templates','school_schedule_days','school_schedule_overrides','school_schedule_week_versions','school_schedule_history','school_subject_defaults','school_subject_labels','school_subject_colors','school_absence_intervals','school_assessments'].sort();
function exactKeys(v,keys){
 return v!==null && typeof v==='object' && !Array.isArray(v) &&
  Object.keys(v).sort().join('\u0000')===keys.slice().sort().join('\u0000');
}
function decodeField(s,min,max){
 if(typeof s!=='string'||s.length>Math.ceil(max/3)*4||
    !/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(s)){
  throw Error('Invalid encrypted field');
 }
 const bytes=Uint8Array.from(atob(s),x=>x.charCodeAt(0));
 if(bytes.length<min||bytes.length>max)throw Error('Invalid encrypted length');
 return bytes;
}
function canonicalTables(tables){
 if(!exactKeys(tables,TABLES))throw Error('Unsupported table schema');
 const result=Object.create(null);
 for(const table of TABLES){
  const rows=tables[table];
  if(!Array.isArray(rows))throw Error('Invalid rows');
  const encoded=[];
  for(const row of rows){
   if(row===null||typeof row!=='object'||Array.isArray(row))throw Error('Invalid row');
   const ordered=Object.create(null);
   for(const key of Object.keys(row).sort()){
    if(!/^[a-z][a-z0-9_]*$/.test(key))throw Error('Invalid column');
    const v=row[key];
    if(v!==null&&typeof v!=='string'&&!Number.isSafeInteger(v))throw Error('Unsupported value');
    ordered[key]=v;
   }
   encoded.push(JSON.stringify(ordered));
  }
  encoded.sort();
  result[table]=encoded.map(x=>JSON.parse(x));
 }
 return JSON.stringify(result);
}
async function decryptBackup(bytes,password){
 if(!(bytes instanceof Uint8Array)||!bytes.length||bytes.length>MAX||
    typeof password!=='string'||[...password].length<12||
    new TextEncoder().encode(password).length>1024||!globalThis.crypto?.subtle)throw Error('Invalid input or Web Crypto unavailable');
 const utf8=new TextEncoder(), text=new TextDecoder('utf-8',{fatal:true});
 const raw=JSON.parse(text.decode(bytes));
 if(!exactKeys(raw,['format','salt','nonce','ciphertext','tag'])||raw.format!==FORMAT)throw Error('Unknown format');
 const salt=decodeField(raw.salt,16,16), nonce=decodeField(raw.nonce,12,12);
 const ciphertext=decodeField(raw.ciphertext,1,MAX_PLAIN), tag=decodeField(raw.tag,16,16);
 const packed=new Uint8Array(ciphertext.length+tag.length);
 packed.set(ciphertext);packed.set(tag,ciphertext.length);
 const pw=utf8.encode(password);
 let plain;
 try{
  const material=await crypto.subtle.importKey('raw',pw,'PBKDF2',false,['deriveKey']);
  const key=await crypto.subtle.deriveKey({name:'PBKDF2',salt,iterations:600000,hash:'SHA-256'},material,{name:'AES-GCM',length:256},false,['decrypt']);
  plain=new Uint8Array(await crypto.subtle.decrypt({name:'AES-GCM',iv:nonce,additionalData:utf8.encode(FORMAT),tagLength:128},key,packed));
 }finally{pw.fill(0);}
 try{
  const document=JSON.parse(text.decode(plain));
  if(!exactKeys(document,['protocol','tenantId','userId','writer','writtenAt','fingerprint','tables'])||
     document.protocol!==1||document.tenantId!==FORMAT||document.writer!=='local-backup'||
     !/^school_[a-f0-9]{64}\.sqlite$/.test(document.userId)||
     typeof document.writtenAt!=='string'||!Number.isFinite(Date.parse(document.writtenAt))||
     !/^[a-f0-9]{64}$/.test(document.fingerprint))throw Error('Unknown inner format');
  const canonical=canonicalTables(document.tables);
  const digest=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',utf8.encode(canonical))),b=>b.toString(16).padStart(2,'0')).join('');
  if(digest!==document.fingerprint)throw Error('Fingerprint mismatch');
  // Return the authenticated original bytes, not a lossy serialization.
  return {bytes:plain,rows:Object.values(document.tables).reduce((n,rows)=>n+rows.length,0)};
 }catch(e){plain.fill(0);throw e;}
}
</script>
<script>
'use strict';
const file=document.getElementById('file'), pw=document.getElementById('password'), open=document.getElementById('open'), save=document.getElementById('save'), clear=document.getElementById('clear'), status=document.getElementById('status');
let result=null,busy=false,objectUrl=null;
function reset(){
 if(result)result.fill(0);result=null;save.disabled=true;
 if(objectUrl){URL.revokeObjectURL(objectUrl);objectUrl=null;}
}
clear.onclick=()=>{if(busy)return;reset();pw.value='';file.value='';status.textContent='Ansicht geleert.';};
file.onchange=()=>{reset();status.textContent='';};
open.onclick=async()=>{
 if(busy)return;reset();
 const selected=file.files[0];if(!selected||!pw.value){status.textContent='Datei und Kennwort ausw\u00e4hlen.';return;}
 if(!globalThis.crypto?.subtle){status.textContent='Dieser Browser stellt Web Crypto nicht bereit. Verwende einen aktuellen Browser mit lokalem Dateizugriff.';return;}
 if(!selected.size||selected.size>MAX){status.textContent='Dateigr\u00f6\u00dfe nicht unterst\u00fctzt.';return;}
 busy=true;open.disabled=true;file.disabled=true;pw.disabled=true;clear.disabled=true;status.textContent='Sicherung wird lokal gepr\u00fcft ...';
 try{
  const decoded=await decryptBackup(new Uint8Array(await selected.arrayBuffer()),pw.value);
  result=decoded.bytes;save.disabled=false;status.textContent='Sicherung entschl\u00fcsselt und Fingerabdruck gepr\u00fcft. '+decoded.rows+' Tabellenzeilen. JSON kann jetzt gespeichert werden.';
 }catch(_){status.textContent='Sicherung konnte nicht ge\u00f6ffnet werden. Pr\u00fcfe Kennwort, Dateiformat und Integrit\u00e4t.';}
 finally{pw.value='';busy=false;open.disabled=false;file.disabled=false;pw.disabled=false;clear.disabled=false;}
};
save.onclick=()=>{
 if(!result||busy)return;
 if(objectUrl)URL.revokeObjectURL(objectUrl);
 objectUrl=URL.createObjectURL(new Blob([result],{type:'application/json'}));
 const link=document.createElement('a');link.href=objectUrl;link.download='Skolary_Recovered_Records.json';document.body.appendChild(link);link.click();link.remove();
 status.textContent='Speicherung angefordert. Pr\u00fcfe die JSON-Datei im Download-Ordner.';
};
window.addEventListener('pagehide',reset);
</script>
</html>
''';
