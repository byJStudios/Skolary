import {updateLanguage,updateStrings} from "./update-strings.js";
import {workerVersion} from "./worker-version.js";
const status = document.getElementById("status");
const root = document.documentElement;
const params = new URL(location.href).searchParams;
const target = params.get("target");
root.lang = updateLanguage(params.get("lang"));
const t = updateStrings(root.lang);
document.title = t.title;
document.getElementById("heading").textContent = t.heading;
document.getElementById("preserved").textContent = t.preserved;
document.getElementById("back").textContent = t.back;
status.textContent = t.initial;
async function run() {
  if (!/^[a-f0-9]{64}$/.test(target || "") || !navigator.serviceWorker || navigator.serviceWorker.controller) {
    status.textContent = t.handoffFailed;
    root.dataset.handoff = "failed";
    return;
  }
  const scope = location.origin + "/private-preview/";
  for (let i=0;i<60;i++) {
    try {
      const registration = await navigator.serviceWorker.getRegistration(scope);
      if (registration?.scope === scope && registration.active?.state === "activated" &&
          await workerVersion(registration.active) === target) {
        const free = await navigator.locks?.request("skolary-private-preview-v1", {mode:"exclusive",ifAvailable:true}, lock => Boolean(lock));
        if (!free) {
          status.textContent = t.closeSessions;
          root.dataset.handoff = "waiting";
          await new Promise(resolve => setTimeout(resolve,1000));
          continue;
        }
        root.dataset.handoff = "activated";
        location.replace("/private-preview/"+(new URLSearchParams(location.search).get("view")==="signatures"?"?view=signatures":""));
        return;
      }
    } catch {}
    status.textContent = t.wait;
    root.dataset.handoff = "waiting";
    await new Promise(resolve => setTimeout(resolve,1000));
  }
  status.textContent = t.timeout;
  root.dataset.handoff = "timeout";
}
void run();
