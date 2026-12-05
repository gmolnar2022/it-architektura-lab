'use strict';
const crypto = require('node:crypto');
const evidenceUI=require('./evidence.cjs');
const {isIPv4}=require('node:net');
const ipv4=x=>typeof x==='string'&&isIPv4(x)?x:null;
const fail=(msg,code=409)=>{throw Object.assign(new Error(msg),{status:code});};
const tasks=[{id:'vm',title:'Debian 12 virtuális gép',points:10,depends:[]},{id:'nsg',title:'NSG szabály',points:10,depends:['vm']},{id:'web',title:'Webkiszolgáló',points:10,depends:['vm','nsg']}];
function create(neptun='ABC123',duration=1800,expectedIp=null){if(expectedIp&&!ipv4(expectedIp))throw Error('Érvénytelen IPv4 cím.');return {neptun, duration, expectedIp:ipv4(expectedIp), vmName:'exam-'+neptun.toLowerCase(), marker:'exam-'+crypto.randomBytes(6).toString('hex'), precheck:null, subscription:null, startedAt:null, deadline:null, closed:false, active:null, jobs:[], tasks:tasks.map(t=>({...t,attempts:[],draft:'',outputs:{},photos:[],phase:'work',openedAt:null}))};}
function description(s,t){return {vm:`Hozzon létre egy Debian 12 virtuális gépet ${s.vmName} néven. A gép legyen futó állapotban.`,nsg:'A virtuális gép hálózati adapteréhez kapcsolt NSG-ben engedélyezze a bejövő TCP 8080-as portot a vizsgát futtató számítógép publikus IP-címéről. Ne nyisson további portokat a feladat miatt.',web:`A virtuális gépen futó webkiszolgáló legyen elérhető a 8080-as porton. A válaszban szerepeljen a következő egyedi azonosító: ${s.marker}.`}[t.id];}
function enqueue(s,kind,attempt,now){const j={id:crypto.randomUUID(),kind,attempt,status:'queued',createdAt:now};s.jobs.push(j);return j;}
function tick(s,now){if(!s.closed&&s.deadline!==null&&now>=s.deadline){if(s.active!==null)finish(s,s.deadline);s.closed=true;}for(const j of s.jobs){if(['queued','running'].includes(j.status)&&now-j.createdAt>120000){j.status='error';j.error='Ellenőrzési időtúllépés';if(j.kind==='precheck')s.precheck={status:'error'};else {const a=s.tasks.find(t=>t.id===j.kind).attempts[j.attempt-1];a.result={status:'error',score:null,error:j.error};}}}}
function finish(s,now){const t=s.tasks[s.active];const a={version:t.attempts.length+1,startedAt:t.openedAt,submittedAt:now,answer:t.draft,outputs:{...t.outputs},photos:t.photos.map(x=>({...x})),evidenceMissing:!t.photos.length||evidenceUI.commands(s,t.id).some(p=>!t.outputs[p.id]?.trim()),result:{status:'pending',score:null}};t.attempts.push(a);enqueue(s,t.id,a.version,now);t.openedAt=null;t.phase='work';s.active=null;}
function pending(s){return s.jobs.some(j=>['queued','running'].includes(j.status));}
function affected(s,id){const set=new Set([id]);for(const t of s.tasks)if(t.depends.some(x=>set.has(x)))set.add(t.id);return s.tasks.filter(t=>t.id!==id&&set.has(t.id)&&t.attempts.length).map(t=>t.title);}
function action(s,a,now=Date.now()){tick(s,now);if(a.type==='precheck'){if(s.startedAt!==null||pending(s))fail('Az előellenőrzés most nem indítható.');s.precheck={status:'pending'};enqueue(s,'precheck',null,now);return;}
 if(s.closed)fail('A vizsga lezárult.');
 if(a.type==='begin'){if(s.startedAt!==null||s.precheck?.status!=='pass')fail('Sikeres előellenőrzés szükséges.');s.startedAt=now;s.deadline=now+s.duration*1000;return;}
 if(s.startedAt===null)fail('A vizsga még nem indult el.');
 if(a.type==='close'){if(s.active!==null)finish(s,now);s.closed=true;return;}
 if(a.type==='open'){if(s.active!==null||pending(s))fail('Előbb fejezze be az aktív feladatot és az állapotrögzítést.');const i=s.tasks.findIndex(t=>t.id===a.id);if(i<0||!s.tasks.slice(0,i).every(t=>t.attempts.length))fail('A korábbi feladatokat először be kell adni.');if(affected(s,a.id).length&&!a.confirm)fail('A módosítás későbbi feladatokat érinthet.');s.active=i;s.tasks[i].openedAt=now;s.tasks[i].phase='work';s.tasks[i].outputs={};s.tasks[i].photos=[];return;}
 if(s.active===null)fail('Nincs aktív feladat.');const t=s.tasks[s.active];if(a.id!==t.id)fail('Nem az aktív feladat.');if(a.type==='verify'){t.phase='verify';return;}if(!['save','done'].includes(a.type))fail('Ismeretlen művelet.',400);if(typeof a.answer!=='string'||a.answer.length>16000)fail('Érvénytelen válasz.',400);if(a.outputs!==undefined){const keys=evidenceUI.commands(s,t.id).map(x=>x.id);if(!a.outputs||typeof a.outputs!=='object'||Array.isArray(a.outputs)||Object.entries(a.outputs).some(([k,v])=>!keys.includes(k)||typeof v!=='string'||v.length>24000))fail('Érvénytelen parancskimenet.',400);t.outputs={...a.outputs};}t.draft=a.answer;if(a.type==='done')finish(s,now);
}
function claim(s,now=Date.now()){tick(s,now);const j=s.jobs.find(j=>j.status==='queued');if(!j)return null;j.status='running';return {id:j.id,kind:j.kind,vmName:s.vmName,marker:s.marker,subscription:s.subscription};}
function result(s,id,e,now=Date.now()){tick(s,now);const j=s.jobs.find(j=>j.id===id);if(!j||j.status!=='running')fail('Az ellenőrzés már nem aktív.');if(!e||typeof e!=='object')fail('Érvénytelen bizonyíték.',400);j.evidence=e;j.finishedAt=now;j.status=e.error?'error':'complete';if(j.kind==='precheck'){const pass=!e.error&&typeof e.subscription==='string'&&e.subscription.length>0&&Number.isInteger(e.vmCount)&&e.vmCount===0;s.precheck={status:e.error?'error':pass?'pass':'fail',vmCount:Number.isInteger(e.vmCount)?e.vmCount:null};if(pass){s.subscription=e.subscription;s.precheck.publicIp=s.expectedIp||ipv4(e.publicIp);s.precheck.ipSource=s.expectedIp?'configured':s.precheck.publicIp?'client':'unavailable';}return;}
 const t=s.tasks.find(t=>t.id===j.kind),a=t.attempts[j.attempt-1];if(e.error||e.subscription!==s.subscription){a.result={status:'error',score:null,error:e.error||'Eltérő Azure előfizetés'};return;}
 if(j.kind==='web'&&e.note){a.result={status:'review',score:null,error:e.note};return;}
 let checks=[];if(j.kind==='vm')checks=[['VM név',4,e.found===true&&e.name===s.vmName],['Debian 12 image',3,e.found===true&&/debian/i.test(e.publisher||'')&&/debian-12|12-bookworm/i.test([e.offer,e.sku].join(' '))],['Futó állapot',3,e.powerState==='PowerState/running']];
 if(j.kind==='nsg'){
 const rules=Array.isArray(e.rules)?e.rules:[];
 const allow=rules.filter(r=>r.direction==='Inbound'&&r.access==='Allow'&&Array.isArray(r.ports)&&r.ports.length===1&&r.ports[0]==='8080');
 const tcp=allow.filter(r=>/^tcp$/i.test(r.protocol));
 // The IP criterion is independent of the protocol when only an Any rule exists;
 // never combine a correct TCP rule with an unrelated Any rule for full credit.
 const candidates=tcp.length?tcp:allow.filter(r=>r.protocol==='*'||/^any$/i.test(r.protocol));
 const expected=s.expectedIp||ipv4(s.precheck?.publicIp), current=ipv4(e.publicIp);
 const sourceCorrect=r=>Array.isArray(r.sources)&&r.sources.length===1&&[expected,expected+'/32'].includes(r.sources[0]);
 // A second allow covering 8080 can defeat a single-host restriction.
 // Flag overlapping custom inbound TCP/Any rules, including ranges and wildcards.
 const covers8080=r=>Array.isArray(r.ports)&&r.ports.some(p=>{if(p==='*'||p==='8080')return true;const m=/^(\d+)-(\d+)$/.exec(p);return m&&+m[1]<=8080&&+m[2]>=8080;});
 const overlapping=rules.filter(r=>r.direction==='Inbound'&&r.access==='Allow'&&(/^(tcp|any)$/i.test(r.protocol)||r.protocol==='*')&&covers8080(r));
 const changed=!s.expectedIp&&expected&&current&&expected!==current;
 const ipOk=!candidates.length?false:!expected||(!s.expectedIp&&!current)||changed?null:candidates.some(sourceCorrect)&&overlapping.every(sourceCorrect);
 checks=[['NIC NSG',3,!!e.nsg],['Kifejezett TCP 8080 engedélyező szabály',4,tcp.length>0],['Forrás IPv4 (egy cím vagy /32)',3,ipOk]];
 }
 if(j.kind==='web')checks=[['HTTP 200',5,e.httpStatus===200],['Egyedi tartalom',5,e.httpStatus===200&&typeof e.body==='string'&&e.body.includes(s.marker)]];
 a.result={status:checks.some(c=>c[2]===null)||now>s.deadline?'review':'ready',...(now>s.deadline?{note:'A határidő után rögzített állapot; oktatói ellenőrzés szükséges.'}:{}),score:checks.reduce((n,c)=>n+(c[2]===true?c[1]:0),0),max:t.points,checks};}
function view(s,now=Date.now()){tick(s,now);return {neptun:s.neptun,vmName:s.vmName,marker:s.marker,precheck:s.precheck?{status:s.precheck.status,vmCount:s.precheck.vmCount}:null,startedAt:s.startedAt,deadline:s.deadline,serverTime:now,closed:s.closed,active:s.active,pending:pending(s),tasks:s.tasks.map((t,i)=>({id:t.id,title:t.title,points:t.points,attempts:t.attempts.length,available:!s.closed&&s.startedAt!==null&&s.active===null&&!pending(s)&&s.tasks.slice(0,i).every(x=>x.attempts.length),affected:affected(s,t.id),...(s.active===i?{text:description(s,t),draft:t.draft,phase:t.phase,outputs:t.outputs,photos:t.photos,...(t.phase==='verify'?{commands:evidenceUI.commands(s,t.id),photoGuide:evidenceUI.photoGuide[t.id]}:{})}:{} )}))};}
function summary(s){
 const tasks=s.tasks.map(t=>{const a=t.attempts.at(-1),r=a?.result,checks=r?.checks||[];const score=r?.score??null;
 const unresolvedPoints=!a?(s.closed?0:t.points):score===null?t.points:checks.filter(c=>c[2]===null).reduce((n,c)=>n+c[1],0)+(r.status==='review'&&!checks.some(c=>c[2]===null)?t.points-score:0);
 return {id:t.id,title:t.title,maxPoints:t.points,attempts:t.attempts.length,latestVersion:a?.version??null,status:r?.status??(s.closed?'not_submitted':'not_started'),score:a?score:s.closed?0:null,unresolvedPoints,activeSeconds:Math.round(t.attempts.reduce((n,x)=>n+Math.max(0,x.submittedAt-x.startedAt),0)/1000),checks,evidenceMissing:a?.evidenceMissing??false,photoCount:a?.photos?.length??0};});
 const maxPoints=tasks.reduce((n,t)=>n+t.maxPoints,0), autoScore=tasks.reduce((n,t)=>n+(t.score??0),0), unresolvedPoints=tasks.reduce((n,t)=>n+t.unresolvedPoints,0);
 const reviewRequired=tasks.some(t=>['review','error','pending'].includes(t.status)||t.evidenceMissing);
 const complete=s.closed&&!pending(s)&&!reviewRequired;
 return {schemaVersion:3,neptun:s.neptun,closed:s.closed,maxPoints,autoScore,unresolvedPoints,percentage:complete?Math.round(autoScore/maxPoints*10000)/100:null,reviewRequired,complete,tasks};
}
module.exports={create,action,claim,result,view,tick,summary};
