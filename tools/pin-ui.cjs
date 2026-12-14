// Staff PIN + remembered device, in Chromium. usage: node pin-ui.cjs <keyfile> <outdir>
const { chromium, devices } = require('playwright'); const fs = require('fs');
const key = fs.readFileSync(process.argv[2], 'utf8').trim(), out = process.argv[3] || '.';
const B = 'http://127.0.0.1:8787'; const res = []; const errs = [];
const check = (n, ok, d = '') => { res.push(!!ok); console.log((ok ? 'PASS ' : 'FAIL ') + n + (d ? ' - ' + d : '')); };
const ip = () => ({ 'cf-connecting-ip': '10.8.' + Math.floor(Math.random() * 250) + '.' + Math.floor(Math.random() * 250) });
(async () => {
  const b = await chromium.launch();
  // ---- Editor: set the PIN
  const ed = await b.newPage({ viewport: { width: 1100, height: 900 } }); ed.on('pageerror', e => errs.push(e.message)); ed.on('dialog', d => d.accept());
  await ed.route('https://portal.test/**', async route => { const u = route.request().url().replace('https://portal.test', B); const resp = await route.fetch({ url: u }); await route.fulfill({ response: resp }); });
  const connect = async () => { await ed.goto('https://portal.test/editor', { waitUntil: 'networkidle' }); await ed.fill('#portal-url', 'https://portal.test/'); await ed.fill('#editor-key', key); await ed.click('#connect'); await ed.waitForTimeout(2500); await ed.locator('#assist-editor>summary').click(); await ed.waitForTimeout(500); };
  await connect(); const box = ed.locator('.assist-pin');
  check('PIN section shown, not set yet', /belum ditetapkan/.test(await box.innerText()));
  check('no PIN set: Buang PIN is hidden', (await box.locator('button:has-text("Buang")').count()) === 0);
  await box.locator('input').fill('123456'); await box.locator('button:has-text("Tetapkan")').click(); await ed.waitForTimeout(800);
  check('an easy PIN (1234) is refused with a message', /nombor mudah/.test(await ed.locator('#status').innerText().catch(() => '')) || /nombor mudah/.test(await ed.content()));
  await box.locator('input').fill('482193'); await box.locator('button:has-text("Tetapkan")').click(); await ed.waitForTimeout(1000);
  check('PIN set: Buang PIN is shown', (await ed.locator('.assist-pin button:has-text("Buang")').count()) === 1);
  check('PIN saved and shown as set; field cleared', /sudah ditetapkan/.test(await ed.locator('.assist-pin').innerText()) && (await ed.locator('.assist-pin input').inputValue()) === '');
  await ed.locator('.assist-pin').screenshot({ path: out + '/editor-pin.png' });
  // ---- Staff phone: PIN login
  const ctx = await b.newContext({ ...devices['iPhone 13'], extraHTTPHeaders: ip() }); const pg = await ctx.newPage(); pg.on('pageerror', e => errs.push(e.message));
  await pg.goto(B + '/tasks'); await pg.waitForTimeout(300);
  await pg.screenshot({ path: out + '/tasks-lock.png' });
  check('lock page offers PIN or key; remember-device is unticked by default (SEC-006)', !(await pg.locator('#remember').isChecked()) && /8 jam/.test(await pg.locator('#lock').innerText()) && /PIN/.test(await pg.locator('#lock').innerText()));
  await pg.check('#remember');
  await pg.fill('#key', '111193'); await pg.click('#lock-form button'); await pg.waitForTimeout(800);
  check('wrong PIN: message, stays locked', /PIN tidak sah/.test(await pg.textContent('#lock-err')) && await pg.isVisible('#lock'));
  await pg.fill('#key', '482193'); await pg.click('#lock-form button'); await pg.waitForTimeout(1500);
  check('right PIN opens the list', await pg.isVisible('#app') && !(await pg.isVisible('#lock')));
  const stored = await pg.evaluate(() => ({ ls: localStorage.getItem('rxotg_staff_token'), ss: sessionStorage.getItem('rxotg_key') }));
  check('device remembered: token (not the PIN or the key) kept for 8 h', /^\{"t":"st1\./.test(stored.ls || '') && !(stored.ls || '').includes('482193') && !(stored.ls || '').includes(key) && !stored.ss);
  check('PIN is not in the URL or page', !pg.url().includes('482193') && !(await pg.content()).includes('482193'));
  await pg.reload(); await pg.waitForTimeout(1500); check('reload: still in, no PIN asked', await pg.isVisible('#app'));
  const p2 = await ctx.newPage(); await p2.goto(B + '/tasks'); await p2.waitForTimeout(1200); check('new tab on the same device: in without asking', await p2.isVisible('#app')); await p2.close();
  // ---- Editor changes the PIN: the remembered device is logged out
  await ed.locator('.assist-pin input').fill('730518'); await ed.locator('.assist-pin button:has-text("Tetapkan")').click(); await ed.waitForTimeout(1000);
  await pg.waitForTimeout(6500);
  check('changing the PIN logs the remembered device out', await pg.isVisible('#lock') && /tidak sah|tamat/.test(await pg.textContent('#lock-err')));
  check('and forgets the token', (await pg.evaluate(() => localStorage.getItem('rxotg_staff_token'))) === null);
  await pg.fill('#key', '482193'); await pg.click('#lock-form button'); await pg.waitForTimeout(600); check('old PIN no longer works', await pg.isVisible('#lock'));
  // not remembered: lock again with the box unticked, Kunci
  await pg.uncheck('#remember'); await pg.fill('#key', '730518'); await pg.click('#lock-form button'); await pg.waitForTimeout(1500);
  check('sign in without "ingat": nothing in localStorage', await pg.isVisible('#app') && (await pg.evaluate(() => localStorage.getItem('rxotg_staff_token'))) === null);
  const p3 = await ctx.newPage(); await p3.goto(B + '/tasks'); await p3.waitForTimeout(800); check('another tab is asked again', await p3.isVisible('#lock')); await p3.close();
  await pg.fill('#who', 'Aini'); await pg.screenshot({ path: out + '/tasks-pin-in.png' });
  await pg.click('#lockbtn'); check('Kunci locks and forgets', await pg.isVisible('#lock') && (await pg.evaluate(() => sessionStorage.getItem('rxotg_key'))) === null);
  // Editor key still opens the page
  await pg.fill('#key', key); await pg.click('#lock-form button'); await pg.waitForTimeout(1500); check('Editor key still opens /tasks', await pg.isVisible('#app'));
  await pg.click('#lockbtn');
  // ---- lockout
  for (let i = 0; i < 5; i++) { await pg.fill('#key', '000193'); await pg.click('#lock-form button'); await pg.waitForTimeout(400); }
  await pg.fill('#key', '730518'); await pg.click('#lock-form button'); await pg.waitForTimeout(600);
  check('five wrong PINs lock this device out, even for the right PIN', /Terlalu banyak/.test(await pg.textContent('#lock-err')) && await pg.isVisible('#lock'), await pg.textContent('#lock-err'));
  // ---- remove the PIN
  await ed.locator('.assist-pin button:has-text("Buang")').click(); await ed.waitForTimeout(1000);
  check('PIN removed in the Editor', /belum ditetapkan/.test(await ed.locator('.assist-pin').innerText()));
  check('after removing: Buang PIN is hidden again', (await ed.locator('.assist-pin button:has-text("Buang")').count()) === 0);
  const c2 = await b.newContext({ extraHTTPHeaders: ip() }); const q = await c2.newPage(); await q.goto(B + '/tasks'); await q.fill('#key', '730518'); await q.click('#lock-form button'); await q.waitForTimeout(800);
  check('removed PIN cannot sign in', await q.isVisible('#lock') && /PIN tidak sah/.test(await q.textContent('#lock-err')));
  check('no page errors', errs.length === 0, errs.join(' | '));
  await b.close(); process.exit(res.every(Boolean) ? 0 : 1);
})();
