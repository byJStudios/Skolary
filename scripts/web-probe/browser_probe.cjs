const http = require('node:http');
const https = require('node:https');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const { spawn } = require('node:child_process');
const os = require('node:os');
const root = path.resolve(process.argv[2]);
const chrome = process.argv[3];
const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'skolary-web-probe-'));
const types = {'.html':'text/html','.js':'text/javascript','.wasm':'application/wasm','.json':'application/json','.png':'image/png','.otf':'font/otf','.bin':'application/octet-stream','.css':'text/css'};
const canonical = process.argv[4] === 'canonical-sync';
const profileLocal = process.argv[4] === 'profile-local';
const host = 'skolary-jstudios.pages.dev';
const tlsDir = process.env.SKOLARY_TEST_TLS_DIRECTORY;
const basePath = canonical ? '/private-preview/' : '/';
let pin, tls;
if(canonical) {
  const cert = new crypto.X509Certificate(fs.readFileSync(path.join(tlsDir,'fixture.cer')));
  pin = crypto.createHash('sha256').update(cert.publicKey.export({type:'spki',format:'der'})).digest('base64');
  tls = {pfx:fs.readFileSync(path.join(tlsDir,'fixture.p12')),passphrase:process.env.SKOLARY_TEST_TLS_PASSWORD};
}
const serve = (req,res)=>{
  const url = new URL(req.url, canonical ? 'https://'+host : 'http://127.0.0.1');
  if(req.method !== 'GET' || (canonical && (req.headers.host !== host || url.origin !== 'https://'+host || !url.pathname.startsWith(basePath)))) {
    res.writeHead(403);return res.end();
  }
  const name = url.pathname === basePath ? 'index.html' : decodeURIComponent(url.pathname.slice(basePath.length));
  const file = path.resolve(root,name);
  if (!file.startsWith(root+path.sep) || !fs.existsSync(file) || !fs.statSync(file).isFile()) {res.writeHead(404);return res.end();}
  res.writeHead(200,{'Content-Type':types[path.extname(file)]||'application/octet-stream','Cache-Control':'no-store'});
  fs.createReadStream(file).pipe(res);
};
const server = canonical ? https.createServer(tls,serve) : http.createServer(serve);
server.on('connect',(_req,socket)=>socket.destroy());
const sleep = ms => new Promise(r=>setTimeout(r,ms));
let proc;
(async()=>{
  await new Promise(r=>server.listen(0,'127.0.0.1',r));
  const origin = canonical ? 'https://'+host : 'http://127.0.0.1:'+server.address().port;
  const args = ['--headless=new','--disable-gpu','--no-first-run','--no-default-browser-check','--remote-debugging-port=0','--user-data-dir='+profile,'--no-proxy-server','--disable-background-networking'];
  if(canonical) args.push('--host-resolver-rules=MAP '+host+' 127.0.0.1:'+server.address().port+', MAP * ~NOTFOUND, EXCLUDE localhost','--ignore-certificate-errors-spki-list='+pin);
  if(profileLocal) args.push('--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE localhost, EXCLUDE 127.0.0.1');
  proc = spawn(chrome,[...args,'about:blank'],{stdio:['ignore','ignore','pipe']});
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
  let n=0;const pending=new Map(),external=[];
  ws.addEventListener('message',e=>{
    const v=JSON.parse(e.data);
    if((canonical || profileLocal) && v.method==='Network.requestWillBeSent' && /^https?:/.test(v.params.request.url) && new URL(v.params.request.url).origin!==origin) external.push('unexpected external request');
    const p=pending.get(v.id);if(p){clearTimeout(p.timer);pending.delete(v.id);v.error?p.reject(v.error):p.resolve(v.result);}
  });
  const cdp=(method,params={})=>new Promise((resolve,reject)=>{const id=++n;const timer=setTimeout(()=>{pending.delete(id);reject(Error('CDP timeout '+method))},15000);pending.set(id,{resolve,reject,timer});ws.send(JSON.stringify({id,method,params}));});
  await cdp('Page.enable');await cdp('Runtime.enable');await cdp('Network.enable');
  for(const phase of (profileLocal ? ['seed','verify','deleted'] : ['seed','verify'])){
    await cdp('Page.navigate',{url:origin+basePath+'?phase='+phase});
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
  if(profileLocal) {
    await cdp('Page.navigate',{url:origin+basePath+'?phase=parallel-a'});
    let ready=false;
    for(let i=0;i<240;i++){
      await sleep(250);
      const v=await cdp('Runtime.evaluate',{expression:"localStorage.getItem('profile-ready-parallel-a')",returnByValue:true});
      if(v.result?.value==='1'){ready=true;break;}
    }
    if(!ready)throw Error('Parallel primary did not reach barrier');
    await cdp('Runtime.evaluate',{expression:"(()=>{const f=document.createElement('iframe');f.id='profile-peer';f.src='?phase=parallel-b';f.style.cssText='position:fixed;left:0;top:0;width:400px;height:300px';document.body.appendChild(f);})()"});
    let done=false;
    for(let i=0;i<240;i++){
      await sleep(500);
      const v=await cdp('Runtime.evaluate',{expression:"JSON.stringify([document.documentElement,document.getElementById('profile-peer')?.contentDocument?.documentElement].map(x=>[x?.getAttribute('data-probe-status'),x?.getAttribute('data-probe-phase'),x?.getAttribute('data-probe-detail')]))",returnByValue:true});
      if(!v.result?.value)continue;
      const states=JSON.parse(v.result.value);
      if(states.some(s=>s[0]==='failed'))throw Error('Parallel fixture '+JSON.stringify(states));
      if(states[0][0]==='passed'&&states[0][1]==='parallel-a'&&states[1][0]==='passed'&&states[1][1]==='parallel-b'){done=true;break;}
    }
    if(!done)throw Error('Parallel profile fixture timed out');
    console.log('PROFILE_PARALLEL_DOCUMENTS_OK');
  }
  if(external.length)throw Error('Fixture attempted external network access');
  if(canonical)console.log('CANONICAL_STABLE_AUTH_COORDINATOR_BIDIRECTIONAL_OK');
  if(profileLocal)console.log('PROFILE_RELOAD_AND_DELETE_OK');
  ws.close();
  console.log('WEB_STORAGE_PROBE_OK');
})().catch(e=>{console.error(e);process.exitCode=1;}).finally(()=>{if(proc)proc.kill();server.close();});
