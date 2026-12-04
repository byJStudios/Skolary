// Storage persistence applies to the whole origin, not one school account.
export function createStorageStatus(storage, online) {
  async function inspect() {
    let persisted = null, usage = null, quota = null;
    const canRequest = typeof storage?.persist === "function" &&
        typeof storage?.persisted === "function";
    try {
      if (typeof storage?.persisted === "function") {
        const value = await storage.persisted();
        if (typeof value === "boolean") persisted = value;
      }
    } catch {}
    try {
      if (typeof storage?.estimate === "function") {
        const estimate = await storage.estimate();
        if (Number.isFinite(estimate.usage) && estimate.usage >= 0) usage = Math.round(estimate.usage);
        if (Number.isFinite(estimate.quota) && estimate.quota > 0) quota = Math.round(estimate.quota);
      }
    } catch {}
    return {persisted, usage, quota, canRequest, online: online() === true};
  }
  return Object.freeze({
    async inspect() { return JSON.stringify(await inspect()); },
    async request() {
      let outcome = "unsupported";
      if (typeof storage?.persist === "function" && typeof storage?.persisted === "function") {
        try {
          const result = await storage.persist();
          outcome = result === true ? "granted" : "denied";
        } catch { outcome = "error"; }
      }
      const state = await inspect();
      // The persisted() result, not a UI action, establishes current status.
      return JSON.stringify({...state, outcome});
    }
  });
}
