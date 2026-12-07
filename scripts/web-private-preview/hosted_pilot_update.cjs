const http=require('node:https'),fs=require('node:fs'),path=require('node:path'),os=require('node:os'),crypto=require('node:crypto');
const {spawn}=require('node:child_process');
const roots=[path.resolve(process.argv[2]),path.resolve(process.argv[3]),path.resolve(process.argv[4])],chrome=process.argv[5],out=process.argv[6];
const evidences=roots.map(r=>JSON.parse(fs.readFileSync(path.join(r,'private-static-cache-evidence.json'),'utf8')));
const requireSetup=process.argv[7]==='require-setup';
const sameWindow=process.argv[8]==='same-window';
let generation=0,proc;const sockets=[];
const profile=fs.mkdtempSync(path.join(os.tmpdir(),'skolary-private-update-'));
const origin='https://skolary-jstudios.pages.dev',url=origin+'/private-preview/';
const host=new URL(origin).hostname;
const tlsDir=process.env.SKOLARY_TEST_TLS_DIRECTORY;
const cert=new crypto.X509Certificate(fs.readFileSync(path.join(tlsDir,'fixture.cer')));
const pin=crypto.createHash('sha256').update(cert.publicKey.export({type:'spki',format:'der'})).digest('base64');
const types={'.html':'text/html; charset=utf-8','.js':'text/javascript; charset=utf-8','.wasm':'application/wasm','.json':'application/json','.png':'image/png','.otf':'font/otf','.ttf':'font/ttf','.svg':'image/svg+xml','.bin':'application/octet-stream'};
const proxy=http.createServer({pfx:fs.readFileSync(path.join(tlsDir,'fixture.p12')),passphrase:process.env.SKOLARY_TEST_TLS_PASSWORD},(req,res)=>{
 try{
  const u=new URL(req.url,origin),root=roots[generation];
  if(u.origin!==origin||req.headers.host!==host||req.method!=='GET'){res.writeHead(403);res.end();return}
  if(u.pathname==='/private-preview/index.html'){res.writeHead(308,{Location:'/private-preview/'});res.end();return}
  const name=u.pathname==='/private-preview/'?'/private-preview/index.html':u.pathname==='/skolary-update/'?'/skolary-update/index.html':u.pathname==='/private-preview/update/'?'/private-preview/update/index.html':decodeURIComponent(u.pathname);
  const file=path.resolve(root,'.'+name);
  if(!file.startsWith(root+path.sep)||!fs.existsSync(file)||!fs.statSync(file).isFile()){res.writeHead(404);res.end();return}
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
  const v=JSON.parse(e.data);
  if(v.method==='Runtime.exceptionThrown')errors.push(v.params.exceptionDetails.text);
  if(v.method==='Network.requestWillBeSent')requests.push(v.params.request.url);
  const p=pending.get(v.id);if(p){clearTimeout(p.timer);pending.delete(v.id);v.error?p.reject(v.error):p.resolve(v.result)}
 });
 const call=(method,params={})=>new Promise((resolve,reject)=>{const n=++id;const timer=setTimeout(()=>{pending.delete(n);reject(Error('CDP timeout '+method))},15000);pending.set(n,{resolve,reject,timer});ws.send(JSON.stringify({id:n,method,params}))});
 await call('Page.enable');await call('Runtime.enable');await call('Network.enable');
 return {call,errors,requests};
}
async function evaluate(tab,expression){const v=await tab.call('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true});if(v.exceptionDetails)throw Error('Evaluation failed: '+expression);return v.result.value}
async function until(tab,expression,predicate,description){
 let state;
 for(let i=0;i<240;i++){await sleep(500);state=JSON.parse(await evaluate(tab,expression));if(predicate(state))return state;}
 throw Error(description+': '+JSON.stringify(state));
}
const appState='JSON.stringify({pwa:document.documentElement?.dataset.pwaStatus,bridge:document.documentElement?.dataset.authBridge,lock:document.documentElement?.dataset.storageLock,view:!!document.querySelector("flutter-view"),controlled:!!navigator.serviceWorker?.controller})';
const workerState='(async()=>{const r=await navigator.serviceWorker.getRegistration();return JSON.stringify({waiting:r?.waiting?.state??null,installing:r?.installing?.state??null,caches:(await caches.keys()).filter(k=>k.startsWith("skolary-private-static-v1-")).sort()})})()';
const cache=i=>'skolary-private-static-v1-'+evidences[i].version;
async function waitApp(tab){
 await until(tab,appState,s=>{
   if(s.pwa==='failed'||s.bridge==='failed'||s.lock==='blocked')throw Error('Startup failed '+JSON.stringify(s));
   return s.pwa==='ready'&&s.bridge==='ready'&&s.lock==='held'&&s.view&&s.controlled;
 },'private application startup');
}
async function assertMain(tab,i){
 const expected=evidences[i].assets.find(x=>x.url==='/private-preview/main.dart.js').integrity;
 const actual=await evaluate(tab,'(async()=>{const r=await fetch("/private-preview/main.dart.js");const b=new Uint8Array(await crypto.subtle.digest("SHA-256",await r.arrayBuffer()));return "sha256-"+btoa(String.fromCharCode(...b))})()');
 if(actual!==expected)throw Error('Wrong active main.dart.js for generation '+i);
}
(async()=>{
 if(evidences[0].version===evidences[1].version)throw Error('Distinct builds required');
 await new Promise(r=>proxy.listen(0,'127.0.0.1',r));
 proc=spawn(chrome,['--headless=new','--disable-gpu','--no-first-run','--no-default-browser-check','--remote-debugging-port=0','--user-data-dir='+profile,'--window-size=1280,920','--no-proxy-server','--disable-background-networking','--host-resolver-rules=MAP '+host+' 127.0.0.1:'+proxy.address().port+', MAP * ~NOTFOUND, EXCLUDE localhost','--ignore-certificate-errors-spki-list='+pin,'about:blank'],{stdio:['ignore','ignore','pipe']});
 proc.stderr.on('data',()=>{});
 const active=path.join(profile,'DevToolsActivePort');for(let i=0;i<120&&!fs.existsSync(active);i++)await sleep(250);if(!fs.existsSync(active))throw Error('Chrome not ready');
 const port=fs.readFileSync(active,'utf8').split(/\r?\n/)[0],base='http://127.0.0.1:'+port;
 const pages=await(await fetch(base+'/json/list')).json(),target=pages.find(p=>p.type==='page');
 const first=await connect(target);
 await first.call('Page.navigate',{url});
 await waitApp(first);await assertMain(first,0);
 await until(first,workerState,s=>s.caches.length===1&&s.caches[0]===cache(0),'old cache');
 await evaluate(first,'localStorage.setItem("skolary-synthetic-update-marker","preserved");true');
 await evaluate(first,'new Promise((resolve,reject)=>{const r=indexedDB.open("skolary-synthetic-update-db",1);r.onupgradeneeded=()=>r.result.createObjectStore("records");r.onerror=()=>reject(r.error);r.onsuccess=()=>{const db=r.result,tx=db.transaction("records","readwrite");tx.objectStore("records").put("preserved","marker");tx.oncomplete=()=>{db.close();resolve(true)};tx.onerror=()=>reject(tx.error)}})');
 const uiState='JSON.stringify({state:document.documentElement?.dataset.updateState,safe:document.documentElement?.dataset.updateSafe,visible:document.querySelector("#skolary-update-notice")?.hidden===false,button:document.querySelector("#skolary-update-action")?.hidden===false,disabled:document.querySelector("#skolary-update-action")?.disabled,text:document.querySelector("#skolary-update-action")?.textContent})';
 // A previously staged RC9+ build may start inside actual first-run setup.
 // Assert its real setup gate before explicitly simulating a returning user's
 // idle login state. No account, storage preference or production flag is changed.
 const oldSetup=await evaluate(first,'document.documentElement.dataset.setupVisible??null');
 if(oldSetup==='true'){
  await until(first,uiState,s=>!s.visible&&!s.button,'old first-run hides update controls');
  console.log('OLD_BUILD_FIRST_RUN_UPDATE_HIDDEN_OK');
  await evaluate(first,'document.documentElement.dataset.setupVisible="false";true');
 }
 await until(first,uiState,s=>s.safe==='true'&&s.visible&&s.button&&!s.disabled,'idle login update controls');
 // Corrupt build installation must retain the old worker and report failure.
 generation=2;
 await evaluate(first,'document.querySelector("#skolary-update-action").click();true');
 await until(first,uiState,s=>s.state==='failed','corrupt update reported by manager');
 await until(first,workerState,s=>!s.waiting&&!s.installing&&s.caches.length===1&&s.caches[0]===cache(0),'failed update preserves old cache');
 await assertMain(first,0);
 console.log('UPDATE_MANAGER_FAILED_INSTALL_RETAINED_OLD_BUILD');
 // No manual ServiceWorkerRegistration.update call in this test. Simulate
 // focus on the document so its own automatic check discovers generation B.
 generation=1;
 await evaluate(first,'window.dispatchEvent(new Event("focus"));true');
 await until(first,uiState,s=>s.state==='waiting'&&s.visible&&s.button&&!s.disabled,'automatic update detected');
 await until(first,workerState,s=>s.waiting==='installed'&&s.caches.includes(cache(0))&&s.caches.includes(cache(1)),'new build is waiting');
 await assertMain(first,0);
 // Verify the waiting worker stays available but its controls are hidden
 // when the app signals setup. Then restore the synthetic returning-login state.
 if(oldSetup==='true'){
  await evaluate(first,'document.documentElement.dataset.setupVisible="true";true');
  await until(first,uiState,s=>s.state==='waiting'&&!s.visible&&!s.button,'waiting update hidden in setup');
  await evaluate(first,'document.documentElement.dataset.setupVisible="false";true');
  await until(first,uiState,s=>s.state==='waiting'&&s.visible&&s.button&&!s.disabled,'waiting update restored outside setup');
  console.log('OLD_BUILD_WAITING_UPDATE_SETUP_GATE_OK');
 }
 // Simulate the app gate's authenticated/busy state without real login.
 await evaluate(first,'document.documentElement.dataset.updateSafe="false";true');
 await until(first,uiState,s=>s.state==='waiting'&&s.visible&&!s.button,'restart hidden in busy workspace');
 if(await evaluate(first,'!!document.querySelector("#skolary-update-later")')){
   await first.call('Emulation.setDeviceMetricsOverride',{width:375,height:812,deviceScaleFactor:1,mobile:true});
   const box=JSON.parse(await evaluate(first,'JSON.stringify((()=>{const p=document.querySelector("#skolary-update-notice"),b=p.getBoundingClientRect();return {top:b.top,bottom:b.bottom,width:innerWidth,height:innerHeight,later:!document.querySelector("#skolary-update-later").hidden}})())'));
   if(!box.later||box.top<0||box.bottom>=box.height-100||box.width!==375)throw Error('Mobile update notice overlaps navigation '+JSON.stringify(box));
   const shot=await first.call('Page.captureScreenshot',{format:'png'});
   fs.writeFileSync(path.join(out,'MobileUpdateNotice_375x812.png'),Buffer.from(shot.data,'base64'));
   await evaluate(first,'document.querySelector("#skolary-update-later").click();true');
   await until(first,uiState,s=>s.state==='waiting'&&!s.visible&&!s.button,'later dismisses update notice');
   await evaluate(first,'document.documentElement.dataset.updateSafe="true";window.dispatchEvent(new Event("focus"));true');
   await until(first,uiState,s=>s.state==='waiting'&&!s.visible&&!s.button,'later persists during current document');
   await first.call('Emulation.clearDeviceMetricsOverride');
   await first.call('Page.reload',{ignoreCache:false});
   await waitApp(first);await assertMain(first,0);
   await evaluate(first,'document.documentElement.dataset.setupVisible="false";true');
   await until(first,uiState,s=>s.state==='waiting'&&s.safe==='true'&&s.visible&&s.button&&!s.disabled,'later resets on next document');
   console.log('MOBILE_UPDATE_NAVIGATION_CLEAR_AND_LATER_OK');
 }
 await evaluate(first,'document.documentElement.dataset.updateSafe="true";true');
 await until(first,uiState,s=>s.state==='waiting'&&s.button&&!s.disabled,'restart available at idle login');
 console.log('UPDATE_MANAGER_AUTO_DISCOVERY_AND_IDLE_GATE_OK');
 // A regular app document cannot activate a waiting worker even if it owns
 // the storage lock. Only the inert scoped handoff is eligible.
 const rejected=await evaluate(first,'(async()=>{const r=await navigator.serviceWorker.getRegistration();const target='+JSON.stringify(evidences[1].version)+';return new Promise(resolve=>{const c=new MessageChannel();const timer=setTimeout(()=>resolve(null),3000);c.port1.onmessage=e=>{clearTimeout(timer);c.port1.close();resolve(e.data?.accepted)};r.waiting.postMessage({type:"SKOLARY_ACTIVATE_QUIESCENT",target},[c.port2]);})})()');
 if(rejected!==false)throw Error('Unsafe activation request from live app not rejected');
 console.log('UPDATE_MANAGER_LIVE_APP_ACTIVATION_REJECTED');
 // A second scope-controlled but lock-blocked tab must delay activation.
 const blockerTarget=await(await fetch(base+'/json/new?about:blank',{method:'PUT'})).json();
 const blocker=await connect(blockerTarget);
 const parallelPortal=fs.readFileSync(path.join(roots[0],'private-preview','entry.js'),'utf8').includes('const parallelPortalEnabled = true;');
 await blocker.call('Page.navigate',{url:parallelPortal?url+'?view=signatures':url});
 if(parallelPortal){
   await blocker.call('Page.bringToFront');await waitApp(blocker);
   if(await evaluate(blocker,'document.documentElement.dataset.storageRole')!=='signatures')throw Error('Missing live portal lease');
   console.log('UPDATE_ACTIVE_PORTAL_BLOCKER_READY');
 }else await until(blocker,'JSON.stringify({lock:document.documentElement?.dataset.storageLock,controlled:!!navigator.serviceWorker.controller})',s=>s.lock==='blocked'&&s.controlled,'second tab controlled but blocked');
 await first.call('Page.bringToFront');
 const click=await first.call('Runtime.evaluate',{expression:'document.querySelector("#skolary-update-action").click();true',returnByValue:true,userGesture:true});
 if(click.exceptionDetails)throw Error('Update click failed');
 let second;
 if(sameWindow){
 const handoff=first;
 await until(handoff,'JSON.stringify({path:location.pathname,handoff:document.documentElement?.dataset.handoff,controlled:!!navigator.serviceWorker.controller})',s=>s.path==='/private-preview/update/'&&s.handoff==='waiting'&&s.controlled,'same-window handoff waits for other client');
 const openPages=(await(await fetch(base+'/json/list')).json()).filter(p=>p.type==='page');
 if(openPages.length!==2||!openPages.some(p=>p.id===target.id&&p.url.startsWith(origin+'/private-preview/update/')))throw Error('Unexpected extra window or changed app context');
 await sleep(1200);
 await until(handoff,workerState,s=>s.waiting==='installed'&&s.caches.includes(cache(0))&&s.caches.includes(cache(1)),'old cache retained until other client closes');
 console.log('UPDATE_MANAGER_SAME_WINDOW_BLOCKER_OK');
 if(!(await fetch(base+'/json/close/'+blockerTarget.id)).ok)throw Error('Close blocker failed');
 second=handoff;
 }else{
 let handoffTarget;
 for(let i=0;i<60&&!handoffTarget;i++){
   await sleep(250);
   const pages=await(await fetch(base+'/json/list')).json();
   handoffTarget=pages.find(p=>p.type==='page'&&p.url.startsWith(origin+'/skolary-update/'));
 }
 if(!handoffTarget)throw Error('Update window was not opened');
 const handoff=await connect(handoffTarget);
 await until(handoff,'JSON.stringify({path:location.pathname,handoff:document.documentElement?.dataset.handoff,controlled:!!navigator.serviceWorker.controller})',s=>s.path==='/skolary-update/'&&s.handoff==='waiting'&&!s.controlled,'handoff waits for old clients');
 if(!(await fetch(base+'/json/close/'+target.id)).ok)throw Error('Close original failed');
 await until(handoff,workerState.replace('getRegistration()','getRegistration("/private-preview/")'),s=>s.waiting==='installed'&&s.caches.includes(cache(0))&&s.caches.includes(cache(1)),'old cache retained until other client closes');
 console.log('UPDATE_MANAGER_HANDOFF_WAITS_FOR_OTHER_TAB');
 if(!(await fetch(base+'/json/close/'+blockerTarget.id)).ok)throw Error('Close blocker failed');
 second=handoff;
 }
 await waitApp(second);
 await until(second,workerState,s=>s.caches.length===1&&s.caches[0]===cache(1),'new private cache active');
 await assertMain(second,1);
 if(requireSetup){
  await until(second,'JSON.stringify({setup:document.documentElement.dataset.setupVisible,panel:document.querySelector("#skolary-update-notice")?.hidden,button:document.querySelector("#skolary-update-action")?.hidden})',s=>s.setup==='true'&&s.panel===true&&s.button===true,'new build hides updates during actual first run');
  console.log('UPDATED_BUILD_FIRST_RUN_UPDATE_HIDDEN_OK');
 }
 const version=await evaluate(second,'(async()=>{const r=await fetch("/private-preview/version.json");const b=new Uint8Array(await crypto.subtle.digest("SHA-256",await r.arrayBuffer()));return "sha256-"+btoa(String.fromCharCode(...b))})()');
 if(version!==evidences[1].assets.find(x=>x.url==='/private-preview/version.json').integrity)throw Error('New version asset mismatch');
 if(await evaluate(second,'localStorage.getItem("skolary-synthetic-update-marker")')!=='preserved')throw Error('Origin storage lost');
 if(await evaluate(second,'new Promise((resolve,reject)=>{const r=indexedDB.open("skolary-synthetic-update-db",1);r.onerror=()=>reject(r.error);r.onsuccess=()=>{const db=r.result,q=db.transaction("records","readonly").objectStore("records").get("marker");q.onsuccess=()=>{db.close();resolve(q.result)};q.onerror=()=>reject(q.error)}})')!=='preserved')throw Error('Synthetic IndexedDB record lost');
 console.log('UPDATE_MANAGER_INDEXEDDB_SENTINEL_PRESERVED');
 console.log('UPDATE_MANAGER_CONTROLLED_RESTART_OK | new cache verified | origin sentinel preserved');
 if(first.errors.length||second.errors.length)throw Error('Unexpected browser exception');
 if([...first.requests,...second.requests].some(x=>x.includes('graph.microsoft.com')||x.includes('/skolary-auth/redirect.html')))throw Error('Unexpected real account access');
 const shot=await second.call('Page.captureScreenshot',{format:'png'});
 fs.writeFileSync(path.join(out,'UpdatedPrivateLogin.png'),Buffer.from(shot.data,'base64'));
 console.log((sameWindow?'PRIVATE_UPDATE_ACTIVATED_IN_SAME_WINDOW':'PRIVATE_UPDATE_ACTIVATED_AFTER_LAST_CLIENT_CLOSE')+' | exact main.dart.js hash verified | origin sentinel preserved');
 console.log('PRIVATE_UPDATE_MANAGER_PROBE_OK');
})().catch(e=>{console.error(e);process.exitCode=1;}).finally(()=>{for(const ws of sockets){try{ws.close()}catch{}}if(proc)proc.kill();if(proxy.listening){proxy.closeAllConnections();proxy.close()}});
