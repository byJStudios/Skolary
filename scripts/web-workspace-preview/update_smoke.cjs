const http=require('node:http'),fs=require('node:fs'),path=require('node:path'),os=require('node:os');
const {spawn}=require('node:child_process');
const out=path.resolve(process.argv[2]),chrome=process.argv[3];
const roots=Object.fromEntries(['A','B','Bad'].map(x=>[x,path.join(out,x)]));
const evidence=Object.fromEntries(Object.entries(roots).map(([k,v])=>[k,JSON.parse(fs.readFileSync(path.join(v,'static-cache-evidence.json'),'utf8'))]));
let generation='A',proc,origin;const sockets=[];
const profile=fs.mkdtempSync(path.join(os.tmpdir(),'skolary-update-'));
const types={'.html':'text/html; charset=utf-8','.js':'text/javascript; charset=utf-8','.wasm':'application/wasm','.json':'application/json','.png':'image/png','.otf':'font/otf','.ttf':'font/ttf','.svg':'image/svg+xml','.bin':'application/octet-stream'};
const server=http.createServer((req,res)=>{
 try{
   const root=roots[generation];const url=new URL(req.url,'http://127.0.0.1');
   const file=path.resolve(root,'.'+decodeURIComponent(url.pathname==='/'?'/index.html':url.pathname));
   if(!file.startsWith(root+path.sep)||!fs.existsSync(file)||!fs.statSync(file).isFile()){res.writeHead(404);res.end();return}
   res.writeHead(200,{'Content-Type':types[path.extname(file)]||'application/octet-stream','Cache-Control':'no-store','X-Content-Type-Options':'nosniff'});
   fs.createReadStream(file).pipe(res);
 }catch{res.writeHead(400);res.end()}
});
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
async function connect(target){
 const ws=new WebSocket(target.webSocketDebuggerUrl);sockets.push(ws);
 await new Promise((r,j)=>{ws.addEventListener('open',r,{once:true});ws.addEventListener('error',j,{once:true})});
 let id=0;const pending=new Map(),errors=[];
 ws.addEventListener('message',e=>{
   const v=JSON.parse(e.data);if(v.method==='Runtime.exceptionThrown')errors.push(v.params.exceptionDetails.text);
   const p=pending.get(v.id);if(p){clearTimeout(p.timer);pending.delete(v.id);v.error?p.reject(v.error):p.resolve(v.result)}
 });
 const call=(method,params={})=>new Promise((resolve,reject)=>{const n=++id;const timer=setTimeout(()=>{pending.delete(n);reject(Error('CDP timeout '+method))},15000);pending.set(n,{resolve,reject,timer});ws.send(JSON.stringify({id:n,method,params}))});
 await call('Page.enable');await call('Runtime.enable');
 return {call,errors};
}
async function evalJs(tab,expression){const v=await tab.call('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true});if(v.exceptionDetails)throw Error('Evaluation failed');return v.result.value}
async function until(tab,expression,predicate,description){
 let state;
 for(let i=0;i<240;i++){await sleep(500);state=JSON.parse(await evalJs(tab,expression));if(predicate(state))return state;}
 throw Error(description+': '+JSON.stringify(state));
}
const appState='JSON.stringify({pwa:document.documentElement?.dataset.pwaStatus,lock:document.documentElement?.dataset.storageLock,status:document.documentElement?.dataset.fixtureStatus,seed:document.documentElement?.dataset.fixtureSeed,subjects:document.documentElement?.dataset.fixtureSubjects,grades:document.documentElement?.dataset.fixtureGrades,error:document.documentElement?.dataset.fixtureError,marker:document.querySelector("meta[name=skolary-probe-generation]")?.content,controlled:!!navigator.serviceWorker?.controller})';
const workerState='(async()=>{const r=await navigator.serviceWorker.getRegistration();return JSON.stringify({waiting:r?.waiting?.state??null,installing:r?.installing?.state??null,caches:(await caches.keys()).filter(k=>k.startsWith("skolary-synthetic-static-")).sort()})})()';
const cache=(name)=>'skolary-synthetic-static-'+evidence[name].version;
async function waitApp(tab,marker,seed){
 return until(tab,appState,s=>{
   if(s.status==='failed'||s.pwa==='failed'||s.lock==='blocked')throw Error('Fixture failed '+JSON.stringify(s));
   return s.status==='ready'&&s.pwa==='ready'&&s.controlled&&s.lock==='held'&&s.marker===marker&&s.seed===seed&&s.subjects==='5'&&s.grades==='10';
 },'app startup');
}
(async()=>{
 await new Promise(r=>server.listen(0,'127.0.0.1',r));origin='http://127.0.0.1:'+server.address().port;
 proc=spawn(chrome,['--headless=new','--disable-gpu','--no-first-run','--no-default-browser-check','--remote-debugging-port=0','--user-data-dir='+profile,'--window-size=1280,920','about:blank'],{stdio:['ignore','ignore','pipe']});proc.stderr.on('data',()=>{});
 const active=path.join(profile,'DevToolsActivePort');for(let i=0;i<120&&!fs.existsSync(active);i++)await sleep(250);if(!fs.existsSync(active))throw Error('Chrome not ready');
 const port=fs.readFileSync(active,'utf8').split(/\r?\n/)[0],base='http://127.0.0.1:'+port;
 const pages=await(await fetch(base+'/json/list')).json(),target=pages.find(p=>p.type==='page');
 const first=await connect(target);
 await first.call('Page.navigate',{url:origin+'/'});
 await waitApp(first,'A','created');
 await until(first,workerState,s=>s.caches.length===1&&s.caches[0]===cache('A'),'initial cache');
 generation='Bad';
 // Observe the failed install, rather than accepting a mere update() return.
 await evalJs(first,'(async()=>{const r=await navigator.serviceWorker.getRegistration();window.__badUpdate="pending";r.addEventListener("updatefound",()=>{const w=r.installing;if(w)w.addEventListener("statechange",()=>{window.__badUpdate=w.state;});},{once:true});try{await r.update()}catch{window.__badUpdate="rejected"}return true})()');
 await until(first,'JSON.stringify({state:window.__badUpdate})',s=>s.state==='redundant'||s.state==='rejected','corrupt update must fail');
 await until(first,workerState,s=>!s.waiting&&!s.installing&&s.caches.length===1&&s.caches[0]===cache('A'),'failed cache cleanup');
 const a=await evalJs(first,'fetch("/index.html").then(r=>r.text()).then(s=>new DOMParser().parseFromString(s,"text/html").querySelector("meta[name=skolary-probe-generation]")?.content==="A")');
 if(!a)throw Error('Old cache lost after corrupt update');
 console.log('CORRUPT_UPDATE_REJECTED_OLD_CACHE_RETAINED');
 generation='B';
 await evalJs(first,'navigator.serviceWorker.getRegistration().then(r=>r.update()).then(()=>true)');
 await until(first,workerState,s=>s.waiting==='installed'&&s.caches.length===2&&s.caches.includes(cache('A'))&&s.caches.includes(cache('B')),'new worker must wait while old document active');
 if(!await evalJs(first,'fetch("/index.html").then(r=>r.text()).then(s=>new DOMParser().parseFromString(s,"text/html").querySelector("meta[name=skolary-probe-generation]")?.content==="A")'))throw Error('Mixed versions while first client active');
 console.log('VALID_UPDATE_WAITS_FOR_ACTIVE_CLIENT');
 const spare=await(await fetch(base+'/json/new?about:blank',{method:'PUT'})).json();
 if(!(await fetch(base+'/json/close/'+target.id)).ok)throw Error('Close failed');
 await sleep(1800);
 const second=await connect(spare);
 await second.call('Page.navigate',{url:origin+'/'});
 await waitApp(second,'B','existing');
 await until(second,workerState,s=>s.caches.length===1&&s.caches[0]===cache('B'),'new cache active and old removed');
 console.log('NEW_VERSION_ACTIVATED_DATA_PRESERVED');
 const fresh=await(await fetch(base+'/json/new?about:blank',{method:'PUT'})).json();
 if(!(await fetch(base+'/json/close/'+spare.id)).ok)throw Error('Close second failed');
 await sleep(800);server.closeAllConnections();await new Promise(r=>server.close(r));
 const third=await connect(fresh);await third.call('Page.navigate',{url:origin+'/'});
 await waitApp(third,'B','existing');
 if(first.errors.length||second.errors.length||third.errors.length)throw Error('Unexpected browser exception');
 console.log('UPDATED_VERSION_OFFLINE_START_OK');
 console.log('PWA_UPDATE_LIFECYCLE_OK');
})().catch(e=>{console.error(e);process.exitCode=1;}).finally(()=>{for(const ws of sockets){try{ws.close()}catch{}}if(proc)proc.kill();if(server.listening){server.closeAllConnections();server.close()}});
