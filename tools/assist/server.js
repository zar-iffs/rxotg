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
 // SEC-003 limits: a waiting ticket may be at most ASSIST_AHEAD numbers ahead of the highest number seen today in its series;
 // ASSIST_DAY_CAP is only a storage safety ceiling now that each ticket can hold one open request.
 const ASSIST_AHEAD=300,ASSIST_DAY_CAP=120;
 const assistDayStart=ms=>new Date(Math.floor((ms+8*3600000)/86400000)*86400000-8*3600000).toISOString();
 // 'ok' when the ticket is in today's live queue (called, served, or waiting within reach), 'far' when it is not, 'down' when the queue cannot be read.
 async function assistTicketLive(db,ticket,nowMs){
  let row=null;try{row=await db.prepare('SELECT status_json,received_at FROM rxotg_status WHERE id=1').first();}catch(e){if(!String(e).includes('no such table'))throw e;}
  if(!row)return 'down';
  let st;try{st=JSON.parse(row.status_json);}catch{return 'down';}
  const obs=Date.parse(st?.observedAt||st?.lastUpdated),rec=Date.parse(row.received_at);
  if(!Number.isFinite(obs)||!Number.isFinite(rec))return 'down';
  const snap={updatedAt:new Date(Math.min(obs,rec)).toISOString(),stale:false,mappingVerified:st.counterMapping==='physical',counters:Array.isArray(st.counters)?st.counters:[],calls:Array.isArray(st.calls)?st.calls:[],servedTickets:Array.isArray(st.servedTickets)?st.servedTickets:[],historyComplete:st.historyComplete!==false};
  const kind=ticketState(ticket,snap,nowMs).kind;
  if(kind==='called'||kind==='missed'||kind==='ambiguous')return 'ok';
  if(kind!=='near'&&kind!=='waiting')return 'down';
  const same=t=>t&&t.length===ticket.length&&t.slice(0,-3)===ticket.slice(0,-3);
  const seen=[...snap.counters.flatMap(c=>[c?.current,c?.lastCalled]),...snap.calls.map(c=>c?.ticket),...snap.servedTickets].map(ticketValue).filter(same).map(Number);
  const series=(config.ticketSeries||[]).find(s=>+ticket>=s.min&&+ticket<=s.max);
  const base=seen.length?Math.max(...seen):series?series.min-1:Number(ticket.slice(0,-3)+'000')-1;
  return Number(ticket)-base<=ASSIST_AHEAD?'ok':'far';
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
  const ticket=assistClean(b.ticket,6);if(ticket==='')return assistFail('Masukkan nombor tiket anda.',400,'ticket');
  if(ticket===null||!/^\d{4,6}$/.test(ticket)||(config.ticketSeries?.length>0&&!config.ticketSeries.some(s=>+ticket>=s.min&&+ticket<=s.max)))return assistFail('Semak nombor tiket anda.',400,'ticket');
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
   // SEC-003: only a ticket that belongs to today's live queue, and only one open request per ticket.
   const live=await assistTicketLive(env.DB,ticket,nowMs);
   if(live==='down')return assistFail('Sistem giliran tidak dapat disemak sekarang. Sila ke kaunter.',503);
   if(live!=='ok')return assistFail('Nombor tiket ini tiada dalam giliran hari ini. Semak nombor tiket anda.',400,'ticket');
   const open=await env.DB.prepare("SELECT COUNT(*) AS n FROM rxotg_requests WHERE ticket=?1 AND status<>'selesai' AND created_at>=?2").bind(ticket,assistDayStart(nowMs)).first();
   if(open.n>0)return assistFail('Permintaan untuk nombor tiket ini sudah dihantar. Staf akan memanggil anda; jika perlu, sila ke kaunter.',409,'ticket');
   const digest=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(new Date(nowMs).toISOString().slice(0,10)+'|'+(env.UPDATE_KEY||'')+'|'+(request.headers.get('cf-connecting-ip')||'unknown')));
   const h=[...new Uint8Array(digest)].map(x=>x.toString(16).padStart(2,'0')).join('');
   // Count first, then check: parallel requests from one caller all see each other (no check-then-insert race).
   const mine=await env.DB.prepare('INSERT INTO rxotg_request_rate (h,at) VALUES (?1,?2) RETURNING rowid AS r').bind(h,nowMs).first();
   const unrate=()=>env.DB.prepare('DELETE FROM rxotg_request_rate WHERE rowid=?1').bind(mine.r).run();
   const recent=await env.DB.prepare('SELECT COUNT(*) AS n FROM rxotg_request_rate WHERE h=?1 AND at>?2').bind(h,nowMs-600000).first();
   if(recent.n>3){await unrate();return assistFail('Terlalu banyak permintaan. Cuba lagi dalam beberapa minit atau sila ke kaunter.',429);}
   const today=await env.DB.prepare('SELECT COUNT(*) AS n FROM rxotg_requests WHERE created_at>?1').bind(new Date(nowMs-86400000).toISOString()).first();
   if(today.n>=ASSIST_DAY_CAP){await unrate();return assistFail('Had permintaan hari ini dicapai. Sila ke kaunter.',429);}
   const day=assistDay(nowMs);await env.DB.prepare('DELETE FROM rxotg_request_seq WHERE day<>?1').bind(day).run();
   const seq=await env.DB.prepare('INSERT INTO rxotg_request_seq (day,n) VALUES (?1,1) ON CONFLICT(day) DO UPDATE SET n=n+1 RETURNING n').bind(day).first();
   const ref=day+'-'+String(seq.n).padStart(2,'0');
   await env.DB.prepare('INSERT INTO rxotg_requests (id,ref,created_at,type,device_kind,ticket,name,note,status,type_label,sub_label) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,\'baru\',?9,?10)').bind(crypto.randomUUID(),ref,new Date(nowMs).toISOString(),opt.id,sub?sub.id:null,ticket||null,name||null,note||null,opt.label,sub?sub.label:null).run();
   return reply({ok:true,ref});
  }catch{return assistFail('Permintaan tidak dapat dihantar sekarang. Sila ke kaunter.',503);}
 }
 // ---- Staff PIN (optional): a 6-digit PIN, set in /editor, opens /tasks only. Stored salted + hashed (PBKDF2), never in clear. ----
 const assistHex=b=>[...new Uint8Array(b)].map(x=>x.toString(16).padStart(2,'0')).join('');
 const assistSame=(a,b)=>{if(typeof a!=='string'||typeof b!=='string'||a.length!==b.length)return false;let m=0;for(let i=0;i<a.length;i++)m|=a.charCodeAt(i)^b.charCodeAt(i);return m===0;};
 const ASSIST_PIN_MAX_FAILS=20;
 const assistPinOk=p=>typeof p==='string'&&/^\d{6}$/.test(p)&&!/^(\d)\1+$/.test(p)&&!'0123456789'.includes(p)&&!'9876543210'.includes(p);
 async function assistPinHash(pin,salt){const k=await crypto.subtle.importKey('raw',new TextEncoder().encode(pin),'PBKDF2',false,['deriveBits']);return assistHex(await crypto.subtle.deriveBits({name:'PBKDF2',hash:'SHA-256',salt:new TextEncoder().encode(salt),iterations:100000},k,256));}
 async function assistHmac(env,msg){const k=await crypto.subtle.importKey('raw',new TextEncoder().encode('rxotg-staff|'+env.UPDATE_KEY),{name:'HMAC',hash:'SHA-256'},false,['sign']);return assistHex(await crypto.subtle.sign('HMAC',k,new TextEncoder().encode(msg)));}
 async function assistPinInit(db){
  if(assistPinReady.has(db))return;
  await db.prepare('CREATE TABLE IF NOT EXISTS rxotg_staff_pin (id INTEGER PRIMARY KEY CHECK(id=1),salt TEXT NOT NULL,hash TEXT NOT NULL,version TEXT NOT NULL)').run();
  await db.prepare('CREATE TABLE IF NOT EXISTS rxotg_staff_fail (h TEXT NOT NULL,at INTEGER NOT NULL)').run();
  // digits: NULL for PINs set before 6 digits were required (no longer accepted); fails: wrong tries since the last good login.
  try{await db.prepare('SELECT digits,fails FROM rxotg_staff_pin LIMIT 1').first();}
  catch{await db.prepare('ALTER TABLE rxotg_staff_pin ADD COLUMN digits INTEGER').run();await db.prepare('ALTER TABLE rxotg_staff_pin ADD COLUMN fails INTEGER NOT NULL DEFAULT 0').run();}
  assistPinReady.add(db);
 }
 // Accepts the Editor key (as in 2.0) or a staff token from /api/staff-login. A token is valid for /api/tasks only, for 8 hours, and dies when the PIN is changed or removed.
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
   if(typeof b.pin!=='string'||!/^\d{6}$/.test(b.pin))return assistFail('PIN staf mesti 6 digit.',400,'pin');
   const nowMs=Date.now(),since=nowMs-900000;
   const digest=await crypto.subtle.digest('SHA-256',new TextEncoder().encode('staff|'+(env.UPDATE_KEY||'')+'|'+(request.headers.get('cf-connecting-ip')||'unknown')));
   const h=assistHex(digest);
   await env.DB.prepare('DELETE FROM rxotg_staff_fail WHERE at<?1').bind(since).run();
   // Every try is written before it is checked, so parallel guesses cannot slip past either limit.
   const mine=await env.DB.prepare('INSERT INTO rxotg_staff_fail (h,at) VALUES (?1,?2) RETURNING rowid AS r').bind(h,nowMs).first();
   const per=await env.DB.prepare('SELECT COUNT(*) AS n FROM rxotg_staff_fail WHERE h=?1').bind(h).first();
   if(per.n>5)return assistFail('Terlalu banyak cubaan. Cuba lagi dalam 15 minit, atau guna key Editor.',429);
   const row=await env.DB.prepare('UPDATE rxotg_staff_pin SET fails=fails+1 WHERE id=1 AND digits=6 AND fails<?1 RETURNING salt,hash,version').bind(ASSIST_PIN_MAX_FAILS).first();
   if(!row){
    const cur=await env.DB.prepare('SELECT digits,fails FROM rxotg_staff_pin WHERE id=1').first();
    if(cur&&cur.digits!==6)return assistFail('PIN staf lama tidak lagi diterima. Minta pentadbir menetapkan PIN 6 digit baharu dalam Editor. Buat sementara, guna key Editor.',403);
    if(cur)return assistFail('PIN staf dikunci selepas terlalu banyak cubaan salah. Minta pentadbir menetapkan PIN baharu dalam Editor, atau guna key Editor.',423);
    return assistFail('PIN tidak sah.',401);
   }
   if(!assistSame(await assistPinHash(b.pin,row.salt),row.hash))return assistFail('PIN tidak sah.',401);
   await env.DB.batch([env.DB.prepare('UPDATE rxotg_staff_pin SET fails=0 WHERE id=1 AND version=?1').bind(row.version),env.DB.prepare('DELETE FROM rxotg_staff_fail WHERE rowid=?1').bind(mine.r)]);
   const exp=nowMs+8*3600000,head='st1.'+exp+'.'+row.version;
   return reply({ok:true,token:head+'.'+await assistHmac(env,head),expiresAt:exp});
  }catch{return assistFail('Tidak dapat menyemak PIN sekarang. Cuba lagi atau guna key Editor.',503);}
 }
 async function assistStaffPin(request,env){
  if(!env.DB||!env.UPDATE_KEY)return assistFail('DB/UPDATE_KEY belum disediakan.',503);
  if(!await authorise(request,env.UPDATE_KEY))return assistFail('Not authorised',401); // Editor key only: a staff token cannot change the PIN
  try{
   await assistPinInit(env.DB);
   if(request.method==='GET'){const row=await env.DB.prepare('SELECT digits,fails FROM rxotg_staff_pin WHERE id=1').first();return reply({ok:true,set:!!row&&row.digits===6,legacy:!!row&&row.digits!==6,locked:!!row&&row.digits===6&&row.fails>=ASSIST_PIN_MAX_FAILS});}
   if(request.method!=='PUT')return assistFail('Method not allowed',405);
   const b=await assistBody(request,512);if(!b||!('pin' in b))return assistFail('Data tidak sah.',400);
   if(b.pin===null){await env.DB.prepare('DELETE FROM rxotg_staff_pin WHERE id=1').run();return reply({ok:true,set:false});}
   // SEC-006: log every remembered device out without changing the PIN (a new version invalidates all staff tokens)
   if(b.pin==='logout-all'){const r=await env.DB.prepare('UPDATE rxotg_staff_pin SET version=?1 WHERE id=1').bind(Date.now().toString(36)+assistHex(crypto.getRandomValues(new Uint8Array(4)))).run();return reply({ok:true,set:true,loggedOut:r.meta?.changes===1});}
   if(!assistPinOk(b.pin))return assistFail('PIN mesti 6 digit dan bukan nombor mudah (cth. 000000, 123456, 654321).',400,'pin');
   const salt=assistHex(crypto.getRandomValues(new Uint8Array(16))),version=Date.now().toString(36)+assistHex(crypto.getRandomValues(new Uint8Array(4)));
   await env.DB.prepare('INSERT OR REPLACE INTO rxotg_staff_pin (id,salt,hash,version,digits,fails) VALUES (1,?1,?2,?3,6,0)').bind(salt,await assistPinHash(b.pin,salt),version).run();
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
  if(path==='/tasks'){if(!['GET','HEAD'].includes(request.method))return assistFail('Method not allowed',405);return new Response(request.method==='HEAD'?null:ASSIST_TASKS_HTML,{headers:{'content-type':'text/html; charset=utf-8','cache-control':'no-store','x-content-type-options':'nosniff','referrer-policy':'no-referrer','x-robots-tag':'noindex','content-security-policy':"frame-ancestors 'none'",'x-frame-options':'DENY'}});}
  if(path==='/api/request'){if(request.method!=='POST')return assistFail('Method not allowed',405);try{return await assistSubmit(request,env);}catch{return assistFail('Permintaan tidak dapat dihantar sekarang. Sila ke kaunter.',503);}}
  if(path==='/api/staff-login'){if(request.method!=='POST')return assistFail('Method not allowed',405);return assistStaffLogin(request,env);}
  if(path==='/api/staff-pin')return assistStaffPin(request,env);
  return assistTasks(request,env,path);
 }
