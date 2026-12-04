import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
// Load the exact browser module without changing package-wide module mode.
const source=await readFile(new URL('./storage-status.js',import.meta.url),'utf8');
const {createStorageStatus}=await import('data:text/javascript;base64,'+Buffer.from(source).toString('base64'));
test('unsupported and failed reads stay unknown',async()=>{
 const absent=JSON.parse(await createStorageStatus(undefined,()=>false).inspect());
 assert.deepEqual(absent,{persisted:null,usage:null,quota:null,canRequest:false,online:false});
 const failed=JSON.parse(await createStorageStatus({persisted:async()=>{throw Error()},estimate:async()=>{throw Error()},persist:async()=>{throw Error()}},()=>true).request());
 assert.equal(failed.persisted,null);assert.equal(failed.outcome,'error');
});
test('inspection does not ask permission; explicit request does',async()=>{
 let requests=0,held=false;
 const api=createStorageStatus({persisted:async()=>held,persist:async()=>{requests++;held=true;return true},estimate:async()=>({usage:42,quota:100})},()=>true);
 assert.equal(JSON.parse(await api.inspect()).persisted,false);
 assert.equal(requests,0);
 const result=JSON.parse(await api.request());
 assert.equal(requests,1);assert.equal(result.persisted,true);assert.equal(result.outcome,'granted');assert.equal(result.usage,42);
});
test('denial is not described as granted; invalid estimates ignored',async()=>{
 const result=JSON.parse(await createStorageStatus({persisted:async()=>false,persist:async()=>false,estimate:async()=>({usage:-1,quota:NaN})},()=>false).request());
 assert.equal(result.outcome,'denied');assert.equal(result.persisted,false);assert.equal(result.usage,null);assert.equal(result.quota,null);
});
test('grant result alone does not establish persisted state',async()=>{
 const result=JSON.parse(await createStorageStatus({persisted:async()=>false,persist:async()=>true},()=>true).request());
 assert.equal(result.outcome,'granted');assert.equal(result.persisted,false);
});
