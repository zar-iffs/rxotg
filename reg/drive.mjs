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
await step('01 idle, no calls', async () => {});
await step('02 K1 calls 1001', () => C('/call?counter=1&ticket=1001'));
await step('03 K2 calls 2001', () => C('/call?counter=2&ticket=2001'));
await step('04 K1 calls next 1002', () => C('/call?counter=1&ticket=1002'));
await step('05 K1 recalls 1002', () => C('/call?counter=1&ticket=1002'));
await step('06 burst: K2 2002, K1 1003, K3 3001', async () => { await C('/call?counter=2&ticket=2002'); await C('/call?counter=1&ticket=1003'); await C('/call?counter=3&ticket=3001'); });
await step('07 K1 finishes (no current ticket)', () => C('/done?counter=1'));
await step('08 K1 skips ahead to 1010', () => C('/call?counter=1&ticket=1010'));
await step('09 5-digit 12345, 6-digit 123456, 3-digit 999 on K2/K3/K1', async () => { await C('/call?counter=2&ticket=12345'); await C('/call?counter=3&ticket=123456'); await C('/call?counter=1&ticket=999'); });
await step('10 QMS session lost (logout), 105 s', () => C('/session?valid=0'), { expectFresh: false, wait: 105000 });
await step('11 QMS session restored', () => C('/session?valid=1'), { wait: 6000 });
await step('12 K2 calls 2003 after recovery', () => C('/call?counter=2&ticket=2003'));
await step('13 Worker clock 60 s ahead', () => C('/clock?offsetMs=60000'), { expectFresh: false, wait: 12000 });
await step('14 Worker clock back to normal', () => C('/clock?offsetMs=0'), { wait: 8000 });
await step('15 1,500 older tickets already served', () => C('/served-bulk?n=1500&start=5000&ago=120'), { wait: 6000 });
fs.writeFileSync(new URL('./out-' + label + '.json', import.meta.url), JSON.stringify(out, null, 1));
