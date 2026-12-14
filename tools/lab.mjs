// Simulation lab: dummy QMS400i (port 80), fake Edge DevTools (9222), and the generated Worker over HTTP (8787).
// Control endpoint on 8799. This is a simulation, not the vendor QMS or Cloudflare.
import http from 'node:http';
import { pathToFileURL } from 'node:url';
import { createRequire } from 'node:module';
import { D1 } from './d1.mjs';
const require = createRequire(import.meta.url);
const { WebSocketServer } = require('ws');

const [workerFile, updateKey] = process.argv.slice(2);
let clockOffsetMs = 0;
const realNow = Date.now.bind(Date);
Date.now = () => realNow() + clockOffsetMs; // shifts only the Worker's clock (this process)

// ---------- dummy QMS ----------
const myt = t => { const d = new Date(t + 8 * 3600e3); return d.toISOString().slice(0, 19); };
const qms = {
  sessionValid: true,
  counters: [{ no: '1', open: true, ticket: '' }, { no: '2', open: true, ticket: '' }, { no: '3', open: false, ticket: '' }],
  served: [], // {ticket, counter, time}
  requests: 0,
};
function call(counterNo, ticket) {
  const c = qms.counters.find(x => x.no === String(counterNo));
  c.ticket = String(ticket); c.open = true;
  qms.served.push({ ticket: String(ticket), counter: String(counterNo), time: myt(realNow()) });
}
const qmsServer = http.createServer((req, res) => {
  qms.requests++;
  const u = new URL(req.url, 'http://127.0.0.1');
  const authed = qms.sessionValid && /JSESSIONID=lab-session/.test(req.headers.cookie || '');
  if (!authed) { res.writeHead(200, { 'content-type': 'text/html' }); return res.end('<html><body>Sila log masuk</body></html>'); }
  res.writeHead(200, { 'content-type': 'text/plain' });
  if (u.pathname.endsWith('CCounterStatus')) {
    const list = qms.counters.map(c => ({ CounterNo: c.no, CounterName: 'Kaunter ' + c.no, CounterStatus: c.open ? '1' : '0', CounterState: c.ticket ? '1' : '0', CurrTicketStr: c.ticket, IndUser: { StaffId: 'S' + c.no } }));
    return res.end(JSON.stringify({ GetCounterStatusListResp: { Status: '0', TotalRec: String(list.length), CounterStatusInfoList: { CounterStatusInfo: list } } }));
  }
  if (u.pathname.endsWith('CTicketServed')) {
    const reqTime = u.searchParams.get('reqTime');
    let rows = qms.served;
    if (reqTime) { const end = reqTime, start = myt(Date.parse(reqTime + '+08:00') - 3600e3); rows = rows.filter(r => r.time >= start && r.time < end); }
    else rows = rows.slice(-20);
    const info = rows.map(r => ({ TicketNo: r.ticket, IndCounter: { CounterNo: r.counter }, CalledTime: r.time }));
    return res.end(JSON.stringify({ GetTicketServedListResp: { Status: '0', TotalRec: String(info.length), TicketServedList: { TicketServedInfo: info }, GetTicketServedListReq: { RequestedTime: reqTime || '' } } }));
  }
  res.end('{}');
});
qmsServer.listen(80, '127.0.0.1');

// ---------- fake Edge DevTools ----------
const cdp = http.createServer((req, res) => {
  res.writeHead(200, { 'content-type': 'application/json' });
  if (req.url.startsWith('/json/version')) return res.end(JSON.stringify({ Browser: 'Edg/152.0', webSocketDebuggerUrl: 'ws://127.0.0.1:9222/devtools/browser/lab' }));
  if (req.url.startsWith('/json/list')) return res.end(JSON.stringify([{ type: 'page', url: 'http://127.0.0.1/QMS400i/servlet/x', webSocketDebuggerUrl: 'ws://127.0.0.1:9222/devtools/page/1' }]));
  res.end('{}');
});
const wss = new WebSocketServer({ server: cdp });
wss.on('connection', ws => ws.on('message', m => {
  const msg = JSON.parse(m.toString());
  const result = msg.method === 'Storage.getCookies' ? { cookies: [{ name: 'JSESSIONID', value: 'lab-session', domain: '127.0.0.1', path: '/QMS400i', expires: -1, secure: false, httpOnly: true }] } : { result: { value: 'ok' } };
  ws.send(JSON.stringify({ id: msg.id, result }));
}));
cdp.listen(9222, '127.0.0.1');

// ---------- Worker ----------
const env = { DB: new D1(), UPDATE_KEY: updateKey };
let worker = null;
async function loadWorker(file) { worker = (await import(pathToFileURL(file).href + '?t=' + realNow())).default; }
await loadWorker(workerFile);
const stats = { requests: 0 };
const workerServer = http.createServer(async (req, res) => {
  stats.requests++;
  const chunks = []; for await (const c of req) chunks.push(c);
  const body = ['GET', 'HEAD'].includes(req.method) ? undefined : Buffer.concat(chunks);
  const r = await worker.fetch(new Request('http://127.0.0.1:8787' + req.url, { method: req.method, headers: req.headers, body }), env, { waitUntil() {} });
  const h = {}; r.headers.forEach((v, k) => (h[k] = v));
  res.writeHead(r.status, h); res.end(Buffer.from(await r.arrayBuffer()));
});
workerServer.listen(8787, '127.0.0.1');

// Live queue for page tests that send assistance requests (requests need a ticket in today's live queue, SEC-003).
// Writes the stored status directly, as an upload would; only switched on by /live?on=1, never during calling-parity runs.
let liveTimer = null;
function writeLive() {
  const iso = new Date(Date.now()).toISOString();
  env.DB.db.exec('CREATE TABLE IF NOT EXISTS rxotg_status (id INTEGER PRIMARY KEY, status_json TEXT NOT NULL, received_at TEXT NOT NULL)');
  const st = { observedAt: iso, lastUpdated: iso, counterMapping: 'physical', queueSession: 'lab', counters: [{ id: '1', open: true, current: '2060', lastCalled: null, lastCalledAt: null }], calls: [{ ticket: '2060', counterId: '1', calledAt: iso, timeKind: 'called' }], servedTickets: [], historyComplete: true, waitingTickets: [] };
  env.DB.db.prepare('INSERT OR REPLACE INTO rxotg_status (id,status_json,received_at) VALUES (1,?,?)').run(JSON.stringify(st), iso);
}
const hasRequests = () => env.DB.db.prepare("SELECT name FROM sqlite_master WHERE name='rxotg_requests'").all().length > 0;
// ---------- control ----------
http.createServer(async (req, res) => {
  const u = new URL(req.url, 'http://127.0.0.1');
  const q = Object.fromEntries(u.searchParams);
  const out = {};
  if (u.pathname === '/call') call(q.counter, q.ticket);
  // QMS shows a ticket on a counter again without a Served List record (seen live about 2 minutes after a call)
  if (u.pathname === '/show') { const c = qms.counters.find(x => x.no === String(q.counter)); c.ticket = String(q.ticket); c.open = true; }
  if (u.pathname === '/done') qms.counters.find(c => c.no === q.counter).ticket = '';
  if (u.pathname === '/session') qms.sessionValid = q.valid === '1';
  if (u.pathname === '/live') { clearInterval(liveTimer); liveTimer = null; if (q.on === '1') { writeLive(); liveTimer = setInterval(writeLive, 10000); liveTimer.unref(); } if (q.reset === '1' && hasRequests()) env.DB.db.exec('DELETE FROM rxotg_requests'); }
  // a request stored before tickets were required (no ticket number)
  if (u.pathname === '/legacy-request' && hasRequests()) env.DB.db.prepare("INSERT INTO rxotg_requests (id,ref,created_at,type,status,name,type_label) VALUES (?,?,?,?,'baru',?,?)").run('legacy-' + realNow(), 'LAMA-01', new Date(Date.now()).toISOString(), 'enquiry', q.name || null, 'Pertanyaan am dan lain-lain');
  if (u.pathname === '/clock') clockOffsetMs = Number(q.offsetMs || 0);
  if (u.pathname === '/worker') await loadWorker(q.file);
  if (u.pathname === '/served-bulk') { for (let i = 0; i < Number(q.n); i++) qms.served.push({ ticket: String(Number(q.start) + i), counter: '1', time: myt(realNow() - Number(q.ago || 1) * 1000 - i * 1000) }); }
  Object.assign(out, { qmsRequests: qms.requests, workerRequests: stats.requests, d1Statements: env.DB.statements, clockOffsetMs, served: qms.served.length });
  res.writeHead(200, { 'content-type': 'application/json' }); res.end(JSON.stringify(out));
}).listen(8799, '127.0.0.1');
console.log('lab ready');
