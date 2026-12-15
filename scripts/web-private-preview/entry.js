import {createStorageStatus} from "./storage-status.js";
import {updateStrings} from "./update-strings.js";
import {createLegalReceipts} from "./legal-receipts.js";
import {createSchoolStorageProbe} from "./school-storage-evidence.js";

const root = document.documentElement;
const bootstrapSource = document.getElementById("skolary-bootstrap-source");
// Generated hosted build marker; local development remains null.
const expectedBuild = null;
const parallelPortalEnabled = false;
const portalOnly = parallelPortalEnabled &&
  location.pathname === "/private-preview/" &&
  new URLSearchParams(location.search).getAll("view").length === 1 &&
  new URLSearchParams(location.search).get("view") === "signatures";
const workspaceLock = portalOnly ? "skolary-private-signature-portal-v1" : "skolary-private-preview-v1";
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
// Flutter registers only the current authenticated workspace. Registration
// itself grants no restart permission; the workspace must drain on request.
let workspaceUpdateHandler=null;
Object.defineProperty(globalThis,"skolaryWorkspaceUpdateHandler",{
  get:()=>workspaceUpdateHandler,
  set:value=>{
    workspaceUpdateHandler=typeof value==="function"?value:null;
    root.dataset.updateWorkspace=workspaceUpdateHandler?"true":"false";
  },configurable:false
});
let documentLive = true;
addEventListener("pagehide",()=>{documentLive=false;});
Object.defineProperty(globalThis,"skolaryLegalReceipts",{
  value:createLegalReceipts(globalThis.indexedDB,()=>documentLive &&
    root.dataset.storageLock==="held" && isSecureContext &&
    location.pathname==="/private-preview/"),
  configurable:false,writable:false
});
Object.defineProperty(globalThis,"skolarySchoolStorageEvidence",{
  value:createSchoolStorageProbe(globalThis.indexedDB,globalThis.IDBKeyRange,()=>!portalOnly && documentLive &&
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
  if(bootstrapSource)document.body.append(bootstrapSource);
};
const lockText=updateStrings(navigator.language || root.lang);
let retryTimer=null, starting=false, waitingCard=null;
function showWaiting() {
  root.dataset.storageLock = "blocked";
  if(waitingCard)return;
  const page=document.createElement("main");
  page.style.cssText="min-height:100dvh;box-sizing:border-box;display:grid;place-items:center;padding:24px;background:#000;color:#f1f1f7;font:16px/1.5 system-ui,sans-serif";
  const card=document.createElement("section");
  card.style.cssText="width:min(100%,440px);box-sizing:border-box;padding:24px;border:1px solid #25252d;border-radius:20px;background:#131317";
  card.setAttribute("role","status");
  const brand=document.createElement("div");
  brand.textContent="Skolary";brand.style.cssText="color:#aab8ff;font-weight:600";
  const heading=document.createElement("h1");heading.textContent=lockText.lockTitle;heading.style.cssText="font-size:22px;line-height:1.25;margin:16px 0 8px";
  const text=document.createElement("p");text.textContent=lockText.lockWait;text.style.cssText="color:#b6b6c0;margin:0";
  card.append(brand,heading,text);
  if(bootstrapSource)card.append(bootstrapSource);
  page.append(card);
  document.body.style.margin="0";
  document.body.replaceChildren(page);waitingCard=page;
}
function restartNotice(message) {
  blocked(message);
  const retry=document.createElement("button");
  retry.type="button";retry.textContent=lockText.lockRetry;
  retry.addEventListener("click",()=>location.reload());
  document.body.append(retry);
}
function cancelRetry() {
  if(retryTimer!==null){clearTimeout(retryTimer);retryTimer=null;}
}
addEventListener("pagehide",cancelRetry);
async function tryStart() {
  if(starting||!documentLive||root.dataset.storageLock==="held")return;
  starting=true;
  cancelRetry();
  try {
    await navigator.locks.request(workspaceLock, {mode:"exclusive", ifAvailable:true}, async lock => {
      if(!documentLive)return;
      if (!lock) {
        showWaiting();
        retryTimer=setTimeout(()=>{retryTimer=null;void tryStart();},1000);
        return;
      }
      // Never start Flutter/SQLite with an obsolete entry and new controller.
      if (!(await controllerMatchesBuild())) {
        waitingCard=null;
        restartNotice(lockText.unconfirmed);
        return;
      }
      if(!documentLive)return;
      if(waitingCard){waitingCard.remove();waitingCard=null;if(bootstrapSource)document.body.append(bootstrapSource);}
      root.dataset.storageLock = "held";
      root.dataset.storageRole = portalOnly ? "signatures" : "school";
      await import("./auth.js");
      return new Promise(() => {});
    });
  } catch (_) {
    if(documentLive)restartNotice("Skolary konnte nicht gestartet werden.");
  } finally { starting=false; }
}
if (location.origin !== "http://localhost:8765" ||
    location.pathname !== "/private-preview/" ||
    !navigator.locks || !isSecureContext) {
  blocked("Private Skolary-Vorschau nur am vorgesehenen lokalen Entwicklungsstandort verfügbar.");
} else {
  // A non-queued retry cannot starve the update handoff with a pending lock.
  void tryStart();
}
