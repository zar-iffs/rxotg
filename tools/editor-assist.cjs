// Editor "Bantuan farmasi" switch controls the patient button. usage: node editor-assist.cjs <keyfile>
const { chromium } = require('playwright'); const fs = require('fs');
const key = fs.readFileSync(process.argv[2], 'utf8').trim();
(async () => {
  const b = await chromium.launch(); const ed = await b.newPage(); const res = [];
  const check = (n, ok, d = '') => { res.push(ok); console.log((ok ? 'PASS ' : 'FAIL ') + n + (d ? ' - ' + d : '')); };
  await ed.route('https://portal.test/**', async route => { const u = route.request().url().replace('https://portal.test', 'http://127.0.0.1:8787'); const resp = await route.fetch({ url: u }); await route.fulfill({ response: resp }); });
  await ed.goto('https://portal.test/editor', { waitUntil: 'networkidle' });
  await ed.fill('#portal-url', 'https://portal.test/'); await ed.fill('#editor-key', key); await ed.click('#connect'); await ed.waitForTimeout(2500);
  const sec = ed.locator('#assist-editor'); const toggle = sec.locator(':scope>summary input.active-toggle');
  check('Bantuan farmasi section present', await sec.isVisible() && /Bantuan farmasi/.test(await sec.locator(':scope>summary').innerText()));
  check('on by default', await toggle.isChecked());
  const pg = await b.newPage(); await pg.goto('http://127.0.0.1:8787/'); await pg.waitForTimeout(1500);
  check('patient page shows the request button', (await pg.locator('#assist-open').count()) === 1);
  await sec.locator(':scope>summary').click(); check('explanation is shown when opened', /Minta bantuan/.test(await sec.innerText()));
  await toggle.uncheck(); await ed.click('#save'); await ed.waitForTimeout(2000); await pg.reload(); await pg.waitForTimeout(1500);
  check('unticking hides the button on the patient page', (await pg.locator('#assist-open').count()) === 0);
  const r = await ed.evaluate(async () => (await fetch('/api/request', { method: 'POST', body: JSON.stringify({ type: 'vas', consent: true }) })).status);
  check('server refuses new requests while off (403)', r === 403, String(r));
  await ed.reload({ waitUntil: 'networkidle' }); await ed.fill('#portal-url', 'https://portal.test/'); await ed.fill('#editor-key', key); await ed.click('#connect'); await ed.waitForTimeout(2500);
  check('switch stays off after reconnecting', !(await ed.locator('#assist-editor>summary input.active-toggle').isChecked()));
  await ed.locator('#assist-editor>summary input.active-toggle').check(); await ed.click('#save'); await ed.waitForTimeout(2000); await pg.reload(); await pg.waitForTimeout(1500);
  check('re-ticking brings the button back', (await pg.locator('#assist-open').count()) === 1);
  check('feedback section still works beside it', (await ed.locator('#feedback-editor').count()) === 1);
  await b.close(); process.exit(res.every(Boolean) ? 0 : 1);
})();
