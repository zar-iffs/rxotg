// Staff task page checks in Chromium against the built Worker in the lab. usage: node staff-ui.cjs <keyfile> <outdir>
const { chromium } = require('playwright'); const fs = require('fs');
const key = fs.readFileSync(process.argv[2], 'utf8').trim(), out = process.argv[3] || '.';
const B = 'http://127.0.0.1:8787'; let ipn = 10; const res = [];
const check = (n, ok, d = '') => { res.push(!!ok); console.log((ok ? 'PASS ' : 'FAIL ') + n + (d ? ' - ' + d : '')); };
const seed = async (body) => (await fetch(B + '/api/request', { method: 'POST', headers: { 'content-type': 'application/json', 'cf-connecting-ip': '10.0.0.' + (ipn++) }, body: JSON.stringify({ consent: true, ...body }) })).json();
(async () => {
  await fetch('http://127.0.0.1:8799/live?on=1&reset=1');   // live queue + empty request list (SEC-003)
  const b = await chromium.launch(); const ctx = await b.newContext({ viewport: { width: 1000, height: 800 } });
  await ctx.addInitScript(() => { window.__beeps = 0; window.AudioContext = class { constructor() { this.currentTime = 0; this.destination = {}; } resume() {} createOscillator() { return { frequency: {}, connect() {}, start() { window.__beeps++; }, stop() {} }; } createGain() { return { gain: {}, connect() {} }; } }; });
  const pg = await ctx.newPage(); const errs = []; pg.on('pageerror', e => errs.push(e.message));
  let statusMode = 'none';
  await pg.route('**/api/status', async r => {
    const now = new Date().toISOString();
    if (statusMode === 'live') return r.fulfill({ json: { ok: true, status: { observedAt: now, counters: [{ id: '1', current: '2064' }], calls: [{ ticket: '2050', counterId: '2' }], servedTickets: ['2040'] } } });
    if (statusMode === 'stale') return r.fulfill({ json: { ok: true, status: { observedAt: new Date(Date.now() - 600000).toISOString(), counters: [], calls: [], servedTickets: [] } } });
    return r.fulfill({ json: { ok: false } });
  });
  await pg.goto(B + '/tasks'); await pg.waitForTimeout(300);
  check('asks for the key first, nothing visible before', await pg.isVisible('#lock') && !(await pg.isVisible('#app')));
  await pg.fill('#key', 'salah-salah-salah-salah-0000'); await pg.click('#lock-form button'); await pg.waitForTimeout(1500);
  check('wrong key is refused with a message', await pg.isVisible('#lock-err') && !(await pg.isVisible('#app')), await pg.textContent('#lock-err'));
  const before = await seed({ type: 'enquiry', ticket: '2040', name: 'Lama' });   // already waiting when staff open the page
  await pg.fill('#key', key); await pg.click('#lock-form button'); await pg.waitForTimeout(1500);
  check('right key opens the list', await pg.isVisible('#app') && !(await pg.isVisible('#lock')));
  check('requests already waiting are shown but do not beep', (await pg.locator('.card').count()) === 1 && (await pg.evaluate(() => window.__beeps)) === 0);
  check('key is not in the URL or page text', !pg.url().includes(key) && !(await pg.content()).includes(key));
  await pg.click('#sound'); const b0 = await pg.evaluate(() => window.__beeps);
  check('sound can be enabled (test tone)', b0 >= 3 && /aktif/i.test(await pg.getAttribute('#sound','aria-label')), String(b0));
  await pg.fill('#who', 'Aini'); await pg.press('#who', 'Tab');
  statusMode = 'live';
  await seed({ type: 'device_check', deviceKind: 'pen_insulin', ticket: '2064', name: 'Pn Siti', phone: '012-3456789', note: 'Pen tersekat' });
  await pg.waitForFunction(() => document.querySelectorAll('.card').length === 2, null, { timeout: 9000 });
  check('new request appears within one poll and beeps', (await pg.evaluate(() => window.__beeps)) >= b0 + 3);
  check('badge counts the new requests', (await pg.textContent('#badge')).trim() === '2');
  const card = pg.locator('.card', { hasText: '2064' });
  check('ticket number is shown large with the right type and device', (await card.locator('.n').evaluate(e => parseFloat(getComputedStyle(e).fontSize))) >= 36 && /Semakan peranti/.test(await card.innerText()) && /Pen insulin/.test(await card.innerText()));
  check('no phone number or call link is shown, even if an old page sent one', (await pg.locator('#app a[href^="tel:"]').count()) === 0 && !/0123456789|012-3456789/.test(await pg.locator('#app').innerText()));
  await pg.waitForTimeout(5500);
  check('read-only queue status line: being called at counter 1', /Sedang dipanggil di Kaunter 1/.test(await card.innerText()), await card.locator('.qs').textContent());
  await pg.screenshot({ path: out + '/staff-list.png' });
  statusMode = 'stale'; await pg.waitForTimeout(5500);
  check('stale queue data says the status is unavailable', /Status tiket tidak tersedia/.test(await card.innerText()));
  await card.getByRole('button', { name: 'Ambil' }).click(); await pg.waitForTimeout(1200);
  check('Ambil sets status and the staff name', /DIURUS/.test(await card.innerText()) && /oleh Aini/.test(await card.innerText()));
  check('badge drops when a request is taken', (await pg.textContent('#badge')).trim() === '1');
  await card.getByRole('button', { name: 'Selesai' }).click(); await pg.waitForTimeout(1200);
  check('Selesai moves it under the done list', (await pg.locator('#done .card').count()) === 1 && (await pg.locator('#list .card', { hasText: '2064' }).count()) === 0);
  await pg.locator('#donebox summary').click(); await pg.locator('#done .card').getByRole('button', { name: 'Buka semula' }).click(); await pg.waitForTimeout(1200);
  check('Buka semula brings it back as new', /BAHARU/.test(await pg.locator('#list .card', { hasText: '2064' }).innerText()));
  await pg.reload(); await pg.waitForTimeout(1500);
  await fetch('http://127.0.0.1:8799/legacy-request?name=Tanpa%20Tiket'); await pg.reload(); await pg.waitForTimeout(1500);
  { const xs = await pg.evaluate(() => [...document.querySelectorAll('.card')].map(c => ({ none: !!c.querySelector('.tk .none'), x: Math.round(c.children[1].getBoundingClientRect().left) })));
    check('card text lines up whether or not there is a ticket', xs.some(v => v.none) && xs.some(v => !v.none) && new Set(xs.map(v => v.x)).size === 1, JSON.stringify(xs)); }
  check('reload keeps the session (key kept for the tab only)', await pg.isVisible('#app'));
  const mob = await b.newPage({ viewport: { width: 390, height: 800 } }); await mob.addInitScript(() => { window.AudioContext = undefined; }); await mob.goto(B + '/tasks'); await mob.fill('#key', key); await mob.click('#lock-form button'); await mob.waitForTimeout(1500);
  check('phone width: no sideways scrolling', await mob.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1));
  await mob.screenshot({ path: out + '/staff-phone.png' });
  await pg.click('#lockbtn'); check('Kunci forgets the key and locks the page', await pg.isVisible('#lock'));
  const s = await pg.evaluate(() => sessionStorage.getItem('rxotg_key')); check('key removed from session storage', s === null);
  check('no script errors', errs.length === 0, errs.join('|'));
  await b.close(); process.exit(res.every(Boolean) ? 0 : 1);
})();
