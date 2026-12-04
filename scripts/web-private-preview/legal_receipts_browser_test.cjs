const assert = require('node:assert/strict');
const fs = require('node:fs'), path = require('node:path'), os = require('node:os');
const {spawn} = require('node:child_process');
const http = require('node:http');
const chrome = process.argv[2];
if (!chrome) throw Error('Provide Chrome executable');
const source = fs.readFileSync(path.join(__dirname,'legal-receipts.js'));
const profile = fs.mkdtempSync(path.join(os.tmpdir(),'skolary-legal-fixture-'));
const server = http.createServer((req,res)=>{
  if(req.url==='/legal-receipts.js'){
    res.writeHead(200,{'Content-Type':'text/javascript','Cache-Control':'no-store'});
    res.end(source);
  }else if(req.url==='/'){
    res.writeHead(200,{'Content-Type':'text/html'});
    res.end('<!doctype html><title>Synthetic legal fixture</title>');
  }else{res.writeHead(404);res.end();}
});
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
let proc;const sockets=[];
async function tab(target){
  const ws = new WebSocket(target.webSocketDebuggerUrl); sockets.push(ws);
  await new Promise((resolve,reject)=>{ws.addEventListener('open',resolve,{once:true});ws.addEventListener('error',reject,{once:true});});
  let id=0; const pending=new Map();
  ws.addEventListener('message',e=>{
    const v=JSON.parse(e.data), p=pending.get(v.id);
    if(p){clearTimeout(p.timer);pending.delete(v.id);v.error?p.reject(v.error):p.resolve(v.result);}
  });
  const call=(method,params={})=>new Promise((resolve,reject)=>{
    const n=++id,timer=setTimeout(()=>{pending.delete(n);reject(Error('CDP timeout '+method));},20000);
    pending.set(n,{resolve,reject,timer});ws.send(JSON.stringify({id:n,method,params}));
  });
  await call('Page.enable');await call('Runtime.enable');
  return {call, eval:async expression=>{
    const result=await call('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true});
    if(result.exceptionDetails)throw Error(result.exceptionDetails.exception?.description||'Evaluation failed');
    return result.result.value;
  }};
}
(async()=>{
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  const origin='http://127.0.0.1:'+server.address().port;
  proc=spawn(chrome,['--headless=new','--disable-gpu','--no-first-run','--no-default-browser-check','--remote-debugging-port=0','--user-data-dir='+profile,'about:blank'],{stdio:'ignore'});
  const portFile=path.join(profile,'DevToolsActivePort');
  for(let i=0;i<120&&!fs.existsSync(portFile);i++)await sleep(250);
  if(!fs.existsSync(portFile))throw Error('Isolated Chrome did not start');
  const base='http://127.0.0.1:'+fs.readFileSync(portFile,'utf8').split(/\r?\n/)[0];
  const initial=(await(await fetch(base+'/json/list')).json()).find(p=>p.type==='page');
  const a=await tab(initial);
  const b=await tab(await(await fetch(base+'/json/new?about:blank',{method:'PUT'})).json());
  async function setup(t){
    await t.call('Page.navigate',{url:origin+'/'});
    for(let i=0;i<80;i++){if(await t.eval('location.origin')===origin&&await t.eval('document.readyState')==='complete')break;await sleep(100);}
    await t.eval("(async()=>{const {createLegalReceipts}=await import('/legal-receipts.js');globalThis.live=true;globalThis.receipts=createLegalReceipts(indexedDB,()=>live);globalThis.s='a'.repeat(64);globalThis.other='b'.repeat(64);globalThis.f='c'.repeat(64);globalThis.next='d'.repeat(64);return true;})()");
  }
  await setup(a);await setup(b);
  assert.deepEqual(await a.eval('(async()=>await indexedDB.databases())()'),[]);
  console.log('PASS lazy module initialization creates no database');
  assert.equal(await a.eval('receipts.read(s,f)'),'{"raw":null}');
  assert.equal(await a.eval('receipts.compareWrite(s,f,null,"first")'),true);
  assert.equal(await b.eval('receipts.read(s,f)'),'{"raw":"first"}');
  assert.equal(await b.eval('receipts.compareWrite(s,f,null,"stale")'),false);
  assert.equal(await a.eval('receipts.read(other,f)'),'{"raw":null}');
  assert.equal(await a.eval('receipts.read(s,next)'),'{"raw":null}');
  console.log('PASS account and document isolation; stale compare-and-write blocked');
  const results=await Promise.all([a.eval('receipts.compareWrite(s,next,null,"A")'),b.eval('receipts.compareWrite(s,next,null,"B")')]);
  assert.equal(results.filter(x=>x===true).length,1);
  assert.equal(results.filter(x=>x===false).length,1);
  const winner=results[0]?'A':'B';
  assert.equal(await a.eval('receipts.read(s,next)'),JSON.stringify({raw:winner}));
  console.log('PASS concurrent cross-tab writes commit exactly one receipt');
  await setup(a);
  assert.equal(await a.eval('receipts.read(s,f)'),'{"raw":"first"}');
  assert.equal(await a.eval('receipts.read(s,next)'),JSON.stringify({raw:winner}));
  console.log('PASS reopening page preserves earlier document version');
  assert.equal(await a.eval('receipts.read("bad",f).then(()=>false,()=>true)'),true);
  assert.equal(await a.eval('receipts.compareWrite(s,f,"first","x".repeat(4097)).then(()=>false,()=>true)'),true);
  assert.equal(await a.eval('(live=false,receipts.read(s,f)).then(()=>false,()=>true)'),true);
  assert.equal(await a.eval('receipts.compareWrite(s,f,"first","revoked").then(()=>false,()=>true)'),true);
  assert.equal(await b.eval('receipts.read(s,f)'),'{"raw":"first"}');
  console.log('PASS invalid payload/scope and revoked document stay blocked');
  await b.eval("(async()=>{const r=indexedDB.open('skolary-legal-receipts-v1',1);const db=await new Promise((ok,no)=>{r.onsuccess=()=>ok(r.result);r.onerror=no;});await new Promise((ok,no)=>{const tx=db.transaction('receipts','readwrite');tx.objectStore('receipts').put(null,s+':'+f);tx.oncomplete=ok;tx.onerror=no;});db.close();return true;})()");
  assert.equal(await b.eval('receipts.read(s,f).then(()=>false,()=>true)'),true);
  assert.equal(await b.eval('receipts.compareWrite(s,f,null,"replacement").then(()=>false,()=>true)'),true);
  console.log('PASS corrupt record is not interpreted as vacancy');
  const databases=await b.eval('(async()=> (await indexedDB.databases()).map(x=>x.name))()');
  assert.deepEqual(databases,['skolary-legal-receipts-v1']);
  console.log('LEGAL_RECEIPT_BROWSER_OK | isolated Chrome; no school database or account access');
})().catch(error=>{console.error(error);process.exitCode=1;}).finally(async()=>{
  for(const ws of sockets){try{ws.close()}catch{}}
  server.close();
  if(proc){try{proc.kill();}catch{}await sleep(1000);}
  try{fs.rmSync(profile,{recursive:true,force:true,maxRetries:5,retryDelay:200});}catch{console.log('Temporary isolated Chrome profile retained: '+profile);}
});
