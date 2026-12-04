const http=require('node:http'),fs=require('node:fs'),path=require('node:path'),os=require('node:os');
const {spawn}=require('node:child_process');
const root=path.resolve(process.argv[2]),chrome=process.argv[3],out=process.argv[4];
const profile=fs.mkdtempSync(path.join(os.tmpdir(),'skolary-offline-'));
const types={'.html':'text/html; charset=utf-8','.js':'text/javascript; charset=utf-8','.wasm':'application/wasm','.json':'application/json','.png':'image/png','.otf':'font/otf','.ttf':'font/ttf','.svg':'image/svg+xml','.bin':'application/octet-stream'};
const server=http.createServer((req,res)=>{
 try{
   const url=new URL(req.url,'http://127.0.0.1');
   const file=path.resolve(root,'.'+decodeURIComponent(url.pathname==='/'?'/index.html':url.pathname));
   if(!file.startsWith(root+path.sep)||!fs.existsSync(file)||!fs.statSync(file).isFile()){res.writeHead(404);res.end();return}
   res.writeHead(200,{'Content-Type':types[path.extname(file)]||'application/octet-stream','Cache-Control':'no-store','X-Content-Type-Options':'nosniff'});
   fs.createReadStream(file).pipe(res);
 }catch{res.writeHead(400);res.end()}
});
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
let proc,origin;const sockets=[];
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
async function evaluate(tab,expression){const v=await tab.call('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true});if(v.exceptionDetails)throw Error('Evaluation failed');return v.result.value}
async function wait(tab,phase){
 let s;for(let i=0;i<240;i++){
  await sleep(500);
  s=JSON.parse(await evaluate(tab,'JSON.stringify({pwa:document.documentElement?.dataset.pwaStatus,lock:document.documentElement?.dataset.storageLock,status:document.documentElement?.dataset.fixtureStatus,seed:document.documentElement?.dataset.fixtureSeed,subjects:document.documentElement?.dataset.fixtureSubjects,grades:document.documentElement?.dataset.fixtureGrades,error:document.documentElement?.dataset.fixtureError,view:!!document.querySelector("flutter-view"),controlled:!!navigator.serviceWorker?.controller})'));
  if(s.status==='failed'||s.pwa==='failed'||s.lock==='blocked')throw Error('Preview failed '+JSON.stringify(s));
  if(s.status==='ready'&&s.pwa==='ready'&&s.controlled&&s.lock==='held'&&s.view){
    if(s.seed!==phase||s.subjects!=='5'||s.grades!=='10')throw Error('Unexpected data '+JSON.stringify(s));return s;
  }
 }
 throw Error('Startup timeout '+JSON.stringify(s));
}
(async()=>{
 await new Promise(r=>server.listen(0,'127.0.0.1',r));origin='http://127.0.0.1:'+server.address().port;
 proc=spawn(chrome,['--headless=new','--disable-gpu','--no-first-run','--no-default-browser-check','--remote-debugging-port=0','--user-data-dir='+profile,'--window-size=1280,920','about:blank'],{stdio:['ignore','ignore','pipe']});proc.stderr.on('data',()=>{});
 const active=path.join(profile,'DevToolsActivePort');for(let i=0;i<120&&!fs.existsSync(active);i++)await sleep(250);if(!fs.existsSync(active))throw Error('Chrome not ready');
 const port=fs.readFileSync(active,'utf8').split(/\r?\n/)[0],base='http://127.0.0.1:'+port;
 const pages=await(await fetch(base+'/json/list')).json(),target=pages.find(p=>p.type==='page');
 const first=await connect(target);
 await first.call('Page.navigate',{url:origin+'/'});
 await wait(first,'created');
 const expected=JSON.parse(fs.readFileSync(path.join(root,'static-cache-evidence.json'),'utf8'));
 const actual=JSON.parse(await evaluate(first,'(async()=>{const keys=await caches.keys();const names=keys.filter(k=>k.startsWith("skolary-synthetic-static-"));const cache=await caches.open(names[0]);return JSON.stringify({names,paths:(await cache.keys()).map(r=>new URL(r.url).pathname).sort()})})()'));
 if(actual.names.length!==1||actual.names[0]!=='skolary-synthetic-static-'+expected.version||JSON.stringify(actual.paths)!==JSON.stringify(expected.assets.map(a=>a.url).sort()))throw Error('Static cache inventory mismatch');
 const manifest=await first.call('Page.getAppManifest');
 if(!manifest.data||manifest.errors?.some(x=>x.critical))throw Error('Manifest parsing failed');
 let installability;try{installability=await first.call('Page.getInstallabilityErrors')}catch{installability={unsupported:true}}
 fs.writeFileSync(path.join(out,'ManifestInspection.json'),JSON.stringify({manifest,installability},null,2));
 console.log('STATIC_CACHE_INVENTORY_OK | '+actual.paths.length+' exact static assets');
 const spare=await(await fetch(base+'/json/new?about:blank',{method:'PUT'})).json();
 const close=await fetch(base+'/json/close/'+target.id);if(!close.ok)throw Error('Closing first tab failed');
 await sleep(1000);
 // Physically stop the only origin server, not just a simulated offline flag.
 server.closeAllConnections();await new Promise(r=>server.close(r));
 const second=await connect(spare);
 await second.call('Page.navigate',{url:origin+'/'});
 await wait(second,'existing');
 await sleep(2500);
 if(first.errors.length||second.errors.length)throw Error('Browser exception '+JSON.stringify([...first.errors,...second.errors]));
 const shot=await second.call('Page.captureScreenshot',{format:'png'});
 fs.writeFileSync(path.join(out,'OfflineWorkspace.png'),Buffer.from(shot.data,'base64'));
 console.log('OFFLINE_COLD_TAB_START_OK | server stopped | persisted SQLite data');
 console.log('MANIFEST_INSTALLABILITY_DIAGNOSTIC '+JSON.stringify(installability));
 console.log('OFFLINE_BROWSER_PROBE_OK');
})().catch(e=>{console.error(e);process.exitCode=1;}).finally(()=>{for(const ws of sockets){try{ws.close()}catch{}}if(proc)proc.kill();if(server.listening){server.closeAllConnections();server.close()}});
