'use strict';
const fs=require('node:fs'),path=require('node:path'),os=require('node:os'),assert=require('node:assert/strict');
const {spawn}=require('node:child_process'),{pathToFileURL}=require('node:url');
const fixture=path.resolve(process.argv[2]),chrome=process.argv[3];
const html=path.join(fixture,'open-encrypted-backup.html'),backup=path.join(fixture,'synthetic.skolarybackup');
const profile=fs.mkdtempSync(path.join(os.tmpdir(),'skolary-offline-reader-'));
const downloads=path.join(profile,'Downloads');fs.mkdirSync(downloads);
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
let proc,ws;
async function main(){
 proc=spawn(chrome,['--headless=new','--disable-gpu','--disable-background-networking','--no-first-run','--no-default-browser-check','--no-proxy-server','--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE localhost','--remote-debugging-port=0','--user-data-dir='+profile,'about:blank'],{stdio:['ignore','ignore','pipe']});
 proc.stderr.on('data',()=>{});
 const active=path.join(profile,'DevToolsActivePort');
 for(let i=0;i<120&&!fs.existsSync(active);i++)await sleep(250);
 assert(fs.existsSync(active),'Chrome start');
 const port=fs.readFileSync(active,'utf8').split(/\r?\n/)[0];
 const pages=await(await fetch('http://127.0.0.1:'+port+'/json/list')).json();
 ws=new WebSocket(pages.find(x=>x.type==='page').webSocketDebuggerUrl);
 await new Promise((r,j)=>{ws.addEventListener('open',r,{once:true});ws.addEventListener('error',j,{once:true});});
 let id=0;const pending=new Map(),errors=[],network=[];
 ws.addEventListener('message',e=>{
  const v=JSON.parse(e.data);
  if(v.method==='Runtime.exceptionThrown')errors.push(v.params.exceptionDetails.text);
  if(v.method==='Network.requestWillBeSent'&&/^https?:/.test(v.params.request.url))network.push(v.params.request.url);
  const p=pending.get(v.id);if(p){clearTimeout(p.timer);pending.delete(v.id);v.error?p.reject(Error(v.error.message)):p.resolve(v.result)}
 });
 const call=(method,params={})=>new Promise((resolve,reject)=>{const n=++id;const timer=setTimeout(()=>{pending.delete(n);reject(Error('CDP timeout '+method))},15000);pending.set(n,{resolve,reject,timer});ws.send(JSON.stringify({id:n,method,params}));});
 const evaljs=async(expression,userGesture=false)=>{const r=await call('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true,userGesture});if(r.exceptionDetails)throw Error('Evaluation failed');return r.result.value;};
 await call('Page.enable');await call('Runtime.enable');await call('Network.enable');await call('DOM.enable');
 await call('Browser.setDownloadBehavior',{behavior:'allow',downloadPath:downloads});
 await call('Page.navigate',{url:pathToFileURL(html).href});
 for(let i=0;i<80;i++){if(await evaljs('document.readyState==="complete" && typeof decryptBackup==="function"'))break;await sleep(100);}
 assert(await evaljs('isSecureContext && !!crypto.subtle && location.protocol==="file:"'));
 const root=await call('DOM.getDocument'),field=await call('DOM.querySelector',{nodeId:root.root.nodeId,selector:'#file'});
 assert(field.nodeId);
 await call('DOM.setFileInputFiles',{nodeId:field.nodeId,files:[backup]});
 await evaljs('document.getElementById("password").value="Synthetic reader fixture password";document.getElementById("open").click();true',true);
 for(let i=0;i<120;i++){if(await evaljs('!document.getElementById("save").disabled'))break;await sleep(100);}
 assert(await evaljs('!document.getElementById("save").disabled && document.getElementById("password").value===""'));
 await evaljs('document.getElementById("save").click();true',true);
 const output=path.join(downloads,'Skolary_Recovered_Records.json');
 for(let i=0;i<120&&!fs.existsSync(output);i++)await sleep(100);
 assert(fs.existsSync(output));
 const data=JSON.parse(fs.readFileSync(output,'utf8'));
 assert.equal(data.tables.grades[0].grade_tenths,17);
 await evaljs('document.getElementById("clear").click();true',true);
 assert(await evaljs('document.getElementById("save").disabled && document.getElementById("file").value===""'));
 assert.deepEqual(network,[]);assert.deepEqual(errors,[]);
 console.log('OFFLINE_READER_CHROME_OK | file:// | local file selection | decrypt | JSON download | clear | no HTTP requests');
}
main().catch(e=>{console.error(e);process.exitCode=1;}).finally(()=>{if(ws)ws.close();if(proc)proc.kill();});
