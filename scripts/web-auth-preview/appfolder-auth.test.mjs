import test from "node:test";
import assert from "node:assert/strict";
import {bindAccount, acquireAppFolder,restoreIdentity,interactiveIdentity,createExitGuard,browserAuthConfiguration,acquireAdmission,requiresInteractiveAppFolder,appFolderFailureCode,withInteractiveGesture} from "./appfolder-auth.mjs";

test('known silent browser failures offer explicit authorization, not account or scope bypass',()=>{
 for(const errorCode of ['interaction_required','login_required','consent_required','no_tokens_found','monitor_window_timeout','iframe_closed_prematurely','timed_out','refresh_token_expired','no_account_in_silent_request','block_iframe_reload']) assert.equal(requiresInteractiveAppFolder({errorCode}),true);
 for(const errorCode of ['account_mismatch','scope_mismatch','auth_busy','network_error','interaction_in_progress']) assert.equal(requiresInteractiveAppFolder({errorCode}),false);
 assert.equal(requiresInteractiveAppFolder(new Error('monitor_window_timeout')),false);
});
test('only fixed support codes survive OAuth errors; no account or credential data',()=>{
 for(const [error,expected] of [
  [{message:'account_mismatch'},'A02'],[{message:'scope_mismatch'},'A03'],
  [{message:'session_ended'},'A01'],[{errorCode:'interaction_in_progress'},'A06'],
  [{errorCode:'no_network_connectivity'},'A07'],[{errorCode:'timed_out'},'A04'],
  [{message:'synthetic-secret',errorCode:'unrecognized'},'A05'],
  [null,'A05']
 ])assert.equal(appFolderFailureCode(error),expected);
});
test('interactive popup allows five minutes without changing silent or redirect settings',()=>{
 const config=browserAuthConfiguration('fixture-client','fixture-tenant','https://fixture.invalid');
 assert.deepEqual(config,{
  auth:{clientId:'fixture-client',authority:'https://login.microsoftonline.com/fixture-tenant',redirectUri:'https://fixture.invalid/skolary-auth/redirect.html'},
  cache:{cacheLocation:'localStorage'},system:{navigatePopups:true,popupBridgeTimeout:300000}
 });
});
test('interactive rejection permits a fresh explicit attempt, without silent fallback or scope expansion',async()=>{
 const account={tenantId:'school',localAccountId:'student',homeAccountId:'student.school'};
 let calls=0;
 const pca={getAllAccounts:()=>[],acquireTokenSilent:()=>assert.fail('Unexpected silent fallback'),loginPopup:async request=>{
  assert.deepEqual(request.scopes,['User.Read']);
  if(++calls===1)throw Error('timed_out');
  return {account,idTokenClaims:{tid:'school',oid:'student'},scopes:request.scopes,accessToken:'synthetic'};
 }};
 await assert.rejects(interactiveIdentity(pca,'school',false),/timed_out/);
 assert.equal((await interactiveIdentity(pca,'school',false)).grant.objectId,'student');
 assert.equal(calls,2);
});
const account={tenantId:"school",localAccountId:"student",homeAccountId:"student.school"};
const request={tenantId:"school",objectId:"student",interactive:false};
const grant={account,scopes:["Files.ReadWrite.AppFolder","User.Read"],accessToken:"synthetic"};
const binding=()=>bindAccount(account,"school","student");
test("silent request is scoped and bound to the previously authenticated account",async()=>{
 let calls=0;
 const pca={acquireTokenSilent:async r=>{calls++;assert.deepEqual(r.scopes,["Files.ReadWrite.AppFolder"]);assert.equal(r.account,account);return grant},acquireTokenPopup:()=>{throw Error("unexpected popup")}};
 assert.deepEqual(await acquireAppFolder(pca,binding(),request),{tenantId:"school",objectId:"student",accessToken:"synthetic"});
 assert.equal(calls,1);
});
test("stale cached scope can recover once through a fresh narrow same-account grant",async()=>{
 const requests=[];
 const pca={acquireTokenSilent:async r=>{
  requests.push(r);
  return requests.length===1?{...grant,scopes:["User.Read"]}:grant;
 },acquireTokenPopup:()=>assert.fail("Unexpected popup")};
 assert.equal((await acquireAppFolder(pca,binding(),request)).accessToken,"synthetic");
 assert.deepEqual(requests,[{scopes:["Files.ReadWrite.AppFolder"],account},
  {scopes:["Files.ReadWrite.AppFolder"],account,forceRefresh:true}]);
});
test("ambiguous token cache is retried once without changing identity or permissions",async()=>{
 let calls=0;
 const pca={acquireTokenSilent:async r=>{
  calls++;
  if(calls===1)throw Object.assign(Error("cache"),{errorCode:"multiple_matching_tokens"});
  assert.equal(r.forceRefresh,true);
  assert.deepEqual(r.scopes,["Files.ReadWrite.AppFolder"]);
  assert.equal(r.account,account);
  return grant;
 }};
 assert.equal((await acquireAppFolder(pca,binding(),request)).accessToken,"synthetic");
 assert.equal(calls,2);
});
test("foreign account never triggers refresh and a broadened fresh grant stays rejected",async()=>{
 let calls=0;
 await assert.rejects(acquireAppFolder({acquireTokenSilent:async()=>{
  calls++;return {...grant,account:{...account,localAccountId:"foreign"}};
 }},binding(),request),/account_mismatch/);
 assert.equal(calls,1);
 calls=0;
 await assert.rejects(acquireAppFolder({acquireTokenSilent:async()=>{
  calls++;return {...grant,scopes:["Files.ReadWrite.AppFolder","Files.ReadWrite.All"]};
 }},binding(),request),/scope_mismatch/);
 assert.equal(calls,2);
});
test("silent failure never opens consent popup",async()=>{
 let popup=0;const pca={acquireTokenSilent:async()=>{throw Error("interaction_required")},acquireTokenPopup:async()=>{popup++;return grant}};
 await assert.rejects(acquireAppFolder(pca,binding(),request));assert.equal(popup,0);
});
test("explicit interactive request uses only the app folder scope",async()=>{
 const pca={acquireTokenPopup:async r=>{assert.deepEqual(r.scopes,["Files.ReadWrite.AppFolder"]);assert.equal(r.account,account);return grant}};
 assert.equal((await acquireAppFolder(pca,binding(),{...request,interactive:true})).accessToken,"synthetic");
});
test("missing binding and wrong account are rejected before MSAL",async()=>{
 const pca={acquireTokenSilent:()=>{assert.fail("MSAL must not run")}};
 await assert.rejects(acquireAppFolder(pca,null,request),/account_mismatch/);
 await assert.rejects(acquireAppFolder(pca,binding(),{...request,objectId:"other"}),/account_mismatch/);
 assert.throws(()=>bindAccount(account,"other","student"),/account_mismatch/);
});
test("different returned account and tenant are rejected",async()=>{
 for(const a of [{...account,localAccountId:"other"},{...account,tenantId:"other"},{...account,homeAccountId:"other"}])
  await assert.rejects(acquireAppFolder({acquireTokenSilent:async()=>({...grant,account:a})},binding(),request),/account_mismatch/);
});
test("absent or broadened permissions never return a token",async()=>{
 for(const scopes of [[],["User.Read"],["Files.ReadWrite.AppFolder","Files.ReadWrite.All"],["Files.ReadWrite.AppFolder","Sites.Read.All"]])
  await assert.rejects(acquireAppFolder({acquireTokenSilent:async()=>({...grant,scopes})},binding(),request),/scope_mismatch/);
});

test("restores one verified cached school account silently",async()=>{
 const pca={getAllAccounts:()=>[account],acquireTokenSilent:async r=>{
  assert.equal(r.account,account);assert.deepEqual(r.scopes,["User.Read"]);
  return {account,idTokenClaims:{tid:"school",oid:"student"},scopes:["User.Read"],accessToken:"synthetic"};
 },loginPopup:()=>assert.fail("Unexpected popup")};
 const restored=await restoreIdentity(pca,"school");
 assert.deepEqual(restored.grant,{tenantId:"school",objectId:"student",accessToken:"synthetic"});
});
test("no cached account or ambiguous accounts never trigger a request",async()=>{
 for(const accounts of [[],[{...account,tenantId:"foreign"}],[account,{...account,localAccountId:"other",homeAccountId:"other.school"}]]){
  assert.equal(await restoreIdentity({getAllAccounts:()=>accounts,acquireTokenSilent:()=>assert.fail("Unexpected token request")},"school"),null);
 }
});
test("silent restoration rejects a different identity or missing scope",async()=>{
 const valid={account,idTokenClaims:{tid:"school",oid:"student"},scopes:["User.Read"],accessToken:"synthetic"};
 for(const result of [{...valid,account:{...account,homeAccountId:"other.school"}},{...valid,idTokenClaims:{tid:"school",oid:"other"}},{...valid,scopes:[]}]){
  await assert.rejects(restoreIdentity({getAllAccounts:()=>[account],acquireTokenSilent:async()=>result},"school"),/identity_mismatch/);
 }
});
test("silent restoration does not fall back to popup on failure",async()=>{
 await assert.rejects(restoreIdentity({getAllAccounts:()=>[account],acquireTokenSilent:async()=>{throw Error("interaction_required")},loginPopup:()=>assert.fail("Unexpected popup")},"school"));
});

test("combined sign-in requests the existing narrow OneDrive permission only by explicit choice",async()=>{
 const requests=[];
 const pca={getAllAccounts:()=>[],loginPopup:async r=>{
  requests.push(r);return {account,idTokenClaims:{tid:"school",oid:"student"},scopes:r.scopes,accessToken:"synthetic"};
 }};
 await interactiveIdentity(pca,"school",false);
 await interactiveIdentity(pca,"school",true);
 assert.deepEqual(requests.map(r=>r.scopes),[["User.Read"],["User.Read","Files.ReadWrite.AppFolder"]]);
});
test("combined sign-in rejects expanded file permissions and wrong account",async()=>{
 const valid={account,idTokenClaims:{tid:"school",oid:"student"},scopes:["User.Read","Files.ReadWrite.AppFolder"],accessToken:"synthetic"};
 for(const result of [{...valid,scopes:[...valid.scopes,"Files.ReadWrite.All"]},{...valid,account:{...account,localAccountId:"other"}},{...valid,scopes:["User.Read"]}]){
  await assert.rejects(interactiveIdentity({getAllAccounts:()=>[],loginPopup:async()=>result},"school",true));
 }
});
test("explicit exit blocks restore across document reload even if cache clear fails",()=>{
 const data=new Map(),storage={getItem:k=>data.get(k)??null,setItem:(k,v)=>data.set(k,v),removeItem:k=>data.delete(k)};
 const first=createExitGuard(storage,"fixture");
 assert.equal(first.blocked(),false);
 first.block();
 const reloaded=createExitGuard(storage,"fixture");
 assert.equal(reloaded.blocked(),true);
 reloaded.allow();
 assert.equal(first.blocked(),false);
});
test("exit guard fails closed when storage refuses the marker",()=>{
 const guard=createExitGuard({setItem:()=>{},getItem:()=>null},"fixture");
 assert.throws(()=>guard.block(),/restore_guard_failed/);
});

test('admission acquires only a separate scope silently for the verified account',async()=>{
 const account={tenantId:'school',localAccountId:'student',homeAccountId:'student.school'};
 const binding=bindAccount(account,'school','student');
 const scope='api://11111111-1111-4111-8111-111111111111/Pilot.Access';
 const pca={acquireTokenSilent:async request=>{assert.deepEqual(request,{scopes:[scope],account});return {account,scopes:[scope],accessToken:'fixture-admission'};},
  acquireTokenPopup:()=>assert.fail('Unexpected popup')};
 assert.equal((await acquireAdmission(pca,binding,{tenantId:'school',objectId:'student',scope})).accessToken,'fixture-admission');
 await assert.rejects(acquireAdmission(pca,binding,{tenantId:'school',objectId:'other',scope}));
 await assert.rejects(acquireAdmission(pca,binding,{tenantId:'school',objectId:'student',scope:'User.Read'}));
 await assert.rejects(acquireAdmission({acquireTokenSilent:async()=>({account,scopes:['User.Read'],accessToken:'graph'})},binding,{tenantId:'school',objectId:'student',scope}));
});

test('direct user activation starts popup synchronously without extra prompt',()=>{
 const win={navigator:{userActivation:{isActive:true}}};
 let called=false;
 const result=withInteractiveGesture(()=>{called=true;return 42;},{window:win});
 assert.equal(called,true);assert.equal(result,42);
});
function gestureFixture(){
 const elements=[];
 const element=tag=>{
  const events=new Map();
  const e={tag,style:{},children:[],removed:false,shown:false,
   append(...children){this.children.push(...children);},
   addEventListener(name,fn){events.set(name,fn);},
   fire(name,event={}){events.get(name)?.(event);},
   showModal(){this.shown=true;},
   remove(){this.removed=true;}};
  elements.push(e);return e;
 };
 const events=new Map();let timeout;
 const win={navigator:{userActivation:{isActive:false},language:'de'},
  addEventListener(n,f){events.set(n,f);},removeEventListener(n){events.delete(n);},
  setTimeout(f){timeout=f;return 1;},clearTimeout(){timeout=null;}};
 const doc={documentElement:{lang:'de'},body:element('body'),createElement:element};
 return {win,doc,find:tag=>elements.filter(e=>e.tag===tag),expire:()=>timeout?.(),events};
}
test('lost activation requires a trusted click; synthetic events never start login',async()=>{
 const f=gestureFixture();let calls=0;
 const pending=withInteractiveGesture(()=>++calls,{window:f.win,document:f.doc});
 const [dialog]=f.find('dialog'),[next]=f.find('button');
 assert.equal(dialog.shown,true);assert.equal(calls,0);
 next.fire('click',{isTrusted:false});assert.equal(calls,0);
 next.fire('click',{isTrusted:true});assert.equal(calls,1);
 next.fire('click',{isTrusted:true});assert.equal(await pending,1);assert.equal(calls,1);
 assert.equal(dialog.removed,true);assert.equal(f.events.size,0);
});
test('Apple lock callback can force a new gesture even when activation is reported',async()=>{
 const f=gestureFixture();f.win.navigator.userActivation.isActive=true;let calls=0;
 const pending=withInteractiveGesture(()=>++calls,{window:f.win,document:f.doc,requiresGesture:true});
 assert.equal(calls,0);f.find('button')[0].fire('click',{isTrusted:true});
 assert.equal(await pending,1);
});
test('cancel, timeout, and page exit release the gesture without starting auth',async()=>{
 for(const method of ['cancel','timeout','pagehide']){
  const f=gestureFixture();let calls=0;
  const pending=withInteractiveGesture(()=>++calls,{window:f.win,document:f.doc});
  const rejected=assert.rejects(pending,/user_cancelled/);
  if(method==='cancel')f.find('button')[1].fire('click');
  if(method==='timeout')f.expire();
  if(method==='pagehide')f.events.get('pagehide')();
  await rejected;assert.equal(calls,0);assert.equal(f.find('dialog')[0].removed,true);
 }
});


test('gesture dialog renders all seven app languages with exact Unicode copy',async()=>{
 const expected={
  "de": [
    "Microsoft-Anmeldung",
    "Tippe auf Weiter, um das Anmeldefenster zu \u00f6ffnen.",
    "Weiter",
    "Abbrechen"
  ],
  "en": [
    "Microsoft sign-in",
    "Select Continue to open the sign-in window.",
    "Continue",
    "Cancel"
  ],
  "lb": [
    "Microsoft-Umeldung",
    "Tippt op Weider, fir d'Umeldungsf\u00ebnster opzemaachen.",
    "Weider",
    "Ofbriechen"
  ],
  "ru": [
    "\u0412\u0445\u043e\u0434 \u0432 Microsoft",
    "\u041d\u0430\u0436\u043c\u0438\u0442\u0435 \u00ab\u041f\u0440\u043e\u0434\u043e\u043b\u0436\u0438\u0442\u044c\u00bb, \u0447\u0442\u043e\u0431\u044b \u043e\u0442\u043a\u0440\u044b\u0442\u044c \u043e\u043a\u043d\u043e \u0432\u0445\u043e\u0434\u0430.",
    "\u041f\u0440\u043e\u0434\u043e\u043b\u0436\u0438\u0442\u044c",
    "\u041e\u0442\u043c\u0435\u043d\u0430"
  ],
  "pl": [
    "Logowanie do Microsoft",
    "Wybierz Kontynuuj, aby otworzy\u0107 okno logowania.",
    "Kontynuuj",
    "Anuluj"
  ],
  "tr": [
    "Microsoft oturum a\u00e7ma",
    "Oturum a\u00e7ma penceresini a\u00e7mak i\u00e7in Devam'a dokunun.",
    "Devam",
    "\u0130ptal"
  ],
  "uk": [
    "\u0412\u0445\u0456\u0434 \u0434\u043e Microsoft",
    "\u041d\u0430\u0442\u0438\u0441\u043d\u0456\u0442\u044c \u00ab\u041f\u0440\u043e\u0434\u043e\u0432\u0436\u0438\u0442\u0438\u00bb, \u0449\u043e\u0431 \u0432\u0456\u0434\u043a\u0440\u0438\u0442\u0438 \u0432\u0456\u043a\u043d\u043e \u0432\u0445\u043e\u0434\u0443.",
    "\u041f\u0440\u043e\u0434\u043e\u0432\u0436\u0438\u0442\u0438",
    "\u0421\u043a\u0430\u0441\u0443\u0432\u0430\u0442\u0438"
  ]
};
 for(const [language,labels] of Object.entries(expected)){
  const f=gestureFixture();
  f.doc.documentElement.lang=language;
  f.win.navigator.language=language==='en'?'de-DE':'en-US';
  const pending=withInteractiveGesture(()=>42,{window:f.win,document:f.doc});
  const [next,cancel]=f.find('button');
  assert.deepEqual([f.find('h2')[0].textContent,f.find('p')[0].textContent,next.textContent,cancel.textContent],labels,language);
  next.fire('click',{isTrusted:true});assert.equal(await pending,42);
 }
 for(const [app,browser,language] of [['de-AT','en-US','de'],['','pl-PL','pl'],['xx','xx','de'],['uk-UA','ru-RU','uk']]){
  const f=gestureFixture();f.doc.documentElement.lang=app;f.win.navigator.language=browser;
  const pending=withInteractiveGesture(()=>42,{window:f.win,document:f.doc});
  assert.equal(f.find('p')[0].textContent,expected[language][1]);
  f.find('button')[0].fire('click',{isTrusted:true});await pending;
 }
});
