// Separate public entrypoint; no authentication or school data on this origin.
// Switch only after the canonical, V3-enabled portal has passed acceptance.
export const portalReleased=false;
export const canonical='https://skolary-jstudios.pages.dev/private-preview/?view=signatures';
const origin='https://skolary-signatures.pages.dev';
const headers={
 'Cache-Control':'no-store','Content-Type':'text/html; charset=utf-8',
 'Referrer-Policy':'no-referrer','X-Content-Type-Options':'nosniff',
 'X-Frame-Options':'DENY','X-Robots-Tag':'noindex, nofollow',
 'Content-Security-Policy':"default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'",
};
const holding='<!doctype html><html lang="de"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Skolary | Unterschriften</title><style>*{box-sizing:border-box}html{background:#000;color:#f1f1f7;font:16px/1.6 system-ui,sans-serif}body{margin:0;min-height:100vh;display:grid;place-items:center;padding:24px}main{width:100%;max-width:620px;padding:32px;background:#131317;border:1px solid #25252d;border-radius:20px}small{color:#aab8ff;font:600 19px monospace}h1{font-size:clamp(24px,5vw,32px);line-height:1.2}p{color:#b6b6c0}</style></head><body><main><small>Skolary</small><h1>Unterschriftenportal</h1><p>Das Portal ist noch nicht freigeschaltet.</p></main></body></html>';
export function handle(request,released=portalReleased){
 const url=new URL(request.url);
 // Production canonical host only; preview deployments never forward login traffic.
 if(url.origin!==origin||url.pathname!=='/'||url.search||!['GET','HEAD'].includes(request.method)){
  return new Response(null,{status:404,headers});
 }
 if(released)return new Response(null,{status:302,headers:{...headers,Location:canonical}});
 return new Response(request.method==='HEAD'?null:holding,{status:200,headers});
}
export default {fetch:request=>handle(request)};
