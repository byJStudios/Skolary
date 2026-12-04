import http from "node:http";
import path from "node:path";
import {readFile, stat} from "node:fs/promises";
const root = path.resolve(process.argv[2] || "");
const types = {".html":"text/html; charset=utf-8",".js":"text/javascript; charset=utf-8",".wasm":"application/wasm",".json":"application/json",".png":"image/png",".otf":"font/otf",".ttf":"font/ttf",".bin":"application/octet-stream"};
http.createServer(async (req,res) => {
  if(req.headers.host !== "localhost:8765" || req.method !== "GET") {
    res.writeHead(403); res.end(); return;
  }
  try {
    const url = new URL(req.url,"http://localhost:8765");
    const file = path.resolve(root, "." + decodeURIComponent(url.pathname === "/" ? "/index.html" : url.pathname));
    if(!file.startsWith(root+path.sep) || !(await stat(file)).isFile()) {
      res.writeHead(404); res.end(); return;
    }
    const data = await readFile(file);
    res.writeHead(200, {
      "Content-Type": types[path.extname(file)] || "application/octet-stream",
      "Cache-Control":"no-store", "Referrer-Policy":"no-referrer",
      "X-Content-Type-Options":"nosniff", "X-Robots-Tag":"noindex, nofollow",
    });
    res.end(data);
  } catch { res.writeHead(404); res.end(); }
}).listen(8765,"127.0.0.1",()=>console.log("SKOLARY_FLUTTER_AUTH_PREVIEW_READY http://localhost:8765/"));
