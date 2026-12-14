// /tasks repeat reminder: beeps again every 45 s while a request is still BAHARU, stops after Ambil or when sound is off. usage: node remind-ui.cjs <keyfile>
const { chromium } = require('playwright'); const fs = require('fs');
const key = fs.readFileSync(process.argv[2], 'utf8').trim(); const B = 'http://127.0.0.1:8787'; const res = [];
const check = (n, ok, d = '') => { res.push(!!ok); console.log((ok ? 'PASS ' : 'FAIL ') + n + (d ? ' - ' + d : '')); };
(async () => {
  await fetch('http://127.0.0.1:8799/live?on=1&reset=1');   // live queue + empty request list (SEC-003)
  const b = await chromium.launch(); const ctx = await b.newContext({ viewport: { width: 1000, height: 800 } });
  await ctx.addInitScript(() => { window.__beeps = 0; window.AudioContext = class { constructor() { this.currentTime = 0; this.destination = {}; } resume() {} createOscillator() { return { frequency: {}, connect() {}, start() { window.__beeps++; }, stop() {} }; } createGain() { return { gain: {}, connect() {} }; } }; });
  const pg = await ctx.newPage(); await pg.clock.install();
  const r = await (await fetch(B + '/api/request', { method: 'POST', headers: { 'content-type': 'application/json', 'cf-connecting-ip': '10.9.9.' + (Date.now() % 200) }, body: JSON.stringify({ type: 'enquiry', ticket: '2080', consent: true }) })).json();
  await pg.goto(B + '/tasks'); await pg.fill('#key', key); await pg.click('#lock-form button'); await pg.waitForTimeout(800);
  const run = async ms => { for (let i = 0; i < ms / 5000; i++) { await pg.clock.runFor(5000); await pg.waitForTimeout(120); } };
  const n = () => pg.evaluate(() => window.__beeps);
  await pg.click('#sound'); const b0 = await n(); check('enabling sound plays the test tone', b0 >= 3, String(b0));
  await run(30000); check('no repeat before 45 s', (await n()) === b0, String(await n()));
  await run(20000); const b1 = await n(); check('repeats after 45 s while a request is Baharu', b1 > b0, String(b1));
  await run(50000); const b2 = await n(); check('keeps repeating', b2 > b1, String(b2));
  for (let i = 0; i < 20 && (await pg.locator('.pill.baru').count()); i++) { await pg.locator('.card:has(.pill.baru) button.primary').first().click(); await pg.waitForTimeout(500); } await run(10000); const b3 = await n();
  await run(120000); check('stops once the request is taken (Ambil)', (await n()) === b3, b3 + ' -> ' + await n());
  await pg.locator('.card button:has-text("Lepaskan")').first().click(); await pg.waitForTimeout(600); await run(60000); const b4 = await n(); check('repeats again if released back to Baharu', b4 > b3, String(b4));
  await pg.click('#sound'); await run(120000); check('sound off silences the reminder', (await n()) === b4, String(await n()));
  await b.close(); process.exit(res.every(Boolean) ? 0 : 1);
})();
