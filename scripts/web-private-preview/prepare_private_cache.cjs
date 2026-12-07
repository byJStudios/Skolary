const fs=require('node:fs'),path=require('node:path'),crypto=require('node:crypto');
const root=path.resolve(process.argv[2]||"");
const dist=path.join(root,'private-preview'),scope='/private-preview/';
const build=String(JSON.parse(fs.readFileSync(path.join(dist,'version.json'),'utf8')).build_number);
if(!/^[1-9][0-9]*$/.test(build))throw Error('Missing build marker');
for(const name of ['index.html','entry.js','storage-status.js','legal-receipts.js','school-storage-evidence.js','update-manager.js','update-strings.js','auth.js','flutter_bootstrap.js','main.dart.js','sqlite3.wasm','sqflite_sw.js','manifest.json','favicon.png','favicon.ico','favicon.svg','apple-touch-icon.png','icons/Icon-192.png','icons/Icon-512.png','icons/Icon-maskable-192.png','icons/Icon-maskable-512.png']){
 if(!fs.statSync(path.join(dist,name)).isFile())throw Error('Missing private asset '+name);
}
for(const name of ['skolary-auth/redirect.html','redirect.js','skolary-update/index.html','skolary-update/handoff.js','skolary-update/worker-version.js','skolary-update/update-strings.js','private-preview/update/index.html','private-preview/update/handoff.js','private-preview/update/worker-version.js','private-preview/update/update-strings.js']){
 if(!fs.statSync(path.join(root,name)).isFile())throw Error('Missing network-only auth callback asset');
}
const manifest=JSON.parse(fs.readFileSync(path.join(dist,'manifest.json'),'utf8'));
const expectedIcons=[['icons/Icon-192.png','192x192','any'],['icons/Icon-512.png','512x512','any'],['icons/Icon-maskable-192.png','192x192','maskable'],['icons/Icon-maskable-512.png','512x512','maskable']];
if(!Array.isArray(manifest.icons)||manifest.icons.length!==expectedIcons.length||
   expectedIcons.some(([src,sizes,purpose])=>!manifest.icons.some(i=>i.src===src&&i.sizes===sizes&&i.type==='image/png'&&i.purpose===purpose)))throw Error('Unexpected Skolary launcher icons');
const entry=path.join(dist,'entry.js');
let code=fs.readFileSync(entry,'utf8');
if(!code.includes('skolary-private-preview-v1')||!code.includes('await import("./auth.js");')||code.includes('pwa-register.js')||fs.existsSync(path.join(dist,'flutter_service_worker.js')))throw Error('Unexpected non-private or already transformed build');
code=code.replace('await import("./auth.js");','await import("./auth.js");\n    await import("./pwa-register.js");');
if(!code.includes('const expectedBuild = null;'))throw Error('Missing entry build guard');
code=code.replace('const expectedBuild = null;','const expectedBuild = '+JSON.stringify(build)+';');
fs.writeFileSync(entry,code);
const register=`import {startUpdateManager} from "./update-manager.js";
const root=document.documentElement;
if(!navigator.serviceWorker||!isSecureContext){root.dataset.pwaStatus="unsupported";}
else{
 const report=()=>{if(navigator.serviceWorker.controller)root.dataset.pwaStatus="ready";};
 navigator.serviceWorker.addEventListener("controllerchange",report);
 report();
 navigator.serviceWorker.register("/private-preview/skolary-private-sw.js",{scope:"/private-preview/",updateViaCache:"none"})
   .then(reg=>{startUpdateManager(reg);return navigator.serviceWorker.ready;}).then(report)
   .catch(()=>{if(!navigator.serviceWorker.controller)root.dataset.pwaStatus="failed";});
}
`;
fs.writeFileSync(path.join(dist,'pwa-register.js'),register);
function files(dir,rel=''){
 const result=[];
 for(const item of fs.readdirSync(dir,{withFileTypes:true})){
  const name=rel+item.name;
  if(item.name.startsWith('.')||item.name.endsWith('.map'))continue;
  if(item.isDirectory())result.push(...files(path.join(dir,item.name),name+'/'));
  else if(item.isFile())result.push(name);else throw Error('Unexpected non-regular asset');
 }
 return result;
}
const allowed=new Set(['index.html','manifest.json','flutter.js','flutter_bootstrap.js','main.dart.js','entry.js','storage-status.js','legal-receipts.js','school-storage-evidence.js','auth.js','pwa-register.js','update-manager.js','update-strings.js','favicon.png','favicon.ico','favicon.svg','apple-touch-icon.png','version.json','sqlite3.wasm','sqflite_sw.js']);
const records=files(dist).sort().filter(f=>allowed.has(f)||f.startsWith('assets/')||f.startsWith('canvaskit/')||f.startsWith('icons/')).map(name=>{
 const bytes=fs.readFileSync(path.join(dist,name));
 return {url:scope+name.split('/').map(encodeURIComponent).join('/'),integrity:'sha256-'+crypto.createHash('sha256').update(bytes).digest('base64'),bytes:bytes.length};
});
const policy=`const records=new Map(ASSETS.map(a=>[a.url,a.integrity]));
self.addEventListener("message",event=>{
 const port=event.ports[0];
 if(event.data?.type==="SKOLARY_STATIC_VERSION"&&port){
  port.postMessage({version:CACHE.slice(PREFIX.length),build:BUILD});
  return;
 }
 if(event.data?.type!=="SKOLARY_ACTIVATE_QUIESCENT"||!port)return;
 event.waitUntil((async()=>{
  let accepted=false;
  try{
   const source=event.source;
   const version=CACHE.slice(PREFIX.length);
   if(source?.type!=="window"||event.data.target!==version)return;
   const url=new URL(source.url);
   if(url.origin!==self.location.origin||url.pathname!=="/private-preview/update/"||url.searchParams.get("target")!==version)return;
   // Web Locks clientId and WindowClient.id are different namespaces in
   // Chromium. Verify ownership using two locks in the same namespace.
   const proof=event.data.proof;
   if(typeof proof!=="string"||! /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(proof))return;
   const ownsLock=async()=> {
    const state=await self.navigator.locks.query();
    const workspace=state.held.find(lock=>lock.name==="skolary-private-preview-v1"&&lock.mode==="exclusive");
    const witness=state.held.find(lock=>lock.name==="skolary-pwa-handoff:"+proof&&lock.mode==="exclusive");
    const portal=state.held.find(lock=>lock.name==="skolary-private-signature-portal-v1");
    return Boolean(workspace?.clientId&&witness?.clientId===workspace.clientId&&
      (!portal||(portal.mode==="exclusive"&&portal.clientId===workspace.clientId)));
   };
   if(!(await ownsLock()))return;
   const windows=await self.clients.matchAll({type:"window",includeUncontrolled:true});
   if(!windows.some(client=>client.id===source.id))return;
   if(windows.some(client=>client.id!==source.id&&new URL(client.url).pathname.startsWith("/private-preview/")))return;
   if(!(await ownsLock()))return;
   await self.skipWaiting();
   accepted=true;
  }catch{}finally{port.postMessage({accepted});}
 })());
});
// Cloudflare Pages canonicalizes index.html with HTTP 308. Fetch the
// canonical URL directly, but retain the manifest's stable cache key.
const shellKey="/private-preview/index.html";
const verifiedRequest=(key)=>new Request(key===shellKey?"/private-preview/":key,{cache:"reload",credentials:"omit",redirect:"error",integrity:records.get(key)});
const checkedFetch=async(key)=>{
 const response=await fetch(verifiedRequest(key));
 if(!response.ok||response.redirected)throw Error("Asset unavailable or redirected");
 return response;
};
// A navigation must never inherit a redirected response or its URL metadata.
const navigationResponse=response=>new Response(response.body,{status:response.status,statusText:response.statusText,headers:response.headers});
self.addEventListener("install",event=>{
 event.waitUntil((async()=>{
  const cache=await caches.open(CACHE);
  try{
   await cache.addAll(ASSETS.filter(a=>a.url!==shellKey).map(a=>verifiedRequest(a.url)));
   await cache.put(shellKey,await checkedFetch(shellKey));
  }catch(error){await caches.delete(CACHE);throw error;}
 })());
});
self.addEventListener("activate",event=>{
 event.waitUntil((async()=>{
  for(const name of await caches.keys())if(name.startsWith(PREFIX)&&name!==CACHE)await caches.delete(name);
  await self.clients.claim();
 })());
});
self.addEventListener("fetch",event=>{
 const req=event.request;
 if(req.method!=="GET")return;
 const url=new URL(req.url);
 if(url.origin!==self.location.origin||!url.pathname.startsWith("/private-preview/"))return;
 const entry=req.mode==="navigate"&&(url.pathname==="/private-preview/"||url.pathname==="/private-preview/index.html");
 if(url.search&&(!entry||[...url.searchParams.keys()].some(k=>k!=="utm_source"&&(k!=="view"||url.searchParams.get(k)!=="signatures"))))return;
 const key=entry?"/private-preview/index.html":url.pathname;
 if(!records.has(key))return;
 event.respondWith((async()=>{
  const cache=await caches.open(CACHE);
  const hit=await cache.match(key);
  if(hit&&!hit.redirected)return entry?navigationResponse(hit):hit;
  // Recover a missing or redirected static file only from the exact build.
  // Never mix an old app shell with arbitrary files from a newer deployment.
  try{
   const response=await checkedFetch(key);
   try{await cache.put(key,response.clone());}catch{}
   return entry?navigationResponse(response):response;
  }catch{return new Response("Skolary static asset unavailable",{status:503,headers:{"Content-Type":"text/plain; charset=utf-8"}});}
 })());
});
`;
const prefix='skolary-private-static-v1-';
const version=crypto.createHash('sha256').update(JSON.stringify(records)).update(build).update(policy).digest('hex');
fs.writeFileSync(path.join(dist,'skolary-private-sw.js'),'const BUILD='+JSON.stringify(build)+';\nconst PREFIX='+JSON.stringify(prefix)+';\nconst CACHE='+JSON.stringify(prefix+version)+';\nconst ASSETS='+JSON.stringify(records.map(({url,integrity})=>({url,integrity})))+';\n'+policy);
const evidence={version,assetCount:records.length,bytes:records.reduce((n,r)=>n+r.bytes,0),assets:records};
fs.writeFileSync(path.join(root,'private-static-cache-evidence.json'),JSON.stringify(evidence,null,2)+'\n');
console.log('PRIVATE_STATIC_CACHE_READY | '+records.length+' assets | '+evidence.bytes+' bytes | '+version);
