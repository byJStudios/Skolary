const http=require('node:https'),crypto=require('node:crypto'),fs=require('node:fs'),path=require('node:path'),os=require('node:os');
const {spawn}=require('node:child_process');
const root=path.resolve(process.argv[2]),chrome=process.argv[3],out=process.argv[4];
const profile=fs.mkdtempSync(path.join(os.tmpdir(),'skolary-private-offline-'));
const origin=JSON.parse(fs.readFileSync(path.join(out,'PilotTarget.json'),'utf8')).origin,url=origin+'/private-preview/';
const host=new URL(origin).hostname;
const tlsDir=process.env.SKOLARY_TEST_TLS_DIRECTORY;
const cert=new crypto.X509Certificate(fs.readFileSync(path.join(tlsDir,'fixture.cer')));
const pin=crypto.createHash('sha256').update(cert.publicKey.export({type:'spki',format:'der'})).digest('base64');
const types={'.html':'text/html; charset=utf-8','.js':'text/javascript; charset=utf-8','.wasm':'application/wasm','.json':'application/json','.png':'image/png','.otf':'font/otf','.ttf':'font/ttf','.svg':'image/svg+xml','.bin':'application/octet-stream'};
const evidence=JSON.parse(fs.readFileSync(process.argv[5]||path.join(root,'private-static-cache-evidence.json'),'utf8'));
const requireSetup=process.argv[6]==='require-setup';
const targetConfig=JSON.parse(fs.readFileSync(path.join(out,'PilotTarget.json'),'utf8'));
const parallelPortal=targetConfig.parallelSignaturePortalPreview===true||targetConfig.stableWebRelease===true;
let served=0,proc;const sockets=[];
const proxy=http.createServer({pfx:fs.readFileSync(path.join(tlsDir,'fixture.p12')),passphrase:process.env.SKOLARY_TEST_TLS_PASSWORD},(req,res)=>{
 try{
  const u=new URL(req.url,origin);
  if(u.origin!==origin||req.headers.host!==host||req.method!=='GET'){res.writeHead(403);res.end();return}
  if(u.pathname==='/private-preview/index.html'){res.writeHead(308,{Location:'/private-preview/'});res.end();return}
  const name=u.pathname==='/private-preview/'?'/private-preview/index.html':decodeURIComponent(u.pathname);
  const file=path.resolve(root,'.'+name);
  if(!file.startsWith(root+path.sep)||!fs.existsSync(file)||!fs.statSync(file).isFile()){res.writeHead(404);res.end();return}
  served++;
  res.writeHead(200,{'Content-Type':types[path.extname(file)]||'application/octet-stream','Cache-Control':'no-store','Cross-Origin-Resource-Policy':'same-origin','X-Content-Type-Options':'nosniff'});
  fs.createReadStream(file).pipe(res);
 }catch{res.writeHead(400);res.end()}
});
proxy.on('connect',(_req,socket)=>socket.destroy());
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
async function connect(target){
 const ws=new WebSocket(target.webSocketDebuggerUrl);sockets.push(ws);
 await new Promise((r,j)=>{ws.addEventListener('open',r,{once:true});ws.addEventListener('error',j,{once:true})});
 let id=0;const pending=new Map(),errors=[],requests=[];
 ws.addEventListener('message',e=>{
  const v=JSON.parse(e.data);if(v.method==='Runtime.exceptionThrown')errors.push(v.params.exceptionDetails.text);
  if(v.method==='Network.requestWillBeSent')requests.push(v.params.request.url);
  const p=pending.get(v.id);if(p){clearTimeout(p.timer);pending.delete(v.id);v.error?p.reject(v.error):p.resolve(v.result)}
 });
 const call=(method,params={})=>new Promise((resolve,reject)=>{const n=++id;const timer=setTimeout(()=>{pending.delete(n);reject(Error('CDP timeout '+method))},15000);pending.set(n,{resolve,reject,timer});ws.send(JSON.stringify({id:n,method,params}))});
 await call('Page.enable');await call('Runtime.enable');await call('Network.enable');
 return {call,errors,requests};
}
async function evaluate(tab,expression){const v=await tab.call('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true});if(v.exceptionDetails)throw Error('Evaluation failed');return v.result.value}
async function wait(tab,allowWaiting=false){
 let s;
 for(let i=0;i<240;i++){
  await sleep(500);
  s=JSON.parse(await evaluate(tab,'JSON.stringify({pwa:document.documentElement?.dataset.pwaStatus,bridge:document.documentElement?.dataset.authBridge,lock:document.documentElement?.dataset.storageLock,view:!!document.querySelector("flutter-view"),controlled:!!navigator.serviceWorker?.controller})'));
  if(s.pwa==='failed'||s.bridge==='failed'||(!allowWaiting&&s.lock==='blocked'))throw Error('Preview failed '+JSON.stringify(s));
  if(s.pwa==='ready'&&s.bridge==='ready'&&s.lock==='held'&&s.view&&s.controlled)return;
 }
 throw Error('Startup timeout '+JSON.stringify(s));
}
async function inspect(tab){
 const s=JSON.parse(await evaluate(tab,'(async()=>{const names=(await caches.keys()).filter(k=>k.startsWith("skolary-private-static-v1-"));const cache=await caches.open(names[0]);return JSON.stringify({names,paths:(await cache.keys()).map(r=>new URL(r.url).pathname).sort(),dbs:(await indexedDB.databases()).map(x=>x.name),registrations:(await navigator.serviceWorker.getRegistrations()).map(r=>r.scope)})})()'));
 if(s.names.length!==1||s.names[0]!=='skolary-private-static-v1-'+evidence.version||JSON.stringify(s.paths)!==JSON.stringify(evidence.assets.map(x=>x.url).sort()))throw Error('Cache inventory mismatch');
 if(s.dbs.some(x=>x?.includes('sqflite'))||s.registrations.length!==1||s.registrations[0]!==url)throw Error('Prelogin storage or scope mismatch');
 if(s.paths.some(x=>!x.startsWith('/private-preview/')||x.includes('redirect.html')||x.includes('/redirect.js')))throw Error('Authentication response cached');
 if(tab.requests.some(x=>x.includes('graph.microsoft.com')||x.includes('/skolary-auth/redirect.html')))throw Error('Unexpected authentication or Graph access');
}
(async()=>{
 await new Promise(r=>proxy.listen(0,'127.0.0.1',r));
 proc=spawn(chrome,['--headless=new','--disable-background-timer-throttling','--disable-renderer-backgrounding','--disable-backgrounding-occluded-windows','--disable-gpu','--no-first-run','--no-default-browser-check','--remote-debugging-port=0','--user-data-dir='+profile,'--window-size=1280,920','--no-proxy-server','--disable-background-networking','--host-resolver-rules=MAP '+host+' 127.0.0.1:'+proxy.address().port+', MAP * ~NOTFOUND, EXCLUDE localhost','--ignore-certificate-errors-spki-list='+pin,'about:blank'],{stdio:['ignore','ignore','pipe']});
 proc.stderr.on('data',()=>{});
 const active=path.join(profile,'DevToolsActivePort');for(let i=0;i<120&&!fs.existsSync(active);i++)await sleep(250);if(!fs.existsSync(active))throw Error('Chrome not ready');
 const port=fs.readFileSync(active,'utf8').split(/\r?\n/)[0],base='http://127.0.0.1:'+port;
 const pages=await(await fetch(base+'/json/list')).json(),target=pages.find(p=>p.type==='page');
 const first=await connect(target);
 await first.call('Page.navigate',{url});
 await wait(first);await inspect(first);
 if(requireSetup){
  let setup;
  for(let i=0;i<80;i++){
   setup=JSON.parse(await evaluate(first,'JSON.stringify({visible:document.documentElement.dataset.setupVisible,panel:document.querySelector("#skolary-update-notice")?.hidden,button:document.querySelector("#skolary-update-action")?.hidden})'));
   if(setup.visible==='true'&&setup.panel===true&&setup.button===true)break;
   await sleep(250);
  }
  if(setup?.visible!=='true'||setup.panel!==true||setup.button!==true)throw Error('Fresh setup visibility not reported '+JSON.stringify(setup));
  console.log('COMPILED_FIRST_RUN_UPDATE_HIDDEN_OK');
 }
 if(!await evaluate(first,'isSecureContext')||await evaluate(first,'location.origin')!==origin)throw Error('Incorrect HTTPS origin');
 const navigationCheck=JSON.parse(await evaluate(first,'(async()=>{const r=await fetch("/private-preview/index.html?redirect_probe=1");const cached=await caches.match("/private-preview/index.html");return JSON.stringify({serverRedirected:r.redirected,cacheRedirected:cached?.redirected,cacheStatus:cached?.status,cacheUrl:cached?.url})})()'));
 if(!navigationCheck.serverRedirected||navigationCheck.cacheRedirected!==false||navigationCheck.cacheStatus!==200||navigationCheck.cacheUrl!==url)throw Error('Canonical shell cache redirect regression '+JSON.stringify(navigationCheck));
 console.log('CANONICAL_INDEX_308_NAVIGATION_CACHE_OK');
 console.log('SYNTHETIC_HTTPS_ORIGIN_OK');
 const storage=JSON.parse(await evaluate(first,'skolaryStorageStatus.inspect()'));
 const browserPersisted=await evaluate(first,'navigator.storage.persisted()');
 if(storage.persisted!==browserPersisted||typeof storage.online!=="boolean"||storage.usage<0||storage.quota<=0)throw Error('Storage API bridge mismatch');
 console.log('STORAGE_API_STATUS_OK | persisted='+storage.persisted+' | origin usage/quota checked');
 const requested=await first.call('Runtime.evaluate',{expression:'skolaryStorageStatus.request()',returnByValue:true,awaitPromise:true,userGesture:true});
 if(requested.exceptionDetails)throw Error('Storage API request failed unexpectedly');
 const result=JSON.parse(requested.result.value);
 if(!['granted','denied','error','unsupported'].includes(result.outcome)||result.persisted!==await evaluate(first,'navigator.storage.persisted()'))throw Error('Storage permission state mismatch');
 console.log('STORAGE_API_REQUEST_OK | outcome='+result.outcome+' | persisted='+result.persisted);
 const oldTimeOrigin=await evaluate(first,'performance.timeOrigin');
 await first.call('Page.reload',{ignoreCache:false});
 await wait(first);await inspect(first);
 if(!await evaluate(first,'isSecureContext')||await evaluate(first,'location.origin')!==origin)throw Error('Incorrect HTTPS origin');
 console.log('SYNTHETIC_HTTPS_ORIGIN_OK');
 if(await evaluate(first,'performance.timeOrigin')===oldTimeOrigin)throw Error('Document was not restarted');
 console.log('DOCUMENT_RELOAD_REACQUIRES_LOCK_OK');
 // No cached user or token is seeded. The real compiled MSAL bridge must
 // return null, and the explicit exit marker must survive a new document.
 await sleep(1000);
 if(!await evaluate(first,'typeof skolaryBrowserAuth.restore==="function" && typeof skolaryBrowserAuth.preventRestore==="function"'))throw Error('Missing restore API');
 if(await evaluate(first,'(async()=>await skolaryBrowserAuth.restore()===null)()')!==true)throw Error('Unexpected account restoration in isolated browser');
 await evaluate(first,'(async()=>{await skolaryBrowserAuth.preventRestore();return true})()');
 await first.call('Page.reload',{ignoreCache:false});
 await wait(first);await inspect(first);await sleep(1000);
 if(await evaluate(first,'(async()=>await skolaryBrowserAuth.restore()===null)()')!==true)throw Error('Explicit exit did not block restore');
 console.log('REAL_COMPILED_AUTH_BRIDGE_OK | empty cache | explicit exit across reload');
 const narrow=await first.call('Emulation.setDeviceMetricsOverride',{width:375,height:812,deviceScaleFactor:1,mobile:true});
 // No CDP display-mode emulation: real iOS installation must be tested separately.
 await sleep(1000);
 if(await evaluate(first,'window.innerWidth')!==375)throw Error('Unexpected mobile viewport');
 const mobileShot=await first.call('Page.captureScreenshot',{format:'png'});
 fs.writeFileSync(path.join(out,'MobileLogin_375x812.png'),Buffer.from(mobileShot.data,'base64'));
 await first.call('Emulation.clearDeviceMetricsOverride');
 console.log('MOBILE_VIEWPORT_SCREENSHOT_OK | Chromium only, not iOS or standalone');
 if(served<evidence.assetCount)throw Error('Probe requests did not reach isolated proxy');
 console.log('PRIVATE_STATIC_CACHE_INVENTORY_OK | '+evidence.assetCount+' exact assets | no database or auth callback');
 const manifest=await first.call('Page.getAppManifest');
 if(!manifest.data||manifest.errors?.some(x=>x.critical))throw Error('Invalid manifest');
 if(parallelPortal){
  // Use only the isolated test profile; no real authentication cache.
  await evaluate(first,'Object.keys(localStorage).filter(k=>k.startsWith("skolary-auth-explicit-exit-v1:")).forEach(k=>localStorage.removeItem(k));true');
  const portalTarget=await(await fetch(base+'/json/new?about:blank',{method:'PUT'})).json();
  const portal=await connect(portalTarget);
  await portal.call('Page.navigate',{url:url+'?view=signatures'});
  await portal.call('Page.bringToFront');await wait(portal);await inspect(portal);
  if(await evaluate(portal,'document.documentElement.dataset.storageRole')!=='signatures'||
     await evaluate(first,'document.documentElement.dataset.storageRole')!=='school'||
     await evaluate(portal,'skolarySchoolStorageEvidence.inspect("school_"+"a".repeat(64)+".sqlite")')!=='unknown')throw Error('Portal school-storage isolation failed');
  const leases=JSON.parse(await evaluate(portal,'(async()=>JSON.stringify((await navigator.locks.query()).held.filter(x=>x.name==="skolary-private-preview-v1"||x.name==="skolary-private-signature-portal-v1")))()'));
  if(leases.length!==2||leases[0].clientId===leases[1].clientId||leases.some(x=>x.mode!=="exclusive"))throw Error('Portal role locks missing');
  console.log('PARALLEL_PORTAL_STARTUP_OK | school and signature roles | no school storage');
  const old=await evaluate(portal,'performance.timeOrigin');
  await first.call('Page.bringToFront');
  await evaluate(first,'(async()=>{await skolaryBrowserAuth.preventRestore();return true})()');
  await portal.call('Page.bringToFront');
  for(let i=0;i<80&&await evaluate(portal,'performance.timeOrigin')===old;i++)await sleep(250);
  if(await evaluate(portal,'performance.timeOrigin')===old)throw Error('Cross-document exit did not revoke portal');
  await wait(portal,true);await inspect(portal);
  console.log('PARALLEL_PORTAL_EXIT_PROPAGATION_OK | isolated empty account cache');
  const duplicateTarget=await(await fetch(base+'/json/new?about:blank',{method:'PUT'})).json();
  const duplicate=await connect(duplicateTarget);
  await duplicate.call('Page.navigate',{url:url+'?view=signatures'});
  let role;
  for(let i=0;i<80;i++){role=await evaluate(duplicate,'document.documentElement.dataset.storageLock');if(role==='blocked')break;await sleep(250)}
  if(role!=='blocked'||await evaluate(duplicate,'Boolean(document.querySelector("flutter-view")||globalThis.skolaryBrowserAuth)'))throw Error('Duplicate portal not inert');
  console.log('DUPLICATE_PORTAL_BLOCKED_OK');
  if(!(await fetch(base+'/json/close/'+duplicateTarget.id)).ok)throw Error('Close duplicate failed');
  if(!(await fetch(base+'/json/close/'+portalTarget.id)).ok)throw Error('Close portal failed');
  await first.call('Page.bringToFront');await wait(first);await inspect(first);
 }
 const blockedTarget=await(await fetch(base+'/json/new?about:blank',{method:'PUT'})).json();
 const blockedTab=await connect(blockedTarget);
 await blockedTab.call('Page.navigate',{url});
 let blocked;
 for(let i=0;i<80;i++){
   await sleep(250);
   blocked=JSON.parse(await evaluate(blockedTab,'JSON.stringify({lock:document.documentElement.dataset.storageLock,bridge:document.documentElement.dataset.authBridge,view:!!document.querySelector("flutter-view"),waiting:!!document.querySelector("main section h1")})'));
   if(blocked.lock==='blocked')break;
 }
 if(blocked?.lock!=='blocked'||blocked.bridge||blocked.view||!blocked.waiting)throw Error('Waiting instance not inert '+JSON.stringify(blocked));
 const blockedTime=await evaluate(blockedTab,'performance.timeOrigin');
 if(!(await fetch(base+'/json/close/'+target.id)).ok)throw Error('Close failed');
 await wait(blockedTab,true);await inspect(blockedTab);
 if(await evaluate(blockedTab,'performance.timeOrigin')!==blockedTime)throw Error('Waiting instance required manual reload');
 console.log('SECOND_WINDOW_AUTOMATIC_LOCK_RESUME_OK');
 const spare=await(await fetch(base+'/json/new?about:blank',{method:'PUT'})).json();
 if(!(await fetch(base+'/json/close/'+blockedTarget.id)).ok)throw Error('Close resumed window failed');
 await sleep(800);proxy.closeAllConnections();await new Promise(r=>proxy.close(r));
 const second=await connect(spare);
 await second.call('Page.navigate',{url:url+'?utm_source=chatgpt.com'});
 await wait(second);await inspect(second);await sleep(1200);
 const offlineStatus=JSON.parse(await evaluate(second,'skolaryStorageStatus.inspect()'));
 if(typeof offlineStatus.online!=="boolean"||offlineStatus.persisted!==await evaluate(second,'navigator.storage.persisted()'))throw Error('Offline storage bridge mismatch');
 console.log('STORAGE_API_OFFLINE_STATUS_OK');
 if(first.errors.length||second.errors.length)throw Error('Unexpected browser exception');
 const shot=await second.call('Page.captureScreenshot',{format:'png'});
 fs.writeFileSync(path.join(out,'PrivateOfflineLogin.png'),Buffer.from(shot.data,'base64'));
 console.log('PRIVATE_OFFLINE_LOGIN_SCREEN_OK | proxy stopped | no account signed in');
 console.log('PRIVATE_STATIC_PWA_PROBE_OK');
})().catch(e=>{console.error(e);process.exitCode=1;}).finally(()=>{for(const ws of sockets){try{ws.close()}catch{}}if(proc)proc.kill();if(proxy.listening){proxy.closeAllConnections();proxy.close()}});
