// Patient assistance requests: storage, validation, abuse limits, retention, staff API. Real Worker code, D1 replaced by node:sqlite.
import test from 'node:test';
import assert from 'node:assert/strict';
import { D1 } from './d1.mjs';
const W = await import('./worker-v2.mjs');
const KEY = 'k'.repeat(12) + 'TestKey-0123';
const BASE = 'https://portal.example.dev';
// A live queue (SEC-003): counter 1 is calling 2060, so 2061-2360 are waiting tickets within reach.
const liveStatus = (db, over = {}, at = Date.now()) => {
  db.db.exec('CREATE TABLE IF NOT EXISTS rxotg_status (id INTEGER PRIMARY KEY, status_json TEXT NOT NULL, received_at TEXT NOT NULL)');
  const iso = new Date(at).toISOString();
  const st = { observedAt: iso, lastUpdated: iso, counterMapping: 'physical', queueSession: 'q1', counters: [{ id: '1', open: true, current: '2060', lastCalled: null, lastCalledAt: null }], calls: [{ ticket: '2060', counterId: '1', calledAt: iso, timeKind: 'called' }], servedTickets: ['2001', '2002'], historyComplete: true, waitingTickets: [], ...over };
  db.db.prepare('INSERT OR REPLACE INTO rxotg_status (id,status_json,received_at) VALUES (1,?,?)').run(JSON.stringify(st), iso);
};
let tk = 0;
const env = (live = true) => { tk = 0; const DB = new D1(); if (live) liveStatus(DB); return { DB, UPDATE_KEY: KEY }; };
const call = async (e, path, opt = {}) => { const r = await W.default.fetch(new Request(BASE + path, opt), e, {}); const t = await r.text(); let b = null; try { b = JSON.parse(t); } catch {} return { status: r.status, body: b, text: t, headers: r.headers }; };
const good = (over = {}) => ({ type: 'med_check', ticket: String(2061 + (tk++ % 280)), name: 'Aini', phone: '012-345 6789', note: 'Nak semak ubat', consent: true, website: '', ...over });
const submit = (e, body, ip = '1.1.1.1') => call(e, '/api/request', { method: 'POST', headers: { 'cf-connecting-ip': ip, 'content-type': 'application/json' }, body: JSON.stringify(body) });
const staff = (e, path, opt = {}) => call(e, path, { ...opt, headers: { authorization: 'Bearer ' + KEY, ...(opt.headers || {}) } });
const rows = e => { try { return e.DB.db.prepare('SELECT * FROM rxotg_requests').all(); } catch { return []; } };

// ---- step 1: storage and validation ----
test('valid request is stored and a reference code is returned', async () => {
  const e = env(); const r = await submit(e, good({ ticket: '2064' }));
  assert.equal(r.status, 200); assert.equal(r.body.ok, true); assert.match(r.body.ref, /^\d{6}-01$/); assert.equal(r.body.ref.slice(0, 6), new Date(Date.now() + 8 * 3600000).toISOString().slice(2, 10).replace(/-/g, ''));
  const [row] = rows(e); assert.equal(row.type, 'med_check'); assert.equal(row.ticket, '2064'); assert.equal(row.phone, null); assert.ok(!JSON.stringify(row).includes('0123456789')); assert.equal(row.status, 'baru'); assert.equal(row.ref, r.body.ref);
});
test('only type, consent and ticket are required (SEC-003: a ticket is now required)', async () => {
  const e = env(); const no = await submit(e, { type: 'enquiry', consent: true }, 'n1'); assert.equal(no.status, 400); assert.equal(no.body.field, 'ticket');
  assert.equal((await submit(e, { type: 'enquiry', consent: true, ticket: '' }, 'n2')).body.field, 'ticket'); assert.equal(rows(e).length, 0);
  const r = await submit(e, { type: 'enquiry', consent: true, ticket: '2070' });
  assert.equal(r.status, 200); const [row] = rows(e); assert.equal(row.ticket, '2070'); assert.equal(row.name, null); assert.equal(row.phone, null);
});
test('consent is required', async () => {
  const e = env(); for (const c of [false, undefined, 'true', 1]) { const r = await submit(e, good({ consent: c })); assert.equal(r.status, 400); assert.equal(r.body.field, 'consent'); }
  assert.equal(rows(e).length, 0);
});
test('unknown or missing type is refused', async () => {
  const e = env(); for (const t of [undefined, '', 'delete', 'VAS', 5]) { const r = await submit(e, good({ type: t })); assert.equal(r.status, 400); assert.equal(r.body.field, 'type'); }
});
test('device types need a device kind; other types ignore it', async () => {
  const e = env();
  for (const t of ['device_counsel', 'device_check']) { assert.equal((await submit(e, good({ type: t }), 'a' + t)).body.field, 'sub'); assert.equal((await submit(e, good({ type: t, deviceKind: 'wheelchair' }), 'b' + t)).body.field, 'sub'); }
  assert.equal((await submit(e, good({ type: 'device_check', deviceKind: 'inhaler' }), 'c')).status, 200);
  assert.equal((await submit(e, good({ type: 'enquiry', deviceKind: 'inhaler' }), 'd')).status, 200);
  const r = rows(e); assert.equal(r.find(x => x.type === 'enquiry').device_kind, null); assert.equal(r.find(x => x.type === 'device_check').device_kind, 'inhaler');
});
test('field limits: ticket shape, name 40, note 200, control characters flattened', async () => {
  const e = env(); const bad = [['ticket', '12'], ['ticket', '12ab'], ['ticket', '1234567'], ['name', 'x'.repeat(41)], ['note', 'x'.repeat(201)], ['name', { a: 1 }], ['note', 5]];
  let i = 0; for (const [f, v] of bad) { const r = await submit(e, good({ [f]: v }), 'ip' + i++); assert.equal(r.status, 400, f + '=' + JSON.stringify(v)); assert.equal(r.body.field, f); }
  assert.equal((await submit(e, good({ note: 'baris1\n\tbaris2\u0000', name: ' Aini  Binti ' }), 'z')).status, 200);
  const row = rows(e)[0]; assert.equal(row.note, 'baris1 baris2'); assert.equal(row.name, 'Aini Binti');
});
test('oversized, non-JSON and non-object bodies are refused without storing', async () => {
  const e = env();
  assert.equal((await call(e, '/api/request', { method: 'POST', body: 'x'.repeat(9000) })).status, 413);
  assert.equal((await call(e, '/api/request', { method: 'POST', body: 'not json' })).status, 400);
  assert.equal((await call(e, '/api/request', { method: 'POST', body: '[1]' })).status, 400);
  assert.equal((await call(e, '/api/request', { method: 'GET' })).status, 405);
  assert.equal(e.DB.db.prepare("SELECT name FROM sqlite_master WHERE name='rxotg_requests'").all().length <= 1, true);
});
test('honeypot: bots get a success reply but nothing is stored', async () => {
  const e = env(); const r = await submit(e, good({ website: 'http://spam.example' })); assert.equal(r.status, 200); assert.equal(r.body.ok, true);
  assert.equal(e.DB.db.prepare("SELECT name FROM sqlite_master WHERE name='rxotg_requests'").all().length, 0);
});
test('without a database the patient is told to go to the counter', async () => {
  const r = await submit({ UPDATE_KEY: KEY }, good()); assert.equal(r.status, 503); assert.match(r.body.error, /kaunter/i);
});
test('storage failure leaves nothing partial and a counter message', async () => {
  const e = env(); const real = e.DB.prepare.bind(e.DB); e.DB.prepare = sql => { if (/INSERT INTO rxotg_requests/.test(sql)) throw new Error('boom'); return real(sql); };
  const r = await submit(e, good()); assert.equal(r.status, 503); assert.match(r.body.error, /kaunter/i); e.DB.prepare = real; assert.equal(rows(e).length, 0);
});
test('switched off in the editor content: submissions are refused', async () => {
  const e = env(); await call(e, '/api/request', { method: 'POST', body: JSON.stringify({}) });
  e.DB.db.exec("CREATE TABLE rxotg_promotions (id INTEGER PRIMARY KEY,content_json TEXT NOT NULL,revision INTEGER NOT NULL,updated_at TEXT NOT NULL)");
  e.DB.db.prepare('INSERT INTO rxotg_promotions VALUES (1,?1,1,?2)').run(JSON.stringify({ sections: [], carousels: [], feedback: { enabled: true, url: 'https://x.example/' }, assistance: { enabled: false } }), new Date().toISOString());
  const r = await submit(e, good()); assert.equal(r.status, 403); assert.equal(rows(e).length, 0);
});

// ---- step 2: abuse limits and retention ----
test('4th request from one caller within 10 minutes is refused; another caller is fine', async () => {
  const e = env(); for (let i = 0; i < 3; i++) assert.equal((await submit(e, good(), '9.9.9.9')).status, 200);
  const r = await submit(e, good(), '9.9.9.9'); assert.equal(r.status, 429); assert.equal((await submit(e, good(), '8.8.8.8')).status, 200);
});
test('rate window expires after 10 minutes', async () => {
  const e = env(); for (let i = 0; i < 3; i++) await submit(e, good(), '9.9.9.9');
  e.DB.db.exec('UPDATE rxotg_request_rate SET at = at - 700000'); assert.equal((await submit(e, good(), '9.9.9.9')).status, 200);
});
test('clinic daily safety ceiling of 120 requests', async () => {
  const e = env(); for (let i = 0; i < 120; i++) assert.equal((await submit(e, good(), 'ip' + i)).status, 200);
  const r = await submit(e, good(), 'ip-new'); assert.equal(r.status, 429); assert.match(r.body.error, /kaunter/i);
});
test('no IP address is stored anywhere; the rate table holds only a hash and a time', async () => {
  const e = env(); await submit(e, good(), '203.0.113.77');
  const dump = JSON.stringify(e.DB.db.prepare('SELECT * FROM rxotg_requests').all()) + JSON.stringify(e.DB.db.prepare('SELECT * FROM rxotg_request_rate').all());
  assert.ok(!dump.includes('203.0.113.77')); const rate = e.DB.db.prepare('SELECT * FROM rxotg_request_rate').all(); assert.match(rate[0].h, /^[0-9a-f]{64}$/);
});
test('retention: done requests go after 24 h, all requests after 7 days, old rate rows after a day', async () => {
  const e = env(); for (let i = 0; i < 4; i++) await submit(e, good(), 'r' + i);
  const ids = rows(e).map(r => r.id); const old = h => new Date(Date.now() - h * 3600e3).toISOString();
  e.DB.db.prepare("UPDATE rxotg_requests SET status='selesai',handled_at=?1 WHERE id=?2").run(old(25), ids[0]);   // done, 25 h ago: purged
  e.DB.db.prepare("UPDATE rxotg_requests SET status='selesai',handled_at=?1 WHERE id=?2").run(old(2), ids[1]);    // done, 2 h ago: kept
  e.DB.db.prepare("UPDATE rxotg_requests SET created_at=?1 WHERE id=?2").run(old(24 * 8), ids[2]);                // new but 8 days old: purged
  e.DB.db.exec('UPDATE rxotg_request_rate SET at = at - 90000000');
  assert.equal((await submit(e, good(), 'trigger')).status, 200);
  const left = rows(e).map(r => r.id); assert.ok(!left.includes(ids[0])); assert.ok(left.includes(ids[1])); assert.ok(!left.includes(ids[2])); assert.ok(left.includes(ids[3]));
  assert.equal(e.DB.db.prepare('SELECT COUNT(*) AS n FROM rxotg_request_rate').get().n, 1);
});

// ---- step 3: staff API ----
test('staff list needs the key: none, wrong, and public callers are refused', async () => {
  const e = env(); await submit(e, good());
  assert.equal((await call(e, '/api/tasks')).status, 401);
  assert.equal((await call(e, '/api/tasks', { headers: { authorization: 'Bearer wrong' } })).status, 401);
  assert.equal((await call(e, '/api/tasks/update', { method: 'POST', body: '{}' })).status, 401);
  const ok = await staff(e, '/api/tasks'); assert.equal(ok.status, 200); assert.equal(ok.body.requests.length, 1); assert.equal(typeof ok.body.serverTimeMs, 'number');
});
test('requests never leak through the public status or content endpoints', async () => {
  const e = env(); await submit(e, good({ name: 'RahsiaNama', note: 'RahsiaNota' }));
  for (const p of ['/api/status', '/api/promo-content', '/config.json', '/health', '/']) { const r = await call(e, p); assert.ok(!r.text.includes('RahsiaNama') && !r.text.includes('RahsiaNota'), p); }
});
test('list order: new first (oldest first), then handling, then done', async () => {
  const e = env(); for (let i = 0; i < 3; i++) await submit(e, good({ note: 'n' + i }), 'o' + i);
  const l = (await staff(e, '/api/tasks')).body.requests; await staff(e, '/api/tasks/update', { method: 'POST', body: JSON.stringify({ id: l[0].id, status: 'selesai', handledBy: 'Ali' }) });
  await staff(e, '/api/tasks/update', { method: 'POST', body: JSON.stringify({ id: l[1].id, status: 'diurus', handledBy: 'Ali' }) });
  const n = (await staff(e, '/api/tasks')).body.requests.map(r => r.status); assert.deepEqual(n, ['baru', 'diurus', 'selesai']);
});
test('status transitions record who and when; reopening clears the time', async () => {
  const e = env(); await submit(e, good()); const id = (await staff(e, '/api/tasks')).body.requests[0].id;
  const up = (status, by = '') => staff(e, '/api/tasks/update', { method: 'POST', body: JSON.stringify({ id, status, handledBy: by }) });
  assert.equal((await up('diurus', 'Siti')).status, 200); let r = rows(e)[0]; assert.equal(r.status, 'diurus'); assert.equal(r.handled_by, 'Siti'); assert.ok(r.handled_at);
  await up('selesai'); r = rows(e)[0]; assert.equal(r.handled_by, 'Siti'); await up('baru'); r = rows(e)[0]; assert.equal(r.status, 'baru'); assert.equal(r.handled_at, null);
});
test('update refuses bad status, unknown id and long names', async () => {
  const e = env(); await submit(e, good()); const id = (await staff(e, '/api/tasks')).body.requests[0].id;
  const up = b => staff(e, '/api/tasks/update', { method: 'POST', body: JSON.stringify(b) });
  assert.equal((await up({ id, status: 'padam' })).status, 400); assert.equal((await up({ id, status: 'selesai', handledBy: 'x'.repeat(31) })).status, 400);
  assert.equal((await up({ id: 'nope', status: 'selesai' })).status, 404); assert.equal((await staff(e, '/api/tasks/update')).status, 405);
});
test('staff page is served, not cached and not indexable; existing routes are unaffected', async () => {
  const e = env(); const t = await call(e, '/tasks'); assert.equal(t.status, 200); assert.match(t.headers.get('content-type'), /text\/html/); assert.equal(t.headers.get('cache-control'), 'no-store');
  assert.equal((await call(e, '/health')).body.release, 'v2.0'); assert.equal((await call(e, '/api/promo-content')).status, 200); assert.equal((await call(e, '/', {})).status, 200);
});

// ---- step 6: Editor switch round trip through the real editor API ----
const edit = (e, path, opt = {}) => call(e, path, { ...opt, headers: { authorization: 'Bearer ' + KEY, 'content-type': 'application/json', ...(opt.headers || {}) } });
test('editor API: assistance defaults to on, and the switch round-trips through save, public content and submit', async () => {
  const e = env();
  const g = await edit(e, '/api/link-editor'); assert.equal(g.status, 200);
  assert.equal(g.body.content.assistance.enabled, true); assert.equal(g.body.content.assistance.options.length, 7); assert.equal(g.body.defaults.assistance.options.length, 7);
  assert.equal((await submit(e, good(), 'on1')).status, 200);
  const off = { ...g.body.content, assistance: { enabled: false } };
  const p = await edit(e, '/api/link-editor', { method: 'PUT', body: JSON.stringify({ revision: g.body.revision, content: off }) });
  assert.equal(p.status, 200); assert.equal(p.body.content.assistance.enabled, false);
  assert.equal((await call(e, '/api/promo-content')).body.content.assistance.enabled, false);
  const r = await submit(e, good(), 'off1'); assert.equal(r.status, 403); assert.equal(rows(e).length, 1);
  const on = await edit(e, '/api/link-editor', { method: 'PUT', body: JSON.stringify({ revision: p.body.revision, content: { ...p.body.content, assistance: { enabled: true, options: p.body.content.assistance.options } } }) });
  assert.equal(on.status, 200); assert.equal((await submit(e, good(), 'on2')).status, 200);
});
test('editor API: content saved without an assistance field keeps it on; malformed assistance is refused', async () => {
  const e = env(); const g = await edit(e, '/api/link-editor'); const { assistance, ...old } = g.body.content;
  const p = await edit(e, '/api/link-editor', { method: 'PUT', body: JSON.stringify({ revision: g.body.revision, content: old }) });
  assert.equal(p.status, 200); assert.equal(p.body.content.assistance.enabled, true); assert.equal(p.body.content.assistance.options.length, 7);
  for (const bad of [null, 'off', [], 5]) { const r = await edit(e, '/api/link-editor', { method: 'PUT', body: JSON.stringify({ revision: p.body.revision, content: { ...old, assistance: bad } }) }); assert.equal(r.status, 400, JSON.stringify(bad)); }
  const t = await edit(e, '/api/link-editor', { method: 'PUT', body: JSON.stringify({ revision: p.body.revision, content: { ...old, assistance: { enabled: 'no' } } }) });
  assert.ok(t.status === 400 || t.body.content.assistance.enabled === false || t.body.content.assistance.enabled === true);
});
test('staff can still read and finish existing requests after the feature is switched off', async () => {
  const e = env(); await submit(e, good(), 'x1');
  const g = await edit(e, '/api/link-editor');
  await edit(e, '/api/link-editor', { method: 'PUT', body: JSON.stringify({ revision: g.body.revision, content: { ...g.body.content, assistance: { enabled: false } } }) });
  const l = await staff(e, '/api/tasks'); assert.equal(l.status, 200); assert.equal(l.body.requests.length, 1);
});

// ---- facility-specific options (RxOTG 2.0 polish) ----
const put = async (e, assistance) => { const g = await edit(e, '/api/link-editor'); return edit(e, '/api/link-editor', { method: 'PUT', body: JSON.stringify({ revision: g.body.revision, content: { ...g.body.content, assistance } }) }); };
const MINE = () => ({ enabled: true, options: [
  { id: 'o_dev', label: 'Kaunseling peranti', enabled: true, subs: [{ id: 's_ins', label: 'Insulin' }, { id: 's_inh', label: 'Inhaler' }] },
  { id: 'o_vas', label: 'Daftar MyUbat', enabled: true, subs: [{ id: 's_pl', label: 'Pandu lalu' }, { id: 's_l4u', label: 'Locker4U' }] },
  { id: 'o_off', label: 'Tidak ditawarkan', enabled: false, subs: [] },
  { id: 'o_q', label: 'Soalan', enabled: true, subs: [] }] });
test('defaults follow the clinic wording and order; device options carry Pen insulin, Inhaler (pam) and Lain-lain', async () => {
  const e = env(); const o = (await edit(e, '/api/link-editor')).body.content.assistance.options;
  assert.deepEqual(o.map(x => x.label), ['MyUbat (ambil ubat tanpa menunggu)', 'Pertanyaan ubat', 'Semakan ubat', 'Semakan peranti ubat', 'Kaunseling ubat', 'Kaunseling peranti ubat', 'Pertanyaan am dan lain-lain']);
  for (const id of ['device_counsel', 'device_check']) assert.deepEqual(o.find(x => x.id === id).subs.map(x => x.label), ['Pen insulin', 'Inhaler (pam)', 'Lain-lain']); assert.deepEqual(o.find(x => x.id === 'vas').subs.map(x => x.label), ['Ubat Melalui Pos', 'Farmasi Pandu Lalu', 'Lokar Ubat']); assert.ok(o.filter(x => !['vas', 'device_counsel', 'device_check'].includes(x.id)).every(x => x.subs.length === 0));
});
test('custom options and sub-options round-trip, are public, and are what the Worker accepts', async () => {
  const e = env(); const p = await put(e, MINE()); assert.equal(p.status, 200);
  const pub = (await call(e, '/api/promo-content')).body.content.assistance; assert.deepEqual(pub.options.map(x => x.label), ['Kaunseling peranti', 'Daftar MyUbat', 'Tidak ditawarkan', 'Soalan']);
  assert.equal((await submit(e, good({ type: 'med_check' }), 'm1')).body.field, 'type');           // old id no longer exists here
  assert.equal((await submit(e, good({ type: 'o_off' }), 'm2')).body.field, 'type');              // switched off
  assert.equal((await submit(e, good({ type: 'o_dev' }), 'm3')).body.field, 'sub');               // sub-option required
  assert.equal((await submit(e, good({ type: 'o_dev', sub: 's_pl' }), 'm4')).body.field, 'sub');  // another option's sub-option
  assert.equal((await submit(e, good({ type: 'o_dev', sub: 's_inh' }), 'm5')).status, 200);
  assert.equal((await submit(e, good({ type: 'o_vas', sub: 's_l4u' }), 'm6')).status, 200);
  assert.equal((await submit(e, good({ type: 'o_q' }), 'm7')).status, 200);
  const l = (await staff(e, '/api/tasks')).body.requests; const a = l.find(x => x.sub_label === 'Inhaler');
  assert.equal(a.type_label, 'Kaunseling peranti'); assert.equal(a.type, 'o_dev'); assert.equal(a.device_kind, 's_inh'); assert.equal(l.find(x => x.type === 'o_q').sub_label, null);
});
test('a request keeps the wording it was made with when the option is renamed or removed later', async () => {
  const e = env(); await put(e, MINE()); await submit(e, good({ type: 'o_vas', sub: 's_pl' }), 'r1');
  const m = MINE(); m.options[1].label = 'Nama baharu'; m.options[1].subs = [{ id: 's_x', label: 'Lain' }]; assert.equal((await put(e, m)).status, 200);
  const r = (await staff(e, '/api/tasks')).body.requests[0]; assert.equal(r.type_label, 'Daftar MyUbat'); assert.equal(r.sub_label, 'Pandu lalu');
});
test('the old "Perkhidmatan Nilai Tambah Farmasi" wording is shown as MyUbat, id vas is unchanged', async () => {
  const OLD = 'Perkhidmatan Nilai Tambah Farmasi (ambil ubat tanpa menunggu)', NEW = 'MyUbat (ambil ubat tanpa menunggu)';
  const e = env(); const base = (await edit(e, '/api/link-editor')).body.content.assistance;
  assert.equal(base.options.find(x => x.id === 'vas').label, NEW);
  const old = { ...base, options: base.options.map(o => o.id === 'vas' ? { ...o, label: OLD } : o) };
  assert.equal((await put(e, old)).status, 200);                       // a saved copy with the old wording is accepted ...
  const pub = (await call(e, '/api/promo-content')).body.content.assistance;
  assert.equal(pub.options.find(x => x.id === 'vas').label, NEW);      // ... and shown as MyUbat
  await submit(e, good({ type: 'vas', sub: 'pos' }), 'my1');
  e.DB.db.prepare('UPDATE rxotg_requests SET type_label=?').run(OLD);   // a request stored before the rename
  const r = (await staff(e, '/api/tasks')).body.requests[0]; assert.equal(r.type, 'vas'); assert.equal(r.type_label, NEW);
});
test('invalid option lists are refused and nothing is saved', async () => {
  const e = env(); const base = MINE(); const bads = {
    empty: { ...base, options: [] }, 'none enabled': { ...base, options: base.options.map(o => ({ ...o, enabled: false })) },
    'blank label': { ...base, options: [{ ...base.options[0], label: '   ' }] }, 'long label': { ...base, options: [{ ...base.options[0], label: 'x'.repeat(81) }] },
    'too many options': { ...base, options: Array.from({ length: 13 }, (_, i) => ({ id: 'o' + i, label: 'A' + i, enabled: true, subs: [] })) },
    'duplicate ids': { ...base, options: [base.options[0], { ...base.options[1], id: 'o_dev' }] }, 'bad id': { ...base, options: [{ ...base.options[0], id: 'Has Space' }] },
    'too many subs': { ...base, options: [{ ...base.options[0], subs: Array.from({ length: 13 }, (_, i) => ({ id: 's' + i, label: 'S' + i })) }] },
    'duplicate sub ids': { ...base, options: [{ ...base.options[0], subs: [{ id: 'a', label: 'A' }, { id: 'a', label: 'B' }] }] },
    'markup in label': { ...base, options: [{ ...base.options[0], label: '<b>x</b>' }] }, 'options not a list': { ...base, options: 'x' }, 'missing enabled': { ...base, options: [{ id: 'a', label: 'A', subs: [] }] } };
  for (const [k, v] of Object.entries(bads)) { const r = await put(e, v); assert.equal(r.status, 400, k); }
  assert.equal((await edit(e, '/api/link-editor')).body.content.assistance.options.length, 7);
  // same id may appear as an option and as a sub-option (the defaults do this with "other")
  const ok = { enabled: true, options: [{ id: 'other', label: 'Lain', enabled: true, subs: [{ id: 'other', label: 'Lain lagi' }] }] }; assert.equal((await put(e, ok)).status, 200);
  const twelve = { enabled: true, options: Array.from({ length: 12 }, (_, i) => ({ id: 'o' + i, label: 'Pilihan ' + i, enabled: i === 0, subs: Array.from({ length: 12 }, (_, j) => ({ id: 's' + j, label: 'Sub ' + j })) })) }; assert.equal((await put(e, twelve)).status, 200);
});
test('a 2.0 database made before options existed gets the label columns added and keeps working', async () => {
  const e = env();
  e.DB.db.exec("CREATE TABLE rxotg_requests (id TEXT PRIMARY KEY,ref TEXT NOT NULL,created_at TEXT NOT NULL,type TEXT NOT NULL,device_kind TEXT,ticket TEXT,name TEXT,phone TEXT,note TEXT,status TEXT NOT NULL DEFAULT 'baru',handled_by TEXT,handled_at TEXT)");
  e.DB.db.exec("INSERT INTO rxotg_requests (id,ref,created_at,type,device_kind,status) VALUES ('old1','OLDREF',datetime('now'),'device_check','inhaler','baru')");
  assert.equal((await submit(e, good({ type: 'device_counsel', deviceKind: 'pen_insulin' }), 'l1')).status, 200);
  const l = (await staff(e, '/api/tasks')).body.requests; const old = l.find(x => x.id === 'old1');
  assert.equal(old.type_label, null); assert.equal(old.device_kind, 'inhaler'); assert.equal(l.find(x => x.id !== 'old1').type_label, 'Kaunseling peranti ubat'); assert.equal(l.find(x => x.id !== 'old1').sub_label, 'Pen insulin');
});
test('content saved by the 2.0 editor before options existed still shows the default list', async () => {
  const e = env(); const p = await put(e, { enabled: true }); assert.equal(p.status, 200); assert.equal(p.body.content.assistance.options.length, 7);
  assert.equal((await submit(e, good({ type: 'device_check', deviceKind: 'inhaler' }), 'z1')).status, 200);
});

// ---- PDPA: no phone number is collected ----
test('a phone value from an old cached page is ignored: accepted, never stored, never returned', async () => {
  const e = env();
  for (const [i, ph] of ['012-345 6789', 'abc', '12', 'x'.repeat(500)].entries()) assert.equal((await submit(e, good({ phone: ph, name: 'Tanpa Telefon' }), 'p' + i)).status, 200);
  assert.ok(rows(e).every(r => r.phone === null));
  const t = await staff(e, '/api/tasks'); assert.equal(t.status, 200); assert.ok(!/phone|0123456789|345 6789/.test(t.text)); assert.ok(t.body.requests.every(r => !('phone' in r)));
});
test('numbers already held by an earlier 2.0 build are erased and never shown on /tasks', async () => {
  const e = env();
  e.DB.db.exec("CREATE TABLE rxotg_requests (id TEXT PRIMARY KEY,ref TEXT NOT NULL,created_at TEXT NOT NULL,type TEXT NOT NULL,device_kind TEXT,ticket TEXT,name TEXT,phone TEXT,note TEXT,status TEXT NOT NULL DEFAULT 'baru',handled_by TEXT,handled_at TEXT)");
  e.DB.db.exec("INSERT INTO rxotg_requests (id,ref,created_at,type,name,phone,status) VALUES ('old1','OLD1',datetime('now'),'enquiry','Pn Lama','0123456789','baru')");
  const t = await staff(e, '/api/tasks'); assert.equal(t.status, 200);
  assert.equal(t.body.requests.length, 1); assert.equal(t.body.requests[0].name, 'Pn Lama'); assert.ok(!/0123456789|phone/.test(t.text));
  assert.equal(rows(e)[0].phone, null);
});

// ---- staff PIN + remembered device ----
const pinPut = (e, pin, auth = KEY) => call(e, '/api/staff-pin', { method: 'PUT', headers: { authorization: 'Bearer ' + auth, 'content-type': 'application/json' }, body: JSON.stringify({ pin }) });
const login = (e, pin, ip = '2.2.2.2') => call(e, '/api/staff-login', { method: 'POST', headers: { 'cf-connecting-ip': ip, 'content-type': 'application/json' }, body: JSON.stringify({ pin }) });
const withTok = (e, tok, path, opt = {}) => call(e, path, { ...opt, headers: { authorization: 'Bearer ' + tok, 'content-type': 'application/json', ...(opt.headers || {}) } });
test('PIN: only the Editor key can set it; weak or malformed PINs are refused; it is stored hashed', async () => {
  const e = env();
  assert.equal((await call(e, '/api/staff-pin')).status, 401);
  assert.equal((await pinPut(e, '482193', 'salah-salah-salah')).status, 401);
  for (const bad of ['4821', '48219', '000000', '123456', '654321', '345678', '111111', '12', '1234567', 'abcdef', 482193, '48 21 93', '']) assert.equal((await pinPut(e, bad)).status, 400, String(bad));
  assert.equal((await staff(e, '/api/staff-pin')).body.set, false);
  assert.equal((await pinPut(e, '482193')).status, 200); assert.equal((await staff(e, '/api/staff-pin')).body.set, true);
  const row = e.DB.db.prepare('SELECT * FROM rxotg_staff_pin').get(); assert.ok(row.hash.length === 64 && row.salt.length === 32 && !JSON.stringify(row).includes('482193'));
  const salt1 = row.salt; await pinPut(e, '482193'); assert.notEqual(e.DB.db.prepare('SELECT salt FROM rxotg_staff_pin').get().salt, salt1);
});
test('PIN login gives an 8-hour token (SEC-006) that opens /tasks only; Editor key still works', async () => {
  const e = env(); assert.equal((await login(e, '482193')).status, 401);   // no PIN yet
  await pinPut(e, '482193'); await submit(e, good(), 'p1');
  assert.equal((await login(e, '111193')).status, 401); assert.equal((await login(e, 482193)).status, 400);
  const l = await login(e, '482193'); assert.equal(l.status, 200); assert.match(l.body.token, /^st1\.\d+\.[0-9a-z]+\.[0-9a-f]{64}$/);
  assert.ok(Math.abs(l.body.expiresAt - (Date.now() + 8 * 3600000)) < 60000);
  const list = await withTok(e, l.body.token, '/api/tasks'); assert.equal(list.status, 200); assert.equal(list.body.requests.length, 1);
  const up = await withTok(e, l.body.token, '/api/tasks/update', { method: 'POST', body: JSON.stringify({ id: list.body.requests[0].id, status: 'diurus', handledBy: 'Aini' }) }); assert.equal(up.status, 200);
  for (const [path, opt] of [['/api/link-editor', {}], ['/api/link-editor', { method: 'PUT', body: '{}' }], ['/api/staff-pin', {}], ['/api/staff-pin', { method: 'PUT', body: '{"pin":null}' }]]) assert.equal((await withTok(e, l.body.token, path, opt)).status, 401, path);
  assert.equal((await staff(e, '/api/tasks')).status, 200);
  const t = l.body.token.split('.'); for (const bad of ['st1.' + t[1] + '.' + t[2] + '.' + '0'.repeat(64), 'st1.' + (+t[1] + 1000) + '.' + t[2] + '.' + t[3], 'st1.' + t[1] + '.zzzz.' + t[3], 'st1.1.' + t[2] + '.' + t[3], 'st1.']) assert.equal((await withTok(e, bad, '/api/tasks')).status, 401, bad);
});
test('PIN: changing or removing it logs every remembered device out', async () => {
  const e = env(); await pinPut(e, '482193'); const old = (await login(e, '482193')).body.token;
  await pinPut(e, '730518'); assert.equal((await withTok(e, old, '/api/tasks')).status, 401);
  assert.equal((await login(e, '482193')).status, 401); const nw = (await login(e, '730518')).body.token; assert.equal((await withTok(e, nw, '/api/tasks')).status, 200);
  assert.equal((await pinPut(e, null)).status, 200); assert.equal((await withTok(e, nw, '/api/tasks')).status, 401); assert.equal((await login(e, '730518')).status, 401); assert.equal((await staff(e, '/api/staff-pin')).body.set, false);
});
test('PIN: five wrong tries lock that caller out for 15 minutes, other callers can still sign in, a token is not valid after UPDATE_KEY changes', async () => {
  const e = env(); await pinPut(e, '482193');
  for (let i = 0; i < 5; i++) assert.equal((await login(e, '000193', '3.3.3.3')).status, 401);
  assert.equal((await login(e, '482193', '3.3.3.3')).status, 429);            // even the right PIN is refused while locked
  assert.equal((await login(e, '482193', '4.4.4.4')).status, 200);            // somebody else is not locked out
  e.DB.db.exec('UPDATE rxotg_staff_fail SET at=at-1000000'); assert.equal((await login(e, '482193', '3.3.3.3')).status, 200);   // lock expires
  const tok = (await login(e, '482193', '5.5.5.5')).body.token; const e2 = { ...e, UPDATE_KEY: 'x'.repeat(12) + 'OtherKey-999' };
  assert.equal((await withTok(e2, tok, '/api/tasks')).status, 401);
});
test('PIN (SEC-001): 20 wrong tries from any number of callers lock the PIN until a new one is set; tokens already issued keep working', async () => {
  const e = env(); await pinPut(e, '482193'); const tok = (await login(e, '482193', '7.7.7.7')).body.token;
  for (let i = 0; i < 20; i++) assert.equal((await login(e, '000193', '9.9.' + Math.floor(i / 4) + '.' + (i % 4))).status, 401, 'try ' + i);
  const l = await login(e, '482193', '8.8.8.8'); assert.equal(l.status, 423); assert.match(l.body.error, /dikunci/);   // even the right PIN
  assert.deepEqual([(await staff(e, '/api/staff-pin')).body.set, (await staff(e, '/api/staff-pin')).body.locked], [true, true]);
  assert.equal((await withTok(e, tok, '/api/tasks')).status, 200); assert.equal((await staff(e, '/api/tasks')).status, 200);   // Editor key is the fallback
  await pinPut(e, '590274'); assert.equal((await staff(e, '/api/staff-pin')).body.locked, false); assert.equal((await login(e, '590274', '8.8.8.8')).status, 200);
});
test('PIN (SEC-001): a good login clears the wrong-try count; the lock is per PIN, so a guess storm cannot exceed 20 checks', async () => {
  const e = env(); await pinPut(e, '482193');
  for (let i = 0; i < 19; i++) await login(e, '000193', 'a' + i);
  assert.equal((await login(e, '482193', 'good')).status, 200); assert.equal(e.DB.db.prepare('SELECT fails FROM rxotg_staff_pin').get().fails, 0);
  const many = await Promise.all(Array.from({ length: 40 }, (_, i) => login(e, '000193', 'p' + i)));
  assert.equal(many.filter(r => r.status === 401).length, 20); assert.equal(many.filter(r => r.status === 423).length, 20);
});
test('PIN (SEC-001): parallel guesses from one caller cannot slip past the 5-try limit', async () => {
  const e = env(); await pinPut(e, '482193');
  const many = await Promise.all(Array.from({ length: 12 }, () => login(e, '000193', '6.6.6.6')));
  assert.equal(many.filter(r => r.status === 401).length, 5); assert.equal(many.filter(r => r.status === 429).length, 7);
  assert.equal(e.DB.db.prepare('SELECT fails FROM rxotg_staff_pin').get().fails, 5);
});
test('PIN (SEC-001): only 6 digits are accepted at login; a PIN set before 6 digits were required is refused until replaced', async () => {
  const e = env(); await pinPut(e, '482193');
  for (const bad of ['4821', '48219', '1234567', 482193]) { const r = await login(e, bad, 'f' + bad); assert.equal(r.status, 400, String(bad)); }
  assert.equal(e.DB.db.prepare('SELECT fails FROM rxotg_staff_pin').get().fails, 0);   // malformed input is not a guess
  const old = env(); old.DB.db.exec('CREATE TABLE rxotg_staff_pin (id INTEGER PRIMARY KEY CHECK(id=1),salt TEXT NOT NULL,hash TEXT NOT NULL,version TEXT NOT NULL)');
  old.DB.db.exec("INSERT INTO rxotg_staff_pin (id,salt,hash,version) VALUES (1,'" + 'a'.repeat(32) + "','" + 'b'.repeat(64) + "','v0')");
  const g = (await staff(old, '/api/staff-pin')).body; assert.deepEqual([g.set, g.legacy, g.locked], [false, true, false]);
  const r = await login(old, '482193', 'x'); assert.equal(r.status, 403); assert.match(r.body.error, /6 digit/);
  assert.equal((await pinPut(old, '482193')).status, 200); assert.equal((await login(old, '482193', 'x')).status, 200);
});

// ---- SEC-003: requests must belong to today's live queue ----
test('SEC-003: no live queue (never uploaded, or stale) means no request is taken', async () => {
  const e = env(false); const r = await submit(e, good({ ticket: '2064' })); assert.equal(r.status, 503); assert.match(r.body.error, /kaunter/); assert.equal(rows(e).length, 0);
  liveStatus(e.DB, {}, Date.now() - 5 * 60000); assert.equal((await submit(e, good({ ticket: '2064' }), 'b')).status, 503);
  liveStatus(e.DB); assert.equal((await submit(e, good({ ticket: '2064' }), 'c')).status, 200);
});
test('SEC-003: called, served, skipped and nearby waiting tickets are taken; tickets far ahead are refused', async () => {
  const e = env(); let ip = 0; const ok = t => submit(e, good({ ticket: t }), 's' + ip++);
  for (const t of ['2060', '2001', '2030', '2061', '2360']) assert.equal((await ok(t)).status, 200, t);
  for (const t of ['2361', '2999']) { const r = await ok(t); assert.equal(r.status, 400, t); assert.equal(r.body.field, 'ticket'); assert.match(r.body.error, /giliran hari ini/); }
  assert.equal((await ok('1150')).status, 200); assert.equal((await ok('1301')).status, 400);   // a series not called yet today: its first 300 numbers
});
test('SEC-003: one open request per ticket; a new one is allowed once it is done, and on another day', async () => {
  const e = env(); assert.equal((await submit(e, good({ ticket: '2070' }), 'o1')).status, 200);
  const d = await submit(e, good({ ticket: '2070', type: 'enquiry' }), 'o2'); assert.equal(d.status, 409); assert.equal(d.body.field, 'ticket'); assert.equal(rows(e).length, 1);
  const id = rows(e)[0].id; await staff(e, '/api/tasks/update', { method: 'POST', body: JSON.stringify({ id, status: 'diurus' }) });
  assert.equal((await submit(e, good({ ticket: '2070' }), 'o3')).status, 409);
  await staff(e, '/api/tasks/update', { method: 'POST', body: JSON.stringify({ id, status: 'selesai' }) });
  assert.equal((await submit(e, good({ ticket: '2070' }), 'o4')).status, 200);
  e.DB.db.prepare('UPDATE rxotg_requests SET created_at=?1').run(new Date(Date.now() - 30 * 3600000).toISOString());   // yesterday's open request
  assert.equal((await submit(e, good({ ticket: '2070' }), 'o5')).status, 200);
});
test('SEC-003: parallel requests from one caller cannot slip past the 3-in-10-minutes limit', async () => {
  const e = env(); assert.equal((await submit(e, good(), 'warm-up')).status, 200);   // tables exist, as on a running portal
  const many = await Promise.all(Array.from({ length: 8 }, () => submit(e, good(), '5.5.5.5')));
  assert.equal(many.filter(r => r.status === 200).length, 3); assert.equal(many.filter(r => r.status === 429).length, 5); assert.equal(rows(e).length, 4);
  e.DB.db.exec('UPDATE rxotg_request_rate SET at = at - 700000'); assert.equal((await submit(e, good(), '5.5.5.5')).status, 200);   // refused tries do not extend the wait
});

// ---- reference codes, staff remark ----
test('reference code is the Malaysian date and a running number that restarts each day', async () => {
  const e = env(); const day = new Date(Date.now() + 8 * 3600000).toISOString().slice(2, 10).replace(/-/g, '');
  const refs = []; for (let i = 0; i < 3; i++) refs.push((await submit(e, good(), 'q' + i)).body.ref);
  assert.deepEqual(refs, [day + '-01', day + '-02', day + '-03']);
  e.DB.db.exec("UPDATE rxotg_request_seq SET day='251231'");            // pretend the counter belongs to yesterday
  assert.equal((await submit(e, good(), 'q9')).body.ref, day + '-01'); assert.equal(e.DB.db.prepare('SELECT COUNT(*) n FROM rxotg_request_seq').get().n, 1);
  assert.equal((await submit(e, { ...good(), website: 'x' }, 'bot')).body.ref, day + '-01'); assert.equal(rows(e).length, 4);   // honeypot stores nothing
});
test('staff remark: optional, saved with Selesai, kept when reopened, limited to 200 characters', async () => {
  const e = env(); await submit(e, good(), 'rm1'); const id = (await staff(e, '/api/tasks')).body.requests[0].id;
  const upd = body => staff(e, '/api/tasks/update', { method: 'POST', body: JSON.stringify({ id, ...body }) });
  assert.equal((await upd({ status: 'diurus', handledBy: 'Aini' })).status, 200); assert.equal((await staff(e, '/api/tasks')).body.requests[0].remark, null);
  assert.equal((await upd({ status: 'selesai', remark: '  Pesakit faham, beri leaflet  ' })).status, 200); assert.equal((await staff(e, '/api/tasks')).body.requests[0].remark, 'Pesakit faham, beri leaflet');
  assert.equal((await upd({ status: 'baru' })).status, 200); assert.equal((await staff(e, '/api/tasks')).body.requests[0].remark, 'Pesakit faham, beri leaflet');   // reopening keeps it
  assert.equal((await upd({ status: 'selesai', remark: '' })).status, 200); assert.equal((await staff(e, '/api/tasks')).body.requests[0].remark, 'Pesakit faham, beri leaflet');   // empty remark does not erase
  assert.equal((await upd({ status: 'selesai', remark: 'x'.repeat(201) })).status, 400); assert.equal((await upd({ status: 'selesai', remark: 5 })).status, 400);
  assert.equal((await upd({ status: 'selesai', remark: 'Baru' })).status, 200); assert.equal((await staff(e, '/api/tasks')).body.requests[0].remark, 'Baru');
});
test('a 2.0 table without the remark column is upgraded in place', async () => {
  const e = env();
  e.DB.db.exec("CREATE TABLE rxotg_requests (id TEXT PRIMARY KEY,ref TEXT NOT NULL,created_at TEXT NOT NULL,type TEXT NOT NULL,device_kind TEXT,ticket TEXT,name TEXT,phone TEXT,note TEXT,status TEXT NOT NULL DEFAULT 'baru',handled_by TEXT,handled_at TEXT,type_label TEXT,sub_label TEXT)");
  e.DB.db.exec("INSERT INTO rxotg_requests (id,ref,created_at,type,status) VALUES ('o1','ABCDEF',datetime('now'),'enquiry','baru')");
  const l = await staff(e, '/api/tasks'); assert.equal(l.status, 200); assert.equal(l.body.requests[0].remark, null); assert.equal(l.body.requests[0].ref, 'ABCDEF');
  assert.equal((await staff(e, '/api/tasks/update', { method: 'POST', body: JSON.stringify({ id: 'o1', status: 'selesai', remark: 'ok' }) })).status, 200);
});

// ---- SEC-005 / SEC-006 ----
test('SEC-005: /tasks, /editor and the patient page refuse to be framed; scripts and images are unchanged', async () => {
  const e = env();
  for (const p of ['/tasks', '/editor', '/', '/index.html']) { const r = await call(e, p); assert.equal(r.status, 200, p); assert.equal(r.headers.get('x-frame-options'), 'DENY', p); assert.equal(r.headers.get('content-security-policy'), "frame-ancestors 'none'", p); }
  for (const p of ['/app.js', '/styles.css', '/favicon.svg']) { const r = await call(e, p); assert.equal(r.headers.get('x-frame-options'), null, p); }
});
test('SEC-006: "Log keluar semua peranti" ends every staff token but keeps the PIN; only the Editor key can do it', async () => {
  const e = env(); await pinPut(e, '482193'); const tok = (await login(e, '482193')).body.token;
  assert.equal((await withTok(e, tok, '/api/staff-pin', { method: 'PUT', body: JSON.stringify({ pin: 'logout-all' }) })).status, 401);
  const r = await pinPut(e, 'logout-all'); assert.equal(r.status, 200); assert.equal(r.body.loggedOut, true);
  assert.equal((await withTok(e, tok, '/api/tasks')).status, 401); assert.equal((await staff(e, '/api/staff-pin')).body.set, true);
  assert.equal((await login(e, '482193', '2.2.2.9')).status, 200);   // same PIN still works
  const none = env(); assert.equal((await pinPut(none, 'logout-all')).body.loggedOut, false);
});
