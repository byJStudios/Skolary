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
  panel.style.cssText = "position:fixed;bottom:16px;right:16px;z-index:2147483647;max-width:min(360px,calc(100vw - 32px));box-sizing:border-box;padding:12px 16px;border:1px solid #536a90;border-radius:14px;background:#171c27;color:#eef3ff;font:14px/1.45 system-ui,sans-serif;box-shadow:0 6px 24px #0005;";
  const message = document.createElement("div");
  message.setAttribute("role","status");
  const button = document.createElement("button");
  button.type = "button";
  button.id = "skolary-update-action";
  button.style.cssText = "margin-top:8px;padding:8px 14px;border:0;border-radius:20px;background:#b8cbff;color:#142340;font:inherit;font-weight:600;cursor:pointer;";
  panel.append(message,button);
  panel.hidden = true;
  button.hidden = true;
  document.body.append(panel);
  let checking = false, failed = false;
  let identifiedWorker = null, target = null, opening = false;
  const watched = new WeakSet();
  const safe = () => root.dataset.updateSafe === "true";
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
  function render() {
    const t = updateStrings(root.lang);
    panel.setAttribute("aria-label",t.label);
    const ready = waiting();
    root.dataset.updateState = ready ? "waiting" : registration.installing && registration.active ? "installing" : failed ? "failed" : "idle";
    if (ready) identify();
    if (setupVisible()) {
      panel.hidden = true;
      button.hidden = true;
      return;
    }
    if (ready) {
      panel.hidden = false;
      message.textContent = opening
        ? t.opened
        : failed ? t.unconfirmed
        : safe()
          ? t.ready
          : t.unsafe;
      button.hidden = !safe();
      button.textContent = opening ? t.reopen : t.now;
      button.disabled = !target;
    } else if (safe()) {
      panel.hidden = false;
      message.textContent = registration.installing && registration.active ? t.preparing :
        failed ? t.failed : t.label;
      button.hidden = false;
      button.textContent = checking ? t.checking : t.check;
      button.disabled = checking;
    } else { panel.hidden = true; }
  }
  function observe(worker) {
    if (!worker || watched.has(worker)) return;
    watched.add(worker);
    worker.addEventListener("statechange", () => {
      if (worker.state === "redundant" && registration.active && !registration.waiting) failed = true;
      render();
    });
  }
  async function check() {
    if (checking || waiting() || navigator.onLine === false) return;
    checking = true; failed = false; render();
    try { await registration.update(); observe(registration.installing); }
    catch { failed = true; }
    finally { checking = false; render(); }
  }
  button.addEventListener("click", () => {
    if (!safe() || setupVisible()) return;
    if (!waiting()) { void check(); return; }
    if (!target || identifiedWorker !== registration.waiting) return;
    // Open synchronously from the user gesture. Keep this old tab visible
    // until the user closes it; same-tab navigation can leave stale clients.
    const link = document.createElement("a");
    link.href = "/skolary-update/?target="+target+"&lang="+encodeURIComponent(updateLanguage(root.lang))+(new URLSearchParams(location.search).get("view")==="signatures"?"&view=signatures":"");
    link.target = "_blank";
    link.rel = "noopener noreferrer";
    document.body.append(link);
    link.click();
    link.remove();
    opening = true;
    render();
  });
  registration.addEventListener("updatefound", () => { observe(registration.installing); render(); });
  observe(registration.installing);
  navigator.serviceWorker.addEventListener("controllerchange", render);
  new MutationObserver(render).observe(root,{attributes:true,attributeFilter:["data-update-safe","data-setup-visible","lang"]});
  addEventListener("online",check);
  addEventListener("focus",check);
  document.addEventListener("visibilitychange",()=>{if(!document.hidden)check();});
  setInterval(()=>{if(!document.hidden)check();},300000);
  render();
  if (registration.active && !waiting()) void check();
}
