const http=require('node:http'),fs=require('node:fs'),path=require('node:path'),os=require('node:os'),crypto=require('node:crypto');
const {spawn}=require('node:child_process');
const roots=[path.resolve(process.argv[2]),path.resolve(process.argv[3])],chrome=process.argv[4],out=process.argv[5];
const evidences=roots.map(r=>JSON.parse(fs.readFileSync(path.join(r,'private-static-cache-evidence.json'),'utf8')));
let generation=0,proc;const sockets=[];
const profile=fs.mkdtempSync(path.join(os.tmpdir(),'skolary-private-update-'));
const origin='http://localhost:8765',url=origin+'/private-preview/';
const types={'.html':'text/html; charset=utf-8','.js':'text/javascript; charset=utf-8','.wasm':'application/wasm','.json':'application/json','.png':'image/png','.otf':'font/otf','.ttf':'font/ttf','.svg':'image/svg+xml','.bin':'application/octet-stream'};
const proxy=http.createServer((req,res)=>{
 try{
  const u=new URL(req.url,origin),root=roots[generation];
  if(u.origin!==origin||req.method!=='GET'){res.writeHead(403);res.end();return}
  const name=u.pathname==='/private-preview/'?'/private-preview/index.html':decodeURIComponent(u.pathname);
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
 proc=spawn(chrome,['--headless=new','--disable-gpu','--no-first-run','--no-default-browser-check','--remote-debugging-port=0','--user-data-dir='+profile,'--window-size=1280,920','--proxy-server=http://127.0.0.1:'+proxy.address().port,'--proxy-bypass-list=<-loopback>','about:blank'],{stdio:['ignore','ignore','pipe']});
 proc.stderr.on('data',()=>{});
 const active=path.join(profile,'DevToolsActivePort');for(let i=0;i<120&&!fs.existsSync(active);i++)await sleep(250);if(!fs.existsSync(active))throw Error('Chrome not ready');
 const port=fs.readFileSync(active,'utf8').split(/\r?\n/)[0],base='http://127.0.0.1:'+port;
 const pages=await(await fetch(base+'/json/list')).json(),target=pages.find(p=>p.type==='page');
 const first=await connect(target);
 await first.call('Page.navigate',{url});
 await waitApp(first);await assertMain(first,0);
 await until(first,workerState,s=>s.caches.length===1&&s.caches[0]===cache(0),'old cache');
 await evaluate(first,'localStorage.setItem("skolary-synthetic-update-marker","preserved");true');
 generation=1;
 await evaluate(first,'navigator.serviceWorker.getRegistration().then(r=>r.update()).then(()=>true)');
 await until(first,workerState,s=>s.waiting==='installed'&&s.caches.length===2&&s.caches.includes(cache(0))&&s.caches.includes(cache(1)),'new private worker must wait for active client');
 await assertMain(first,0);
 console.log('PRIVATE_OLD_CLIENT_PINNED_TO_OLD_BUILD');
 const spare=await(await fetch(base+'/json/new?about:blank',{method:'PUT'})).json();
 if(!(await fetch(base+'/json/close/'+target.id)).ok)throw Error('Close failed');
 await sleep(1800);
 const second=await connect(spare);
 await second.call('Page.navigate',{url});
 await waitApp(second);await assertMain(second,1);
 await until(second,workerState,s=>s.caches.length===1&&s.caches[0]===cache(1),'new private cache active');
 if(await evaluate(second,'localStorage.getItem("skolary-synthetic-update-marker")')!=='preserved')throw Error('Origin storage lost');
 if(first.errors.length||second.errors.length)throw Error('Unexpected browser exception');
 if([...first.requests,...second.requests].some(x=>x.includes('graph.microsoft.com')||x.includes('/skolary-auth/redirect.html')))throw Error('Unexpected real account access');
 const shot=await second.call('Page.captureScreenshot',{format:'png'});
 fs.writeFileSync(path.join(out,'UpdatedPrivateLogin.png'),Buffer.from(shot.data,'base64'));
 console.log('PRIVATE_UPDATE_ACTIVATED_AFTER_LAST_CLIENT_CLOSE | exact main.dart.js hash verified | origin sentinel preserved');
 console.log('PRIVATE_UPDATE_PROBE_OK');
})().catch(e=>{console.error(e);process.exitCode=1;}).finally(()=>{for(const ws of sockets){try{ws.close()}catch{}}if(proc)proc.kill();if(proxy.listening){proxy.closeAllConnections();proxy.close()}});
