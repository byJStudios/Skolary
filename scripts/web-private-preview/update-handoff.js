import {updateLanguage,updateStrings} from "./update-strings.js";
import {workerVersion} from "./worker-version.js";
const status = document.getElementById("status");
const root = document.documentElement;
const params = new URL(location.href).searchParams;
const target = params.get("target");
const scoped = location.pathname === "/private-preview/update/";
const scope = location.origin + "/private-preview/";
const lockName = "skolary-private-preview-v1";
const home = "/private-preview/"+(params.get("view")==="signatures"?"?view=signatures":"");
const sleep = ms => new Promise(resolve=>setTimeout(resolve,ms));
root.lang = updateLanguage(params.get("lang"));
const t = updateStrings(root.lang);
document.title = t.title;
document.getElementById("heading").textContent = t.heading;
document.getElementById("preserved").textContent = t.preserved;
const back = document.getElementById("back");
back.textContent = t.back;
back.href = home;
function report(state,text) {
  status.textContent=text;
  root.dataset.handoff=state;
}
report("starting",t.initial);
function activate(worker,proof) {
  return new Promise(resolve=>{
    const channel=new MessageChannel();
    const finish=value=>{clearTimeout(timer);channel.port1.close();resolve(value);};
    const timer=setTimeout(()=>finish(false),2500);
    channel.port1.onmessage=event=>finish(event.data?.accepted===true);
    try{worker.postMessage({type:"SKOLARY_ACTIVATE_QUIESCENT",target,proof},[channel.port2]);}
    catch{finish(false);}
  });
}
async function scopedUpdate(registration) {
  return navigator.locks.request(lockName,{mode:"exclusive",ifAvailable:true},async lock=>{
    if(!lock){report("waiting",t.closeSessions);return false;}
    return navigator.locks.request("skolary-private-signature-portal-v1",{mode:"exclusive",ifAvailable:true},async portal=>{
    if(!portal){report("waiting",t.closeSessions);return false;}
    const current=async()=>registration.active?.state==="activated" &&
      await workerVersion(registration.active)===target &&
      await workerVersion(navigator.serviceWorker.controller)===target;
    if(await current())return true;
    const waiting=registration.waiting;
    if(!waiting||await workerVersion(waiting)!==target)return false;
    report("waiting",t.closeSessions);
    const proof=crypto.randomUUID();
    // The witness remains held together with the exclusive workspace lock
    // while the waiting worker verifies the handoff.
    if(!(await navigator.locks.request("skolary-pwa-handoff:"+proof,{mode:"exclusive",ifAvailable:true},witness=>witness?activate(waiting,proof):false)))return false;
    report("activating",t.initial);
    back.hidden=true;
    for(let i=0;i<60;i++){
      if(await current())return true;
      await sleep(500);
    }
    back.hidden=false;
    return false;
    });
  });
}
async function run() {
  if(!/^[a-f0-9]{64}$/.test(target||"")||!navigator.serviceWorker||!navigator.locks||
     (!scoped&&navigator.serviceWorker.controller)){
    report("failed",t.handoffFailed);return;
  }
  const deadline=Date.now()+60000;
  while(Date.now()<deadline){
    try{
      const registration=await navigator.serviceWorker.getRegistration(scope);
      if(!registration){
        // Legacy iOS handoff may have opened a separate Safari storage context.
        if(!scoped){back.hidden=true;report("legacy-reopen",t.legacyReopen);return;}
      }else if(registration.scope===scope){
        if(scoped){
          if(await scopedUpdate(registration)){
            report("activated",t.initial);
            location.replace(home);return;
          }
        }else if(registration.active?.state==="activated"&&await workerVersion(registration.active)===target){
          const free=await navigator.locks.request(lockName,{mode:"exclusive",ifAvailable:true},lock=>Boolean(lock));
          if(free){report("activated",t.initial);location.replace(home);return;}
        }
      }
    }catch{}
    report("waiting",scoped?t.closeSessions:t.wait);
    await sleep(1000);
  }
  report("timeout",scoped?t.timeout:t.legacyReopen);
}
void run();
