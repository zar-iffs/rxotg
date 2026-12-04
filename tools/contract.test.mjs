// Change control for the PC-to-Worker contract and the calling rules (see docs/CONTRACT.md).
//   node --test tools/contract.test.mjs                 checks the constants and the pinned core regions
//   CONTRACT_UPDATE=1 node tools/contract.test.mjs      re-pins after a deliberate change (refuses unless the matching number was raised)
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { D1 } from './d1.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const pkgCandidates = ['../package/RxOTG-Setup-v2.0', '../package/RxOTG-Setup-v2.0'].map(p => path.join(here, p));
const PKG = pkgCandidates.find(p => fs.existsSync(path.join(p, 'Sistem', 'Baseline', 'RxOTG-Controller.ps1')));
assert.ok(PKG, 'package folder not found');
const BASE = path.join(PKG, 'Sistem', 'Baseline');
const read = p => fs.readFileSync(p, 'utf8').replace(/^﻿/, '').replace(/\r\n/g, '\n');
const sha = s => crypto.createHash('sha256').update(s, 'utf8').digest('hex');

const shipped = read(path.join(BASE, 'RxOTG-Worker.js'));
const builtPath = path.join(here, 'worker-v2.mjs'); // present after build-assist.py; a clean checkout compares against the shipped file
const workerSrc = fs.existsSync(builtPath) ? read(builtPath) : shipped;
const controller = read(path.join(BASE, 'RxOTG-Controller.ps1'));
const uploader = read(path.join(BASE, 'RxOTG-Uploader.ps1'));
const bridgeRaw = fs.readFileSync(path.join(BASE, 'RxOTG-Bridge-Automated.ps1'));
const setup = read(path.join(PKG, 'Sistem', 'Setup-RxOTG.ps1'));

const num = (src, re, what) => { const m = re.exec(src); assert.ok(m, 'cannot find ' + what); return Number(m[1]); };
const W = { protocol: num(workerSrc, /RXOTG_PROTOCOL = (\d+);/, 'Worker protocol'), minClient: num(workerSrc, /RXOTG_MIN_CLIENT = (\d+);/, 'Worker minClient') };
const uiRules = /uiRules:'([^']+)'/.exec(workerSrc)?.[1];
const C = { protocol: num(controller, /\$RxOTGProtocol = (\d+)/, 'Controller protocol'), minWorker: num(controller, /\$RxOTGMinWorkerProtocol = (\d+)/, 'Controller min Worker protocol') };
const U = { protocol: num(uploader, /\$RxOTGProtocol = (\d+)/, 'Uploader protocol') };

// ---- extraction helpers (deterministic, not parsers) ----
const between = (src, start, end) => { const i = src.indexOf(start); assert.ok(i >= 0, 'marker not found: ' + start.slice(0, 60)); const j = src.indexOf(end, i + start.length); assert.ok(j > i, 'end marker not found: ' + end.slice(0, 60)); return src.slice(i, j + end.length); };
const fnBody = (src, sig) => { const i = src.indexOf(sig); assert.ok(i >= 0, 'function not found: ' + sig); let d = 0, k = src.indexOf('{', i); for (let p = k; p < src.length; p++) { if (src[p] === '{') d++; else if (src[p] === '}') { d--; if (d === 0) return src.slice(i, p + 1); } } throw Error('unbalanced: ' + sig); };
const asset = p => { const m = new RegExp('"' + p.replace(/[.*+?^${}()|[\]\\\/]/g, '\\$&') + '":\\{"base64":"([A-Za-z0-9+/=]+)"').exec(workerSrc); assert.ok(m, 'asset not found: ' + p); return Buffer.from(m[1], 'base64').toString('utf8'); };

const regions = () => ({
  a1: {
    'worker: owner lease, commitOwned, setStatus upload, read-back': sha(between(workerSrc, ' async function leaseTables', ' return {async fetch(request,env){') + between(workerSrc, "if(request.method==='POST' && (url.pathname==='/'||url.pathname==='/api/update')){", 'counterMapping:status.counterMapping});\n   }') + between(workerSrc, "if(request.method==='GET'&&url.pathname==='/api/status'){", "stale,receivedAt:row.received_at,status});\n   }")),
    'worker: normaliseSnapshot and stale limit': sha(fnBody(workerSrc, 'function normaliseSnapshot') + /STALE_MS = \d+/.exec(workerSrc)?.[0]),
    'uploader: status validation and upload body': sha(between(uploader, 'if ($status.schemaVersion -ne 1', '$counterIds[$id] = $true\n        }') + between(uploader, '$body = @{', '| ConvertTo-Json -Compress -Depth 10')),
    'controller: owner start check, ownership confirm, release': sha(fnBody(controller, 'function Test-OwnerBeforeStart') + fnBody(controller, 'function Confirm-LocalOwner') + fnBody(controller, 'function Release-PortalOwner')),
    'bridge: whole file (status builder, mapping, calls)': crypto.createHash('sha256').update(bridgeRaw).digest('hex'),
  },
  a2: {
    'queue.js: normaliseSnapshot, ticketState (called/near/waiting/missed)': sha(asset('/queue.js')),
    'counter-focus.js: automatic counter and the 12 s idle rule': sha(asset('/counter-focus.js')),
    'app.js: last-called list (callsForDisplay)': sha(fnBody(asset('/app.js'), 'function callsForDisplay')),
  },
});

const pinsPath = path.join(here, 'contract-pins.json');
const current = { protocol: W.protocol, minClient: W.minClient, uiRules, ...regions() };

if (process.env.CONTRACT_UPDATE) {
  const old = fs.existsSync(pinsPath) ? JSON.parse(fs.readFileSync(pinsPath, 'utf8')) : null;
  if (old) {
    const a1Changed = JSON.stringify(old.a1) !== JSON.stringify(current.a1), a2Changed = JSON.stringify(old.a2) !== JSON.stringify(current.a2);
    if (a1Changed && old.protocol === current.protocol) { console.error('A1 (PC-to-Worker contract) changed but RXOTG_PROTOCOL was not raised. Raise it, or revert the change.'); process.exit(1); }
    if (a2Changed && old.uiRules === current.uiRules) { console.error("A2 (calling display rules) changed but uiRules ('" + uiRules + "') was not raised. Raise it, or revert the change."); process.exit(1); }
  }
  fs.writeFileSync(pinsPath, JSON.stringify(current, null, 2) + '\n'); console.log('pins written'); process.exit(0);
}

test('contract numbers agree across Worker, Controller, Uploader and Setup', () => {
  assert.ok(Number.isInteger(W.protocol) && W.protocol >= 1 && Number.isInteger(W.minClient) && W.minClient >= 1);
  assert.ok(W.minClient <= W.protocol, 'minClient cannot be above the Worker protocol');
  assert.ok(C.protocol >= W.minClient, 'this Controller is older than the Worker minClient: it would refuse to start');
  assert.ok(W.protocol >= C.minWorker, 'this Worker is older than the Controller minimum: it would refuse to start');
  assert.equal(U.protocol, C.protocol, 'Uploader and Controller ship in one folder and must carry the same protocol');
  assert.equal(C.protocol, W.protocol, 'the shipped 2.0 package and the 2.0 Worker are built together');
  const m = /\$proto=if\(\$null -ne \$h\.protocol\)\{\[int\]\$h\.protocol\}else\{1\}\s*if\(\$proto -lt (\d+)\)/.exec(setup);
  assert.ok(m, 'Setup portal check not found'); assert.ok(Number(m[1]) <= W.protocol, 'Setup demands a newer protocol than the Worker has');
});
test('build is the frozen legacy marker (1.13 launchers refuse any other value); release is the visible version', async () => {
  assert.match(workerSrc, /RXOTG_WORKER_BUILD = '1\.13';/); assert.match(workerSrc, /RXOTG_RELEASE = 'v2\.0';/);
  assert.doesNotMatch(controller, /\$r\.build/, 'the Controller must not compare the build number');
});
test('the shipped Baseline Worker is byte-identical to the built Worker', () => { assert.equal(shipped, workerSrc); });
test('/health and /api/owner report protocol and minClient', async () => {
  const mod = await import(fs.existsSync(builtPath) ? './worker-v2.mjs' : pathToFileURL(path.join(BASE, 'RxOTG-Worker.js')).href); const KEY = 'k'.repeat(12) + 'TestKey-0123'; const env = { DB: new D1(), UPDATE_KEY: KEY };
  const h = await (await mod.default.fetch(new Request('https://p.test/health'), env, {})).json();
  assert.equal(h.build, '1.13'); assert.equal(h.release, 'v2.0'); assert.equal(h.protocol, W.protocol); assert.equal(h.minClient, W.minClient); assert.equal(h.uiRules, uiRules);
  const o = await (await mod.default.fetch(new Request('https://p.test/api/owner', { headers: { authorization: 'Bearer ' + KEY } }), env, {})).json();
  assert.equal(o.build, '1.13'); assert.equal(o.protocol, W.protocol); assert.equal(o.minClient, W.minClient); assert.equal(o.release, 'v2.0');
});
test('Controller start check: legacy Worker (no protocol) is protocol 1; too-old either way refuses; build is ignored', () => {
  assert.match(controller, /\$workerProtocol = if \(\$null -ne \$r\.protocol\) \{ \[int\]\$r\.protocol \} else \{ 1 \}/);
  assert.match(controller, /\$workerMinClient = if \(\$null -ne \$r\.minClient\) \{ \[int\]\$r\.minClient \} else \{ 1 \}/);
  assert.match(controller, /\$workerProtocol -lt \$RxOTGMinWorkerProtocol/); assert.match(controller, /\$RxOTGProtocol -lt \$workerMinClient/);
});
for (const [set, label] of [['a1', 'A1 PC-to-Worker contract'], ['a2', 'A2 calling display rules']]) {
  test(label + ' is unchanged since it was pinned (a deliberate change must raise ' + (set === 'a1' ? 'RXOTG_PROTOCOL' : 'uiRules') + ' and re-pin)', () => {
    const pins = JSON.parse(fs.readFileSync(pinsPath, 'utf8'));
    for (const [name, hash] of Object.entries(current[set])) assert.equal(hash, pins[set][name], 'CHANGED: ' + name + ' -> raise the number, then CONTRACT_UPDATE=1 node tools/contract.test.mjs');
    assert.deepEqual(Object.keys(current[set]), Object.keys(pins[set]));
    if (set === 'a1') { assert.equal(W.protocol, pins.protocol); assert.equal(W.minClient, pins.minClient); } else assert.equal(uiRules, pins.uiRules);
  });
}
test('one release label: footer, /health, Setup release file, Changelog and ZIP name agree (update RXOTG_REVISION on every rebuild)', async () => {
  const mod = await import(fs.existsSync(builtPath) ? './worker-v2.mjs' : pathToFileURL(path.join(BASE, 'RxOTG-Worker.js')).href);
  const env = { DB: new D1(), UPDATE_KEY: 'k'.repeat(12) + 'TestKey-0123' };
  const h = await (await mod.default.fetch(new Request('https://p.test/health'), env, {})).json();
  const html = await (await mod.default.fetch(new Request('https://p.test/'), env, {})).text();
  const rel = /RXOTG_RELEASE = '([^']+)';/.exec(workerSrc)[1], rev = /RXOTG_REVISION = '(b\d+)';/.exec(workerSrc)?.[1];
  assert.ok(rev, 'RXOTG_REVISION (bN) not found');
  const label = rel + ' \u00b7 ' + rev;
  assert.equal(h.label, label); assert.equal(h.revision, rev); assert.equal(h.release, rel);
  const m = /<div data-worker-version="([^"]*)">([^<]*)<\/div>/.exec(html);
  assert.ok(m, 'footer version element not found');
  assert.equal(m[2], label, 'the patient footer must show the release label'); assert.equal(m[1], label);
  assert.doesNotMatch(html, /1\.13/, 'the patient page must not mention the legacy build');
  // Setup writes the label into RxOTG-Release.json from the Worker file it ships, so it cannot drift
  assert.match(setup, /RxOTG-Release\.json'\) @\{build='2\.0';release='v2\.0';label=\$releaseLabel;/);
  assert.match(setup, /RXOTG_RELEASE = '\(\[\^'\]\+\)'/); assert.match(setup, /RXOTG_REVISION = '\(\[\^'\]\+\)'/);
  // the Malay changelog must name this release's ZIP, so a rebuild without a new revision/changelog entry fails
  const zipName = 'RxOTG-Full-Setup-' + rel + '-' + rev + '-';
  assert.ok(read(path.join(PKG, 'Sistem', 'Changelog.txt')).includes(zipName), 'Changelog.txt does not mention ' + zipName + 'YYYYMMDD.zip');
  if (process.env.RELEASE_ZIP) assert.match(path.basename(process.env.RELEASE_ZIP), new RegExp('^' + zipName.replace(/\./g, '\\.') + '\\d{8}\\.zip$'), 'ZIP name must carry the release label');
});
