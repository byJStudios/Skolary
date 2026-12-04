const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const { spawn } = require('node:child_process');
const os = require('node:os');
const root = path.resolve(process.argv[2]);
const chrome = process.argv[3];
const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'skolary-web-probe-'));
const types = {'.html':'text/html','.js':'text/javascript','.wasm':'application/wasm','.json':'application/json','.png':'image/png','.otf':'font/otf','.bin':'application/octet-stream','.css':'text/css'};
const server = http.createServer((req,res)=>{
  const url = new URL(req.url, 'http://127.0.0.1');
  const name = url.pathname === '/' ? 'index.html' : decodeURIComponent(url.pathname.slice(1));
  const file = path.resolve(root,name);
  if (!file.startsWith(root+path.sep) || !fs.existsSync(file) || !fs.statSync(file).isFile()) {res.writeHead(404);return res.end();}
  res.writeHead(200,{'Content-Type':types[path.extname(file)]||'application/octet-stream','Cache-Control':'no-store'});
  fs.createReadStream(file).pipe(res);
});
const sleep = ms => new Promise(r=>setTimeout(r,ms));
let proc;
(async()=>{
  await new Promise(r=>server.listen(0,'127.0.0.1',r));
  const origin = 'http://127.0.0.1:'+server.address().port;
  proc = spawn(chrome,['--headless=new','--disable-gpu','--no-first-run','--no-default-browser-check','--remote-debugging-port=0','--user-data-dir='+profile,'about:blank'],{stdio:['ignore','ignore','pipe']});
  proc.stderr.on('data',()=>{});
  const active = path.join(profile,'DevToolsActivePort');
  for(let i=0;i<120&&!fs.existsSync(active);i++)await sleep(250);
  if(!fs.existsSync(active)) throw Error('Chrome DevTools not ready');
  const port = fs.readFileSync(active,'utf8').split(/\r?\n/)[0];
  const pages = await (await fetch('http://127.0.0.1:'+port+'/json/list')).json();
  const page=pages.find(p=>p.type==='page');
  if(!page)throw Error('No browser page');
  const ws=new WebSocket(page.webSocketDebuggerUrl);
  await new Promise((r,j)=>{ws.addEventListener('open',r,{once:true});ws.addEventListener('error',j,{once:true})});
  let n=0;const pending=new Map();
  ws.addEventListener('message',e=>{const v=JSON.parse(e.data);const p=pending.get(v.id);if(p){pending.delete(v.id);v.error?p.reject(v.error):p.resolve(v.result);}});
  const cdp=(method,params={})=>new Promise((resolve,reject)=>{const id=++n;pending.set(id,{resolve,reject});ws.send(JSON.stringify({id,method,params}));});
  await cdp('Page.enable');await cdp('Runtime.enable');
  for(const phase of ['seed','verify']){
    await cdp('Page.navigate',{url:origin+'/?phase='+phase});
    let status;
    for(let i=0;i<240;i++){
      await sleep(500);
      const v=await cdp('Runtime.evaluate',{expression:'JSON.stringify({status:document.documentElement?.getAttribute("data-probe-status"),phase:document.documentElement?.getAttribute("data-probe-phase"),detail:document.documentElement?.getAttribute("data-probe-detail")})',returnByValue:true});
      if(!v.result?.value)continue;
      status=JSON.parse(v.result.value);
      if(status.status==='failed')throw Error(phase+': '+status.detail);
      if(status.status==='passed'&&status.phase===phase)break;
    }
    if(status?.status!=='passed'||status?.phase!==phase)throw Error('Timed out: '+phase+' '+JSON.stringify(status));
    console.log('BROWSER '+phase+' PASS');
  }
  ws.close();
  console.log('WEB_STORAGE_PROBE_OK');
})().catch(e=>{console.error(e);process.exitCode=1;}).finally(()=>{if(proc)proc.kill();server.close();});
