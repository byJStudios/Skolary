// Transient initial account binding. The registry remains the sole admission authority.
// Storage adapter: atomic(fn), read(), write(value), delete(). All are synchronous.
const enc=new TextEncoder();
const encode=bytes=>btoa(String.fromCharCode(...new Uint8Array(bytes))).replaceAll('+','-').replaceAll('/','_').replaceAll('=','');
const random=()=>encode(crypto.getRandomValues(new Uint8Array(32)));
const digest=async value=>encode(await crypto.subtle.digest('SHA-256',enc.encode(value)));
const guid=/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const opaque=/^[A-Za-z0-9_-]{43}$/;
const ttl=300000;
export const bindingSessionId=()=>random();
export const validBindingId=id=>typeof id==='string'&&opaque.test(id);
function validPrincipal(p,now){
 return p&&typeof p.tenant==='string'&&guid.test(p.tenant)&&typeof p.oid==='string'&&guid.test(p.oid)&&Number.isSafeInteger(p.expires)&&p.expires>now;
}
const matches=(r,p,now)=>validPrincipal(p,now)&&r.tenant===p.tenant&&r.oid===p.oid;
const validLogin=s=>typeof s==='string'&&s===s.trim().toLowerCase()&&s.length<=254&&/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(s);
export function createBindingSession(store,clock=Date.now){
 function active(){
  const r=store.read();
  if(!r)return null;
  if(r.until<=clock()){store.delete();return null;}
  return r;
 }
 return {
  // Called exclusively through the private service binding after token verification.
  create(principal){
   return store.atomic(()=>{
    const now=clock();
    if(!validPrincipal(principal,now)||active())return null;
    const until=Math.min(principal.expires,now+ttl);
    if(until<=now)return null;
    store.write({tenant:principal.tenant,oid:principal.oid,until,phase:'pending'});
    return until;
   });
  },
  async start(){
   const browserSecret=random(), browserHash=await digest(browserSecret), verifier=random();
   const challenge=await digest(verifier), state=random(),nonce=random();
   return store.atomic(()=>{
    const r=active();if(!r||r.phase!=='pending')return null;
    store.write({...r,phase:'started',browserHash,verifier,state,nonce});
    return {browserSecret,challenge,state,nonce,until:r.until};
   });
  },
  async consume(state,browserSecret){
   if(!validBindingId(state)||!validBindingId(browserSecret))return null;
   const browserHash=await digest(browserSecret);
   return store.atomic(()=>{
    const r=active();
    if(!r||r.phase!=='started'||r.state!==state||r.browserHash!==browserHash)return null;
    const exchangeId=random();
    store.write({tenant:r.tenant,oid:r.oid,until:r.until,phase:'exchanging',exchangeId});
    return {tenant:r.tenant,oid:r.oid,verifier:r.verifier,nonce:r.nonce,exchangeId,until:r.until};
   });
  },
  complete(exchangeId,identity){
   return store.atomic(()=>{
    const r=active();
    if(!r||r.phase!=='exchanging'||r.exchangeId!==exchangeId)return false;
    const valid=identity?.tenant===r.tenant&&identity?.oid===r.oid&&validLogin(identity.login);
    // Drop PKCE/nonce/browser state and exchange identifier, even on failure.
    store.write({tenant:r.tenant,oid:r.oid,until:r.until,phase:valid?'ready':'failed',...(valid?{login:identity.login}:{})});
    return valid;
   });
  },
  // Private service binding only. Never return identity to the browser or app.
  take(principal){
   return store.atomic(()=>{
    const r=active();if(!r||!matches(r,principal,clock()))return {status:'invalid'};
    if(r.phase==='failed')return {status:'failed'};
    if(r.phase==='consumed')return {status:'invalid'};
    if(r.phase!=='ready')return {status:'pending'};
    const login=r.login;
    store.write({tenant:r.tenant,oid:r.oid,until:r.until,phase:'consumed'});
    return {status:'ready',login};
   });
  },
  cleanup(){store.atomic(()=>{active();});},
 };
}
