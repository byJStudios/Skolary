import {updateLanguage,updateStrings} from "./update-strings.js";
// Updates never force an active worker to surrender a live workspace.
export async function workerVersion(worker, timeout = 2500) {
  if (!worker) return null;
  return new Promise(resolve => {
    const channel = new MessageChannel();
    const finish = value => {
      clearTimeout(timer);
      channel.port1.close();
      resolve(typeof value === "string" && /^[a-f0-9]{64}$/.test(value) ? value : null);
    };
    const timer = setTimeout(() => finish(null), timeout);
    channel.port1.onmessage = event => finish(event.data?.version);
    try { worker.postMessage({type:"SKOLARY_STATIC_VERSION"}, [channel.port2]); }
    catch { finish(null); }
  });
}

export function startUpdateManager(registration, root = document.documentElement) {
  const panel = document.createElement("aside");
  panel.id = "skolary-update-notice";
  panel.setAttribute("role","region");
  panel.setAttribute("aria-label","Skolary-Updates");
  panel.style.cssText = "position:fixed;top:max(12px,env(safe-area-inset-top));right:12px;z-index:2147483647;max-width:468px;max-height:calc(100dvh - 48px);overflow:auto;box-sizing:border-box;padding:20px 24px;border:1px solid #35353e;border-radius:24px;color-scheme:light dark;background:Canvas;color:CanvasText;font:14px/1.45 system-ui,sans-serif;box-shadow:0 6px 24px #0005;";
  const layout = globalThis.matchMedia?.("(min-width: 600px)");
  function alignPanel() {
    const modal = root.dataset.updateState === "waiting" && !opening && safe();
    panel.style.inset = modal ? (layout?.matches ? "0" : "auto 0 env(safe-area-inset-bottom)") : "max(12px,env(safe-area-inset-top)) 12px auto auto";
    panel.style.margin = modal ? "auto" : "0";
    panel.style.width = modal ? "100%" : "min(360px,calc(100vw - 24px))";
    panel.style.height = "fit-content";
    panel.style.borderRadius = layout?.matches ? "24px" : "24px 24px 0 0";
  }
  layout?.addEventListener?.("change", alignPanel);
  const message = document.createElement("div");
  message.setAttribute("role","status");
  const button = document.createElement("button");
  button.type = "button";
  button.id = "skolary-update-action";
  button.style.cssText = "margin-top:8px;padding:8px 14px;border:0;border-radius:20px;background:#b8cbff;color:#142340;font:inherit;font-weight:600;cursor:pointer;";
  const later = document.createElement("button");
  later.type="button";
  later.id="skolary-update-later";
  later.style.cssText="margin:8px 0 0 8px;padding:8px 12px;border:0;border-radius:20px;background:transparent;color:CanvasText;font:inherit;font-weight:600;cursor:pointer;";
  panel.append(message,button,later);
  panel.hidden = true;
  button.hidden = true;
  document.body.append(panel);
  let checking = false, failed = false, deferred = false, workspaceFailed = false;
  let identifiedWorker = null, target = null, opening = false;
  const watched = new WeakSet();
  const safe = () => root.dataset.updateSafe === "true";
  const workspaceReady = () => root.dataset.updateWorkspace === "true" &&
    typeof globalThis.skolaryWorkspaceUpdateHandler === "function";
  const canStart = () => safe() || workspaceReady();
  // Fail closed during startup, until the app explicitly reports visibility.
  const setupVisible = () => root.dataset.setupVisible !== "false";
  const waiting = () => registration.waiting?.state === "installed";
  function identify() {
    const worker = registration.waiting;
    if (!worker || worker === identifiedWorker) return;
    identifiedWorker = worker;
    target = null;
    void workerVersion(worker).then(version => {
      if (registration.waiting !== worker) return;
      target = version;
      failed = !version;
      render();
    });
  }
  // Serialize offers across visible tabs. Activation still needs the
  // separate exclusive workspace and portal locks in update-handoff.
  let requesting = false, releaseNotice = null;
  function ownsNotice(needed) {
    if (!navigator.locks) return true;
    if (!needed || (document.hidden && !opening)) {
      releaseNotice?.();
      releaseNotice = null;
      return false;
    }
    if (releaseNotice) return true;
    if (!requesting) {
      requesting = true;
      navigator.locks.request("skolary-update-notice", () => new Promise(resolve => {
        requesting = false;
        releaseNotice = resolve;
        render();
      })).catch(() => { requesting = false; });
    }
    return false;
  }
  function render() {
    const t = updateStrings(root.lang);
    panel.setAttribute("aria-label",t.label);
    const ready = waiting();
    root.dataset.updateState = ready ? "waiting" : registration.installing && registration.active ? "installing" : failed ? "failed" : "idle";
    alignPanel();
    if (ready) identify();
    later.textContent=t.later;
    const visible = !setupVisible() && !deferred;
    const owner = ownsNotice(ready && visible);
    if (!visible || (ready && !owner)) {
      panel.hidden = true;
      button.hidden = true;
      later.hidden = true;
      return;
    }
    if (ready) {
      panel.hidden = false;
      later.hidden = opening;
      message.textContent = opening
        ? t.initial
        : failed ? t.unconfirmed
        : workspaceFailed ? t.workspaceBlocked
        : canStart() ? t.ready : t.unsafe;
      button.hidden = !canStart();
      button.textContent = opening ? t.reopen : t.now;
      button.disabled = !target || opening || navigator.onLine === false;
    } else if (safe()) {
      panel.hidden = false;
      later.hidden = false;
      message.textContent = registration.installing && registration.active ? t.preparing :
        failed ? t.failed : t.label;
      button.hidden = false;
      button.textContent = checking ? t.checking : t.check;
      button.disabled = checking;
    } else { panel.hidden = true; button.hidden=true; later.hidden=true; }
  }
  function observe(worker) {
    if (!worker || watched.has(worker)) return;
    watched.add(worker);
    worker.addEventListener("statechange", () => {
      if (worker.state === "redundant" && registration.active && !registration.waiting) failed = true;
      render();
    });
  }
  // Initial service worker installation is itself the first network check.
  let retry = Boolean(registration.active && !waiting());
  async function check() {
    if (checking || waiting() || navigator.onLine === false) return;
    const report = !setupVisible() && workspaceReady() ? globalThis.skolaryUpdateCheckResult : null;
    checking = true; failed = false; render();
    let ok=false;
    try { await registration.update(); observe(registration.installing); ok=true; }
    catch { failed = true; }
    finally {
      retry = !ok; checking = false; render();
      if(typeof report==="function" && report===globalThis.skolaryUpdateCheckResult && !setupVisible() && workspaceReady()) {
        try { report(ok); } catch {}
      }
    }
  }
  later.addEventListener("click",()=>{if(!opening){deferred=true;render();}});
  button.addEventListener("click", () => {
    if (panel.hidden || deferred || !canStart() || setupVisible()) return;
    if (!waiting()) { if(safe())void check(); return; }
    if (!target || identifiedWorker !== registration.waiting || navigator.onLine === false || opening) return;
    const worker=identifiedWorker,version=target,handler=globalThis.skolaryWorkspaceUpdateHandler;
    let verified=false,submitted=false;
    const eligible=()=>waiting() && registration.waiting===worker && target===version &&
      !setupVisible() && navigator.onLine!==false;
    const handoff=()=>{
      if(!opening||submitted||!eligible())return false;
      submitted=true;
      location.replace("/private-preview/update/?target="+version+"&lang="+encodeURIComponent(updateLanguage(root.lang))+(new URLSearchParams(location.search).get("view")==="signatures"?"&view=signatures":""));
      return true;
    };
    workspaceFailed=false;
    opening=true;
    render();
    if(safe()){
      try { if(handoff())return; } catch {}
      opening=false;workspaceFailed=true;render();return;
    }
    // A real Flutter workspace owns the pause leases until navigation.
    // Verify the exact waiting worker again after draining all writes.
    const verify=async()=>{
      verified=eligible()&&globalThis.skolaryWorkspaceUpdateHandler===handler&&
        await workerVersion(worker)===version&&eligible()&&
        globalThis.skolaryWorkspaceUpdateHandler===handler;
      return verified;
    };
    void (async()=>{
      try{
        await handler(verify,()=>verified&&globalThis.skolaryWorkspaceUpdateHandler===handler&&handoff());
      }catch{}
      // If navigation succeeded this document no longer executes. Otherwise
      // the Flutter dialog has released all reservations and may be retried.
      opening=false;workspaceFailed=true;render();
    })();
  });
  registration.addEventListener("updatefound", () => { observe(registration.installing); render(); });
  observe(registration.installing);
  navigator.serviceWorker.addEventListener("controllerchange", render);
  new MutationObserver(render).observe(root,{attributes:true,attributeFilter:["data-update-safe","data-setup-visible","data-update-workspace","lang"]});
  addEventListener("online",()=>{render();if(retry)void check();});
  addEventListener("offline",render);
  document.addEventListener("visibilitychange",render);
  setInterval(()=>{if(retry && !document.hidden)void check();},60000);
  render();
  if (registration.active && !waiting()) void check();
}
