// Private native owner distribution; never route via public GitHub or R2 URLs.
import {verifyAdmissionToken} from './pilot-admission.mjs';

const guid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const catalog='/channels/owner/manifest.json';
const asset=/^\/releases\/owner\/([1-9][0-9]{0,9})\/android\/arm64\/([0-9a-f]{64})\.apk$/;
const headers={'cache-control':'private, no-store','pragma':'no-cache','x-content-type-options':'nosniff','content-type':'application/json','vary':'Authorization'};
const failure=(status)=>new Response(JSON.stringify({error:'owner_update_unavailable'}),{status,headers});
export const isOwnerOtaPath=path=>path.startsWith('/channels/owner/')||path.startsWith('/releases/owner/');

export async function handleOwnerOta(request, env, verify=verifyAdmissionToken){
  const url=new URL(request.url);
  const match=asset.exec(url.pathname);
  const isCatalog=url.pathname===catalog;
  if(url.protocol!=='https:'||url.search||url.hash||request.method!=='GET'||request.headers.has('range')||
      request.headers.has('origin')||(!isCatalog&&(!match||Number(match[1])>2100000000))) return failure(403);
  const oid=env.SKOLARY_OWNER_OTA_OID;
  const config={tenant:env.SKOLARY_TENANT,clientId:env.SKOLARY_CLIENT_ID,
    audience:env.SKOLARY_ADMISSION_AUDIENCE,requireMember:true};
  if(env.SKOLARY_OWNER_OTA_ENABLED!=='true'||!guid.test(oid??'')||
      !guid.test(config.tenant??'')||!guid.test(config.clientId??'')||
      !guid.test(config.audience??'')||!env.OWNER_OTA_BUCKET) return failure(503);
  const auth=request.headers.get('authorization')??'';
  if(auth.length>16391||!/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(auth))return failure(403);
  try{
    const principal=await verify(auth.slice(7),config);
    if(principal?.oid!==oid||principal.tenant!==config.tenant||principal.member!==true||
       !Number.isSafeInteger(principal.expires)||principal.expires<=Date.now())return failure(403);
    // No bucket access until the verified Microsoft member is the owner.
    const object=await env.OWNER_OTA_BUCKET.get(url.pathname.slice(1));
    if(!object)return failure(404);
    const max=isCatalog?128*1024:128*1024*1024;
    if(!Number.isSafeInteger(object.size)||object.size<1||object.size>max||!object.body)return failure(503);
    return new Response(object.body,{status:200,headers:{...headers,
      'content-type':isCatalog?'application/json':'application/octet-stream',
      'content-length':String(object.size)}});
  }catch{return failure(403);}
}
