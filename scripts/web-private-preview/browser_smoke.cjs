const fs=require('node:fs'),path=require('node:path'),os=require('node:os');
const {spawn}=require('node:child_process');
const root=process.argv[2],chrome=process.argv[3];
const origin='http://localhost:8765',url=origin+'/private-preview/';
const profile=fs.mkdtempSync(path.join(os.tmpdir(),'skolary-private-web-'));
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
let proc;const sockets=[];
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
async function evaluate(tab,expression){const v=await tab.call('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true});if(v.exceptionDetails)throw Error('Evaluation failed');return v.result.value}
async function wait(tab,predicate){
 let s;for(let i=0;i<180;i++){
  await sleep(500);
  s=JSON.parse(await evaluate(tab,'JSON.stringify({bridge:document.documentElement?.dataset.authBridge,lock:document.documentElement?.dataset.storageLock,view:!!document.querySelector("flutter-view"),title:document.title})'));
  if(s.bridge==='failed')throw Error('MSAL initialization failed');
  if(predicate(s))return s;
 }
 throw Error('Startup timeout '+JSON.stringify(s));
}
(async()=>{
 proc=spawn(chrome,['--headless=new','--disable-gpu','--no-first-run','--no-default-browser-check','--remote-debugging-port=0','--user-data-dir='+profile,'--window-size=1280,920','about:blank'],{stdio:['ignore','ignore','pipe']});proc.stderr.on('data',()=>{});
 const active=path.join(profile,'DevToolsActivePort');for(let i=0;i<120&&!fs.existsSync(active);i++)await sleep(250);if(!fs.existsSync(active))throw Error('Chrome not ready');
 const port=fs.readFileSync(active,'utf8').split(/\r?\n/)[0],base='http://127.0.0.1:'+port;
 const pages=await(await fetch(base+'/json/list')).json(),target=pages.find(p=>p.type==='page');
 const first=await connect(target);
 await first.call('Page.navigate',{url});
 await wait(first,s=>s.bridge==='ready'&&s.lock==='held'&&s.view);
 await sleep(2500);
 const state=JSON.parse(await evaluate(first,'(async()=>JSON.stringify({dbs:(await indexedDB.databases()).map(x=>x.name),workers:(await navigator.serviceWorker.getRegistrations()).length,controlled:!!navigator.serviceWorker.controller}))()'));
 if(state.dbs.some(x=>x?.includes('sqflite'))||state.workers!==0||state.controlled)throw Error('Unexpected database or service worker before login '+JSON.stringify(state));
 if(first.requests.some(u=>u.includes('graph.microsoft.com')||u.includes('sqlite3.wasm')||u.includes('sqflite_sw.js')))throw Error('Unexpected Graph or database request before user login');
 const manifest=await first.call('Page.getAppManifest');
 if(!manifest.data||manifest.errors?.some(x=>x.critical))throw Error('Invalid manifest');
 const shot=await first.call('Page.captureScreenshot',{format:'png'});
 fs.writeFileSync(path.join(root,'PrivateWebLogin.png'),Buffer.from(shot.data,'base64'));
 const secondTarget=await(await fetch(base+'/json/new?about:blank',{method:'PUT'})).json();
 const second=await connect(secondTarget);
 await second.call('Page.navigate',{url});
 const blocked=await wait(second,s=>s.lock==='blocked');
 if(blocked.bridge||blocked.view)throw Error('Second tab loaded app or auth bridge');
 if(first.errors.length||second.errors.length)throw Error('Unhandled browser exception');
 console.log('PRIVATE_WEB_PRELOGIN_OK | MSAL ready, actual gate rendered, no school database opened, no Graph call, no service worker');
 console.log('PRIVATE_WEB_SECOND_TAB_BLOCKED_OK');
 console.log('PRIVATE_WEB_SMOKE_OK');
})().catch(e=>{console.error(e);process.exitCode=1;}).finally(()=>{for(const ws of sockets){try{ws.close()}catch{}}if(proc)proc.kill()});
