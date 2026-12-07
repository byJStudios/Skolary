import http from 'node:http';
import path from 'node:path';
import {readFile, realpath, stat} from 'node:fs/promises';
import {fileURLToPath} from 'node:url';
import {createHash} from 'node:crypto';

const types = {
  '.html':'text/html; charset=utf-8','.js':'text/javascript; charset=utf-8',
  '.mjs':'text/javascript; charset=utf-8','.wasm':'application/wasm',
  '.json':'application/json','.webmanifest':'application/manifest+json',
  '.png':'image/png','.ico':'image/x-icon','.svg':'image/svg+xml',
  '.otf':'font/otf','.ttf':'font/ttf','.bin':'application/octet-stream',
  '.css':'text/css',
};
const shared = new Set(['/redirect.js','/skolary-auth/redirect.html']);
const updates = new Set(['/skolary-update/','/skolary-update/handoff.js','/skolary-update/worker-version.js','/skolary-update/update-strings.js']);

function contains(root,file){return file.startsWith(root+path.sep);}
async function inside(root,name) {
  const resolved=path.resolve(root,'.'+name);
  if(!contains(root,resolved))throw Error('Path outside artifact');
  const actual=await realpath(resolved);
  if(!contains(root,actual)||!(await stat(actual)).isFile())throw Error('Invalid asset');
  return actual;
}
const sha=bytes=>createHash('sha256').update(bytes).digest('hex');

export async function verifyReviewRoots(probePath,privatePath,preflightPath){
  const probe=await realpath(probePath);
  const privateRoot=await realpath(privatePath);
  if(probe===privateRoot||contains(probe,privateRoot)||contains(privateRoot,probe))throw Error('Artifacts must be distinct');
  for(const name of ['/index.html','/main.dart.js','/auth.js','/flutter_bootstrap.js','/sqlite3.wasm','/sqflite_sw.js'])await inside(probe,name);
  for(const name of ['/private-preview/index.html','/private-preview/main.dart.js','/private-preview/auth.js','/private-preview/skolary-private-sw.js','/skolary-update/index.html'])await inside(privateRoot,name);
  for(const name of shared){
    if(sha(await readFile(await inside(probe,name)))!==sha(await readFile(await inside(privateRoot,name))))throw Error('Authentication callback artifact mismatch');
  }
  let rootWorker=false;
  try{await stat(path.join(probe,'flutter_service_worker.js'));rootWorker=true;}catch(error){if(error.code!=='ENOENT')throw error;}
  if(rootWorker)throw Error('Root service worker forbidden');
  let preflightRoot=null;
  if(preflightPath){
    preflightRoot=await realpath(preflightPath);
    for(const other of [probe,privateRoot]){
      if(other===preflightRoot||contains(other,preflightRoot)||contains(preflightRoot,other))throw Error('Preflight artifact must be distinct');
    }
    for(const name of ['/alpha10-preflight/index.html','/alpha10-preflight/main.dart.js','/alpha10-preflight/auth.js','/alpha10-preflight/sqflite_sw.js','/alpha10-preflight/sqlite3.wasm'])await inside(preflightRoot,name);
    for(const name of shared){
      if(sha(await readFile(await inside(preflightRoot,name)))!==sha(await readFile(await inside(privateRoot,name))))throw Error('Preflight authentication callback mismatch');
    }
  }
  return {probe,privateRoot,preflightRoot};
}

export function reviewRoute(pathname,roots){
  if(typeof pathname!=='string'||!pathname.startsWith('/')||
     pathname.includes('\\')||pathname.includes('\0')||pathname.split('/').some(s=>s==='..'||s==='.'))return null;
  if(pathname==='/')return [roots.probe,'/index.html'];
  if(pathname.startsWith('/alpha10-preflight/'))return roots.preflightRoot?[roots.preflightRoot,pathname==='/alpha10-preflight/'?'/alpha10-preflight/index.html':pathname]:null;
  if(pathname.startsWith('/private-preview/')){
    return [roots.privateRoot,pathname==='/private-preview/'?'/private-preview/index.html':pathname==='/private-preview/update/'?'/private-preview/update/index.html':pathname];
  }
  if(shared.has(pathname))return [roots.privateRoot,pathname];
  if(updates.has(pathname))return [roots.privateRoot,pathname==='/skolary-update/'?'/skolary-update/index.html':pathname];
  if(pathname.startsWith('/skolary-')||pathname==='/flutter_service_worker.js')return null;
  return [roots.probe,pathname];
}

export async function createReviewServer({probePath,privatePath,preflightPath,hostHeader='localhost:8765'}){
  const roots=await verifyReviewRoots(probePath,privatePath,preflightPath);
  return http.createServer(async(req,res)=>{
    if(req.headers.host!==hostHeader||req.method!=='GET'){
      res.writeHead(403,{'Cache-Control':'no-store'});res.end();return;
    }
    try{
      const url=new URL(req.url,'http://'+hostHeader);
      const route=reviewRoute(decodeURIComponent(url.pathname),roots);
      if(!route)throw Error('Unknown route');
      const file=await inside(...route);
      const body=await readFile(file);
      res.writeHead(200,{
        'Content-Type':types[path.extname(file)]||'application/octet-stream',
        'Cache-Control':'no-store','Referrer-Policy':'no-referrer',
        'X-Content-Type-Options':'nosniff','X-Robots-Tag':'noindex, nofollow',
        'Cross-Origin-Resource-Policy':'same-origin',
      });
      res.end(body);
    }catch{res.writeHead(404,{'Cache-Control':'no-store'});res.end();}
  });
}

if(process.argv[1]&&path.resolve(process.argv[1])===path.resolve(fileURLToPath(import.meta.url))){
  if(![4,5].includes(process.argv.length))throw Error('Expected probe web root, private static web root and optional preflight root');
  const server=await createReviewServer({probePath:process.argv[2],privatePath:process.argv[3],preflightPath:process.argv[4]});
  server.listen(8765,'127.0.0.1',()=>console.log('SKOLARY_LOCAL_REVIEW_READY http://localhost:8765/ + /private-preview/'));
}
