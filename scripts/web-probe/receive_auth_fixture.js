// Synthetic browser transport fixture only. Never contacts Microsoft.
globalThis.skolaryFixtureAuthMode = "valid";
globalThis.skolaryBrowserAuth = Object.freeze({
  async restore() {
    return {tenantId:"00000000-0000-0000-0000-000000000001",
      objectId:"00000000-0000-0000-0000-000000000002",accessToken:"fixture"};
  },
  async clear() { throw Error("unexpected fixture session clear"); },
  async acquireAppFolderToken(tenantId, objectId, interactive) {
    if (tenantId !== "00000000-0000-0000-0000-000000000001" || objectId !== "00000000-0000-0000-0000-000000000002" ||
        typeof interactive !== "boolean") throw Error("unexpected fixture account");
    switch(globalThis.skolaryFixtureAuthMode) {
      case "valid": return {tenantId,objectId,accessToken:"fixture"};
      case "requires_auth": return null;
      case "network": return {failureCode:"A07"};
      case "unknown": return {failureCode:"synthetic-secret"};
      default: throw Error("unexpected fixture mode");
    }
  }
});
