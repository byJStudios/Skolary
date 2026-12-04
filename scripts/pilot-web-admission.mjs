// Private handoff between the verified admission API and Web identity service.
// A signed Pilot.Access principal is required before calling this module.
// The registry is rechecked both on direct renewal and after initial binding.
import {validBindingId} from './pilot-web-binding.mjs';

export const webBindingOrigin='https://skolary-auth-probe.julianschmitz19.workers.dev';
const guid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const reply=(status,body)=>({status,body});
const denied=()=>reply(403,{error:'admission_denied'});
const unavailable=()=>reply(503,{error:'admission_unavailable'});
const granted=result=>reply(200,{result});
export function validWebBinding(value,now,principalExpires=Infinity){
 return value&&validBindingId(value.session)&&
   value.url===webBindingOrigin+'/bind/'+value.session&&
   Number.isSafeInteger(value.until)&&value.until>now&&
   value.until<=now+300000&&value.until<=principalExpires;
}
export async function claimVerifiedWebAccount(principal,{registry,broker,session=null,clock=Date.now}){
 const now=clock();
 if(!principal||!guid.test(principal.tenant??'')||!guid.test(principal.oid??'')||
    !Number.isSafeInteger(principal.expires)||principal.expires<=now||
    (session!==null&&!validBindingId(session)))return denied();
 // An already bound account never needs a second browser round trip.
 try{
  return granted(await registry.admitAccount(principal));
 }catch(e){
  if(e?.message!=='admission_binding_required')throw e;
 }
 if(!broker)return unavailable();
 if(session===null){
  const next=await broker.begin(principal);
  if(!validWebBinding(next,clock(),principal.expires))return unavailable();
  return reply(202,{result:{binding:{session:next.session,url:next.url,until:next.until}}});
 }
 const next=await broker.take(principal,session);
 if(next?.status==='pending')return reply(202,{result:{pending:true}});
 if(next?.status!=='ready')return denied();
 if(typeof next.login!=='string'||next.login!==next.login.trim().toLowerCase()||
    next.login.length>254||!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(next.login)||
    principal.expires<=clock())return denied();
 // Never emit the login name, and never rely on a stale approval snapshot.
 return granted(await registry.admitAccount(principal,next.login));
}
