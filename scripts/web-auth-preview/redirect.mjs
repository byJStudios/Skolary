import { broadcastResponseToMainFrame } from "@azure/msal-browser/redirect-bridge";
broadcastResponseToMainFrame().catch(() => {
  document.body.textContent = "Microsoft-Anmeldung konnte nicht abgeschlossen werden.";
});
