import {classworkApi} from '../api.js';

const statuses = {
  draft: 'Előzetes',
  missing: 'Hiányzik',
  roster_review: 'Névsor egyeztetendő'
};
const number = new Intl.NumberFormat('hu-HU', {maximumFractionDigits: 2});
const score = value => value == null ? '—' : number.format(value);

let imported = null;

export function clearClassworkImport() {
  imported = null;
}

export function parseClasswork(raw) {
  const rows = JSON.parse(raw.replace(/^\uFEFF/, ''));
  if (!Array.isArray(rows) || !rows.length) {
    throw Error('Válaszd a feladatonkenti_ertekeles_01-10.json fájlt.');
  }

  const seen = new Set();
  const validScore = value => value === null ||
    (typeof value === 'number' && Number.isFinite(value) && value >= 0 && value <= 15);

  return rows.map(row => {
    if (!row || !Number.isInteger(row.week) || row.week < 1 || row.week > 10 ||
        typeof row.student_id !== 'string' || !/^[A-Z0-9]{6}$/.test(row.student_id) ||
        !Object.hasOwn(statuses, row.status) || !validScore(row.rule_points) ||
        !validScore(row.content_points) || !validScore(row.final_points) ||
        !Array.isArray(row.tasks)) {
      throw Error('A JSON egyik sora nem felel meg az összesített értékelés formátumának.');
    }

    const group = row.group?.toUpperCase();
    if (group != null && !/^G0[1-4]$/.test(group)) throw Error('Ismeretlen csoport a JSON-ban.');

    const key = `${row.week}/${row.student_id}`;
    if (seen.has(key)) throw Error(`Ismétlődő heti értékelés: ${key}`);
    seen.add(key);
    return {...row, group};
  });
}

export function classwork(host, group) {
  let active = true;
  let request = 0;
  let revision;
  let overrides = {};
  let busy = false;
  const add = (parent, tag, text) => {
    const element = document.createElement(tag);
    if (text != null) element.textContent = String(text);
    parent.append(element);
    return element;
  };

  add(host, 'h2', 'Órai feladatsorok');
  add(host, 'p', 'Bontsd ki az értékelési ZIP-et, és válaszd ki a feladatonkenti_ertekeles_01-10.json fájlt.');
  const fileLabel = add(host, 'label', 'Értékelési JSON ');
  const file = add(fileLabel, 'input');
  file.type = 'file';
  file.accept = '.json,application/json';

  const storage = add(host, 'div');
  storage.className = 'toolbar';
  const key = add(add(storage, 'label', 'Órai feladatsorok Function-kulcsa '), 'input');
  key.type = 'password';
  key.autocomplete = 'off';
  const loadButton = add(storage, 'button', 'Tárolt értékelés ellenőrzése');
  const saveButton = add(storage, 'button', 'Import mentése');
  loadButton.type = saveButton.type = 'button';

  const toolbar = add(host, 'div');
  toolbar.className = 'toolbar';
  const message = add(host, 'p');
  message.setAttribute('role', 'status');

  const week = add(add(toolbar, 'label', 'Hét '), 'select');
  for (let n = 1; n <= 10; n++) {
    add(week, 'option', `${n}. hét`).value = String(n);
  }
  const scope = add(add(toolbar, 'label', 'Nézet '), 'select');
  add(scope, 'option', group).value = 'group';
  add(scope, 'option', 'Összes csoport').value = 'all';
  add(scope, 'option', 'Névsor egyeztetendő').value = 'roster_review';

  const count = add(host, 'p');
  const output = add(host, 'div');
  output.style.overflowX = 'auto';
  const detail = add(host, 'section');

  function table(parent, headings) {
    const element = add(parent, 'table');
    const header = add(add(element, 'thead'), 'tr');
    for (const title of headings) add(header, 'th', title).scope = 'col';
    return add(element, 'tbody');
  }

  function showDetails(row) {
    detail.replaceChildren();
    add(detail, 'h3', `${row.student_id} · ${row.week}. hét`);
    if (row.submitted_at) add(detail, 'p', `Beadás ideje (UTC) · ${row.submitted_at}`);

    const body = table(detail, ['Feladat', 'Szabályalapú', 'Tartalmi', 'Indoklás']);
    for (const task of row.tasks) {
      const line = add(body, 'tr');
      add(line, 'th', `${task.task}. ${task.title}`).scope = 'row';
      const review = row.week === 1
        ? (row.semantic_review || []).filter(item => Number(item.field.slice(1, 3)) === task.task)
        : [];
      add(line, 'td', score(task.rule_points ?? task.points));
      add(line, 'td', row.week === 1 && review.length ? 'Lásd az indoklást' :
        score(task.content_points ?? task.points));

      const notes = add(line, 'td');
      if (row.week === 1) {
        for (const field of task.fields || []) {
          const changed = review.find(item => item.field === field.field);
          const label = changed
            ? `${field.field} (${changed.rule_points} → ${changed.semantic_points}): ${changed.reason}`
            : `${field.field}: ${field.reason || '—'}`;
          add(notes, 'div', label);
        }
      } else {
        if (task.rule_feedback) add(notes, 'div', task.rule_feedback);
        const unmatched = (task.criteria || []).filter(item => !item.matched);
        if (unmatched.length) add(notes, 'div', 'Fel nem ismert elemek · ' + unmatched.map(item => item.criterion).join(', '));
        if (task.missing_fields?.length) add(notes, 'div', 'Hiányzó mezők · ' + task.missing_fields.join(', '));
        if (task.environment_issue) add(notes, 'div', 'Környezeti hiba ellenőrizendő.');
      }
    }
    detail.scrollIntoView({block: 'nearest'});
  }

  function render() {
    output.replaceChildren();
    detail.replaceChildren();
    count.textContent = '';
    toolbar.hidden = !imported;
    saveButton.disabled = busy || revision === undefined || imported?.origin !== 'file';
    loadButton.disabled = busy;
    if (!imported) return;

    const selectedWeek = Number(week.value);
    const rows = imported.rows.filter(row => row.week === selectedWeek && (
      scope.value === 'all' ||
      (scope.value === 'group' && row.group === group) ||
      (scope.value === 'roster_review' && row.status === 'roster_review')
    ));

    const method = selectedWeek === 1 ? 'Szemantikai felülvizsgálat' : 'Automatikus tartalmi ellenőrzés';
    const missing = rows.filter(row => row.status === 'missing').length;
    count.textContent = `${method} · ${rows.length - missing} beadás` +
      (selectedWeek < 10 ? ` · ${missing} hiányzó beadás` : '');
    if (!rows.length) {
      add(output, 'p', 'Ebben a nézetben nincs értékelés.');
      return;
    }

    const body = table(output, ['Neptun', 'Csoport', 'Állapot', 'Verziók', 'Szabályalapú / 15', 'Tartalmi / 15', 'Eltérés', 'Végleges', '']);
    for (const row of rows) {
      const line = add(body, 'tr');
      add(line, 'th', row.student_id).scope = 'row';
      for (const value of [row.group || '—', statuses[row.status], row.versions,
        score(row.rule_points), score(row.content_points), score(row.delta)]) {
        add(line, 'td', value);
      }
      const finalCell = add(line, 'td');
      if (row.status === 'draft') {
        const suggested = Number.isFinite(row.content_points) && row.content_points >= 12 ? 1 : 0;
        const saved = overrides[row.week + '/' + row.student_id];
        const select = add(finalCell, 'select');
        select.setAttribute('aria-label', `${row.student_id} · ${row.week}. hét · Végleges`);
        add(select, 'option', `Automatikus · ${suggested}`).value = 'auto';
        add(select, 'option', '0').value = '0';
        add(select, 'option', '1').value = '1';
        select.value = saved == null ? 'auto' : String(saved);
        select.disabled = busy || revision == null || imported.origin !== 'storage';
        select.onchange = () => storageAction('setFinal', {
          week: row.week, student_id: row.student_id,
          value: select.value === 'auto' ? null : Number(select.value)
        });
      } else {
        finalCell.textContent = row.status === 'missing' ? '0' : '—';
      }
      const action = add(line, 'td');
      if (row.status !== 'missing' && row.tasks.length) {
        const button = add(action, 'button', 'Részletek');
        button.type = 'button';
        button.setAttribute('aria-label', `${row.student_id} értékelésének részletei`);
        button.onclick = () => showDetails(row);
      }
    }
  }

  async function storageAction(action, fields = {}) {
    if (busy || !active) return;
    const functionKey = key.value.trim();
    if (!functionKey) {
      message.textContent = 'Add meg a modul Function-kulcsát.';
      render();
      return;
    }
    if (action === 'import' && (revision === undefined || imported?.origin !== 'file')) return;
    busy = true;
    file.disabled = true;
    ++request;
    render();
    try {
      if (action === 'list') {
        const stored = await classworkApi({action}, functionKey);
        if (!active) return;
        revision = stored.revision;
        overrides = stored.overrides || {};
        if (stored.rows.length && imported?.origin !== 'file') {
          imported = {name: 'Tárolt előértékelés', origin: 'storage', rows: parseClasswork(JSON.stringify(stored.rows))};
        }
        message.textContent = stored.rows.length
          ? `${stored.rows.length} tárolt értékelési sor.`
          : 'Még nincs tárolt értékelés.';
      } else if (action === 'setFinal') {
        const saved = await classworkApi({action, revision, ...fields}, functionKey);
        if (!active) return;
        revision = saved.revision;
        overrides = saved.overrides;
        message.textContent = 'Végleges érték mentve.';
      } else {
        const saved = await classworkApi({action, revision, rows: imported.rows}, functionKey);
        if (!active) return;
        revision = saved.revision;
        overrides = saved.overrides || {};
        imported.origin = 'storage';
        message.textContent = `${saved.count} értékelési sor mentve.`;
      }
    } catch (error) {
      if (active) {
        revision = undefined;
        message.textContent = error.message;
      }
    } finally {
      busy = false;
      if (active) {
        file.disabled = false;
        render();
      }
    }
  }
  loadButton.onclick = () => storageAction('list');
  saveButton.onclick = () => storageAction('import');

  file.onchange = async () => {
    const selected = file.files[0];
    if (!selected) return;
    const fileRequest = ++request;
    try {
      const rows = parseClasswork(await selected.text());
      if (!active || fileRequest !== request) return;
      imported = {name: selected.name, origin: 'file', rows};
      message.textContent = `${imported.name} · ${rows.length} sor betöltve.`;
      render();
    } catch (error) {
      if (active && fileRequest === request) message.textContent = error.message;
    } finally {
      if (active && fileRequest === request) file.value = '';
    }
  };
  week.onchange = render;
  scope.onchange = render;
  if (imported) message.textContent = `${imported.name} · ${imported.rows.length} sor betöltve.`;
  render();
  return () => { active = false; };
}
