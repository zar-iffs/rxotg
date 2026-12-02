 // ---- Soft ticket-length hint (RxOTG 2.0). The Worker remembers which ticket numbers the QMS has called (30 days); if a patient types a number of a different LENGTH from every learned number the page may warn once, never block. Calling logic is untouched. ----
 const HINT_MIN_TOTAL=30,HINT_MIN_MAIN=10,HINT_KEEP_MS=30*86400000,HINT_REFRESH_MS=12*3600000;
 const hintStates=new WeakMap();
 const hintState=db=>{let s=hintStates.get(db);if(!s){s={seen:new Map(),ready:false,purgeAt:0,groups:null,groupsAt:0};hintStates.set(db,s);}return s;};
 async function hintInit(db){const st=hintState(db);if(st.ready)return;await db.prepare('CREATE TABLE IF NOT EXISTS rxotg_ticket_called (ticket TEXT PRIMARY KEY, seen_at INTEGER NOT NULL)').run();st.ready=true;}
 async function hintLearn(env,text){
  try{
   if(!env.DB)return;
   const b=JSON.parse(text),s=b&&typeof b==='object'?(b.status&&b.status.status!==undefined?b.status.status:b.status):null;
   if(!s||typeof s!=='object')return;
   const found=new Set(),add=v=>{const t=ticketValue(v);if(t)found.add(t);};
   if(Array.isArray(s.counters))for(const c of s.counters.slice(0,128)){add(c&&c.current);add(c&&c.lastCalled);}
   if(Array.isArray(s.calls))for(const c of s.calls.slice(0,30))add(c&&c.ticket);
   const st=hintState(env.DB),now=Date.now(),fresh=[...found].filter(t=>!(now-(st.seen.get(t)||0)<HINT_REFRESH_MS));
   if(!fresh.length)return;
   await hintInit(env.DB);
   for(const t of fresh){await env.DB.prepare('INSERT INTO rxotg_ticket_called (ticket,seen_at) VALUES (?1,?2) ON CONFLICT(ticket) DO UPDATE SET seen_at=?2').bind(t,now).run();st.seen.set(t,now);}
   if(st.seen.size>5000)st.seen.clear();
   if(now-st.purgeAt>6*3600000){st.purgeAt=now;await env.DB.prepare('DELETE FROM rxotg_ticket_called WHERE seen_at<?1').bind(now-HINT_KEEP_MS).run();}
   st.groups=null;
  }catch{}
 }
 async function hintUploadPass(request,env,ctx){
  let copy=null;try{copy=request.clone();}catch{}
  const res=await base.fetch(request,env,ctx);
  if(copy&&res.status===200){
   const p=(async()=>{try{const text=await copy.text();if(text.length<=131072)await hintLearn(env,text);}catch{}})();
   if(ctx&&typeof ctx.waitUntil==='function')ctx.waitUntil(p);else await p;
  }
  return res;
 }
 // groups: [{len,n}] = distinct called numbers per length. Returns {hint:'none'|'length',lengths:[...]}. Series (e.g. 3001 vs 1001) never matters.
 function ticketHint(ticket,groups){
  const none={hint:'none',lengths:[]};
  if(typeof ticket!=='string'||!/^\d{4,6}$/.test(ticket)||!Array.isArray(groups))return none;
  const total=groups.reduce((a,g)=>a+g.n,0);
  if(total<HINT_MIN_TOTAL||!groups.some(g=>g.n>=HINT_MIN_MAIN))return none;
  if(groups.some(g=>g.len===ticket.length))return none;
  return {hint:'length',lengths:groups.filter(g=>g.n>=1).map(g=>g.len).sort((a,b)=>a-b)};
 }
 async function hintRoute(request,env){
  if(request.method!=='GET')return reply({ok:false,error:'Method not allowed'},405);
  const ticket=new URL(request.url).searchParams.get('ticket')||'';
  try{
   if(!env.DB||!/^\d{4,6}$/.test(ticket))return reply({ok:true,hint:'none',lengths:[]});
   const now=Date.now();
   const st=hintState(env.DB);
   if(!st.groups||now-st.groupsAt>60000){
    await hintInit(env.DB);
    const r=await env.DB.prepare('SELECT length(ticket) AS len, COUNT(*) AS n FROM rxotg_ticket_called WHERE seen_at>=?1 GROUP BY 1').bind(now-HINT_KEEP_MS).all();
    st.groups=(r.results||[]).map(g=>({len:Number(g.len),n:Number(g.n)}));st.groupsAt=now;
   }
   return reply({ok:true,...ticketHint(ticket,st.groups)});
  }catch{return reply({ok:true,hint:'none',lengths:[]});}
 }
