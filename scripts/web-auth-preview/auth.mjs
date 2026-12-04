import { PublicClientApplication, InteractionRequiredAuthError } from "@azure/msal-browser";
import * as config from "./config.mjs";
const {clientId,tenantId}=config;
import { acquireAppFolder, acquireAdmission, restoreIdentity, interactiveIdentity, createExitGuard, browserAuthConfiguration } from "./appfolder-auth.mjs";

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

Object.defineProperty(globalThis, "skolaryBrowserAuth", {
  configurable: false, writable: false,
  value: Object.freeze({
    async signIn(connectOneDrive = false) {
      if (!initialized || busy) throw new Error("auth_unavailable");
      busy = true;
      binding = null;
      try {
        const signedIn = await interactiveIdentity(pca,tenantId,connectOneDrive);
        binding = signedIn.binding;
        exitGuard.allow();
        return signedIn.grant;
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
        if (!restored) return null;
        binding = restored.binding;
        return restored.grant;
      } catch {
        // Never start a popup on startup or discard the cache on a network failure.
        throw new Error("silent_restore_failed");
      } finally { busy = false; }
    },
    async acquireAppFolderToken(tenantId, objectId, interactive) {
      if (!initialized || busy || !binding) throw new Error("auth_unavailable");
      busy = true;
      try {
        return await acquireAppFolder(pca, binding, {tenantId, objectId, interactive});
      } catch (error) {
        if (error instanceof InteractionRequiredAuthError) return null;
        throw new Error("appfolder_auth_failed");
      } finally {
        busy = false;
      }
    },
    async acquireAdmissionToken(tenantId,objectId,scope) {
      if(!initialized||busy||!binding||!config.admissionScope||scope!==config.admissionScope) throw Error('auth_unavailable');
      busy=true;
      try{return await acquireAdmission(pca,binding,{tenantId,objectId,scope});}
      catch{throw Error('admission_auth_failed');}
      finally{busy=false;}
    },
    async preventRestore() { exitGuard.block(); },
    async clear() {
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
