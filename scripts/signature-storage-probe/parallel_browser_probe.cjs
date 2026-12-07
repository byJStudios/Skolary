const http=require('node:http'),fs=require('node:fs'),path=require('node:path'),os=require('node:os'),crypto=require('node:crypto');
const {spawn}=require('node:child_process');
const root=path.resolve(process.argv[2]),chrome=process.argv[3];
const profile=fs.mkdtempSync(path.join(os.tmpdir(),'skolary-signature-parallel-'));
const types={'.html':'text/html','.js':'text/javascript','.wasm':'application/wasm','.json':'application/json','.png':'image/png','.otf':'font/otf','.ttf':'font/ttf','.bin':'application/octet-stream'};
const server=http.createServer((req,res)=>{
 try{
 const u=new URL(req.url,'http://127.0.0.1');
 const f=path.resolve(root,u.pathname==='/'?'index.html':decodeURIComponent(u.pathname.slice(1)));
 if(req.method!=='GET'||!f.startsWith(root+path.sep)||!fs.existsSync(f)||!fs.statSync(f).isFile()){res.writeHead(404);res.end();return}
 res.writeHead(200,{'Content-Type':types[path.extname(f)]||'application/octet-stream','Cache-Control':'no-store'});fs.createReadStream(f).pipe(res);
 }catch{res.writeHead(400);res.end()}
});
const sleep=ms=>new Promise(r=>setTimeout(r,ms));const sockets=[];let proc;
async function connect(target){
 const ws=new WebSocket(target.webSocketDebuggerUrl);sockets.push(ws);
 await new Promise((r,j)=>{ws.addEventListener('open',r,{once:true});ws.addEventListener('error',j,{once:true})});
 let id=0;const pending=new Map();
 ws.addEventListener('message',e=>{const v=JSON.parse(e.data),p=pending.get(v.id);if(p){clearTimeout(p.timer);pending.delete(v.id);v.error?p.reject(v.error):p.resolve(v.result)}});
 const call=(method,params={})=>new Promise((resolve,reject)=>{const n=++id,timer=setTimeout(()=>{pending.delete(n);reject(Error('CDP timeout '+method))},15000);pending.set(n,{resolve,reject,timer});ws.send(JSON.stringify({id:n,method,params}))});
 await call('Page.enable');await call('Runtime.enable');
 return {call};
}
async function ev(tab,expression){const v=await tab.call('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true});if(v.exceptionDetails)throw Error('evaluation failed');return v.result.value}
async function wait(tab,status){
 let last;
 for(let i=0;i<240;i++){const state=await ev(tab,'JSON.stringify({status:document.documentElement?.dataset.probeStatus,detail:document.documentElement?.dataset.probeDetail,view:!!document.querySelector("flutter-view"),visibility:document.visibilityState,mode:new URL(location.href).searchParams.get("mode"),result:document.documentElement?.dataset.probeResult})');if(state){const s=JSON.parse(state);last=s;if(s.status==='failed')throw Error('fixture failed '+s.detail);if(s.status===status)return s.result?JSON.parse(s.result):null}await sleep(250)}
 throw Error('phase timeout '+status+' '+JSON.stringify(last));
}
(async()=>{
 await new Promise(r=>server.listen(0,'127.0.0.1',r));
 const origin='http://127.0.0.1:'+server.address().port,nonce=crypto.randomBytes(16).toString('hex');
 proc=spawn(chrome,['--headless=new','--disable-background-timer-throttling','--disable-renderer-backgrounding','--disable-backgrounding-occluded-windows','--disable-gpu','--no-first-run','--no-default-browser-check','--remote-debugging-port=0','--user-data-dir='+profile,'--no-proxy-server','--disable-background-networking','--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE localhost, EXCLUDE 127.0.0.1','about:blank'],{stdio:['ignore','ignore','pipe']});proc.stderr.on('data',()=>{});
 const active=path.join(profile,'DevToolsActivePort');for(let i=0;i<120&&!fs.existsSync(active);i++)await sleep(250);
 const port=fs.readFileSync(active,'utf8').split(/\r?\n/)[0],base='http://127.0.0.1:'+port;
 const first=await connect((await(await fetch(base+'/json/list')).json()).find(x=>x.type==='page'));
 const second=await connect(await(await fetch(base+'/json/new?about:blank',{method:'PUT'})).json());
 await Promise.all([first.call('Page.navigate',{url:origin+'/?mode=left&nonce='+nonce}),second.call('Page.navigate',{url:origin+'/?mode=right&nonce='+nonce})]);
 await first.call('Page.bringToFront');await wait(first,'ready');
 await second.call('Page.bringToFront');await wait(second,'ready');
 await Promise.all([ev(first,'document.documentElement.dataset.probeGo="yes"'),ev(second,'document.documentElement.dataset.probeGo="yes"')]);
 const [left,right]=await Promise.all([wait(first,'passed'),wait(second,'passed')]);
 const merged={...left,...right};if(Object.keys(left).length!==7||Object.keys(right).length!==8||Object.keys(merged).length!==15)throw Error('Slot collision');
 console.log('TWO_DOCUMENT_REGISTRATION_OK | 15 unique slots');
 await first.call('Page.navigate',{url:origin+'/?mode=verify&nonce='+nonce});
 const actual=await wait(first,'passed');if(Object.keys(actual).length!==15||Object.entries(merged).some(([k,v])=>actual[k]!==v))throw Error('Stored bytes changed');
 console.log('CROSS_DOCUMENT_SECURE_STORAGE_OK | exact PNG digests | legacy retained | capacity | error release');
})().catch(e=>{console.error(e.message);process.exitCode=1}).finally(async()=>{for(const ws of sockets)ws.close();if(proc){proc.kill();await sleep(1000)}server.close();try{fs.rmSync(profile,{recursive:true,force:true})}catch{}});
