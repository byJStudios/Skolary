import {test} from 'node:test';
import assert from 'node:assert/strict';
import {handle,canonical,portalReleased} from './signature-portal-entry.mjs';
const root='https://skolary-signatures.pages.dev/';
test('rollback holding page contains no sign-in or redirect',async()=>{
 assert.equal(portalReleased,true);
 const r=handle(new Request(root),false);
 assert.equal(r.status,200);assert.equal(r.headers.get('location'),null);
 assert.match(await r.text(),/noch nicht freigeschaltet/);
 assert.equal(r.headers.get('cache-control'),'no-store');
});
test('production default redirects only to approved portal',()=>{
 const r=handle(new Request(root));
 assert.equal(r.status,302);assert.equal(r.headers.get('location'),canonical);
});
test('preview origins, arbitrary redirects, nonroot and writes denied',()=>{
 for(const r of [new Request('https://preview.skolary-signatures.pages.dev/'),new Request(root+'?next=https://other.invalid'),new Request(root+'oauth/callback'),new Request(root,{method:'POST'})]){
  assert.equal(handle(r,true).status,404);
 }
});
test('head requests redirect with no response body',async()=>{const r=handle(new Request(root,{method:'HEAD'}));assert.equal(r.status,302);assert.equal(r.headers.get('location'),canonical);assert.equal(await r.text(),'');});
