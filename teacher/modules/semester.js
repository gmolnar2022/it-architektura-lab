import {semesterApi, dashboardLinks} from '../api.js';
import {readWorkbookRows} from './midterms.js';

let key = '';
export function clearSemesterKey() { key = ''; }

const format = new Intl.NumberFormat('hu-HU', {maximumFractionDigits: 2});
const number = value => value == null ? '—' : format.format(value);
const normalize = text => text.normalize('NFKC').trim().replace(/\s+/g, ' ').toLocaleLowerCase('hu-HU');

function element(parent, tag, text) {
  const node = document.createElement(tag);
  if (text != null) node.textContent = text;
  parent.append(node);
  return node;
}

function table(parent, headings) {
  const node = element(parent, 'table');
  const header = element(element(node, 'thead'), 'tr');
  headings.forEach(text => { element(header, 'th', text).scope = 'col'; });
  return element(node, 'tbody');
}

function panel(host, title) {
  let active = true;
  let busy = false;
  element(host, 'h2', title);
  const tools = element(host, 'div');
  tools.className = 'toolbar';
  const input = element(element(tools, 'label', 'Féléves modul Function-kulcsa '), 'input');
  input.type = 'password';
  input.autocomplete = 'off';
  input.value = key;
  const message = element(host, 'p');
  message.setAttribute('role','status');
  const output = element(host, 'div');
  output.style.overflowX = 'auto';
  const button = (parent, label, perform) => {
    const node = element(parent, 'button', label);
    node.type = 'button';
    node.onclick = async () => {
      if (busy || !active) return;
      busy = true;
      message.textContent = 'Feldolgozás…';
      try {
        await perform();
      } catch (error) {
        if (active) message.textContent = error.message;
      } finally { busy = false; }
    };
    return node;
  };
  const call = body => {
    if (!input.value.trim()) throw Error('Add meg a modul Function-kulcsát.');
    key = input.value.trim();
    return semesterApi(body, key);
  };
  return {tools, message, output, button, call, active: () => active, cleanup: () => {active = false;}};
}

export function parseKahootRows(workbook) {
  const [header, ...rows] = workbook;
  const column = label => Object.keys(header || {}).find(key => normalize(header[key]) === label);
  const player = column('player');
  const points = column('total score');
  if (!player || !points) throw Error('A fejlécben Player és Total score oszlop szükséges.');
  const result = rows.filter(row => row[player]?.trim() || row[points]?.trim()).map(row => {
    const name = row[player]?.trim();
    const raw = row[points]?.trim();
    const total = Number(raw);
    if (!name || !raw || !Number.isSafeInteger(total) || total < 0) throw Error('Hiányzó játékosnév vagy érvénytelen összpontszám.');
    return {player: name, points: total};
  });
  if (!result.length) throw Error('Az Excelben nincs eredmény.');
  return result.sort((a, b) => b.points - a.points);
}

export function kahoot(host) {
  const p = panel(host, 'Kahoot');
  const file = element(element(p.tools, 'label', 'Összesített Kahoot Excel '), 'input');
  file.type = 'file';
  file.accept = '.xlsx';
  let stored;
  let preview;
  const load = async () => {
    const data = await p.call({action: 'kahootList'});
    if (!p.active()) return;
    stored = data;
    preview = null;
    p.message.textContent = data.rows.length ? `${data.rows.length} tárolt eredmény.` : 'Még nincs tárolt rangsor.';
    render();
  };
  p.button(p.tools, 'Rangsor betöltése', load);
  p.button(p.tools, 'Excel előnézet', async () => {
    const selected = file.files[0];
    if (!selected) throw Error('Válassz egy XLSX-fájlt.');
    await load();
    if (!p.active()) return;
    const results = parseKahootRows(await readWorkbookRows(selected));
    if (!p.active()) return;
    const names = new Map();
    const previous = new Map(stored.rows.filter(r => r.id).map(r => [normalize(r.player), r.id]));
    for (const student of stored.roster) {
      const name = normalize(student.name);
      names.set(name, names.has(name) ? null : student.id);
    }
    const used = new Set();
    preview = results.map((row, i) => {
      const name = normalize(row.player);
      const normalizedId = row.player.trim().toUpperCase();
      const match = stored.roster.some(student => student.id === normalizedId) ? normalizedId :
        previous.get(name) || names.get(name);
      const id = match && !used.has(match) ? match : null;
      if (id) used.add(id);
      return {...row, id, rank: i+1, bonus: Math.max(0,(20-i)/2)};
    });
    p.message.textContent = `${preview.length} sor az új rangsor előnézetében.`;
    render();
  });
  const save = p.button(p.tools, 'Rangsor cseréje', async () => {
    if (!preview) return;
    const rows = preview.map(({player, points, id}) => ({player, points, id}));
    const ids = rows.map(row => row.id).filter(Boolean);
    if (new Set(ids).size !== ids.length) throw Error('Egy Neptun-kód több játékoshoz van rendelve.');
    const result = await p.call({action: 'kahootReplace', revision: stored.revision, rows});
    if (!p.active()) return;
    stored = result;
    preview = null;
    file.value = '';
    p.message.textContent = `A teljes rangsor frissült · ${stored.rows.length} eredmény.`;
    render();
  });
  function render() {
    save.disabled = !preview;
    p.output.replaceChildren();
    if (!stored) return;
    const rows = preview || stored.rows;
    if (!rows.length) return;
    const unmatched = rows.filter(row => !row.id).length;
    const summary = element(p.output, 'p', `Egyeztetendő játékosok · ${unmatched}`);
    const body = table(p.output, ['Helyezés','Játékos','Összpont','Bónusz (%)','Hallgató']);
    const roster = [...stored.roster].sort((a,b)=>a.name.localeCompare(b.name,'hu'));
    const byId = new Map(roster.map(student => [student.id, student]));
    for (const row of rows) {
      const line = element(body,'tr');
      [row.rank,row.player,number(row.points),number(row.bonus)].forEach(value => element(line,'td',String(value)));
      const cell = element(line,'td');
      if (!preview) {
        element(cell,'span',byId.get(row.id)?.name || 'Egyeztetendő');
        continue;
      }
      const select = element(cell,'select');
      select.setAttribute('aria-label', row.player + ' hallgatói hozzárendelése');
      element(select,'option','Egyeztetendő').value = '';
      for (const student of roster) element(select,'option',`${student.name} (${student.id})`).value = student.id;
      select.value = row.id || '';
      select.onchange = () => {
        row.id = select.value || null;
        summary.textContent = `Egyeztetendő játékosok · ${preview.filter(entry=>!entry.id).length}`;
      };
    }
  }
  render();
  return p.cleanup;
}

// Layout only: synchronized horizontal scrollbars above and below the table.
function wireWideScroll(top, view) {
  const spacer = top.firstElementChild;
  const sync = () => {
    const width = view.scrollWidth;
    top.hidden = width <= view.clientWidth + 1;
    spacer.style.width = width + 'px';
    if (top.scrollLeft !== view.scrollLeft) top.scrollLeft = view.scrollLeft;
  };
  top.addEventListener('scroll', () => { if (view.scrollLeft !== top.scrollLeft) view.scrollLeft = top.scrollLeft; });
  view.addEventListener('scroll', () => { if (top.scrollLeft !== view.scrollLeft) top.scrollLeft = view.scrollLeft; });
  const observer = new ResizeObserver(sync);
  observer.observe(view);
  const watchTable = () => { observer.disconnect(); observer.observe(view); if (view.firstElementChild) observer.observe(view.firstElementChild); sync(); };
  const mutation = new MutationObserver(watchTable);
  mutation.observe(view, {childList:true});
  watchTable();
  return () => { observer.disconnect(); mutation.disconnect(); };
}

const componentNames = ['ZH1 / 15','ZH2 / 15','HF / 10','Projekt / 20','Félévzáró ZH / 40'];

function semesterView(host, group, editFinal) {
  const p = panel(host, editFinal ? 'Félévzáró ZH – korábbi összesített felülbírálás' : 'Féléves eredmények');
  if(editFinal){const a=element(p.tools,'a','Vizsgavezérlő – egyéni és csoportos véglegesítés');a.href=dashboardLinks.exam;a.target='_blank';a.rel='noopener';}else element(host,'p','Üres módosítás = eredeti pont. Mentés után a többi, még nem mentett szerkesztés elvész.');
  if(!editFinal){const a=element(p.tools,'a','Hallgatói dashboardok – lapozható előnézet');a.href=dashboardLinks.teacher+'?view=student-preview';a.target='_blank';a.rel='noopener';}
  let stopWideScroll = () => {};
  if (!editFinal) {
    const styles = element(host, 'style');
    styles.textContent = `
      #itarch-teacher:has(.itarch-semester-wide){max-width:none;width:100%;min-width:0}
      #quarto-document-content:has(.itarch-semester-wide){max-width:none;min-width:0;width:100%}
      #itarch-teacher:has(.itarch-semester-wide) #module{min-width:0;max-width:100%}
      #itarch-teacher .itarch-semester-wide{width:100%;max-width:100%;min-width:0;overflow-x:auto;overflow-y:hidden;overscroll-behavior-x:contain}
      #itarch-teacher .itarch-semester-top{width:100%;max-width:100%;min-width:0;height:20px;overflow-x:scroll;overflow-y:hidden;margin:5px 0;overscroll-behavior-x:contain}
      #itarch-teacher .itarch-semester-top>div{height:1px}
      #itarch-teacher .itarch-semester-top[hidden]{display:none!important}
      #itarch-teacher .itarch-semester-top:focus-visible,#itarch-teacher .itarch-semester-wide:focus-visible{outline:2px solid #175f88;outline-offset:-2px}
      #itarch-teacher .itarch-semester-wide table{table-layout:auto;width:max-content;min-width:max(100%,1950px)}
      #itarch-teacher .itarch-semester-wide th,#itarch-teacher .itarch-semester-wide td{white-space:nowrap;overflow-wrap:normal;word-break:normal}
      #itarch-teacher .itarch-semester-wide th:first-child{min-width:190px}
      #itarch-teacher .itarch-semester-wide td:last-child{min-width:170px}
    `;
    p.output.classList.add('itarch-semester-wide');
    p.output.tabIndex = 0;
    p.output.setAttribute('role','region');
    p.output.setAttribute('aria-label','Féléves összesítés – vízszintesen görgethető');
    const top = document.createElement('div');
    top.className = 'itarch-semester-top'; top.hidden = true; top.tabIndex = 0;
    top.setAttribute('role','region'); top.setAttribute('aria-label','Féléves összesítés felső vízszintes görgetősávja');
    top.append(document.createElement('div'));
    p.output.before(top);
    stopWideScroll = wireWideScroll(top, p.output);
  }
  const scope = element(element(p.tools,'label','Csoport '),'select');
  element(scope,'option',group).value = group;
  element(scope,'option','Összes').value = 'ALL';
  let state;
  const load = async () => {
    const group = scope.value;
    const result = await p.call({action:editFinal ? 'finalList' : 'semesterList',group});
    if (!p.active() || scope.value !== group) return;
    state = result;
    p.message.textContent = editFinal ? `${result.students.length} hallgató.` :
      `${result.students.length} hallgató · ${result.unmatchedKahoot} névsorhoz nem rendelt Kahoot-eredmény.`;
    render();
  };
  p.button(p.tools,'Betöltés',load);
  scope.onchange = () => {state = null; p.message.textContent = ''; render();};
  function render() {
    const left = p.output.scrollLeft;
    p.output.replaceChildren();
    if (!state) return;
    const headings = editFinal ? ['Hallgató','Neptun','Félévzáró ZH (%)',''] :
      ['Név','Neptun','Csoport','Hiányzások száma','ZH1 /15','ZH2 /15','HF /10','PROJEKT /20','PROJEKT mód. /20','FÉLÉVZÁRÓ1 /20','FÉLÉVZÁRÓ1 mód. /20','FÉLÉVZÁRÓ2 /20','FÉLÉVZÁRÓ2 mód. /20','BÓNUSZ','ÖSSZESEN','ÉRTÉKELÉS','STÁTUSZ'];
    const body = table(p.output, headings);
    const students = [...state.students].sort((a,b)=>a.name.localeCompare(b.name,'hu'));
    for (const student of students) {
      const row = element(body,'tr');
      element(row,'th',student.name).scope = 'row';
      element(row,'td',student.id);
      if (!editFinal) {
        const r=student.review;if(!r){element(row,'td','Backend frissítése szükséges.');continue;}
        element(row,'td',student.group);const abs=element(row,'td',number(r.absences));abs.style.background=({red:'#fee2e2',yellow:'#fef3c7',green:'#dcfce7'})[r.attendanceColor]||'';abs.title=r.attendanceComplete?'':'Hiányos jelenléti adatok';[number(r.zh1),number(r.zh2),number(r.homework)].forEach(v=>element(row,'td',v));
        const inputs={};for(const k of ['project','free','assisted']){element(row,'td',number(r.original[k]));const input=element(element(row,'td'),'input');input.type='number';input.min=0;input.max=20;input.step=.01;input.style.width='82px';input.value=r.overrides[k]??'';input.placeholder=number(r.original[k]);input.title='Üres = eredeti pontszám';inputs[k]=input;}
        element(row,'td',number(student.bonus));element(row,'td',number(r.total));element(row,'td',r.evaluation);
        const cell=element(row,'td');element(cell,'span',r.status+(r.decision==='accept'?' · Elfogadta':r.decision==='notice'?' · Észrevétel':''));if(r.legacyConflict||r.mismatch)element(cell,'div','Vizsgarészek egyeztetendők');
        const save=p.button(cell,'Mentés',async()=>{const values={};for(const [k,x] of Object.entries(inputs)){if(!x.checkValidity())throw Error('0–20 pont szükséges.');values[k]=x.value===''?null:x.valueAsNumber;}await p.call({action:'reviewSave',id:student.id,values,revision:state.reviewRevision});await load();});save.disabled=true;Object.values(inputs).forEach(x=>x.oninput=()=>{save.disabled=false;});
        continue;
      }
      const existing = student.finalPercent;
      const input = element(element(row,'td'),'input');
      input.type = 'number'; input.min = '0'; input.max = '100'; input.step = 'any';
      input.value = existing ?? '';
      input.placeholder = 'Még nincs eredmény';
      input.setAttribute('aria-label',student.name+' félévzáró ZH százaléka');
      const save = p.button(element(row,'td'),'Mentés',async () => {
        const percent = input.value === '' ? null : input.valueAsNumber;
        if (percent !== null && (!Number.isFinite(percent) || !input.checkValidity())) throw Error('Adj meg 0–100 közötti százalékot.');
        await p.call({action:'finalSave', id:student.id, percent, revision:state.finalRevision});
        await load();
      });
      save.disabled = true;
      input.oninput = () => {save.disabled = false;};
    }
    p.output.scrollLeft = left;
  }
  return () => { stopWideScroll(); p.cleanup(); };
}

export const semester = (host, group) => semesterView(host, group, false);
export const finalExam = (host, group) => semesterView(host, group, true);
