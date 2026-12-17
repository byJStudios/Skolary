import { PublicClientApplication, InteractionRequiredAuthError } from "@azure/msal-browser";
import * as config from "./config.mjs";
const {clientId,tenantId}=config;
import { acquireAppFolder, acquireAdmission, restoreIdentity, interactiveIdentity, createExitGuard, browserAuthConfiguration, requiresInteractiveAppFolder, appFolderFailureCode, withInteractiveGesture } from "./appfolder-auth.mjs";

if (location.origin !== "http://localhost:8765") {
  throw new Error("Local preview origin required");
}
const pca = new PublicClientApplication(
  browserAuthConfiguration(clientId, tenantId, location.origin)
);
let initialized = false;
let busy = false;
let binding = null;
const exitGuard = createExitGuard(localStorage,'skolary-auth-explicit-exit-v1:' + clientId);
const sharedSessionEnabled = false;
const epochKey = 'skolary-auth-session-epoch-v1:' + clientId;
let revoked = false;
if(sharedSessionEnabled){
  // A logout or explicit account switch must end all previous document
  // identities, not merely remove their cache. No tokens cross this channel.
  addEventListener("storage",event=>{
    if(event.storageArea!==localStorage)return;
    const exited=event.key==='skolary-auth-explicit-exit-v1:' + clientId && event.newValue==='1';
    const switched=event.key===epochKey && event.newValue!==null;
    if(!exited&&!switched)return;
    revoked=true;binding=null;
    document.body.style.visibility="hidden";
    location.reload();
  });
}

Object.defineProperty(globalThis, "skolaryBrowserAuth", {
  configurable: false, writable: false,
  value: Object.freeze({
    async signIn(connectOneDrive = false) {
      if (!initialized || busy || revoked) throw new Error("auth_unavailable");
      busy = true;
      binding = null;
      try {
        const signIn=async()=>{
          const signedIn = await interactiveIdentity(pca,tenantId,connectOneDrive);
          if(revoked)throw Error('session_ended');
          binding = signedIn.binding;
          exitGuard.allow();
          if(sharedSessionEnabled)localStorage.setItem(epochKey,crypto.randomUUID());
          return signedIn.grant;
        };
        return sharedSessionEnabled
          ? await navigator.locks.request('skolary-auth-interactive-v1',{mode:'exclusive',ifAvailable:true},lock=>{
              if(!lock)throw Error('auth_busy');
              // The session lock still protects the shared identity. Apple
              // WebKit requires a fresh gesture when the lock callback is async.
              const appleWebKit = /AppleWebKit/i.test(navigator.userAgent) &&
                (/iPhone|iPad|iPod/i.test(navigator.userAgent) ||
                 (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1) ||
                 !/Chrome|Chromium|Edg|OPR/i.test(navigator.userAgent));
              return withInteractiveGesture(signIn,{requiresGesture:appleWebKit});
            })
          : await withInteractiveGesture(signIn);
      } catch {
        throw new Error("browser_auth_failed");
      } finally {
        busy = false;
      }
    },
    async restore() {
      if (!initialized || busy) throw new Error("auth_unavailable");
      busy = true;
      binding = null;
      try {
        if(exitGuard.blocked()) return null;
        const restored = await restoreIdentity(pca,tenantId);
        if (!restored || revoked || exitGuard.blocked()) return null;
        binding = restored.binding;
        return restored.grant;
      } catch {
        // Never start a popup on startup or discard the cache on a network failure.
        throw new Error("silent_restore_failed");
      } finally { busy = false; }
    },
    async acquireAppFolderToken(tenantId, objectId, interactive) {
      if (!initialized || !binding || revoked || (sharedSessionEnabled&&exitGuard.blocked())) return {failureCode:"A01"};
      if (busy) return {failureCode:"A06"};
      busy = true;
      try {
        const acquire=()=>acquireAppFolder(pca,binding,{tenantId,objectId,interactive});
        const result=interactive?await withInteractiveGesture(acquire):await acquire();
        if(revoked||(sharedSessionEnabled&&exitGuard.blocked()))throw Error('session_ended');
        return result;
      } catch (error) {
        if (error instanceof InteractionRequiredAuthError ||
            (!interactive && requiresInteractiveAppFolder(error))) return null;
        return {failureCode:appFolderFailureCode(error)};
      } finally {
        busy = false;
      }
    },
    async acquireAdmissionToken(tenantId,objectId,scope) {
      if(!initialized||busy||!binding||revoked||(sharedSessionEnabled&&exitGuard.blocked())||!config.admissionScope||scope!==config.admissionScope) throw Error('auth_unavailable');
      busy=true;
      try{
        const result=await acquireAdmission(pca,binding,{tenantId,objectId,scope});
        if(revoked||(sharedSessionEnabled&&exitGuard.blocked()))throw Error('session_ended');
        return result;
      }
      catch{throw Error('admission_auth_failed');}
      finally{busy=false;}
    },
    async preventRestore() { exitGuard.block(); },
    async clear() {
      // A failed login in an unbound second document is not a request to
      // revoke another document's session. Explicit logout sets the guard
      // through preventRestore before calling clear.
      if(sharedSessionEnabled&&!binding&&!exitGuard.blocked())return;
      exitGuard.block();
      if (busy) throw new Error("auth_busy");
      binding = null;
      await pca.clearCache();
    },
  }),
});
try {
  await pca.initialize();
  initialized = true;
  document.documentElement.dataset.authBridge = "ready";
} catch {
  document.documentElement.dataset.authBridge = "failed";
}
const bootstrap = document.createElement("script");
bootstrap.src = "/flutter_bootstrap.js";
bootstrap.async = true;
document.body.append(bootstrap);
