import {passwordApi, dashboardLinks} from '../api.js';

const labels = {NotCreated:'Nincs jelszó',Manual:'Kézi kiadás',Sent:'Küldés visszaigazolva',Failed:'Küldés nem igazolt',Sending:'Küldés folyamatban',Skipped:'Kihagyva',Unknown:'Frissítés szükséges'};
const label = s => labels[s] || 'Ismeretlen';
function el(parent, tag, text) {
  const node = document.createElement(tag);
  if (text != null) node.textContent = text;
  parent.append(node); return node;
}
export function parseEmailRows(text) {
  const rows = [], ids = new Set(), emails = new Set();
  const lines = text.trim().split(/\r?\n/).filter(line => line.trim());
  for (const [i,line] of lines.entries()) {
    const cells = line.split(/[\t;,]/).map(s=>s.trim());
    if (i===0 && /^(neptun(?:[- ]?kód| code)?|id)$/i.test(cells[0])) continue;
    const [raw,email] = cells, id = raw.toUpperCase();
    if(cells.length!==2 || !/^[A-Z0-9]{6}$/.test(id) || email.length>254 || !/^[^\s@,;<>]+@[^\s@,;<>]+\.[^\s@,;<>]+$/.test(email)) throw Error(`Hibás sor: ${i+1}. Két oszlop: Neptun és e-mail.`);
    if(ids.has(id)||emails.has(email.toLowerCase())) throw Error(`Ismétlődő Neptun-kód vagy e-mail-cím: ${i+1}. sor.`);
    ids.add(id); emails.add(email.toLowerCase()); rows.push({id,email});
  }
  if(!rows.length || rows.length>500) throw Error('1–500 cím szükséges.');
  return rows;
}

export function passwords(host, initialGroup) {
  let data=null, busy=false, active=true, issued=[];
  el(host,'h2','Hallgatói jelszókezelés');
  el(host,'p','A hallgatói jelszavak és e-mail-címek az IT Architektúra közös backendjében vannak. A szűrő csak a táblázatot érinti; a tömeges műveletek a kiválasztott csoport teljes névsorára vonatkoznak.');
  el(host,'p','Első kiküldés előtt ellenőrizd az Azure-ban az ITARCH_MAIL_FLOW_URL és ITARCH_MAIL_FLOW_KEY külön IT Architektúra-beállításokat. A konfigurálva állapot nem igazolja, melyik flow fog futni.');
  const links=el(host,'p');
  for(const [text,href] of [['Hallgatói dashboard',dashboardLinks.student],['Vizsgavezérlő',dashboardLinks.exam],['Önálló oktatói felület (tartalék)',dashboardLinks.teacher]]) {
    if(links.childNodes.length) links.append(document.createTextNode(' · '));
    const a=el(links,'a',text); a.href=href; a.target='_blank'; a.rel='noopener noreferrer';
  }
  const toolbar=el(host,'div'); toolbar.className='toolbar';
  const group=el(el(toolbar,'label','Csoport '),'select');
  for(const g of ['G01','G02','G03','G04','ALL']) el(group,'option',g==='ALL'?'Összes':g).value=g;
  group.value=initialGroup;
  const filter=el(el(toolbar,'label','Keresés '),'input'); filter.type='search'; filter.placeholder='Neptun vagy név';
  const status=el(host,'p'); status.setAttribute('role','status'); status.style.whiteSpace='pre-wrap';
  const metrics=el(host,'p');
  const tools=el(host,'div'); tools.className='toolbar';
  const details=el(host,'details'); el(details,'summary','E-mail-címek importálása (IT Architektúra)');
  el(details,'p','Excelből másold be a Neptun-kód és az e-mail-cím oszlopát. Tabulátor, pontosvessző vagy vessző lehet az elválasztó. A megadott címek a teljes névsorban frissülnek, más címek megmaradnak.');
  const emailText=el(details,'textarea'); emailText.placeholder='Neptun;Email\nABC123;hallgato@example.org'; emailText.setAttribute('aria-label','Neptun és e-mail-cím lista');
  const vault=el(host,'details'); el(vault,'summary','Kézzel kiadott jelszavak – bizalmas'); vault.hidden=true;
  el(vault,'p','Ezek a jelszavak csak most láthatók. Kiosztás vagy biztonságos mentés után töröld a listát.');
  const output=el(vault,'textarea'); output.readOnly=true; output.rows=5; output.setAttribute('aria-label','Kézzel kiadott jelszavak');
  const tableWrap=el(host,'div'); tableWrap.style.overflowX='auto';
  const table=el(tableWrap,'table'); table.style.tableLayout='auto';
  const head=el(el(table,'thead'),'tr'); for(const name of ['Neptun','Hallgató','Csoport','E-mail','Állapot','Műveletek']) el(head,'th',name).scope='col';
  const body=el(table,'tbody');
  function button(parent,text,fn,enabled=()=>true) {
    const b=el(parent,'button',text); b.type='button'; b._enabled=enabled;
    b.onclick=()=>{if(!busy&&active&&enabled())void run(fn);}; return b;
  }
  function refreshControls(){for(const b of host.querySelectorAll('button')) b.disabled=busy||!b._enabled?.(); group.disabled=busy; emailText.disabled=busy;}
  async function run(fn){if(busy||!active)return; busy=true;status.textContent='Feldolgozás…';refreshControls();try{await fn();}catch(e){if(active)status.textContent=e.message;}finally{busy=false;if(active)refreshControls();}}
  async function load(){data=null;render();const d=await passwordApi({action:'list',group:group.value});if(!Array.isArray(d.students)||typeof d.mailConfigured!=='boolean'||!Object.hasOwn(d,'emailRevision'))throw Error('A v0.9.4-es jelszókezelő API nem érhető el. Ellenőrizd a backend verzióját.');data=d;render();status.textContent='Frissítve: '+new Date(d.serverNow||Date.now()).toLocaleString('hu-HU');}
  function showIssued(){vault.hidden=!issued.length;output.value=issued.map(x=>x.id+'\t'+x.password).join('\n');if(issued.length)vault.open=true;}
  function noteIssued(r){if(!r.id||!r.password)throw Error('Hiányos jelszóválasz. Ellenőrizd az állapotot.');issued=issued.filter(x=>x.id!==r.id);issued.push(r);showIssued();}
  function applyMail(s,r){if(r.status==='Skipped')return;if(!['Sent','Failed'].includes(r.status))throw Error('Ismeretlen küldési válasz. Frissítsd az adatokat.');s.hasPassword=true;s.emailStatus=r.status;s.sentTo=s.email;issued=issued.filter(x=>x.id!==s.id);showIssued();}
  function render(){
    body.replaceChildren();
    if(!data){metrics.textContent='A névsor még nincs betöltve.';refreshControls();return;}
    const all=data.students;
    metrics.textContent=`${data.mailConfigured?'Power Automate konfigurálva':'Power Automate nincs konfigurálva'} · ${all.length} hallgató · ${all.filter(s=>s.email).length} e-mail-cím · ${all.filter(s=>s.hasPassword).length} jelszó · ${all.filter(s=>s.emailStatus==='Sent').length} visszaigazolt küldés · ${all.filter(s=>s.emailStatus==='Failed').length} nem igazolt küldés`;
    const q=filter.value.trim().toUpperCase();
    for(const s of [...all].sort((a,b)=>a.id.localeCompare(b.id)).filter(s=>(s.id+' '+s.name).toUpperCase().includes(q))){
      const tr=el(body,'tr'); for(const v of [s.id,s.name,s.group,s.email||'—',label(s.emailStatus)+(s.sentTo&&s.sentTo!==s.email?' (korábbi cím: '+s.sentTo+')':'')])el(tr,'td',v);
      const actions=el(tr,'td');
      const ready=()=>s.emailStatus!=='Sending'&&s.emailStatus!=='Unknown';
      button(actions,s.hasPassword?'Kézi visszaállítás':'Kézi kiadás',async()=>{
        if(!confirm(`${s.id}: ${s.hasPassword?'új jelszó; a régi érvénytelenné válik':'jelszó létrehozása'}?`)){status.textContent='Megszakítva.';return;}
        try{noteIssued(await passwordApi({action:s.hasPassword?'reset':'issue',id:s.id}));s.hasPassword=true;s.emailStatus='Manual';s.sentTo=null;status.textContent='Jelszó kiadva: '+s.id;}catch(e){s.emailStatus='Unknown';throw e;}finally{render();}
      },ready);
      if(s.email){const retry=s.emailStatus==='Failed';button(actions,retry?'Újraküldés':s.hasPassword?'Új jelszó e-mailben':'Jelszó küldése',async()=>{
        if(!confirm(`${s.id} (${s.email}): ${s.hasPassword?'új jelszó (a régi érvénytelen lesz)':'jelszó generálása'} és kiküldése?`)){status.textContent='Megszakítva.';return;}
        try{const r=await passwordApi({action:retry?'mailRetry':s.hasPassword?'mailReset':'mailIssue',id:s.id});applyMail(s,r);status.textContent=s.id+': '+label(r.status)+(r.status==='Failed'?' – a jelszó megváltozott, a küldés nem igazolt.':'');}catch(e){s.emailStatus='Unknown';throw e;}finally{render();}
      },()=>ready()&&data.mailConfigured);}
    }
    refreshControls();
  }
  button(toolbar,'Betöltés / frissítés',load);
  group.onchange=()=>{data=null;status.textContent='A csoport változott. Kattints a Betöltés gombra.';render();}; filter.oninput=render;
  button(details,'E-mail-címek mentése',async()=>{
    const rows=parseEmailRows(emailText.value);const payload={action:'emailImport',rows,emailRevision:data.emailRevision};
    if(JSON.stringify(payload).length>16000)throw Error('Túl hosszú lista. Importálj kisebb adagokat.');
    if(!confirm(`${rows.length} e-mail-cím mentése/frissítése a teljes névsorban? Ellenőrizted a párosításokat?`)){status.textContent='Megszakítva.';return;}
    await passwordApi(payload);emailText.value='';await load();status.textContent='E-mail-címek mentve.';
  },()=>!!data);
  const candidates=action=>data?.students.filter(s=>s.emailStatus!=='Unknown'&&s.emailStatus!=='Sending'&&(action==='issue'?!s.hasPassword:s.email&&(action==='mailIssue'?!s.hasPassword:action==='mailManual'?s.emailStatus==='Manual':s.emailStatus==='Failed'))) || [];
  async function bulk(action){
    const list=candidates(action);if(!list.length){status.textContent='Nincs megfelelő hallgató.';return;}
    if(!confirm(`${list.length} hallgató a kiválasztott csoport teljes névsorából (${group.value}). ${['mailManual','mailRetry'].includes(action)?'Új jelszavak készülnek, a régiek érvénytelenek lesznek.':'A meglévő jelszavak változatlanok.'} Folytatod?`)){status.textContent='Megszakítva.';return;}
    let good=0,skip=0;const failures=[];
    for(const s of list){try{const r=await passwordApi({action,id:s.id});if(action==='issue'){noteIssued(r);s.hasPassword=true;s.emailStatus='Manual';s.sentTo=null;good++;}else{applyMail(s,r);if(r.status==='Sent')good++;else if(r.status==='Skipped')skip++;else failures.push(s.id+': nem igazolt');}}catch(e){s.emailStatus='Unknown';failures.push(s.id+': '+e.message);}
      status.textContent=`${good+skip+failures.length}/${list.length} · ${good} sikeres · ${skip} kihagyva · ${failures.length} hiba`+(failures.length?'\n'+failures.join('\n'):'');render();
    }
  }
  for(const [text,action] of [['Hiányzó jelszavak generálása és küldése','mailIssue'],['Kézzel kiadott jelszavak cseréje és küldése','mailManual'],['Sikertelen küldések újraindítása','mailRetry'],['Hiányzó jelszavak kiadása (kézi)','issue']])button(tools,text,()=>bulk(action),()=>!!data&&(action==='issue'||data.mailConfigured)&&candidates(action).length>0);
  button(vault,'Jelszólista másolása',async()=>{await navigator.clipboard.writeText('Neptun\tJelszó\n'+output.value);status.textContent='Lista a vágólapon.';},()=>issued.length>0);
  button(vault,'TXT letöltése',()=>{const url=URL.createObjectURL(new Blob(['Neptun\tJelszó\n'+output.value],{type:'text/plain;charset=utf-8'}));const a=document.createElement('a');a.href=url;a.download='itarch-jelszavak-bizalmas.txt';a.click();setTimeout(()=>URL.revokeObjectURL(url),1000);status.textContent='Letöltés indítva.';},()=>issued.length>0);
  button(vault,'Lista törlése',()=>{if(confirm('A jelszavak nem olvashatók vissza. Törlöd a listát?')){issued=[];showIssued();status.textContent='Lista törölve.';}},()=>issued.length>0);
  function beforeUnload(e){if(busy||issued.length){e.preventDefault();e.returnValue='';}}
  window.addEventListener('beforeunload',beforeUnload);
  render();
  return ()=>{if(busy){status.textContent='A művelet folyamatban van. Várd meg a befejezését.';return false;}if(issued.length&&!confirm('A kézi jelszólista elvész. Biztosan elhagyod a fület?'))return false;active=false;issued=[];output.value='';data=null;emailText.value='';window.removeEventListener('beforeunload',beforeUnload);return true;};
}
