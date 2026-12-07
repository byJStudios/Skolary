import {createStorageStatus} from "./storage-status.js";
import {createLegalReceipts} from "./legal-receipts.js";
import {createSchoolStorageProbe} from "./school-storage-evidence.js";

const root = document.documentElement;
// Generated hosted build marker; local development remains null.
const expectedBuild = null;
async function controllerMatchesBuild() {
  const controller = navigator.serviceWorker?.controller;
  if (!expectedBuild || !controller) return true;
  return new Promise(resolve => {
    const channel = new MessageChannel();
    const finish = value => { clearTimeout(timer); channel.port1.close(); resolve(value); };
    const timer = setTimeout(()=>finish(false),2500);
    channel.port1.onmessage = event => finish(
      navigator.serviceWorker.controller === controller && event.data?.build === expectedBuild);
    try { controller.postMessage({type:"SKOLARY_STATIC_VERSION"},[channel.port2]); }
    catch { finish(false); }
  });
}
let documentLive = true;
addEventListener("pagehide",()=>{documentLive=false;});
Object.defineProperty(globalThis,"skolaryLegalReceipts",{
  value:createLegalReceipts(globalThis.indexedDB,()=>documentLive &&
    root.dataset.storageLock==="held" && isSecureContext &&
    location.pathname==="/private-preview/"),
  configurable:false,writable:false
});
Object.defineProperty(globalThis,"skolarySchoolStorageEvidence",{
  value:createSchoolStorageProbe(globalThis.indexedDB,globalThis.IDBKeyRange,()=>documentLive &&
    root.dataset.storageLock==="held" && isSecureContext &&
    location.pathname==="/private-preview/"),
  configurable:false,writable:false
});
Object.defineProperty(globalThis,"skolaryStorageStatus",{
  value:createStorageStatus(navigator.storage,()=>navigator.onLine),
  configurable:false,writable:false
});
// Never revive an authenticated document from the back-forward cache.
addEventListener("pagehide",()=>{document.body.style.visibility="hidden";});
addEventListener("pageshow",event=>{if(event.persisted)location.reload();});
const blocked = message => {
  root.dataset.storageLock = "blocked";
  document.body.textContent = message;
};
if (location.origin !== "http://localhost:8765" ||
    location.pathname !== "/private-preview/" ||
    !navigator.locks || !isSecureContext) {
  blocked("Private Skolary-Vorschau nur am vorgesehenen lokalen Entwicklungsstandort verfügbar.");
} else {
  navigator.locks.request("skolary-private-preview-v1", {mode:"exclusive", ifAvailable:true}, async lock => {
    if (!lock) {
      blocked("Skolary ist bereits in einem anderen Tab geöffnet. Schließe ihn und lade diese Seite neu.");
      return;
    }
    // Never start Flutter/SQLite with an obsolete entry and new controller.
    if (!(await controllerMatchesBuild())) {
      blocked("Skolary wurde aktualisiert. Bitte erneut öffnen.");
      return;
    }
    root.dataset.storageLock = "held";
    await import("./auth.js");
    return new Promise(() => {});
  }).catch(() => blocked("Private Vorschau konnte nicht gestartet werden."));
}
