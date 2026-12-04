import test from 'node:test';
import assert from 'node:assert/strict';
import path from 'node:path';
import os from 'node:os';
import {mkdtemp,mkdir,writeFile,rm} from 'node:fs/promises';
import http from 'node:http';
import {createReviewServer,verifyReviewRoots,reviewRoute} from './review-server.mjs';

async function fixture(t){
  const root=await mkdtemp(path.join(os.tmpdir(),'skolary-review-'));
  t.after(()=>rm(root,{recursive:true,force:true}));
  const probe=path.join(root,'probe'),privateRoot=path.join(root,'private');
  async function asset(base,name,body){
    const target=path.join(base,name);
    await mkdir(path.dirname(target),{recursive:true});await writeFile(target,body);
  }
  for(const n of ['index.html','main.dart.js','auth.js','flutter_bootstrap.js','sqlite3.wasm','sqflite_sw.js'])await asset(probe,n,'probe:'+n);
  for(const n of ['private-preview/index.html','private-preview/main.dart.js','private-preview/auth.js','private-preview/skolary-private-sw.js','skolary-update/index.html','skolary-update/handoff.js','skolary-update/worker-version.js'])await asset(privateRoot,n,'private:'+n);
  for(const n of ['redirect.js','skolary-auth/redirect.html']){await asset(probe,n,'shared:'+n);await asset(privateRoot,n,'shared:'+n);}
  return {probe,privateRoot,asset};
}

test('disjoint route trees and root worker forbidden',()=>{
  const roots={probe:'probe',privateRoot:'private'};
  assert.deepEqual(reviewRoute('/',roots),['probe','/index.html']);
  assert.deepEqual(reviewRoute('/main.dart.js',roots),['probe','/main.dart.js']);
  assert.deepEqual(reviewRoute('/private-preview/',roots),['private','/private-preview/index.html']);
  assert.deepEqual(reviewRoute('/skolary-auth/redirect.html',roots),['private','/skolary-auth/redirect.html']);
  assert.equal(reviewRoute('/private-preview/../main.dart.js',roots),null);
  assert.equal(reviewRoute('/private-preview/..\\main.dart.js',roots),null);
  assert.equal(reviewRoute('/flutter_service_worker.js',roots),null);
  assert.equal(reviewRoute('/skolary-update/unknown',roots),null);
});

test('reject mismatched callbacks and root worker',async t=>{
  const f=await fixture(t);
  await verifyReviewRoots(f.probe,f.privateRoot);
  await f.asset(f.probe,'redirect.js','wrong');
  await assert.rejects(verifyReviewRoots(f.probe,f.privateRoot),/callback artifact mismatch/);
  await f.asset(f.probe,'redirect.js','shared:redirect.js');
  await f.asset(f.probe,'flutter_service_worker.js','unexpected');
  await assert.rejects(verifyReviewRoots(f.probe,f.privateRoot),/Root service worker forbidden/);
});

test('loopback HTTP serves only intended artifacts',async t=>{
  const f=await fixture(t);
  const server=await createReviewServer({probePath:f.probe,privatePath:f.privateRoot,hostHeader:'localhost:8765'});
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  t.after(()=>new Promise(resolve=>server.close(resolve)));
  async function get(url,method='GET',host='localhost:8765'){
    return new Promise((resolve,reject)=>{
      const req=http.request({hostname:'127.0.0.1',port:server.address().port,path:url,method,headers:{Host:host}},res=>{
        const chunks=[];res.on('data',v=>chunks.push(v));res.on('end',()=>resolve({status:res.statusCode,body:Buffer.concat(chunks).toString(),headers:res.headers}));
      });req.on('error',reject);req.end();
    });
  }
  assert.equal((await get('/')).body,'probe:index.html');
  assert.equal((await get('/private-preview/')).body,'private:private-preview/index.html');
  assert.equal((await get('/private-preview/main.dart.js')).body,'private:private-preview/main.dart.js');
  assert.equal((await get('/skolary-auth/redirect.html')).body,'shared:skolary-auth/redirect.html');
  assert.equal((await get('/private-preview/skolary-private-sw.js')).headers['cache-control'],'no-store');
  assert.equal((await get('/flutter_service_worker.js')).status,404);
  assert.equal((await get('/private-preview/%2e%2e%5cmain.dart.js')).status,404);
  assert.equal((await get('/','POST')).status,403);
  assert.equal((await get('/','GET','wrong.example')).status,403);
});
