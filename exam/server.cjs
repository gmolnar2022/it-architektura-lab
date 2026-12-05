'use strict';
const http=require('node:http'), fs=require('node:fs'),path=require('node:path'),crypto=require('node:crypto'),E=require('./engine.cjs');
const code=(process.argv[2]||'ABC123').toUpperCase();if(!/^[A-Z0-9]{6}$/.test(code))throw Error('Hatkarakteres tesztazonosító szükséges.');
const state=E.create(code,1800,process.argv[3]||null), token=crypto.randomBytes(24).toString('hex');const dir=path.join(__dirname,'local-results');fs.mkdirSync(dir,{recursive:true});const output=path.join(dir,`${Date.now()}-${code}.json`);
const photoDir=output.replace(/\.json$/, '-photos');
function save(){const temp=output+'.tmp';fs.writeFileSync(temp,JSON.stringify({...state,summary:E.summary(state)},null,2));fs.renameSync(temp,output);}
const server=http.createServer(async(req,res)=>{const send=(status,obj)=>{res.writeHead(status,{'Content-Type':'application/json; charset=utf-8','Cache-Control':'no-store'});res.end(JSON.stringify(obj));};try{
 if(req.method==='GET'&&req.url==='/'){res.writeHead(200,{'Content-Type':'text/html; charset=utf-8','Cache-Control':'no-store','Content-Security-Policy':"default-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'"});return res.end(fs.readFileSync(path.join(__dirname,'index.html')));}
 if(req.method!=='POST'||req.headers.authorization!==`Bearer ${token}`)return send(403,{error:'Hozzáférés megtagadva.'});
 let raw='';for await(const c of req){raw+=c;if(raw.length>(req.url==='/photo'?5700000:180000)) return send(413,{error:'Túl nagy kérés.'});}const d=JSON.parse(raw||'{}');let result;
 if(req.url==='/photo'||req.url==='/photo-remove'){
 E.tick(state,Date.now());const t=state.tasks[state.active];
 if(state.closed||!t||t.id!==d.id||t.phase!=='verify')return send(409,{error:'Nincs aktív bizonyítékfeltöltési szakasz.'});
 if(req.url==='/photo-remove'){const i=t.photos.findIndex(p=>p.id===d.photoId);if(i<0)return send(404,{error:'Nincs ilyen kép.'});const removed=t.photos[i];fs.unlinkSync(path.join(photoDir,removed.file));t.photos.splice(i,1);}
 else {if(t.photos.length>=4)return send(400,{error:'Legfeljebb 4 kép adható be feladatonként.'});
 if(typeof d.data!=='string'||!['image/png','image/jpeg'].includes(d.mime)||!(/^[A-Za-z0-9+/]+={0,2}$/.test(d.data)))return send(400,{error:'PNG vagy JPEG kép szükséges.'});
 const b=Buffer.from(d.data,'base64');if(b.length>4*1024*1024||b.length<16)return send(400,{error:'A kép mérete érvénytelen (max. 4 MiB).'});
 const png=b.subarray(0,8).equals(Buffer.from('89504e470d0a1a0a','hex'));const jpg=b[0]===255&&b[1]===216&&b[2]===255&&b[b.length-2]===255&&b[b.length-1]===217;
 if(d.mime==='image/png'?!png:!jpg)return send(400,{error:'A fájl nem egyezik a megadott képtípussal.'});
 const id=crypto.randomUUID(), file=`${t.id}-v${t.attempts.length+1}-${id}.${png?'png':'jpg'}`;
 fs.mkdirSync(photoDir,{recursive:true});fs.writeFileSync(path.join(photoDir,file),b,{flag:'wx'});
 t.photos.push({id,file,bytes:b.length,sha256:crypto.createHash('sha256').update(b).digest('hex'),uploadedAt:Date.now()});}
 }else if(req.url==='/action')E.action(state,d);else if(req.url==='/claim')result={job:E.claim(state)};else if(req.url==='/result')E.result(state,d.id,d.evidence);else if(req.url!=='/state')return send(404,{error:'Ismeretlen végpont.'});
 const v=E.view(state);save();send(200,result||v);
 }catch(e){try{save();}catch{}send(e.status||400,{error:e.message});}});
setInterval(()=>{try{E.tick(state,Date.now());save();}catch(e){console.error('Mentési hiba:',e.message);}},2000).unref();
server.listen(8000,'127.0.0.1',()=>{save();console.log('Exam pilot: http://127.0.0.1:8000\nPilot token: '+token+'\nNapló: '+output);});
