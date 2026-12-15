// Private browser capability. No automatic consent and no persistence.
const appFolderScope = "Files.ReadWrite.AppFolder";

// MSAL 5.30 defaults popup response monitoring to 60 seconds. Keep the
// interactive login/consent window separate from silent iframe/network timeouts.
export function browserAuthConfiguration(clientId, tenantId, origin) {
  return {
    auth: {
      clientId,
      authority: "https://login.microsoftonline.com/" + tenantId,
      redirectUri: origin + "/skolary-auth/redirect.html",
    },
    cache: { cacheLocation: "localStorage" },
    system: { popupBridgeTimeout: 5 * 60 * 1000 },
  };
}
const normalize = value => typeof value === "string" ? value.toLowerCase() : "";
const same = (a,b) => normalize(a) !== "" && normalize(a) === normalize(b);
const graphScope = value => normalize(value).replace(/^https:\/\/graph\.microsoft\.com\//,"");

export function bindAccount(account, tenant, objectId) {
  if (!account || !same(account.tenantId,tenant) ||
      !same(account.localAccountId,objectId) ||
      typeof account.homeAccountId !== "string" || !account.homeAccountId) {
    throw new Error("account_mismatch");
  }
  return Object.freeze({account,tenant,objectId,homeAccountId:account.homeAccountId});
}

export async function acquireAdmission(pca,binding,{tenantId,objectId,scope}) {
  if(!binding||!same(binding.tenant,tenantId)||!same(binding.objectId,objectId)||
     typeof scope!=='string'||!/^api:\/\/[0-9a-f-]{36}\/Pilot\.Access$/.test(scope)) throw Error('account_mismatch');
  const result=await pca.acquireTokenSilent({scopes:[scope],account:binding.account});
  if(!same(result?.account?.tenantId,binding.tenant)||!same(result?.account?.localAccountId,binding.objectId)||
    !same(result?.account?.homeAccountId,binding.homeAccountId)||typeof result?.accessToken!=='string'||!result.accessToken||
    !Array.isArray(result.scopes)||!result.scopes.some(s=>s===scope||s==='Pilot.Access')) throw Error('admission_scope_mismatch');
  return {tenantId:binding.tenant,objectId:binding.objectId,accessToken:result.accessToken};
}
// Recognize silent-authorization failures that MSAL can report as browser
// errors rather than InteractionRequiredAuthError. Never treat account or
// scope mismatches as consent requests.
export function requiresInteractiveAppFolder(error) {
  return new Set(["interaction_required", "login_required", "consent_required",
    "no_tokens_found", "no_account_error", "monitor_window_timeout",
    "monitor_popup_timeout", "silent_sso_error", "silent_logout_unsupported",
    "iframe_closed_prematurely", "timed_out", "refresh_token_expired",
    "no_account_in_silent_request", "block_iframe_reload"]).has(error?.errorCode);
}

// Only fixed support codes cross the bridge. Never expose OAuth messages,
// account identifiers, tokens, or URLs. A permission mismatch remains denied.
export function appFolderFailureCode(error) {
  switch(error?.message) {
    case "account_mismatch": return "A02";
    case "scope_mismatch": return "A03";
    case "session_ended": return "A01";
  }
  switch(error?.errorCode) {
    case "interaction_in_progress":
    case "interaction_in_progress_cancelled": return "A06";
    case "no_network_connectivity":
    case "network_error":
    case "get_request_failed":
    case "post_request_failed": return "A07";
    case "user_cancelled":
    case "user_canceled":
    case "popup_window_error":
    case "timed_out": return "A04";
    default: return "A05";
  }
}

export async function acquireAppFolder(pca, binding, {tenantId,objectId,interactive}) {
  if (!binding || !same(binding.tenant,tenantId) || !same(binding.objectId,objectId) ||
      typeof interactive !== "boolean") {
    throw new Error("account_mismatch");
  }
  const request = {scopes:[appFolderScope],account:binding.account};
  // Interactive calls must be initiated by an explicit user action.
  // Never trigger a popup from a background sync failure.
  if (interactive) return verifyAppFolderGrant(await pca.acquireTokenPopup(request), binding);
  try {
    return verifyAppFolderGrant(await pca.acquireTokenSilent(request), binding);
  } catch (error) {
    // A cached result can be unusable even though the same account has a
    // valid refresh grant. Try the exact same narrow scope once without
    // reusing the cached access token. Never retry a foreign account.
    if (error?.message !== "scope_mismatch" &&
        !new Set(["multiple_matching_tokens", "token_refresh_required",
          "unable_to_load_token"]).has(error?.errorCode)) throw error;
    return verifyAppFolderGrant(await pca.acquireTokenSilent({...request,forceRefresh:true}), binding);
  }
}

function verifyAppFolderGrant(result,binding) {
  const account = result?.account;
  if (!account || !same(account.tenantId,binding.tenant) ||
      !same(account.localAccountId,binding.objectId) ||
      !same(account.homeAccountId,binding.homeAccountId)) {
    throw new Error("account_mismatch");
  }
  const scopes = Array.isArray(result.scopes) ? result.scopes.map(graphScope) : [];
  if (!scopes.includes(normalize(appFolderScope)) ||
      scopes.some(s => (s.startsWith("files.") && s !== normalize(appFolderScope)) || s.startsWith("sites.")) ||
      typeof result.accessToken !== "string" || !result.accessToken) {
    throw new Error("scope_mismatch");
  }
  return {tenantId:binding.tenant,objectId:binding.objectId,accessToken:result.accessToken};
}

// Restore only an unambiguous cached school account; the Dart gate still
// verifies /me and the signed local license before any school database opens.
export async function restoreIdentity(pca, tenant) {
  const accounts = pca.getAllAccounts().filter(a => same(a?.tenantId,tenant));
  if (accounts.length !== 1) return null;
  const account=accounts[0];
  const expected=bindAccount(account,tenant,account.localAccountId);
  const result=await pca.acquireTokenSilent({scopes:["User.Read"],account});
  const claims=result?.idTokenClaims;
  if (!claims || !same(claims.tid,tenant) || !same(claims.oid,expected.objectId) ||
      !same(result.account?.homeAccountId,expected.homeAccountId) ||
      !Array.isArray(result.scopes) || !result.scopes.map(graphScope).includes("user.read") ||
      typeof result.accessToken !== "string" || !result.accessToken) {
    throw new Error("identity_mismatch");
  }
  const binding=bindAccount(result.account,claims.tid,claims.oid);
  return {binding,grant:{tenantId:claims.tid,objectId:claims.oid,accessToken:result.accessToken}};
}

export function createExitGuard(storage,key) {
  return Object.freeze({
    block() {
      storage.setItem(key,"1");
      if(storage.getItem(key)!=="1") throw new Error("restore_guard_failed");
    },
    blocked() { return storage.getItem(key)==="1"; },
    allow() { storage.removeItem(key); },
  });
}
export async function interactiveIdentity(pca,tenant,connectOneDrive) {
  if(typeof connectOneDrive!=="boolean") throw Error("invalid_login_request");
  const result=await pca.loginPopup({
    scopes:connectOneDrive?["User.Read",appFolderScope]:["User.Read"],
    ...(pca.getAllAccounts().length>1?{prompt:"select_account"}:{}),
  });
  const claims=result?.idTokenClaims;
  const scopes=Array.isArray(result?.scopes)?result.scopes.map(graphScope):[];
  if(!claims||!same(claims.tid,tenant)||typeof result.accessToken!=="string"||!result.accessToken||
     !scopes.includes("user.read")||
     (connectOneDrive&&!scopes.includes(normalize(appFolderScope)))||
     scopes.some(s=>(s.startsWith("files.")&&s!==normalize(appFolderScope))||s.startsWith("sites."))) {
    throw Error("identity_or_scope_mismatch");
  }
  const binding=bindAccount(result.account,claims.tid,claims.oid);
  return {binding,grant:{tenantId:claims.tid,objectId:claims.oid,accessToken:result.accessToken}};
}
