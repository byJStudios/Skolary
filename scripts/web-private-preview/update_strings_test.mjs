import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
const source=await readFile(new URL('./update-strings.js',import.meta.url),'utf8');
const {updateLanguage,updateStrings}=await import('data:text/javascript;base64,'+Buffer.from(source).toString('base64'));
for(const lang of ['de','en','lb','ru','pl','tr','uk']){
 test('complete update and handoff catalog: '+lang,()=>{
  const keys=Object.keys(updateStrings('de'));
  assert.equal(keys.length,21);
  assert.deepEqual(Object.keys(updateStrings(lang)),keys);
  assert.ok(Object.values(updateStrings(lang)).every(x=>typeof x==='string'&&x.trim()));
  assert.equal(updateLanguage(lang+'-XX'),lang);
  assert.equal(updateLanguage(lang.toUpperCase()),lang);
 });
}
test('unknown or hostile language values fall back safely',()=>{
 for(const value of [undefined,null,42,'','fr','__proto__','constructor','<script>']) {
  assert.equal(updateLanguage(value),'de');
  assert.equal(updateStrings(value),updateStrings('de'));
 }
});
