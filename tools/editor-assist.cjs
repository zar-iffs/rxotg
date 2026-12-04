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
  check('Bantuan farmasi section present', await sec.isVisible() && /BANTUAN FARMASI/.test(await sec.locator(':scope>summary').innerText()));
  check('on by default', await toggle.isChecked());
  const ord = await ed.evaluate(() => { const top = e => e.getBoundingClientRect().top; const a = document.getElementById('assist-editor'), c = document.getElementById('carousels'), s = document.getElementById('sections'), f = document.getElementById('feedback-editor'); const h = [...document.querySelectorAll('.major-title')].map(x => x.innerText.trim()); return { order: top(a) < top(c) && top(c) < top(s) && top(s) < top(f), notInLinks: !s.contains(a) && !a.closest('#sections'), headings: h.join('|') }; });
  check('editor order: Bantuan farmasi, Carousel, Pautan, Maklum balas', ord.order);
  check('Bantuan farmasi is its own card above Carousel (no separate heading), not under Pautan', ord.notInLinks && ord.headings === 'CAROUSEL|PAUTAN', ord.headings);

  // b6 layout: one card with caps title, description and switch; add buttons in the header rows; preview card follows the switch
  const sw = sec.locator(':scope>summary .switch-wrap');
  check('switch labelled Aktif beside the title', /Aktif/.test(await sw.innerText()) && !/Tidak/.test(await sw.innerText()) && /Butang Minta bantuan di portal pesakit/.test(await sec.locator(':scope>summary').innerText()));
  check('no redundant heading above the card', !(await ed.evaluate(() => [...document.querySelectorAll('.major-title')].some(h => /BANTUAN/.test(h.textContent)))));
  check('+ Carousel and + Bahagian pautan sit in their section header rows', await ed.evaluate(() => { const r = id => document.getElementById(id).parentElement; return /CAROUSEL/.test(r('add-carousel').textContent) && /PAUTAN/.test(r('add-section').textContent) && r('add-carousel').classList.contains('head-row'); }));
  const card = ed.locator('#preview .preview-assist .assist-card');
  check('Pratonton shows the Bantuan farmasi card first (above the carousel)', (await card.count()) === 1 && await ed.evaluate(() => document.getElementById('preview').firstElementChild.classList.contains('preview-assist')));
  check('preview button is not clickable', await ed.evaluate(() => { const b = document.querySelector('#preview .preview-assist button'); return getComputedStyle(b).pointerEvents === 'none' && b.tabIndex === -1; }));
  await toggle.uncheck(); await ed.waitForTimeout(300);
  check('switch off: label Tidak aktif, preview dimmed with a note', /Tidak aktif/.test(await sw.innerText()) && (await ed.locator('#preview .preview-assist.off .pv-note').count()) === 1);
  await toggle.check(); await ed.waitForTimeout(300);
  check('switch on again: preview normal', (await ed.locator('#preview .preview-assist.off').count()) === 0 && /Aktif/.test(await sw.innerText()));
  await sec.locator(':scope>summary').click(); await ed.waitForTimeout(200);
  const nt = await ed.locator('#assist-fields > p.feedback-note').first().innerText();
  check('grammar: Apabila diaktifkan ... Apabila dinyahaktifkan', /Apabila diaktifkan,/.test(nt) && /Apabila dinyahaktifkan,/.test(nt) && !/Bila /.test(nt));
  await sec.locator(':scope>summary').click();
  const pg = await b.newPage(); await pg.goto('http://127.0.0.1:8787/'); await pg.waitForTimeout(1500);
  const por = await pg.evaluate(() => { const top = q => document.querySelector(q)?.getBoundingClientRect().top; return top('.assist-card') < top('.games-section') && top('.games-section') < top('.resources-section'); });
  check('portal order matches the editor: assistance card, carousel, links', por);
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
