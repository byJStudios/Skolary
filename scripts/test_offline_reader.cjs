'use strict';
const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm'),assert=require('node:assert/strict'),{webcrypto}=require('node:crypto');
async function main(){
 const dir=process.argv[2];if(!dir)throw Error('Fixture directory required');
 const html=fs.readFileSync(path.join(dir,'open-encrypted-backup.html'),'utf8');
 const match=html.match(/<script id="backup-core">([\s\S]*?)<\/script>/);
 assert(match);assert(html.includes("connect-src 'none'"));
 const context=vm.createContext({crypto:webcrypto,TextEncoder,TextDecoder,Uint8Array,atob,JSON,Number,Date,Object,Array,RegExp});
 vm.runInContext(match[1],context);
 const backup=new Uint8Array(fs.readFileSync(path.join(dir,'synthetic.skolarybackup')));
 const password='Synthetic reader fixture password';
 const result=await context.decryptBackup(backup,password);
 const document=JSON.parse(new TextDecoder().decode(result.bytes));
 assert.equal(result.rows,2);assert.equal(document.tables.grades[0].grade_tenths,17);
 assert.equal(document.tables.subjects[0].name,'Fixture - unicode: \u00e4\u00df \u2764');
 await assert.rejects(()=>context.decryptBackup(backup,'Incorrect synthetic password'));
 const tamper=JSON.parse(new TextDecoder().decode(backup));
 const tag=Buffer.from(tamper.tag,'base64');tag[0]^=1;tamper.tag=tag.toString('base64');
 await assert.rejects(()=>context.decryptBackup(new TextEncoder().encode(JSON.stringify(tamper)),password));
 await assert.rejects(()=>context.decryptBackup(new Uint8Array(0),password));
 await assert.rejects(()=>context.decryptBackup(backup,'short'));
 result.bytes.fill(0);
 console.log('OFFLINE_READER_OK | real Dart encrypted fixture | fingerprint | unicode | wrong password and tamper rejected');
}
main().catch(e=>{console.error(e);process.exitCode=1;});
