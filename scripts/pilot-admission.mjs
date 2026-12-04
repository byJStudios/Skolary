import {validBindingId} from './pilot-web-binding.mjs';
import {validWebBinding} from './pilot-web-admission.mjs';

// Dedicated API access tokens only. Never accept ID tokens, Graph tokens,
// or client-supplied identity. The OBO secret is a Worker secret.
const guid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
// The registered public client is an explicit server binding.
const decode = s => Uint8Array.from(atob(s.replaceAll('-','+').replaceAll('_','/')), c=>c.charCodeAt(0));
const json = s => JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(decode(s)));
const unauthorized = () => { throw new Error('admission_unauthorized'); };

export async function verifyAdmissionToken(token, config, fetcher=fetch, now=Date.now()) {
  const tenant=config.tenant, audience=config.audience, clientId=config.clientId;
  if (!guid.test(tenant)||!guid.test(audience)||!guid.test(clientId)||audience===clientId||typeof token!=='string'||token.length>16384||
      !/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(token)) unauthorized();
  const [headerPart,payloadPart,signature]=token.split('.');
  const header=json(headerPart),claims=json(payloadPart);
  const issuer='https://login.microsoftonline.com/'+tenant+'/v2.0';
  if(header.alg!=='RS256'||typeof header.kid!=='string'||header.kid.length>128||
    header.crit!==undefined||header.jku!==undefined||header.jwk!==undefined||header.x5u!==undefined||
    claims.ver!=='2.0'||claims.iss!==issuer||claims.aud!==audience||claims.tid!==tenant||
    claims.azp!==clientId||!guid.test(claims.oid??'')||typeof claims.sub!=='string'||!claims.sub||
    typeof claims.scp!=='string'||!claims.scp.split(' ').includes('Pilot.Access')||
    claims.idtyp==='app'||!Number.isSafeInteger(claims.exp)||!Number.isSafeInteger(claims.nbf)||
    !Number.isSafeInteger(claims.iat)||claims.exp<=now/1000||claims.nbf>now/1000+60||
    claims.iat>now/1000+60||claims.exp<=claims.iat||claims.exp-claims.iat>86400) unauthorized();
  const url='https://login.microsoftonline.com/'+tenant+'/discovery/v2.0/keys';
  const response=await fetcher(url,{redirect:'manual',signal:AbortSignal.timeout(10000)});
  if(!response.ok) throw new Error('admission_unavailable');
  const raw=await response.text();
  if(raw.length>256*1024) throw new Error('admission_unavailable');
  const jwks=JSON.parse(raw);
  if(!Array.isArray(jwks.keys)) throw new Error('admission_unavailable');
  const matching=jwks.keys.filter(k=>k.kid===header.kid&&k.kty==='RSA'&&k.use==='sig'&&
    (k.issuer===undefined||k.issuer===issuer||k.issuer==='https://login.microsoftonline.com/{tenantid}/v2.0'));
  if(matching.length!==1) unauthorized();
  const key=await crypto.subtle.importKey('jwk',{kty:'RSA',n:matching[0].n,e:matching[0].e},
    {name:'RSASSA-PKCS1-v1_5',hash:'SHA-256'},false,['verify']);
  if(!await crypto.subtle.verify('RSASSA-PKCS1-v1_5',key,decode(signature),
    new TextEncoder().encode(headerPart+'.'+payloadPart))) unauthorized();
  if(config.requireMember===true){
    // acct is a Microsoft-signed optional access-token claim for this API.
    // Missing or guest status is not a permitted directory-mode principal.
    if(claims.acct!==0&&claims.acct!=='0') unauthorized();
    return Object.freeze({tenant,oid:claims.oid,expires:claims.exp*1000,member:true});
  }
  return Object.freeze({tenant,oid:claims.oid,expires:claims.exp*1000});
}

// Only needed for initial binding. User.Read via OBO, no directory-wide
// permission, no token or Graph profile retained by the Worker.
export async function resolveAdmissionLogin(token, principal, config, fetcher=fetch) {
  if(typeof config.secret!=='string'||!config.secret||!guid.test(config.audience)) throw new Error('admission_unavailable');
  const response=await fetcher('https://login.microsoftonline.com/'+principal.tenant+'/oauth2/v2.0/token',{
    method:'POST',redirect:'manual',signal:AbortSignal.timeout(15000),
    body:new URLSearchParams({client_id:config.audience,client_secret:config.secret,
      grant_type:'urn:ietf:params:oauth:grant-type:jwt-bearer',requested_token_use:'on_behalf_of',
      assertion:token,scope:'https://graph.microsoft.com/User.Read'}),
  });
  if(!response.ok) throw new Error('admission_unavailable');
  const result=await response.json();
  if(typeof result.access_token!=='string'||!result.access_token||result.access_token.length>32768) throw new Error('admission_unavailable');
  const graph=await fetcher('https://graph.microsoft.com/v1.0/me?$select=id,userPrincipalName,userType',{
    headers:{Authorization:'Bearer '+result.access_token,Accept:'application/json'},redirect:'manual',signal:AbortSignal.timeout(10000),
  });
  if(!graph.ok) throw new Error('admission_unavailable');
  const me=await graph.json();
  const login=typeof me.userPrincipalName==='string'?me.userPrincipalName.trim().toLowerCase():'';
  if(me.id!==principal.oid||me.userType!=='Member'||login.length>254||!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(login)) unauthorized();
  return login;
}

const portalOrigin='https://skolary-jstudios.pages.dev';
export async function handleAdmissionRequest(request,enabled,admit,webBinding=false){
 const origin=request.headers.get('origin');
 const allowedHeaders=webBinding?['authorization','content-type','x-skolary-binding-session']:['authorization','content-type'];
 const headers={'cache-control':'no-store','pragma':'no-cache','x-content-type-options':'nosniff','content-type':'application/json','vary':'Origin'};
 if(origin===portalOrigin) headers['access-control-allow-origin']=portalOrigin;
 const reply=(status,body)=>new Response(JSON.stringify(body),{status,headers});
 const url=new URL(request.url);
 if(url.protocol!=='https:'||url.pathname!=='/v1/admission/claim'||url.search||
   (origin!==null&&origin!==portalOrigin)) return reply(403,{error:'admission_denied'});
 if(!enabled) return reply(503,{error:'admission_unavailable'});
 if(request.method==='OPTIONS'&&origin===portalOrigin&&request.headers.get('access-control-request-method')==='POST'&&
   (request.headers.get('access-control-request-headers')??'').split(',').map(s=>s.trim().toLowerCase()).every(s=>allowedHeaders.includes(s))){
   return new Response(null,{status:204,headers:{...headers,'access-control-allow-methods':'POST','access-control-allow-headers':allowedHeaders.join(', ')}});
 }
 if(request.method!=='POST'||(request.headers.has('content-length')&&request.headers.get('content-length')!=='0')) return reply(400,{error:'invalid_admission_request'});
 if(request.body!==null){
   const reader=request.body.getReader();
   try {for(;;){const item=await reader.read();if(item.done)break;if(item.value.byteLength){await reader.cancel();return reply(400,{error:'invalid_admission_request'});}}}
   catch{return reply(400,{error:'invalid_admission_request'});} finally{reader.releaseLock();}
 }
 const session=request.headers.get('x-skolary-binding-session');
 if(session!==null&&(!webBinding||!validBindingId(session)))return reply(400,{error:'invalid_admission_request'});
 const auth=request.headers.get('authorization')??'';
 if(auth.length>16391||!/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(auth)) return reply(403,{error:'admission_denied'});
 try {
   const result=await admit(auth.slice(7),session);
   if(webBinding&&result?.status===202){
     const value=result.body?.result;
     if(session===null&&validWebBinding(value?.binding,Date.now())){
       const {session:bindingId,url,until}=value.binding;
       return reply(202,{result:{binding:{session:bindingId,url,until}}});
     }
     if(session!==null&&value?.pending===true)return reply(202,{result:{pending:true}});
     return reply(503,{error:'admission_unavailable'});
   }
   if(result?.status===200&&typeof result.body?.result?.grant==='string'&&result.body.result.grant.length<=4096)
     return reply(200,{result:{grant:result.body.result.grant}});
   if(result?.status===403) return reply(403,{error:'admission_denied'});
   if(result?.status===409) return reply(409,{error:'registry_changed'});
   return reply(503,{error:'admission_unavailable'});
 } catch {return reply(503,{error:'admission_unavailable'});}
}
