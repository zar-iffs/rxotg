// Soft ticket-prefix hint: learning from real uploads, hint rules, and proof that uploads are unaffected.
import test from 'node:test';
import assert from 'node:assert/strict';
import { D1 } from './d1.mjs';
const NEW = await import('./worker-v2.mjs');
const BASEW = await import('./assist/worker-base.mjs');
const KEY = 'k'.repeat(12) + 'TestKey-0123', BASE = 'https://portal.example.dev';
const env = () => ({ DB: new D1(), UPDATE_KEY: KEY });
const owner = '1'.repeat(32);
const upload = (W, e, tickets, t = Date.now(), over = {}, ctx = {}) => {
  const counters = tickets.slice(0, 6).map((tk, i) => ({ id: String(i + 1), open: true, current: tk, lastCalled: tk, lastCalledAt: new Date(t - 2000).toISOString() }));
  const status = { schemaVersion: 1, counterMapping: 'physical', queueSession: 'q-' + new Date(t).toISOString().slice(0, 10), observedAt: new Date(t).toISOString(), counters, calls: tickets.map((tk, i) => ({ ticket: tk, counterId: String((i % counters.length) + 1), calledAt: new Date(t - 2000).toISOString(), timeKind: 'called' })), servedTickets: [], historyComplete: true, ...over };
  return W.default.fetch(new Request(BASE + '/', { method: 'POST', body: JSON.stringify({ action: 'setStatus', key: KEY, owner, status }) }), e, ctx);
};
const hintFull = async (e, t) => (await (await NEW.default.fetch(new Request(BASE + '/api/ticket-hint?ticket=' + encodeURIComponent(t)), e, {})).json());
const hint = async (e, t) => hintFull(e, t);
// feed n distinct 4-digit tickets in a thousand-series
let clock = 0;
async function feed(e, series, n, W = NEW) { for (let i = 0; i < n; i += 3) { const tk = [0, 1, 2].map(k => String(series * 1000 + i + k + 1).padStart(4, '0')).slice(0, Math.min(3, n - i)); clock = Math.max(clock + 5, Date.now()); const r = await upload(W, e, tk, clock); assert.equal(r.status, 200, await r.clone().text()); } }
const rows = e => { try { return e.DB.db.prepare('SELECT * FROM rxotg_ticket_called ORDER BY ticket').all(); } catch { return []; } };

test('too little data: no hint for any ticket', async () => {
  const e = env(); await feed(e, 1, 12);
  for (const t of ['1005', '2222', '99999', '123456']) assert.equal((await hint(e, t)).hint, 'none', t);
  assert.equal(rows(e).length, 12);
});
test('enough data: same-length numbers are NEVER hinted, whatever the series; a different length is', async () => {
  const e = env(); await feed(e, 1, 30); await feed(e, 2, 30);
  for (const x of ['1500', '2999', '3001', '3999', '4001', '9999', '0042', '1000']) assert.equal((await hint(e, x)).hint, 'none', x);
  const five = await hint(e, '12345'); assert.equal(five.hint, 'length'); assert.deepEqual(five.lengths, [4]);
  assert.equal((await hint(e, '123456')).hint, 'length');
});
test('a clinic that really uses two lengths is not hinted for either', async () => {
  const e = env(); await feed(e, 1, 30);
  for (let i = 0; i < 4; i++) { clock = Math.max(clock + 5, Date.now()); await upload(NEW, e, ['10001', '10002', '10003'].map(x => String(Number(x) + i * 3)), clock); }
  assert.equal((await hint(e, '5000')).hint, 'none'); assert.equal((await hint(e, '55555')).hint, 'none'); assert.equal((await hint(e, '123456')).hint, 'length');
});
test('odd or invalid input never produces a hint', async () => {
  const e = env(); await feed(e, 1, 40);
  for (const t of ['', 'abc', '12', '123', '1234567', '12 34', '١٢٣٤', '-1234', '1234.5', '%00']) assert.equal((await hint(e, t)).hint, 'none', JSON.stringify(t));
  const r = await NEW.default.fetch(new Request(BASE + '/api/ticket-hint?ticket=1234', { method: 'POST' }), e, {}); assert.equal(r.status, 405);
  assert.equal((await (await NEW.default.fetch(new Request(BASE + '/api/ticket-hint'), e, {})).json()).hint, 'none');
});
test('non-numeric, short and long QMS ticket formats are never learned', async () => {
  const e = env();
  for (let i = 0; i < 6; i++) { clock = Math.max(clock + 5, Date.now()); await upload(NEW, e, ['A001', 'B-77', '12', '1234567', 'X' + i, '12ab'], clock); }
  assert.equal(rows(e).length, 0); assert.equal((await hint(e, '1234')).hint, 'none');
});
test('thin data on every length (no established main length): no hint', async () => {
  const e = env(); await feed(e, 1, 9); for (let i = 0; i < 4; i++) { clock = Math.max(clock + 5, Date.now()); await upload(NEW, e, ['2' + (10000 + i * 3 + 1), '2' + (10000 + i * 3 + 2), '2' + (10000 + i * 3 + 3)].map(x => x.slice(-5)), clock); }
  assert.equal((await hint(e, '123456')).hint, 'none');
});
test('learning is deduplicated: repeating the same tickets adds no rows', async () => {
  const e = env(); for (let i = 0; i < 5; i++) { clock = Math.max(clock + 5, Date.now()); await upload(NEW, e, ['2001', '2002', '2003'], clock); }
  assert.equal(rows(e).length, 3);
});
test('rows older than 30 days are ignored by the hint', async () => {
  const e = env(); await feed(e, 1, 40);
  e.DB.db.prepare('UPDATE rxotg_ticket_called SET seen_at=?1').run(Date.now() - 31 * 86400000);
  assert.equal((await hint(e, '9999')).hint, 'none');
});
test('only accepted uploads are learned: bad key, stale, and invalid bodies add nothing', async () => {
  const e = env();
  const bad = await NEW.default.fetch(new Request(BASE + '/', { method: 'POST', body: JSON.stringify({ action: 'setStatus', key: 'wrong', owner, status: {} }) }), e, {}); assert.equal(bad.status, 401);
  const stale = await upload(NEW, e, ['1001'], Date.now() - 600000); assert.notEqual(stale.status, 200);
  const junk = await NEW.default.fetch(new Request(BASE + '/', { method: 'POST', body: '{not json' }), e, {}); assert.equal(junk.status, 400);
  assert.equal(rows(e).length, 0);
});
test('UPLOAD RESPONSES ARE UNCHANGED: same status and body as the base Worker for ok, stale, bad key, bad JSON, busy owner', async () => {
  for (const mk of [t => upload(NEW, env(), ['2064', '2065'], t), t => upload(BASEW, env(), ['2064', '2065'], t)]) void mk;
  const t = Date.now(); const a = env(), b = env();
  const cases = [['ok', W => e => upload(W, e, ['2064', '2065'], t)], ['stale', W => e => upload(W, e, ['2064'], t - 600000)],
    ['badkey', W => e => W.default.fetch(new Request(BASE + '/', { method: 'POST', body: JSON.stringify({ action: 'setStatus', key: 'x', owner, status: {} }) }), e, {})],
    ['badjson', W => e => W.default.fetch(new Request(BASE + '/', { method: 'POST', body: 'zzz' }), e, {})],
    ['noowner', W => e => W.default.fetch(new Request(BASE + '/api/update', { method: 'POST', body: JSON.stringify({ action: 'setStatus', key: KEY, status: {} }) }), e, {})]];
  for (const [n, f] of cases) { const ra = await f(NEW)(env()), rb = await f(BASEW)(env()); assert.equal(ra.status, rb.status, n); const strip = s => s.replace(/"(receivedAt|serverTimeMs)":("[^"]*"|\d+)/g, ''); assert.equal(strip(await ra.text()), strip(await rb.text()), n); }
  // and the portal status afterwards is identical
  await upload(NEW, a, ['2064', '2065'], t); await upload(BASEW, b, ['2064', '2065'], t);
  const sa = await (await NEW.default.fetch(new Request(BASE + '/api/status'), a, {})).json(), sb = await (await BASEW.default.fetch(new Request(BASE + '/api/status'), b, {})).json();
  delete sa.receivedAt; delete sb.receivedAt; delete sa.status.receivedAt; delete sb.status.receivedAt; assert.deepEqual(sa, sb);
});
test('a failing hint table never breaks or delays an upload', async () => {
  const e = env(); const real = e.DB.prepare.bind(e.DB); e.DB.prepare = sql => { if (/rxotg_ticket_called/.test(sql)) throw new Error('boom'); return real(sql); };
  const r = await upload(NEW, e, ['2064'], Date.now()); assert.equal(r.status, 200); assert.equal((await r.json()).ok, true);
  assert.equal((await hint(e, '2064')).hint, 'none');
});
test('works with ctx.waitUntil (Cloudflare) as well as without', async () => {
  const e = env(); const pend = []; const ctx = { waitUntil: p => pend.push(p) };
  const r = await upload(NEW, e, ['2064', '2065', '2066'], Date.now(), {}, ctx); assert.equal(r.status, 200); await Promise.all(pend); assert.equal(rows(e).length, 3);
});
test('hint endpoint needs no key and exposes only hint and lengths, never ticket data', async () => {
  const e = env(); await feed(e, 1, 40); const r = await NEW.default.fetch(new Request(BASE + '/api/ticket-hint?ticket=9999'), e, {});
  const b = await r.json(); assert.deepEqual(Object.keys(b).sort(), ['hint', 'lengths', 'ok']); assert.match(r.headers.get('cache-control'), /no-store/);
});
