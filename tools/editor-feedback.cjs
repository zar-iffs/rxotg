// Editor must always offer "Maklum balas", even when Setup left feedback off. usage: node editor-feedback.cjs <keyfile>
const { chromium } = require('playwright'); const fs = require('fs');
const key = fs.readFileSync(process.argv[2], 'utf8').trim();
(async () => {
  const b = await chromium.launch(); const ed = await b.newPage(); const res = [];
  const check = (n, ok, d = '') => { res.push(ok); console.log((ok ? 'PASS ' : 'FAIL ') + n + (d ? ' - ' + d : '')); };
  await ed.route('https://portal.test/**', async route => { const u = route.request().url().replace('https://portal.test', 'http://127.0.0.1:8787'); const resp = await route.fetch({ url: u }); await route.fulfill({ response: resp }); });
  await ed.goto('https://portal.test/editor', { waitUntil: 'networkidle' });
  await ed.fill('#portal-url', 'https://portal.test/'); await ed.fill('#editor-key', key); await ed.click('#connect'); await ed.waitForTimeout(2500);
  check('editor connected', await ed.isVisible('#workspace'));
  const sec = ed.locator('#feedback-editor');
  check('Maklum balas section is present', await sec.isVisible() && /Maklum balas/.test(await sec.locator('summary').innerText()));
  const toggle = sec.locator('summary input.active-toggle');
  check('it starts switched on with the baseline link', await toggle.isChecked() && /docs\.google\.com\/forms\/d\/e\/1FAIpQLSf36/.test(await sec.locator('input[type=url]').inputValue().catch(async () => { await sec.locator('summary').click(); return await sec.locator('input[type=url]').inputValue(); })));
  check('preview shows the feedback card', (await ed.locator('.preview-feedback').count()) === 1);
  const pg = await b.newPage(); await pg.goto('http://127.0.0.1:8787/'); await pg.waitForTimeout(1500);
  check('patient page shows the baseline card before any edit', (await pg.locator('.feedback-card').count()) === 1);
  if (!(await sec.evaluate(e => e.open))) await sec.locator('summary').click();
  await toggle.uncheck(); await ed.click('#save'); await ed.waitForTimeout(2000); await pg.reload(); await pg.waitForTimeout(1500);
  check('unticking in the editor removes the section from the patient page', (await pg.locator('.feedback-card').count()) === 0 && (await pg.locator('#feedback-slot').innerText()).trim() === '');
  await toggle.check(); await sec.locator('input[type=url]').fill('https://forms.example.org/baru'); await ed.click('#save'); await ed.waitForTimeout(2000); await pg.reload(); await pg.waitForTimeout(1500);
  check('re-ticking with a new link shows it again', (await pg.locator('.feedback-card').first().getAttribute('href').catch(() => null)) === 'https://forms.example.org/baru');
  await b.close(); process.exit(res.every(Boolean) ? 0 : 1);
})();
