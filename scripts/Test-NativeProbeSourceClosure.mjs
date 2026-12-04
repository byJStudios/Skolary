// Static closure check for the intentionally reduced native probe source copy.
import {readFileSync} from 'node:fs';
import {posix as path} from 'node:path';
import assert from 'node:assert/strict';
const build=readFileSync(new URL('./Build-NativeRevisionProbe.ps1',import.meta.url),'utf8');
const start=build.indexOf('$sourceFiles=@('),end=build.indexOf('$hashes=@(');
assert.ok(start>=0&&end>start,'Probe file manifest not found');
const entries=[...build.slice(start,end).matchAll(/'([^']+\.dart)'/g)].map(m=>m[1]);
const files=new Set(entries);
assert.equal(files.size,entries.length,'Duplicate source entry');
for(const f of files){
 const raw=readFileSync(new URL('../'+f,import.meta.url),'utf8');
 for(const statement of raw.matchAll(/^\s*(?:import|export|part(?: of)?)\s+([^;]+);/gm)){
  for(const p of statement[1].matchAll(/'([^']+\.dart)'/g)){
   if(p[1].includes(':'))continue;
   const dep=path.normalize(path.join(path.dirname(f),p[1]));
   assert.ok(files.has(dep),f+' requires missing '+dep);
  }
 }
}
console.log('NATIVE_PROBE_SOURCE_CLOSURE_OK | '+files.size+' Dart files');
