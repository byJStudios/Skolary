import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
const assets=path.dirname(fileURLToPath(import.meta.url));
const source=await readFile(path.join(assets,'worker-version.js'),'utf8');
const stringsSource=await readFile(path.join(assets,'update-strings.js'),'utf8');
const stringsUrl='data:text/javascript;base64,'+Buffer.from(stringsSource).toString('base64');
const manager=(await readFile(path.join(assets,'update-manager.js'),'utf8')).replace('"./update-strings.js"',JSON.stringify(stringsUrl));
const {workerVersion}=await import('data:text/javascript;base64,'+Buffer.from(source).toString('base64'));
const module2=await import('data:text/javascript;base64,'+Buffer.from(manager).toString('base64'));
for(const [name,fn] of [['handoff',workerVersion],['manager',module2.workerVersion]]){
 test(name+' accepts only a valid version and protocol',async()=>{
   const hash='a'.repeat(64);
   const worker={postMessage(message,ports){assert.deepEqual(message,{type:'SKOLARY_STATIC_VERSION'});ports[0].postMessage({version:hash});ports[0].close()}};
   assert.equal(await fn(worker,100),hash);
   assert.equal(await fn({postMessage(_,ports){ports[0].postMessage({version:'invalid'});ports[0].close()}},100),null);
 });
 test(name+' fails closed on missing worker, throw, and timeout',async()=>{
   assert.equal(await fn(null,10),null);
   assert.equal(await fn({postMessage(){throw Error('synthetic')}},10),null);
   assert.equal(await fn({postMessage(_,ports){ports[0].close()}},10),null);
 });
}