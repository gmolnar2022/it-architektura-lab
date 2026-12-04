'use strict';
const http=require('node:http'), fs=require('node:fs'),path=require('node:path'),crypto=require('node:crypto'),E=require('./engine.cjs');
const code=(process.argv[2]||'ABC123').toUpperCase();if(!/^[A-Z0-9]{6}$/.test(code))throw Error('Hatkarakteres tesztazonosító szükséges.');
const state=E.create(code,1800,process.argv[3]||null), token=crypto.randomBytes(24).toString('hex');const dir=path.join(__dirname,'local-results');fs.mkdirSync(dir,{recursive:true});const output=path.join(dir,`${Date.now()}-${code}.json`);
function save(){const temp=output+'.tmp';fs.writeFileSync(temp,JSON.stringify({...state,summary:E.summary(state)},null,2));fs.renameSync(temp,output);}
const server=http.createServer(async(req,res)=>{const send=(status,obj)=>{res.writeHead(status,{'Content-Type':'application/json; charset=utf-8','Cache-Control':'no-store'});res.end(JSON.stringify(obj));};try{
 if(req.method==='GET'&&req.url==='/'){res.writeHead(200,{'Content-Type':'text/html; charset=utf-8','Cache-Control':'no-store','Content-Security-Policy':"default-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'"});return res.end(fs.readFileSync(path.join(__dirname,'index.html')));}
 if(req.method!=='POST'||req.headers.authorization!==`Bearer ${token}`)return send(403,{error:'Hozzáférés megtagadva.'});
 let raw='';for await(const c of req){raw+=c;if(raw.length>150000) return send(413,{error:'Túl nagy kérés.'});}const d=JSON.parse(raw||'{}');let result;
 if(req.url==='/action')E.action(state,d);else if(req.url==='/claim')result={job:E.claim(state)};else if(req.url==='/result')E.result(state,d.id,d.evidence);else if(req.url!=='/state')return send(404,{error:'Ismeretlen végpont.'});
 const v=E.view(state);save();send(200,result||v);
 }catch(e){try{save();}catch{}send(e.status||400,{error:e.message});}});
setInterval(()=>{try{E.tick(state,Date.now());save();}catch(e){console.error('Mentési hiba:',e.message);}},2000).unref();
server.listen(8000,'127.0.0.1',()=>{save();console.log('Exam pilot: http://127.0.0.1:8000\nPilot token: '+token+'\nNapló: '+output);});
