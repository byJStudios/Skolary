// This guard belongs only to the isolated synthetic workspace. Do not start
// Flutter or its SQLite worker unless the origin-wide exclusive lock is held.
const root = document.documentElement;
const blocked = message => {
  root.dataset.storageLock = "blocked";
  document.body.textContent = message;
};
if (!navigator.locks || !globalThis.isSecureContext) {
  blocked("Browser-Speicher nicht verfügbar: Web Locks erforderlich.");
} else {
  navigator.locks.request("skolary-synthetic-workspace-v1", {mode:"exclusive", ifAvailable:true}, lock => {
    if (!lock) {
      blocked("Skolary-Demovorschau ist bereits in einem anderen Tab geöffnet. Schließe ihn und lade diese Seite neu.");
      return;
    }
    root.dataset.storageLock = "held";
    const script = document.createElement("script");
    script.src = "/flutter_bootstrap.js";
    document.body.append(script);
    // Browser releases this lock when its document is destroyed. Never
    // release on visibilitychange while database operations may be pending.
    return new Promise(() => {});
  }).catch(() => blocked("Exklusiver Browser-Speicher konnte nicht reserviert werden."));
}
