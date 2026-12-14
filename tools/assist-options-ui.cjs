// Facility-specific options: Editor add/rename/remove, patient dialog, staff page labels, card/close/tasks layout. usage: node assist-options-ui.cjs <keyfile> <outdir>
const { chromium, devices } = require('playwright'); const fs = require('fs');
const key = fs.readFileSync(process.argv[2], 'utf8').trim(), out = process.argv[3] || '.';
const B = 'http://127.0.0.1:8787'; const res = [];
const check = (n, ok, d = '') => { res.push(!!ok); console.log((ok ? 'PASS ' : 'FAIL ') + n + (d ? ' - ' + d : '')); };
(async () => {
  await fetch('http://127.0.0.1:8799/live?on=1&reset=1');   // live queue + empty request list (SEC-003)
  const b = await chromium.launch(); const ed = await b.newPage({ viewport: { width: 1100, height: 900 } }); const errs = []; ed.on('pageerror', e => errs.push(e.message));
  ed.on('dialog', d => d.accept());
  await ed.route('https://portal.test/**', async route => { const u = route.request().url().replace('https://portal.test', B); const resp = await route.fetch({ url: u }); await route.fulfill({ response: resp }); });
  await ed.goto('https://portal.test/editor', { waitUntil: 'networkidle' });
  await ed.fill('#portal-url', 'https://portal.test/'); await ed.fill('#editor-key', key); await ed.click('#connect'); await ed.waitForTimeout(2500);
  const sec = ed.locator('#assist-editor'); await sec.locator(':scope>summary').click();
  const rows = () => sec.locator('#assist-fields details.entry');
  check('seven default options listed', (await rows().count()) === 7);
  // rename "Kaunseling peranti" sub-options: replace the three with Insulin + Inhaler
  const dev = rows().nth(5); await dev.locator(':scope>summary').click();
  check('device option shows its three sub-options', (await dev.locator('.assist-sub').count()) === 3);
  await dev.locator('.assist-sub').nth(2).locator('button').click(); await ed.waitForTimeout(100);
  const dev2 = rows().nth(5); check('sub-option can be removed', (await dev2.locator('.assist-sub').count()) === 2);
  await dev2.locator('.assist-sub input').nth(0).fill('Insulin'); await dev2.locator('.assist-sub input').nth(1).fill('Inhaler');
  // MyUbat gets its own sub-options
  const vas = rows().nth(0); await vas.locator(':scope>summary').click();
  check('MyUbat has its three default sub-options', (await rows().nth(0).locator('.assist-sub').count()) === 3);
  await rows().nth(0).locator('.assist-sub input').nth(2).fill('Locker4U');
  // remove "Semakan peranti" (index 4) and "Lain-lain" (index 6 -> now 5), add one new option
  await rows().nth(3).locator('summary .delete-action').click(); await ed.waitForTimeout(100);
  check('an option can be removed', (await rows().count()) === 6);
  await sec.locator('button:has-text("+ Pilihan")').click(); await ed.waitForTimeout(100);
  const nw = rows().last(); await nw.locator('> label input').fill('Ubat mata'); 
  check('new option appended', (await rows().count()) === 7 && /Ubat mata/.test(await rows().last().locator(':scope>summary').innerText()));
  // validation: empty name blocks save
  await nw.locator('> label input').fill(''); await ed.click('#save'); await ed.waitForTimeout(300);
  check('empty option name blocks save with a message', /nama setiap pilihan/i.test(await ed.locator('#status').innerText().catch(() => '')) || /nama setiap pilihan/i.test(await ed.content()));
  await nw.locator('> label input').fill('Ubat mata');
  await ed.screenshot({ path: out + '/editor-options.png', clip: await sec.boundingBox().then(bx => ({ x: 0, y: Math.max(0, bx.y - 20), width: 1100, height: Math.min(880, bx.height + 40) })) }).catch(() => {});
  await ed.click('#save'); await ed.waitForTimeout(2200);
  const pub = (await (await fetch(B + '/api/promo-content')).json()).content.assistance.options;
  check('saved: public content has the facility list', pub.length === 6 + 1 && pub[4].subs.map(s => s.label).join() === 'Insulin,Inhaler' && pub[0].subs.map(s => s.label).join() === 'Ubat Melalui Pos,Farmasi Pandu Lalu,Locker4U' && pub.at(-1).label === 'Ubat mata', JSON.stringify(pub.map(o => o.label)));
  // ---- patient on iPhone
  const ph = await b.newContext({ ...devices['iPhone 13'], extraHTTPHeaders: { 'cf-connecting-ip': '10.7.' + (Date.now() % 250) + '.' + (Math.floor(Math.random() * 250)) } }); const pg = await ph.newPage(); pg.on('pageerror', e => errs.push(e.message));
  await pg.goto(B + '/'); await pg.waitForTimeout(1500);
  const btn = pg.locator('#assist-open'); const bb = await btn.boundingBox(), cb = await pg.locator('.assist-card').boundingBox();
  check('card button is centred in the card', Math.abs((bb.x + bb.width / 2) - (cb.x + cb.width / 2)) < 2, JSON.stringify({ bx: bb.x, bw: bb.width, cx: cb.x, cw: cb.width }));
  check('card button has a sensible width (180-340px)', bb.width >= 180 && bb.width <= 340, String(bb.width));
  check('button filled, not outlined', (await btn.evaluate(e => getComputedStyle(e).borderTopWidth)) === '0px' && (await btn.evaluate(e => getComputedStyle(e).backgroundColor)) !== 'rgb(255, 255, 255)');
  await btn.scrollIntoViewIfNeeded(); await pg.locator('.assist-card').screenshot({ path: out + '/assist-card.png' });
  { const dp = await b.newPage({ viewport: { width: 1200, height: 900 }, extraHTTPHeaders: {} }); await dp.goto(B + '/'); await dp.waitForTimeout(1200); const dc = dp.locator('.assist-card'); await dc.scrollIntoViewIfNeeded(); await dc.screenshot({ path: out + '/assist-card-desktop.png' }); check('desktop card: pixel medicine-bottle icon, no outline circle', (await dp.locator('.assist-ico svg rect').count()) > 50 && (await dp.locator('.assist-ico').evaluate(e => getComputedStyle(e).backgroundColor)) === 'rgba(0, 0, 0, 0)'); await dp.close(); }
  await btn.click(); await pg.waitForTimeout(300);
  const labels = await pg.locator('#assist-dialog fieldset:first-of-type .assist-opt').allInnerTexts();
  check('dialog lists the facility options only', labels.join('|') === 'MyUbat (ambil ubat tanpa menunggu)|Pertanyaan ubat|Semakan ubat|Kaunseling ubat|Kaunseling peranti ubat|Pertanyaan am dan lain-lain|Ubat mata', labels.join('|'));
  const cl = pg.locator('#assist-dialog .close'); const st = await cl.evaluate(e => { const s = getComputedStyle(e); return { ow: s.outlineWidth, os: s.outlineStyle, bw: s.borderTopWidth, bg: s.backgroundColor, bs: s.boxShadow }; });
  check('close button: no border, no outline, transparent', st.bw === '0px' && (st.os === 'none' || st.ow === '0px') && /rgba\(0, 0, 0, 0\)|transparent/.test(st.bg) && st.bs === 'none', JSON.stringify(st));
  check('dialog opens without focusing the close button', !(await cl.evaluate(e => e === document.activeElement)));
  check('no sub-options shown until an option with them is chosen', await pg.locator('#assist-dialog fieldset').nth(1).isHidden());
  await pg.locator('#assist-dialog .assist-opt:has-text("MyUbat")').click(); await pg.waitForTimeout(100);
  check('MyUbat shows its three sub-options', (await pg.locator('#assist-dialog fieldset').nth(1).locator('.assist-opt').allInnerTexts()).join() === 'Ubat Melalui Pos,Farmasi Pandu Lalu,Locker4U');
  await pg.locator('#assist-dialog .assist-opt:has-text("Kaunseling peranti")').click(); await pg.waitForTimeout(100);
  check('switching option swaps the sub-options', (await pg.locator('#assist-dialog fieldset').nth(1).locator('.assist-opt').allInnerTexts()).join() === 'Insulin,Inhaler');
  await pg.screenshot({ path: out + '/assist-dialog.png' });
  await pg.fill('#assist-ticket', '2064'); await pg.check('#assist-consent'); await pg.click('#assist-dialog button[type=submit]'); await pg.waitForTimeout(500);
  check('a sub-option is required', /salah satu/i.test(await pg.locator('.assist-err').innerText()));
  await pg.locator('#assist-dialog .assist-opt:has-text("Inhaler")').click(); await pg.fill('#assist-name', 'Pn Opsyen'); await pg.fill('#assist-note', 'Cara guna'); await pg.click('#assist-dialog button[type=submit]'); await pg.waitForTimeout(800);
  check('request accepted', await pg.locator('.assist-ok .ref').isVisible());
  // ---- staff page, desktop + phone
  const lst2 = (await (await fetch(B + '/api/promo-content')).json()).content.assistance.options;
  const sp = await b.newPage({ viewport: { width: 1000, height: 700 } }); sp.on('pageerror', e => errs.push(e.message));
  await sp.goto(B + '/tasks'); await sp.fill('#key', key); await sp.click('#lock-form button'); await sp.waitForTimeout(1500);
  check('staff list shows stored labels', /Kaunseling peranti ubat – Inhaler/.test(await sp.locator('.card', { hasText: 'Pn Opsyen' }).first().innerText()), (await sp.locator('.card', { hasText: 'Pn Opsyen' }).first().innerText()).replace(/\n/g, ' / '));
  const y = async s => { const r = await sp.locator(s).boundingBox(); return [Math.round(r.y), Math.round(r.height)]; };
  const [wy, wh] = await y('.who'), [sy, sh] = await y('#sound'), [ly, lh] = await y('#lockbtn');
  check('name field, sound and lock share one row and height', wy === sy && sy === ly && wh === sh && sh === lh && wh === 42, [wy, sy, ly, wh, sh, lh].join());
  check('sound and lock are icon-only with tooltips', (await sp.locator('#sound svg').count()) === 1 && (await sp.locator('#lockbtn svg').count()) === 1 && !(await sp.locator('#sound').innerText()).trim() && !!(await sp.getAttribute('#sound', 'title')) && !!(await sp.getAttribute('#lockbtn', 'title')));
  await sp.click('#sound'); check('sound button shows active state', (await sp.locator('#sound').getAttribute('aria-pressed')) === 'true' && (await sp.locator('#sound').getAttribute('class')).includes('on'));
  const more = [{ type: 'vas', sub: undefined, ticket: '2071', name: 'Encik Ramli', note: 'Mahu daftar Locker4U' }, { type: 'med_check', ticket: '2072', name: 'Pn Mei', note: '' }];
  const lst = (await (await fetch(B + '/api/promo-content')).json()).content.assistance.options;
  for (const [i, m] of more.entries()) { const o = lst.find(z => z.label.startsWith(i ? 'Semakan ubat' : 'MyUbat')); const body = { consent: true, ...m, type: o.id, sub: o.subs[0] && o.subs[0].id }; await fetch(B + '/api/request', { method: 'POST', headers: { 'content-type': 'application/json', 'cf-connecting-ip': '10.6.' + i + '.' + (Date.now() % 250) }, body: JSON.stringify(body) }); }
  await sp.setViewportSize({ width: 1000, height: 800 }); await sp.reload(); await sp.waitForTimeout(1500); await sp.screenshot({ path: out + '/staff-list.png' });
  await sp.fill('#who', 'Aini'); await sp.screenshot({ path: out + '/tasks-desktop.png', clip: { x: 0, y: 0, width: 1000, height: 330 } });
  const tp = await ph.newPage(); tp.on('pageerror', e => errs.push(e.message)); await tp.goto(B + '/tasks'); await tp.fill('#key', key); await tp.click('#lock-form button'); await tp.waitForTimeout(1500);
  const hb = await tp.locator('.tools').boundingBox(), wb = await tp.locator('.who').boundingBox();
  check('phone: tools row spans the header, name field takes the free width', wb.width > 150 && hb.width > 300 && (await tp.evaluate(() => document.documentElement.scrollWidth <= innerWidth)), JSON.stringify({ w: wb.width, h: hb.width }));
  await tp.screenshot({ path: out + '/tasks-phone.png' });
  // ---- staff remark between Ambil and Selesai
  { const o2 = lst2.find(z => z.label.startsWith('Pertanyaan ubat')); await fetch(B + '/api/request', { method: 'POST', headers: { 'content-type': 'application/json', 'cf-connecting-ip': '10.4.4.' + (Date.now() % 250) }, body: JSON.stringify({ consent: true, type: o2.id, ticket: '2073', name: 'Remark Test' }) });
    await sp.reload(); await sp.waitForTimeout(1500); const cardR = () => sp.locator('.card', { hasText: 'Remark Test' }).first();
    check('new request has no remark field before Ambil', (await cardR().locator('input.remark').count()) === 0);
    await cardR().locator('button:has-text("Ambil")').click(); await sp.waitForTimeout(900);
    const rin = cardR().locator('input.remark'); check('after Ambil an optional remark field appears', await rin.isVisible());
    await rin.click(); await rin.pressSequentially('Pesakit fa'); await sp.waitForTimeout(6200);
    check('typing survives the 5 s refresh (text and focus kept)', (await rin.inputValue()) === 'Pesakit fa' && (await rin.evaluate(e => e === document.activeElement)));
    await rin.pressSequentially('ham'); await cardR().locator('button:has-text("Selesai")').click(); await sp.waitForTimeout(1200); await sp.click('#donesum'); await sp.waitForTimeout(300);
    check('Selesai saves the remark and shows it on the finished card', /Catatan: Pesakit faham/.test(await cardR().innerText()), (await cardR().innerText()).replace(/\n/g, ' / '));
    const st = await fetch(B + '/api/tasks', { headers: { authorization: 'Bearer ' + key } }).then(r => r.json()); check('remark is stored with the request', st.requests.find(r => r.name === 'Remark Test').remark === 'Pesakit faham');
    check('reference codes are date based (YYMMDD-NN)', st.requests.every(r => /^\d{6}-\d{2}$/.test(r.ref))); }
  check('no page errors', errs.length === 0, errs.join(' | '));
  await b.close(); process.exit(res.every(Boolean) ? 0 : 1);
})();
