// Counter card vs QMS re-shows (b8). The card must agree with the last-called list:
// a ticket only "seen again" by the PC never replaces a newer QMS call at that counter.
//   node --test tools/settle.test.mjs        (uses tools/worker-v2.mjs when built, else the shipped Worker)
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const built = path.join(here, 'worker-v2.mjs');
const W = await import(pathToFileURL(fs.existsSync(built) ? built : path.join(here, '../package/RxOTG-Setup-v2.0/Sistem/Baseline/RxOTG-Worker.js')).href);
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
  return { snap, card, state };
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
