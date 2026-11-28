const base='https://itarch-backend-fpdsf6brfpanf5d8.northeurope-01.azurewebsites.net/api/itarchTeacherProjects';
let credentials=null;
export function login(key,secret){credentials={key,secret};}
export function logout(){credentials=null;}
export async function api(body){if(!credentials)throw Error('Jelentkezz be.');const r=await fetch(base,{method:'POST',headers:{'Content-Type':'application/json','x-functions-key':credentials.key,'x-itarch-teacher-secret':credentials.secret},body:JSON.stringify(body),cache:'no-store'});if(!r.ok){let msg;try{msg=(await r.json()).error}catch{}throw Error(msg||`HTTP ${r.status}`);}return r.json();}

export async function gradesApi(body,key){if(!credentials)throw Error('Jelentkezz be.');const r=await fetch(base.replace(/itarchTeacherProjects$/,'itarchTeacherMidtermGrades'),{method:'POST',headers:{'Content-Type':'application/json','x-functions-key':key,'x-itarch-teacher-secret':credentials.secret},body:JSON.stringify(body),cache:'no-store'});const data=await r.json();if(!r.ok)throw Error(data.error||`HTTP ${r.status}`);return data;}

export async function attendanceApi(body,key){if(!credentials)throw Error('Jelentkezz be.');const r=await fetch(base.replace(/itarchTeacherProjects$/,'itarchTeacherAttendance'),{method:'POST',headers:{'Content-Type':'application/json','x-functions-key':key,'x-itarch-teacher-secret':credentials.secret},body:JSON.stringify(body),cache:'no-store'});const data=await r.json();if(!r.ok)throw Error(data.error||`HTTP ${r.status}`);return data;}
export async function homeworkApi(body,key){if(!credentials)throw Error('Jelentkezz be.');const r=await fetch(base.replace(/itarchTeacherProjects$/,'itarchTeacherHomework'),{method:'POST',headers:{'Content-Type':'application/json','x-functions-key':key,'x-itarch-teacher-secret':credentials.secret},body:JSON.stringify(body),cache:'no-store'});const data=await r.json();if(!r.ok)throw Error(data.error||`HTTP ${r.status}`);return data;}

export async function classworkApi(body, key) {
  if (!credentials) throw Error('Jelentkezz be.');
  const response = await fetch(base.replace(/itarchTeacherProjects$/, 'itarchTeacherClasswork'), {
    method: 'POST',
    headers: {'Content-Type': 'application/json', 'x-functions-key': key, 'x-itarch-teacher-secret': credentials.secret},
    body: JSON.stringify(body),
    cache: 'no-store'
  });
  const data = await response.json().catch(() => null);
  if (!response.ok || !data) throw Error(data?.error || `HTTP ${response.status}`);
  return data;
}

export async function semesterApi(body, key) {
  if (!credentials) throw Error('Jelentkezz be.');
  const response = await fetch(base.replace(/itarchTeacherProjects$/, 'itarchTeacherSemester'), {
    method: 'POST',
    headers: {'Content-Type': 'application/json', 'x-functions-key': key, 'x-itarch-teacher-secret': credentials.secret},
    body: JSON.stringify(body), cache: 'no-store'
  });
  const data = await response.json().catch(() => null);
  if (!response.ok || !data) throw Error(data?.error || `HTTP ${response.status}`);
  return data;
}
