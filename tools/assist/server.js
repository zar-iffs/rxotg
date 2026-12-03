 // ---- Patient assistance requests (RxOTG 2.0). Stored in D1, shown only on the key-protected /tasks page. ----
 const ASSIST_LEGACY_SUBS=[{id:'pen_insulin',label:'Pen insulin'},{id:'inhaler',label:'Inhaler (pam)'},{id:'other',label:'Lain-lain'}];
 const ASSIST_OLD_VAS='Perkhidmatan Nilai Tambah Farmasi (ambil ubat tanpa menunggu)';
function assistDefaultOptions(){return [
  {id:'vas',label:'MyUbat (ambil ubat tanpa menunggu)',enabled:true,subs:[{id:'pos',label:'Ubat Melalui Pos'},{id:'pandu_lalu',label:'Farmasi Pandu Lalu'},{id:'lokar',label:'Lokar Ubat'}]},
  {id:'med_enquiry',label:'Pertanyaan ubat',enabled:true,subs:[]},
  {id:'med_check',label:'Semakan ubat',enabled:true,subs:[]},
  {id:'device_check',label:'Semakan peranti ubat',enabled:true,subs:ASSIST_LEGACY_SUBS.map(x=>({...x}))},
  {id:'med_counsel',label:'Kaunseling ubat',enabled:true,subs:[]},
  {id:'device_counsel',label:'Kaunseling peranti ubat',enabled:true,subs:ASSIST_LEGACY_SUBS.map(x=>({...x}))},
  {id:'enquiry',label:'Pertanyaan am dan lain-lain',enabled:true,subs:[]}];}
 // Facility-specific options (edited in /editor). Throws one clear Malay message when the list is not valid.
 function assistOptionsParse(v){
  const bad=()=>{throw Error('Semak pilihan bantuan farmasi: setiap pilihan perlu nama (maksimum 80 aksara), sekurang-kurangnya satu pilihan aktif, maksimum 12 pilihan dan 12 sub-pilihan.');};
  if(v===undefined)return assistDefaultOptions();
  if(!Array.isArray(v)||v.length<1||v.length>12)bad();
  const label=s=>{if(typeof s!=='string')bad();const t=s.replace(/\s+/g,' ').trim();if(!t||t.length>80||/[\u0000-\u001f\u007f<>]/.test(t))bad();return t===ASSIST_OLD_VAS?'MyUbat (ambil ubat tanpa menunggu)':t;};
  const ids=new Set();const id=(s,set)=>{if(typeof s!=='string'||!/^[a-z0-9_]{1,40}$/.test(s)||set.has(s))bad();set.add(s);return s;};
  const out=v.map(o=>{
   if(!o||typeof o!=='object'||typeof o.enabled!=='boolean')bad();
   const subs=o.subs===undefined?[]:o.subs;if(!Array.isArray(subs)||subs.length>12)bad();const sids=new Set();
   return {id:id(o.id,ids),label:label(o.label),enabled:o.enabled,subs:subs.map(x=>{if(!x||typeof x!=='object')bad();return {id:id(x.id,sids),label:label(x.label)};})};
  });
  if(!out.some(o=>o.enabled))bad();
  return out;
 }
 const ASSIST_STATUSES=['baru','diurus','selesai'];
 const ASSIST_TASKS_HTML=__TASKS_HTML__;
 const assistCols=new WeakSet(),assistPinReady=new WeakSet();
 // Reference code = Malaysian date (UTC+8) as YYMMDD, a dash and the day's running number: 261201-01, 261201-02, ...
 const assistDay=ms=>new Date(ms+8*3600000).toISOString().slice(2,10).replace(/-/g,'');
 const assistFail=(error,status,field)=>reply(field?{ok:false,error,field}:{ok:false,error},status);
 const assistClean=(v,max)=>{if(v===undefined||v===null||v==='')return '';if(typeof v!=='string')return null;const t=v.replace(/[\u0000-\u001f\u007f]+/g,' ').replace(/\s+/g,' ').trim();return t.length>max?null:t;};
 async function assistInit(db){
  await db.prepare("CREATE TABLE IF NOT EXISTS rxotg_requests (id TEXT PRIMARY KEY,ref TEXT NOT NULL,created_at TEXT NOT NULL,type TEXT NOT NULL,device_kind TEXT,ticket TEXT,name TEXT,phone TEXT,note TEXT,status TEXT NOT NULL DEFAULT 'baru',handled_by TEXT,handled_at TEXT)").run();
  await db.prepare('CREATE TABLE IF NOT EXISTS rxotg_request_rate (h TEXT NOT NULL,at INTEGER NOT NULL)').run();
  await db.prepare('CREATE TABLE IF NOT EXISTS rxotg_request_seq (day TEXT PRIMARY KEY,n INTEGER NOT NULL)').run();
  if(!assistCols.has(db)){ // 2.0 tables made before options were editable lack the label columns
   try{await db.prepare('SELECT type_label,sub_label FROM rxotg_requests LIMIT 1').first();}
   catch{await db.prepare('ALTER TABLE rxotg_requests ADD COLUMN type_label TEXT').run();await db.prepare('ALTER TABLE rxotg_requests ADD COLUMN sub_label TEXT').run();}
   try{await db.prepare('SELECT remark FROM rxotg_requests LIMIT 1').first();}
   catch{await db.prepare('ALTER TABLE rxotg_requests ADD COLUMN remark TEXT').run();}
   await db.prepare('UPDATE rxotg_requests SET phone=NULL WHERE phone IS NOT NULL').run(); // 2.0 builds that collected phone numbers: erase any still held
   assistCols.add(db);
  }
 }
 async function assistPurge(db){
  const now=Date.now();
  await db.prepare("DELETE FROM rxotg_requests WHERE (status='selesai' AND handled_at<?1) OR created_at<?2").bind(new Date(now-86400000).toISOString(),new Date(now-7*86400000).toISOString()).run();
  await db.prepare('DELETE FROM rxotg_request_rate WHERE at<?1').bind(now-86400000).run();
 }
 async function assistSubmit(request,env){
  if(!env.DB)return assistFail('Perkhidmatan belum tersedia. Sila ke kaunter.',503);
  if(Number(request.headers.get('content-length'))>8192)return assistFail('Data terlalu besar.',413);
  const bytes=await readLimited(request,8192);if(!bytes)return assistFail('Data terlalu besar.',413);
  let b;try{b=JSON.parse(new TextDecoder().decode(bytes));}catch{return assistFail('Data tidak sah.',400);}
  if(!b||typeof b!=='object'||Array.isArray(b))return assistFail('Data tidak sah.',400);
  if(typeof b.website==='string'&&b.website.length)return reply({ok:true,ref:assistDay(Date.now())+'-01'}); // honeypot: bots see success, nothing is stored
  if(b.consent!==true)return assistFail('Sila tanda persetujuan untuk meneruskan.',400,'consent');
  if(typeof b.type!=='string'||b.type.length>40)return assistFail('Pilih jenis bantuan.',400,'type');
  const subIn=b.sub===undefined?b.deviceKind:b.sub; // deviceKind is the 2.0 name for the same field
  const ticket=assistClean(b.ticket,6);if(ticket===null||(ticket&&(!/^\d{4,6}$/.test(ticket)||(config.ticketSeries?.length>0&&!config.ticketSeries.some(s=>+ticket>=s.min&&+ticket<=s.max)))))return assistFail('Semak nombor tiket anda.',400,'ticket');
  const name=assistClean(b.name,40);if(name===null)return assistFail('Nama terlalu panjang (maksimum 40 aksara).',400,'name');
  // PDPA: no phone number is collected. A phone value from an old cached page is ignored and never stored.
  const note=assistClean(b.note,200);if(note===null)return assistFail('Nota terlalu panjang (maksimum 200 aksara).',400,'note');
  try{
   await assistInit(env.DB);
   const doc=await read(env.DB);let raw=null;try{raw=doc?JSON.parse(doc.content_json):null;}catch{}
   if(raw?.assistance?.enabled===false)return assistFail('Perkhidmatan ini tidak dibuka. Sila ke kaunter.',403);
   let opts;try{opts=raw?validate(raw).assistance.options:assistDefaultOptions();}catch{opts=assistDefaultOptions();}
   const opt=opts.find(o=>o.enabled&&o.id===b.type);
   if(!opt)return assistFail('Pilih jenis bantuan.',400,'type');
   let sub=null;
   if(opt.subs.length){sub=typeof subIn==='string'?opt.subs.find(x=>x.id===subIn):null;if(!sub)return assistFail('Pilih salah satu pilihan yang disenaraikan.',400,'sub');}
   await assistPurge(env.DB);
   const nowMs=Date.now();
   const digest=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(new Date(nowMs).toISOString().slice(0,10)+'|'+(env.UPDATE_KEY||'')+'|'+(request.headers.get('cf-connecting-ip')||'unknown')));
   const h=[...new Uint8Array(digest)].map(x=>x.toString(16).padStart(2,'0')).join('');
   const recent=await env.DB.prepare('SELECT COUNT(*) AS n FROM rxotg_request_rate WHERE h=?1 AND at>?2').bind(h,nowMs-600000).first();
   if(recent.n>=3)return assistFail('Terlalu banyak permintaan. Cuba lagi dalam beberapa minit atau sila ke kaunter.',429);
   const today=await env.DB.prepare('SELECT COUNT(*) AS n FROM rxotg_requests WHERE created_at>?1').bind(new Date(nowMs-86400000).toISOString()).first();
   if(today.n>=40)return assistFail('Had permintaan hari ini dicapai. Sila ke kaunter.',429);
   await env.DB.prepare('INSERT INTO rxotg_request_rate (h,at) VALUES (?1,?2)').bind(h,nowMs).run();
   const day=assistDay(nowMs);await env.DB.prepare('DELETE FROM rxotg_request_seq WHERE day<>?1').bind(day).run();
   const seq=await env.DB.prepare('INSERT INTO rxotg_request_seq (day,n) VALUES (?1,1) ON CONFLICT(day) DO UPDATE SET n=n+1 RETURNING n').bind(day).first();
   const ref=day+'-'+String(seq.n).padStart(2,'0');
   await env.DB.prepare('INSERT INTO rxotg_requests (id,ref,created_at,type,device_kind,ticket,name,note,status,type_label,sub_label) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,\'baru\',?9,?10)').bind(crypto.randomUUID(),ref,new Date(nowMs).toISOString(),opt.id,sub?sub.id:null,ticket||null,name||null,note||null,opt.label,sub?sub.label:null).run();
   return reply({ok:true,ref});
  }catch{return assistFail('Permintaan tidak dapat dihantar sekarang. Sila ke kaunter.',503);}
 }
 // ---- Staff PIN (optional): a 4-6 digit PIN, set in /editor, opens /tasks only. Stored salted + hashed (PBKDF2), never in clear. ----
 const assistHex=b=>[...new Uint8Array(b)].map(x=>x.toString(16).padStart(2,'0')).join('');
 const assistSame=(a,b)=>{if(typeof a!=='string'||typeof b!=='string'||a.length!==b.length)return false;let m=0;for(let i=0;i<a.length;i++)m|=a.charCodeAt(i)^b.charCodeAt(i);return m===0;};
 const assistPinOk=p=>typeof p==='string'&&/^\d{4,6}$/.test(p)&&!/^(\d)\1+$/.test(p)&&!'0123456789'.includes(p)&&!'9876543210'.includes(p);
 async function assistPinHash(pin,salt){const k=await crypto.subtle.importKey('raw',new TextEncoder().encode(pin),'PBKDF2',false,['deriveBits']);return assistHex(await crypto.subtle.deriveBits({name:'PBKDF2',hash:'SHA-256',salt:new TextEncoder().encode(salt),iterations:100000},k,256));}
 async function assistHmac(env,msg){const k=await crypto.subtle.importKey('raw',new TextEncoder().encode('rxotg-staff|'+env.UPDATE_KEY),{name:'HMAC',hash:'SHA-256'},false,['sign']);return assistHex(await crypto.subtle.sign('HMAC',k,new TextEncoder().encode(msg)));}
 async function assistPinInit(db){
  if(assistPinReady.has(db))return;
  await db.prepare('CREATE TABLE IF NOT EXISTS rxotg_staff_pin (id INTEGER PRIMARY KEY CHECK(id=1),salt TEXT NOT NULL,hash TEXT NOT NULL,version TEXT NOT NULL)').run();
  await db.prepare('CREATE TABLE IF NOT EXISTS rxotg_staff_fail (h TEXT NOT NULL,at INTEGER NOT NULL)').run();
  assistPinReady.add(db);
 }
 // Accepts the Editor key (as in 2.0) or a staff token from /api/staff-login. A token is valid for /api/tasks only, for 12 hours, and dies when the PIN is changed or removed.
 async function assistStaffAuth(request,env){
  const auth=request.headers.get('authorization')||'';
  if(auth.startsWith('Bearer st1.')){
   const t=auth.slice(7);const p=t.split('.');if(t.length>200||p.length!==4||!(+p[1]>Date.now()))return false;
   if(!assistSame(p[3],await assistHmac(env,p[0]+'.'+p[1]+'.'+p[2])))return false;
   try{await assistPinInit(env.DB);const row=await env.DB.prepare('SELECT version FROM rxotg_staff_pin WHERE id=1').first();return !!row&&assistSame(row.version,p[2]);}catch{return false;}
  }
  return authorise(request,env.UPDATE_KEY);
 }
 async function assistBody(request,max){const bytes=await readLimited(request,max);if(!bytes)return undefined;try{const b=JSON.parse(new TextDecoder().decode(bytes));return b&&typeof b==='object'&&!Array.isArray(b)?b:null;}catch{return null;}}
 async function assistStaffLogin(request,env){
  if(!env.DB||!env.UPDATE_KEY)return assistFail('DB/UPDATE_KEY belum disediakan.',503);
  const b=await assistBody(request,512);if(!b)return assistFail('Data tidak sah.',400);
  try{
   await assistPinInit(env.DB);
   const nowMs=Date.now(),since=nowMs-900000;
   const digest=await crypto.subtle.digest('SHA-256',new TextEncoder().encode('staff|'+(env.UPDATE_KEY||'')+'|'+(request.headers.get('cf-connecting-ip')||'unknown')));
   const h=assistHex(digest);
   await env.DB.prepare('DELETE FROM rxotg_staff_fail WHERE at<?1').bind(since).run();
   const per=await env.DB.prepare('SELECT COUNT(*) AS n FROM rxotg_staff_fail WHERE h=?1').bind(h).first();
   const all=await env.DB.prepare('SELECT COUNT(*) AS n FROM rxotg_staff_fail').first();
   if(per.n>=5||all.n>=30)return assistFail('Terlalu banyak cubaan. Cuba lagi dalam 15 minit, atau guna key Editor.',429);
   const row=await env.DB.prepare('SELECT salt,hash,version FROM rxotg_staff_pin WHERE id=1').first();
   const ok=!!row&&typeof b.pin==='string'&&/^\d{4,6}$/.test(b.pin)&&assistSame(await assistPinHash(b.pin,row.salt),row.hash);
   if(!ok){await env.DB.prepare('INSERT INTO rxotg_staff_fail (h,at) VALUES (?1,?2)').bind(h,nowMs).run();return assistFail('PIN tidak sah.',401);}
   const exp=nowMs+12*3600000,head='st1.'+exp+'.'+row.version;
   return reply({ok:true,token:head+'.'+await assistHmac(env,head),expiresAt:exp});
  }catch{return assistFail('Tidak dapat menyemak PIN sekarang. Cuba lagi atau guna key Editor.',503);}
 }
 async function assistStaffPin(request,env){
  if(!env.DB||!env.UPDATE_KEY)return assistFail('DB/UPDATE_KEY belum disediakan.',503);
  if(!await authorise(request,env.UPDATE_KEY))return assistFail('Not authorised',401); // Editor key only: a staff token cannot change the PIN
  try{
   await assistPinInit(env.DB);
   if(request.method==='GET'){const row=await env.DB.prepare('SELECT version FROM rxotg_staff_pin WHERE id=1').first();return reply({ok:true,set:!!row});}
   if(request.method!=='PUT')return assistFail('Method not allowed',405);
   const b=await assistBody(request,512);if(!b||!('pin' in b))return assistFail('Data tidak sah.',400);
   if(b.pin===null){await env.DB.prepare('DELETE FROM rxotg_staff_pin WHERE id=1').run();return reply({ok:true,set:false});}
   if(!assistPinOk(b.pin))return assistFail('PIN mesti 4 hingga 6 digit dan bukan nombor mudah (cth. 0000, 1234, 123456).',400,'pin');
   const salt=assistHex(crypto.getRandomValues(new Uint8Array(16))),version=Date.now().toString(36)+assistHex(crypto.getRandomValues(new Uint8Array(4)));
   await env.DB.prepare('INSERT OR REPLACE INTO rxotg_staff_pin (id,salt,hash,version) VALUES (1,?1,?2,?3)').bind(salt,await assistPinHash(b.pin,salt),version).run();
   return reply({ok:true,set:true});
  }catch{return assistFail('Tidak dapat menyimpan PIN sekarang. Cuba semula.',503);}
 }
 async function assistTasks(request,env,path){
  if(!env.DB||!env.UPDATE_KEY)return assistFail('DB/UPDATE_KEY belum disediakan.',503);
  if(!await assistStaffAuth(request,env))return assistFail('Not authorised',401);
  try{
   await assistInit(env.DB);
   if(path==='/api/tasks'){
    if(request.method!=='GET')return assistFail('Method not allowed',405);
    if(Math.random()<0.1)await assistPurge(env.DB);
    const rows=await env.DB.prepare("SELECT id,ref,created_at,type,device_kind,type_label,sub_label,ticket,name,note,status,handled_by,handled_at,remark FROM rxotg_requests ORDER BY CASE status WHEN 'baru' THEN 0 WHEN 'diurus' THEN 1 ELSE 2 END, created_at ASC LIMIT 200").all();
    return reply({ok:true,requests:(rows.results||[]).map(r=>r.type_label===ASSIST_OLD_VAS?{...r,type_label:'MyUbat (ambil ubat tanpa menunggu)'}:r),serverTimeMs:Date.now()});
   }
   if(request.method!=='POST')return assistFail('Method not allowed',405);
   const bytes=await readLimited(request,2048);if(!bytes)return assistFail('Data terlalu besar.',413);
   let b;try{b=JSON.parse(new TextDecoder().decode(bytes));}catch{return assistFail('Data tidak sah.',400);}
   const by=assistClean(b?.handledBy,30),remark=assistClean(b?.remark,200);
   if(!b||typeof b.id!=='string'||b.id.length>64||!ASSIST_STATUSES.includes(b.status)||by===null)return assistFail('Data tidak sah.',400);
   if(remark===null)return assistFail('Catatan terlalu panjang (maksimum 200 aksara).',400,'remark');
   const now=new Date().toISOString();
   const r=await env.DB.prepare('UPDATE rxotg_requests SET status=?1,handled_by=CASE WHEN ?2<>\'\' THEN ?2 ELSE handled_by END,handled_at=CASE WHEN ?1=\'baru\' THEN NULL ELSE ?3 END,remark=CASE WHEN ?5<>\'\' THEN ?5 ELSE remark END WHERE id=?4').bind(b.status,by,now,b.id,remark).run();
   if(r.meta?.changes!==1)return assistFail('Permintaan tidak ditemui (mungkin sudah dipadam).',404);
   return reply({ok:true});
  }catch{return assistFail('Tidak dapat mengakses permintaan. Cuba semula.',503);}
 }
 async function assistRoute(request,env,path){
  if(path==='/tasks'){if(!['GET','HEAD'].includes(request.method))return assistFail('Method not allowed',405);return new Response(request.method==='HEAD'?null:ASSIST_TASKS_HTML,{headers:{'content-type':'text/html; charset=utf-8','cache-control':'no-store','x-content-type-options':'nosniff','referrer-policy':'no-referrer','x-robots-tag':'noindex'}});}
  if(path==='/api/request'){if(request.method!=='POST')return assistFail('Method not allowed',405);try{return await assistSubmit(request,env);}catch{return assistFail('Permintaan tidak dapat dihantar sekarang. Sila ke kaunter.',503);}}
  if(path==='/api/staff-login'){if(request.method!=='POST')return assistFail('Method not allowed',405);return assistStaffLogin(request,env);}
  if(path==='/api/staff-pin')return assistStaffPin(request,env);
  return assistTasks(request,env,path);
 }
