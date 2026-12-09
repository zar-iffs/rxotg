// Counter card and last-called list vs QMS re-shows (b8, window in b9). A ticket only seen again by the PC
// 0 to 140 s after its own call at that counter is the same call (ignored); any other sighting is a recall and shows.
//   node --test tools/settle.test.mjs        (uses tools/worker-v2.mjs when built, else the shipped Worker)
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const built = path.join(here, 'worker-v2.mjs');
const file = fs.existsSync(built) ? built : path.join(here, '../package/RxOTG-Setup-v2.0/Sistem/Baseline/RxOTG-Worker.js');
const W = await import(pathToFileURL(file).href);
// The list rule lives in the browser's app.js asset: take callsForDisplay from it as shipped.
const appJs = Buffer.from(fs.readFileSync(file, 'utf8').match(/"\/app\.js":\{"base64":"([A-Za-z0-9+/=]+)"/)[1], 'base64').toString('utf8');
const fnSrc = (() => { const i = appJs.indexOf('function callsForDisplay('); let d = 0, j = appJs.indexOf('{', i);
  for (; j < appJs.length; j++) { if (appJs[j] === '{') d++; else if (appJs[j] === '}' && --d === 0) break; } return appJs.slice(i, j + 1); })();
const callsForDisplay = new Function('effectiveCalls', fnSrc + '; return callsForDisplay;')(W.effectiveCalls);
const NOW = Date.parse('2026-12-08T05:10:00Z');
const at = hms => new Date(Date.parse('2026-12-08T' + hms + '+08:00')).toISOString();
const called = (ticket, counterId, hms) => ({ ticket, counterId, calledAt: at(hms), timeKind: 'called' });
const seen = (ticket, counterId, hms) => ({ ticket, counterId, calledAt: at(hms), timeKind: 'observed' });
// Build a snapshot exactly as the Bridge reports it, then normalise and settle as the browser does.
function view(counters, calls, served = []) {
  const status = { observedAt: new Date(NOW - 1000).toISOString(), counterMapping: 'physical', queueSession: 'q', historyComplete: true,
    counters: counters.map(([id, current, lastCalled, hms]) => ({ id, open: true, current, lastCalled, lastCalledAt: hms ? at(hms) : null })),
    calls: [...calls].sort((a, b) => Date.parse(b.calledAt) - Date.parse(a.calledAt)), servedTickets: served };
  const snap = W.settleCounters(W.normaliseSnapshot({ status, receivedAt: status.observedAt }, { counterMode: 'auto', counters: [] }, NOW));
  const card = id => { const c = snap.counters.find(x => x.id === id); return c.current || c.lastCalled; };
  const state = t => { const r = W.ticketState(t, snap, NOW); return r.kind + (r.counterId ? '@' + r.counterId : ''); };
  const list = () => callsForDisplay(snap.calls).map(c => c.ticket + '@' + c.counterId);
  return { snap, card, state, list };
}

test('8 Dec 12:52-12:55: 2082 seen again after 2083 keeps the card on 2083', () => {
  const calls = [called('2082', '1', '12:52:49'), called('2083', '1', '12:53:15'), seen('2082', '1', '12:54:51'), called('2084', '2', '12:55:23')];
  // While QMS shows 2082 on Kaunter 1 again (current) and after it clears (last called only)
  for (const k1 of [['1', '2082', '2082', '12:54:51'], ['1', null, '2082', '12:54:51']]) {
    const v = view([k1, ['2', null, '2084', '12:55:23']], calls, ['2082', '2083', '2084']);
    assert.equal(v.card('1'), '2083'); assert.equal(v.card('2'), '2084');
    assert.equal(v.state('2083'), 'called@1', 'the patient at the counter is not told "missed"');
    assert.equal(v.state('2082'), 'missed');
    assert.equal(v.state('2085'), 'near');
  }
});
test('every re-show pattern seen on 8 Dec (about 122 s after the call) is ignored once a newer call exists', () => {
  const pairs = [['2068', '12:05:45', '12:07:48'], ['2069', '12:06:23', '12:08:25'], ['2072', '12:17:31', '12:19:33'], ['2077', '12:34:04', '12:36:06'], ['2079', '12:44:01', '12:46:02'], ['2080', '12:44:49', '12:46:51']];
  for (const [t, c, s] of pairs) {
    const next = String(Number(t) + 1);
    const v = view([['1', t, t, s]], [called(t, '1', c), called(next, '1', c.slice(0, 6) + '59'), seen(t, '1', s)]);
    assert.equal(v.card('1'), next, t);
  }
});
test('real recall that QMS records (new call time) shows the older ticket', () => {
  const v = view([['1', '2082', '2082', '12:54:51']], [called('2082', '1', '12:52:49'), called('2083', '1', '12:53:15'), called('2082', '1', '12:54:51')]);
  assert.equal(v.card('1'), '2082'); assert.equal(v.state('2082'), 'called@1');
});
test('real recall within 60 s that QMS records still shows (no list-style merging on the card)', () => {
  const v = view([['1', '2082', '2082', '12:53:30']], [called('2082', '1', '12:52:49'), called('2083', '1', '12:53:15'), called('2082', '1', '12:53:30')]);
  assert.equal(v.card('1'), '2082');
});
test('recall of the latest number (no new record) shows, as before', () => {
  const v = view([['1', '2083', '2083', '12:55:17']], [called('2082', '1', '12:52:49'), called('2083', '1', '12:53:15'), seen('2083', '1', '12:55:17')]);
  assert.equal(v.card('1'), '2083'); assert.equal(v.state('2083'), 'called@1');
});
test('a new call seen before QMS records it shows at once', () => {
  const v = view([['1', '2084', '2084', '12:55:20']], [called('2082', '1', '12:52:49'), called('2083', '1', '12:53:15'), seen('2084', '1', '12:55:20')]);
  assert.equal(v.card('1'), '2084'); assert.equal(v.state('2084'), 'called@1');
});
test('an older ticket shown at a different counter is not confirmed there, so it shows', () => {
  const v = view([['1', null, '2083', '12:53:15'], ['2', '2082', '2082', '12:55:00']], [called('2082', '1', '12:52:49'), called('2083', '1', '12:53:15'), seen('2082', '2', '12:55:00')]);
  assert.equal(v.card('1'), '2083'); assert.equal(v.card('2'), '2082');
});
test('history not yet loaded (no QMS records) changes nothing', () => {
  const v = view([['1', '2082', '2082', '12:54:51']], [seen('2082', '1', '12:54:51')]);
  assert.equal(v.card('1'), '2082');
});
test('rapid call-done-call-done for one patient, then re-shows: card follows the newest call each time', () => {
  const calls = [called('2090', '1', '13:00:00'), called('2091', '1', '13:00:08'), called('2092', '1', '13:00:15')];
  assert.equal(view([['1', null, '2092', '13:00:15']], calls).card('1'), '2092');
  for (const [t, s] of [['2090', '13:02:02'], ['2091', '13:02:10'], ['2092', '13:02:17']]) {
    const v = view([['1', t, t, s]], [...calls, seen(t, '1', s)]);
    assert.equal(v.card('1'), '2092', 're-show of ' + t);
  }
});
test('no calls array or no counters: returned unchanged', () => {
  assert.equal(W.settleCounters(null), null);
  const s = { counters: [], calls: [] }; assert.deepEqual(W.settleCounters(s), s);
});

// ---- b9: 140-second window ----
test('b9 today: 2082, 2083, then 2082 seen again at 122 s: card 2083, list has each call once', () => {
  const v = view([['1', '2082', '2082', '12:54:51']], [called('2082', '1', '12:52:49'), called('2083', '1', '12:53:15'), seen('2082', '1', '12:54:51')], ['2082', '2083']);
  assert.equal(v.card('1'), '2083'); assert.deepEqual(v.list(), ['2083@1', '2082@1']);
  assert.equal(v.state('2083'), 'called@1'); assert.equal(v.state('2082'), 'missed');
});
test('b9 early re-show at 60 s is ignored too', () => {
  const v = view([['1', '2082', '2082', '12:53:49']], [called('2082', '1', '12:52:49'), called('2083', '1', '12:53:15'), seen('2082', '1', '12:53:49')]);
  assert.equal(v.card('1'), '2083'); assert.deepEqual(v.list(), ['2083@1', '2082@1']);
});
test('b9 edge: 140 s is the same call, 141 s is a recall', () => {
  const base = [called('2082', '1', '12:52:49'), called('2083', '1', '12:53:15')];
  const a = view([['1', '2082', '2082', '12:55:09']], [...base, seen('2082', '1', '12:55:09')]);
  assert.equal(a.card('1'), '2083'); assert.deepEqual(a.list(), ['2083@1', '2082@1']);
  const b = view([['1', '2082', '2082', '12:55:10']], [...base, seen('2082', '1', '12:55:10')]);
  assert.equal(b.card('1'), '2082'); assert.deepEqual(b.list(), ['2082@1', '2083@1', '2082@1']);
});
test('b9 recall of the latest ticket shows on card and as before in the list', () => {
  const v = view([['1', '2083', '2083', '12:58:00']], [called('2082', '1', '12:52:49'), called('2083', '1', '12:53:15'), seen('2083', '1', '12:58:00')]);
  assert.equal(v.card('1'), '2083'); assert.equal(v.list()[0], '2083@1'); assert.equal(v.state('2083'), 'called@1');
});
test('b9 recall (typed with random) 10 minutes later shows on card and list; its own re-show 122 s later is ignored', () => {
  const calls = [called('2082', '1', '12:52:49'), called('2083', '1', '12:53:15'), seen('2082', '1', '13:02:49')];
  const v = view([['1', '2082', '2082', '13:02:49']], calls);
  assert.equal(v.card('1'), '2082'); assert.deepEqual(v.list(), ['2082@1', '2083@1', '2082@1']);
  assert.equal(v.state('2082'), 'called@1'); assert.equal(v.state('2083'), 'missed');
  const w = view([['1', '2082', '2082', '13:04:51']], [...calls, called('2084', '1', '13:03:30'), seen('2082', '1', '13:04:51')]);
  assert.equal(w.card('1'), '2084'); assert.deepEqual(w.list(), ['2084@1', '2082@1', '2083@1', '2082@1']);
});
test('b9 different counters: a number called at Kaunter 1 and later shown at Kaunter 2 shows at Kaunter 2', () => {
  const v = view([['1', null, '2083', '12:53:15'], ['2', '2082', '2082', '12:54:51']], [called('2082', '1', '12:52:49'), called('2083', '1', '12:53:15'), seen('2082', '2', '12:54:51')]);
  assert.equal(v.card('1'), '2083'); assert.equal(v.card('2'), '2082'); assert.deepEqual(v.list(), ['2082@2', '2083@1', '2082@1']);
});
test('b9 same ticket called twice by QMS 3 minutes apart: both calls listed, each re-show ignored', () => {
  const calls = [called('2082', '1', '12:52:49'), called('2083', '1', '12:53:15'), seen('2082', '1', '12:54:51'), called('2082', '1', '12:55:49'), called('2084', '1', '12:56:10'), seen('2082', '1', '12:57:51')];
  const v = view([['1', '2082', '2082', '12:57:51']], calls);
  assert.equal(v.card('1'), '2084'); assert.deepEqual(v.list(), ['2084@1', '2082@1', '2083@1', '2082@1']);
});
test('b9 rapid call-done-call-done: list keeps three calls, re-shows add nothing', () => {
  const calls = [called('2090', '1', '13:00:00'), called('2091', '1', '13:00:08'), called('2092', '1', '13:00:15'), seen('2090', '1', '13:02:02'), seen('2091', '1', '13:02:10'), seen('2092', '1', '13:02:17')];
  const v = view([['1', '2092', '2092', '13:02:17']], calls);
  assert.equal(v.card('1'), '2092'); assert.deepEqual(v.list(), ['2092@1', '2091@1', '2090@1']);
});
test('b9 PC sees a call up to 60 s before QMS records it (clock difference): one list entry', () => {
  const v = view([['1', null, '2083', '12:53:15']], [called('2082', '1', '12:52:49'), seen('2083', '1', '12:52:40'), called('2083', '1', '12:53:15')]);
  assert.equal(v.card('1'), '2083'); assert.deepEqual(v.list(), ['2083@1', '2082@1']);
});
test('busy clinic: 45 calls on 3 counters, history keeps 30; an early ticket still reads "sudah dipanggil"', () => {
  const calls = [], served = [];
  for (let i = 0; i < 45; i++) { const t = String(2001 + i), s = 12 * 3600 + i * 20, hms = [Math.floor(s / 3600), Math.floor(s / 60) % 60, s % 60].map(n => String(n).padStart(2, '0')).join(':');
    calls.push(called(t, String(1 + (i % 3)), hms)); served.push(t); }
  const kept = [...calls].reverse().slice(0, 30);            // what the Bridge and Worker keep
  const v = view([['1', null, '2043', '12:14:00'], ['2', null, '2044', '12:14:20'], ['3', null, '2045', '12:14:40']], kept, served);
  assert.equal(v.state('2001'), 'missed', 'dropped from history but in the day\'s served list');
  assert.equal(v.state('2015'), 'missed'); assert.equal(v.state('2044'), 'called@2');
  assert.equal(v.state('2046'), 'near'); assert.equal(v.state('2050'), 'waiting');
  // Without the served list (only if QMS never listed the call), an old called ticket would read "belum dipanggil".
  assert.equal(view([['1', null, '2043', '12:14:00']], kept, []).state('2001'), 'waiting');
});
