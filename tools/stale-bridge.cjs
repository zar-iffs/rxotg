const http=require('http');const fs=require('fs');const s=JSON.parse(fs.readFileSync(process.argv[2],'utf8'));
http.createServer((q,r)=>{s.observedAt=new Date(Date.now()-120000).toISOString();r.writeHead(200,{'content-type':'application/json'});r.end(JSON.stringify(s));}).listen(8080,'127.0.0.1');
