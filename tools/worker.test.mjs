// Worker simulation: real R6 (and R5 for comparison) Worker code, D1 replaced by node:sqlite.
import test from 'node:test';
import assert from 'node:assert/strict';
import { D1 } from './d1.mjs';
const R6 = await import('./worker-v2.mjs');
const R5 = await import('./worker-r5.mjs');

const KEY = 'k'.repeat(12) + 'TestKey-0123';
const BASE = 'https://portal.example.dev';
const env = () => ({ DB: new D1(), UPDATE_KEY: KEY });
const req = (path, opt = {}) => new Request(BASE + path, opt);
const json = async r => ({ status: r.status, body: await r.json() });
const owner = n => n.toString(16).padStart(32, '0');
function snap(t = Date.now(), extra = {}) {
  return { schemaVersion: 1, counterMapping: 'physical', queueSession: 'epoch-2026-11-26', observedAt: new Date(t).toISOString(),
    counters: [{ id: '1', open: true, current: '2064', lastCalled: '2064', lastCalledAt: new Date(t - 5000).toISOString() }, { id: '2', open: true, current: null, lastCalled: null, lastCalledAt: null }],
    calls: [{ ticket: '2064', counterId: '1', calledAt: new Date(t - 5000).toISOString(), timeKind: 'called' }], servedTickets: ['2060', '2061'], historyComplete: true, ...extra };
}
const post = (W, e, status, own = owner(1), key = KEY) => W.default.fetch(req('/', { method: 'POST', body: JSON.stringify({ action: 'setStatus', key, owner: own, status }) }), e, {});

test('health reports build 1.13 (legacy marker), release v2.0, protocol 2 and minClient 1', async () => {
  const r = await json(await R6.default.fetch(req('/health'), env(), {}));
  assert.equal(r.body.build, '1.13'); assert.equal(r.body.release, 'v2.0'); assert.equal(r.body.protocol, 2); assert.equal(r.body.minClient, 1);
});
test('patient page allows 6-character ticket input', async () => {
  const html = await (await R6.default.fetch(req('/'), env(), {})).text();
  assert.match(html, /maxlength="6"/);
});
test('happy upload then public status round trip', async () => {
  const e = env(); const s = snap();
  const r = await json(await post(R6, e, s)); assert.equal(r.status, 200); assert.equal(r.body.ok, true);
  const g = await json(await R6.default.fetch(req('/api/status'), e, {}));
  assert.equal(g.body.ok, true); assert.equal(g.body.status.counters[0].current, '2064');
});
test('F-12 wrong key rejected on upload and owner routes, right key accepted', async () => {
  const e = env();
  assert.equal((await post(R6, e, snap(), owner(1), KEY + 'x')).status, 401);
  assert.equal((await R6.default.fetch(req('/api/owner', { headers: { authorization: 'Bearer nope' } }), e, {})).status, 401);
  const ok = await json(await R6.default.fetch(req('/api/owner', { headers: { authorization: 'Bearer ' + KEY } }), e, {}));
  assert.equal(ok.status, 200); assert.equal(typeof ok.body.serverTimeMs, 'number'); assert.equal(ok.body.release, 'v2.0');
});
test('F-04 clock skew is named (PC fast and PC slow); 20 s fast still accepted', async () => {
  const e = env();
  const fast = await json(await post(R6, e, snap(Date.now() + 60000)));
  assert.equal(fast.status, 409); assert.equal(fast.body.error, 'CLOCK_SKEW'); assert.ok(Math.abs(fast.body.skewSeconds - 60) <= 1);
  const slow = await json(await post(R6, e, snap(Date.now() - 120000)));
  assert.equal(slow.body.error, 'CLOCK_SKEW'); assert.ok(Math.abs(slow.body.skewSeconds + 120) <= 1);
  const ok = await json(await post(R6, e, snap(Date.now() + 20000))); assert.equal(ok.body.ok, true);
  // R5 behaviour for comparison: generic errors only.
  const r5 = await json(await post(R5, env(), snap(Date.now() + 60000))); assert.equal(r5.body.error, 'Invalid status data');
});
test('F-05 3,000 served tickets survive the round trip (R5 kept 1,000)', async () => {
  const served = Array.from({ length: 3000 }, (_, i) => String(1000 + i));
  for (const [W, want] of [[R6, 3000], [R5, 1000]]) {
    const e = env(); await post(W, e, snap(Date.now(), { servedTickets: served }));
    const g = await json(await W.default.fetch(req('/api/status'), e, {}));
    assert.equal(g.body.status.servedTickets.length, want);
  }
});
test('ownership: busy, release, retired, older observation', async () => {
  const e = env(); const t = Date.now();
  assert.equal((await json(await post(R6, e, snap(t), owner(1)))).body.ok, true);
  assert.equal((await json(await post(R6, e, snap(t + 1000), owner(2)))).body.error, 'OWNER_BUSY');
  const rel = await R6.default.fetch(req('/api/owner/release', { method: 'POST', headers: { authorization: 'Bearer ' + KEY }, body: JSON.stringify({ owner: owner(1) }) }), e, {});
  assert.equal(rel.status, 200);
  assert.equal((await json(await post(R6, e, snap(t + 2000), owner(2)))).body.ok, true);
  assert.equal((await json(await post(R6, e, snap(t + 3000), owner(1)))).body.error, 'INSTANCE_RETIRED');
  assert.equal((await json(await post(R6, e, snap(t - 10000), owner(2)))).body.error, 'Older observation rejected');
  assert.equal((await json(await post(R6, e, snap(t), 'bad'))).status, 426);
});

// F-10 link-icon gate. fetch is mocked: no network.
const realFetch = globalThis.fetch;
test('F-10 icon lookup: unpublished URL refused without key, published or keyed allowed', async () => {
  let fetched = [];
  globalThis.fetch = async url => { fetched.push(String(url)); return new Response('<html><head><link rel="icon" href="/i.png"></head>', { status: 200 }); };
  try {
    const e = env();
    const q = (u, h = {}) => R6.default.fetch(req('/api/link-icon?url=' + encodeURIComponent(u), { headers: h }), e, {});
    assert.equal((await q('https://evil.example.org/x')).status, 403);
    assert.equal(fetched.length, 0);
    const pub = await json(await q('https://www.youtube.com/@programperkhidmatanfarmasi'));
    assert.equal(pub.status, 200); assert.ok(pub.body.icons.length >= 1);
    assert.equal((await q('https://evil.example.org/x', { authorization: 'Bearer ' + KEY })).status, 200);
    assert.equal((await q('https://evil.example.org/x', { authorization: 'Bearer wrong' })).status, 403);
    const opt = await R6.default.fetch(req('/api/link-icon', { method: 'OPTIONS' }), e, {});
    assert.match(opt.headers.get('access-control-allow-headers'), /Authorization/);
    // R5: no gate.
    assert.equal((await R5.default.fetch(req('/api/link-icon?url=' + encodeURIComponent('https://evil.example.org/x')), env(), {})).status, 200);
  } finally { globalThis.fetch = realFetch; }
});

const jpeg = (w = 16, h = 16) => new Uint8Array([0xff, 0xd8, 0xff, 0xc0, 0x00, 0x11, 0x08, h >> 8, h & 255, w >> 8, w & 255, 3, 1, 0x11, 0, 2, 0x11, 0, 3, 0x11, 0, 0xff, 0xd9]);
test('editor: load, save, revision conflict, image upload, publish, public media', async () => {
  const e = env(); const auth = { authorization: 'Bearer ' + KEY };
  assert.equal((await R6.default.fetch(req('/api/link-editor'), e, {})).status, 401);
  const g = await json(await R6.default.fetch(req('/api/link-editor', { headers: auth }), e, {}));
  assert.equal(g.body.ok, true); assert.equal(g.body.revision, 0);
  const content = g.body.content;
  const bad = await R6.default.fetch(req('/api/link-editor/image', { method: 'POST', headers: auth, body: new Uint8Array([1, 2, 3]) }), e, {});
  assert.equal(bad.status, 400);
  const up = await json(await R6.default.fetch(req('/api/link-editor/image', { method: 'POST', headers: auth, body: jpeg() }), e, {}));
  assert.equal(up.body.ok, true);
  content.carousels[0].items[0].image = up.body.image;
  const put = await json(await R6.default.fetch(req('/api/link-editor', { method: 'PUT', headers: auth, body: JSON.stringify({ revision: 0, content }) }), e, {}));
  assert.equal(put.body.ok, true); assert.equal(put.body.revision, 1);
  const stale = await R6.default.fetch(req('/api/link-editor', { method: 'PUT', headers: auth, body: JSON.stringify({ revision: 0, content }) }), e, {});
  assert.equal(stale.status, 409);
  const pub = await json(await R6.default.fetch(req('/api/promo-content'), e, {}));
  assert.equal(pub.body.content.carousels[0].items[0].image, up.body.image);
  const media = await R6.default.fetch(req(up.body.image), e, {});
  assert.equal(media.status, 200); assert.equal(media.headers.get('content-type'), 'image/jpeg');
  const badUrl = structuredClone(content); badUrl.sections[0].links[0].url = 'http://insecure.example.com';
  assert.equal((await R6.default.fetch(req('/api/link-editor', { method: 'PUT', headers: auth, body: JSON.stringify({ revision: 1, content: badUrl }) }), e, {})).status, 400);
});

// Regression: R5 and R6 must classify every ticket the same (served lists <= 1,000).
test('regression: 3,000 random snapshots x tickets classify identically in R5 and R6', () => {
  let seed = 7; const rnd = () => (seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648;
  const cfg = { counterMode: 'auto', counters: [] }; const now = Date.now(); let compared = 0;
  for (let n = 0; n < 3000; n++) {
    const tk = () => String(1000 + Math.floor(rnd() * 3000));
    const counters = Array.from({ length: 1 + Math.floor(rnd() * 5) }, (_, i) => ({ id: String(i + 1), open: rnd() > 0.2, current: rnd() > 0.4 ? tk() : null, lastCalled: rnd() > 0.5 ? tk() : null, lastCalledAt: new Date(now - rnd() * 60000).toISOString() }));
    const payload = { status: { counterMapping: 'physical', queueSession: 's', observedAt: new Date(now - rnd() * 100000).toISOString(), counters, calls: Array.from({ length: Math.floor(rnd() * 10) }, () => ({ ticket: tk(), counterId: String(1 + Math.floor(rnd() * counters.length)), calledAt: new Date(now - rnd() * 60000).toISOString() })), servedTickets: Array.from({ length: Math.floor(rnd() * 50) }, tk), historyComplete: rnd() > 0.3 } };
    const a = R5.normaliseSnapshot(payload, cfg, now), b = R6.normaliseSnapshot(payload, cfg, now);
    assert.deepEqual(a, b);
    for (let k = 0; k < 5; k++) { const t = tk(); assert.deepEqual(R5.ticketState(t, a, now), R6.ticketState(t, b, now)); compared++; }
  }
  assert.equal(compared, 15000);
});
