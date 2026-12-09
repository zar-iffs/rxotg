// Rapid calls and QMS re-shows (b8). Bridge must run with BRIDGE_PS51=1 so the Served List works as on site.
// Drives the dummy QMS through calling scenarios and records what the portal ends up showing. usage: node drive.mjs <label> <workerModule>
import fs from 'node:fs'; import { pathToFileURL } from 'node:url';
const [label, workerFile] = process.argv.slice(2);
const W = await import(pathToFileURL(workerFile).href);
const C = p => fetch('http://127.0.0.1:8799' + p).then(r => r.json());
const sleep = ms => new Promise(r => setTimeout(r, ms));
const status = async () => (await fetch('http://127.0.0.1:8787/api/status')).json();
const TICKETS = ['1000','1001','1002','1003','1004','1010','1011','2001','2002','2003','3001','3002','12345','123456','5000','5499','5500','9999'];
const rt = process.env.RT; const EXTRA = (process.env.EXTRA_TICKETS || '').split(',').filter(Boolean);
const upState = () => { try { return JSON.parse(fs.readFileSync(rt + '/Logs/Uploader-state.json', 'utf8').replace(/^﻿/, '')); } catch { return null; } };
const out = [];
async function waitFresh(prevReceived, max = 16000) { const t0 = Date.now(); while (Date.now() - t0 < max) { const s = await status(); if (s.receivedAt && s.receivedAt !== prevReceived) return s; await sleep(500); } return await status(); }
let prev = (await status()).receivedAt;
async function step(name, action, { settle = 1500, expectFresh = true, wait = 0 } = {}) {
  await action(); if (wait) await sleep(wait);
  const s = expectFresh ? await waitFresh(prev) : await status(); await sleep(settle); const s2 = await status(); prev = s2.receivedAt || prev;
  const st = s2.status || null; const states = {}; let card = null;
  if (st) { let snap = null; try { snap = W.normaliseSnapshot({ status: st, receivedAt: s2.receivedAt }, { counterMode: 'auto', counters: [] }, Date.now()); } catch (e) { states._norm = 'ERR ' + e.message; }
    if (snap && W.settleCounters) snap = W.settleCounters(snap); // what the browser shows (b8+); R5 has no settle step
    if (snap) { for (const t of TICKETS.concat(EXTRA)) { const r = W.ticketState(t, snap, Date.now()); states[t] = r.kind + (r.counterId ? '@' + r.counterId : ''); } card = snap.counters.map(c => [c.id, c.current || c.lastCalled || null]); } }
  out.push({ step: name, card, ok: s2.ok, stale: s2.stale, counters: st ? st.counters.map(c => [c.id, c.open, c.current, c.lastCalled]) : null, calls: st ? st.calls.map(c => c.ticket + '@' + c.counterId) : null, served: st ? st.servedTickets.length : null, servedHead: st ? st.servedTickets.slice(0, 4) : null, waiting: st ? st.waitingTickets : null, historyComplete: st ? st.historyComplete : null, mappingVerified: st ? st.mappingVerified : null, states, uploader: upState()?.state || null });
  console.log(label, name, 'ok=' + s2.ok, 'stale=' + s2.stale, JSON.stringify(out.at(-1).counters), 'uploader=' + out.at(-1).uploader);
}
const S = { wait: 4000 };
await step('16 K1 calls 2082', () => C('/call?counter=1&ticket=2082'), S);
await step('17 K1 calls 2083 (26 s later live)', () => C('/call?counter=1&ticket=2083'), S);
await step('18 QMS re-shows 2082 on K1, no call record', () => C('/show?counter=1&ticket=2082'), S);
await step('19 K1 clears (done)', () => C('/done?counter=1'), S);
await step('20 one patient, 3 scripts: 2090 done 2091 done 2092', async () => { for (const t of ['2090', '2091', '2092']) { await C('/call?counter=1&ticket=' + t); await sleep(1500); await C('/done?counter=1'); await sleep(1500); } }, S);
await step('21 QMS re-shows 2090 then 2091 on K1', async () => { await C('/show?counter=1&ticket=2090'); await sleep(2500); await C('/show?counter=1&ticket=2091'); }, S);
await step('22 real recall of 2083 with a QMS call record', () => C('/call?counter=1&ticket=2083'), S);
await step('23 K1 done, QMS shows latest 2083 again (recall, no record)', async () => { await C('/done?counter=1'); await sleep(2500); await C('/show?counter=1&ticket=2083'); }, S);
await step('24 recall of 2082 typed with random, 145 s later, no record (b9 window)', async () => { await sleep(145000); await C('/show?counter=1&ticket=2082'); }, S);
fs.writeFileSync(new URL('./out-reshow-' + label + '.json', import.meta.url), JSON.stringify(out, null, 1));
