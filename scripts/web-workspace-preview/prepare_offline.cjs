const fs=require('node:fs');
const path=require('node:path');
const crypto=require('node:crypto');
const root=path.resolve(process.argv[2]||"");
const required=['index.html','flutter_bootstrap.js','main.dart.js','storage-lock.js','sqlite3.wasm','sqflite_sw.js','manifest.json','icons/Icon-192.png','icons/Icon-512.png'];
for(const name of required)if(!fs.statSync(path.join(root,name)).isFile())throw Error('Missing fixture asset '+name);
const indexPath=path.join(root,'index.html');
let html=fs.readFileSync(indexPath,'utf8');
if(!html.includes('synthetische Workspace-Vorschau')||!html.includes('/storage-lock.js')||html.includes('pwa-register.js'))throw Error('Unexpected non-synthetic or already transformed entrypoint');
html=html.replace('</head>','<meta name="theme-color" content="#000000"><link rel="manifest" href="/manifest.json"><script type="module" src="/pwa-register.js"></script></head>');
fs.writeFileSync(indexPath,html);
const bootstrap=path.join(root,'flutter_bootstrap.js');
let code=fs.readFileSync(bootstrap,'utf8');
const footer=/_flutter\.loader\.load\(\{\s*serviceWorkerSettings:\s*\{[^}]*\}\s*\}\);\s*$/;
if(!footer.test(code))throw Error('Unexpected Flutter bootstrap footer');
fs.writeFileSync(bootstrap,code.replace(footer,'_flutter.loader.load();\n'));
const old=path.join(root,'flutter_service_worker.js');
if(fs.existsSync(old))fs.unlinkSync(old);
const manifest={
 id:"/",name:"Skolary – private Demo",short_name:"Skolary Demo",
 description:"Isolierte synthetische Entwicklungsvorschau, keine echten Schuldaten.",
 start_url:"/",scope:"/",display:"standalone",background_color:"#000000",theme_color:"#000000",
 icons:[{src:"/icons/Icon-192.png",sizes:"192x192",type:"image/png"},{src:"/icons/Icon-512.png",sizes:"512x512",type:"image/png"}]
};
fs.writeFileSync(path.join(root,'manifest.json'),JSON.stringify(manifest,null,2)+'\n');
const register=`const root=document.documentElement;
if(!navigator.serviceWorker||!isSecureContext){root.dataset.pwaStatus="unsupported";}
else{
 const report=()=>{if(navigator.serviceWorker.controller)root.dataset.pwaStatus="ready";};
 navigator.serviceWorker.addEventListener("controllerchange",report);
 navigator.serviceWorker.register("/skolary-preview-sw.js",{scope:"/",updateViaCache:"none"})
   .then(()=>navigator.serviceWorker.ready).then(report)
   .catch(()=>{root.dataset.pwaStatus="failed";});
}
`;
fs.writeFileSync(path.join(root,'pwa-register.js'),register);
function files(dir,rel=''){
 const result=[];
 for(const item of fs.readdirSync(dir,{withFileTypes:true})){
   const name=rel+item.name;
   if(item.name.startsWith('.')||item.name.endsWith('.map'))continue;
   if(item.isDirectory())result.push(...files(path.join(dir,item.name),name+'/'));
   else if(item.isFile())result.push(name);
   else throw Error('Unexpected non-regular asset');
 }
 return result;
}
const allowedRoot=new Set(['index.html','manifest.json','flutter.js','flutter_bootstrap.js','main.dart.js','storage-lock.js','pwa-register.js','favicon.png','version.json','sqlite3.wasm','sqflite_sw.js']);
const assets=files(root).sort().filter(f=>allowedRoot.has(f)||f.startsWith('assets/')||f.startsWith('canvaskit/')||f.startsWith('icons/'));
const records=assets.map(name=>{
 const bytes=fs.readFileSync(path.join(root,name));
 return {url:'/'+name.split('/').map(encodeURIComponent).join('/'),integrity:'sha256-'+crypto.createHash('sha256').update(bytes).digest('base64'),bytes:bytes.length};
});
const policy=`const paths=new Set(ASSETS.map(a=>a.url));
self.addEventListener("install",event=>{
 event.waitUntil((async()=>{
   const cache=await caches.open(CACHE);
   try {
     await cache.addAll(ASSETS.map(a=>new Request(a.url,{cache:"reload",credentials:"omit",integrity:a.integrity})));
   } catch(error) {
     await caches.delete(CACHE);
     throw error;
   }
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
 if(url.origin!==self.location.origin||url.search)return;
 const key=req.mode==="navigate"&&(url.pathname==="/"||url.pathname==="/index.html")?"/index.html":url.pathname;
 if(!paths.has(key))return;
 event.respondWith((async()=>{
   const cache=await caches.open(CACHE);
   return (await cache.match(key))||fetch(req);
 })());
});
`;
const prefix='skolary-synthetic-static-';
const version=crypto.createHash('sha256').update(JSON.stringify(records)).update(policy).digest('hex');
fs.writeFileSync(path.join(root,'skolary-preview-sw.js'),'const PREFIX='+JSON.stringify(prefix)+';\nconst CACHE='+JSON.stringify(prefix+version)+';\nconst ASSETS='+JSON.stringify(records.map(({url,integrity})=>({url,integrity})))+';\n'+policy);
const evidence={version,assetCount:records.length,bytes:records.reduce((n,r)=>n+r.bytes,0),assets:records};
fs.writeFileSync(path.join(root,'static-cache-evidence.json'),JSON.stringify(evidence,null,2)+'\n');
console.log('PRIVATE_PWA_STATIC_CACHE_READY | '+records.length+' assets | '+evidence.bytes+' bytes | '+version);
