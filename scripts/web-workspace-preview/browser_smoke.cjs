const http=require('node:http');
const fs=require('node:fs');
const path=require('node:path');
const os=require('node:os');
const {spawn}=require('node:child_process');
const root=path.resolve(process.argv[2]);
const chrome=process.argv[3];
const out=path.resolve(process.argv[4]);
const profile=fs.mkdtempSync(path.join(os.tmpdir(),'skolary-workspace-'));
const types={'.html':'text/html; charset=utf-8','.js':'text/javascript; charset=utf-8','.wasm':'application/wasm','.json':'application/json','.png':'image/png','.otf':'font/otf','.ttf':'font/ttf','.svg':'image/svg+xml','.bin':'application/octet-stream'};
const server=http.createServer((req,res)=>{
  try {
    const url=new URL(req.url,'http://127.0.0.1');
    const file=path.resolve(root,'.'+decodeURIComponent(url.pathname==='/'?'/index.html':url.pathname));
    if(!file.startsWith(root+path.sep)||!fs.existsSync(file)||!fs.statSync(file).isFile()){res.writeHead(404);res.end();return}
    res.writeHead(200,{'Content-Type':types[path.extname(file)]||'application/octet-stream','Cache-Control':'no-store','X-Content-Type-Options':'nosniff'});
    fs.createReadStream(file).pipe(res);
  } catch {res.writeHead(400);res.end();}
});
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
let proc;const sockets=[];
async function connect(target){
  const ws=new WebSocket(target.webSocketDebuggerUrl);sockets.push(ws);
  await new Promise((r,j)=>{ws.addEventListener('open',r,{once:true});ws.addEventListener('error',j,{once:true})});
  let id=0;const pending=new Map(),errors=[],external=[];
  ws.addEventListener('message',e=>{
    const v=JSON.parse(e.data);
    if(v.method==='Runtime.exceptionThrown') errors.push(v.params.exceptionDetails.text);
    if(v.method==='Network.requestWillBeSent'){
      const u=v.params.request.url;
      if(/^https?:/.test(u)&&!u.startsWith(origin+'/'))external.push(new URL(u).origin);
    }
    const p=pending.get(v.id);if(p){clearTimeout(p.timer);pending.delete(v.id);v.error?p.reject(v.error):p.resolve(v.result);}
  });
  const call=(method,params={})=>new Promise((resolve,reject)=>{
    const n=++id;const timer=setTimeout(()=>{pending.delete(n);reject(Error('CDP timeout: '+method))},15000);
    pending.set(n,{resolve,reject,timer});ws.send(JSON.stringify({id:n,method,params}));
  });
  await call('Page.enable');await call('Runtime.enable');await call('Network.enable');
  return {call,errors,external,ws};
}
let origin;
async function state(tab){
  const v=await tab.call('Runtime.evaluate',{expression:'JSON.stringify({lock:document.documentElement?.dataset.storageLock,status:document.documentElement?.dataset.fixtureStatus,seed:document.documentElement?.dataset.fixtureSeed,subjects:document.documentElement?.dataset.fixtureSubjects,grades:document.documentElement?.dataset.fixtureGrades,error:document.documentElement?.dataset.fixtureError,view:!!document.querySelector("flutter-view")})',returnByValue:true});
  return JSON.parse(v.result?.value||'{}');
}
async function wait(tab,predicate){
  let s;for(let i=0;i<240;i++){await sleep(500);s=await state(tab);if(s.status==='failed')throw Error('Fixture: '+s.error);if(predicate(s))return s;}
  throw Error('Timed out: '+JSON.stringify(s));
}
async function screenshot(tab,name){
  await sleep(2200);
  const s=await tab.call('Page.captureScreenshot',{format:'png'});
  fs.writeFileSync(path.join(out,name),Buffer.from(s.data,'base64'));
}
(async()=>{
  await new Promise(r=>server.listen(0,'127.0.0.1',r));
  origin='http://127.0.0.1:'+server.address().port;
  proc=spawn(chrome,['--headless=new','--disable-gpu','--no-first-run','--no-default-browser-check','--remote-debugging-port=0','--user-data-dir='+profile,'--window-size=1280,920','about:blank'],{stdio:['ignore','ignore','pipe']});
  proc.stderr.on('data',()=>{});
  const active=path.join(profile,'DevToolsActivePort');
  for(let i=0;i<120&&!fs.existsSync(active);i++)await sleep(250);
  if(!fs.existsSync(active))throw Error('Chrome not ready');
  const port=fs.readFileSync(active,'utf8').split(/\r?\n/)[0];
  const base='http://127.0.0.1:'+port;
  const pages=await(await fetch(base+'/json/list')).json();
  const firstTarget=pages.find(p=>p.type==='page');
  const first=await connect(firstTarget);
  await first.call('Page.navigate',{url:origin+'/'});
  const a=await wait(first,s=>s.lock==='held'&&s.status==='ready'&&s.view);
  if(a.seed!=='created'||a.subjects!=='5'||a.grades!=='10')throw Error('Unexpected seeded counts '+JSON.stringify(a));
  await screenshot(first,'WorkspaceDesktop.png');
  if(first.errors.length||first.external.length)throw Error('Unexpected browser exception or network request: '+JSON.stringify({errors:first.errors,external:first.external}));
  console.log('WORKSPACE_DESKTOP_OK | 5 synthetic subjects | 10 synthetic grades');
  const secondTarget=await(await fetch(base+'/json/new?about:blank',{method:'PUT'})).json();
  const second=await connect(secondTarget);
  await second.call('Page.navigate',{url:origin+'/'});
  const blocked=await wait(second,s=>s.lock==='blocked');
  if(blocked.view||blocked.status)throw Error('Blocked tab initialized Flutter');
  await screenshot(second,'SecondTabBlocked.png');
  console.log('EXCLUSIVE_SECOND_TAB_BLOCKED_OK');
  const close=await fetch(base+'/json/close/'+firstTarget.id);
  if(!close.ok)throw Error('Closing first preview tab failed');
  await sleep(1000);
  await second.call('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:1,mobile:true});
  await second.call('Page.reload',{ignoreCache:true});
  const b=await wait(second,s=>s.lock==='held'&&s.status==='ready'&&s.view);
  if(b.seed!=='existing'||b.subjects!=='5'||b.grades!=='10')throw Error('Persistence/reacquire failed '+JSON.stringify(b));
  await screenshot(second,'WorkspaceMobile.png');
  if(second.errors.length||second.external.length)throw Error('Unexpected browser exception or network request: '+JSON.stringify({errors:second.errors,external:second.external}));
  console.log('WORKSPACE_MOBILE_PERSISTENCE_OK');
  console.log('WEB_WORKSPACE_PREVIEW_OK');
})().catch(e=>{console.error(e);process.exitCode=1;}).finally(()=>{for(const ws of sockets){try{ws.close()}catch{}}if(proc)proc.kill();server.closeAllConnections();server.close();});
