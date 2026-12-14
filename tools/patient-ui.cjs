// Patient assistance dialog in Chromium (phone size) against the built Worker in the lab. usage: node patient-ui.cjs <keyfile> <outdir>
const { chromium } = require('playwright'); const fs = require('fs');
const key = fs.readFileSync(process.argv[2], 'utf8').trim(), out = process.argv[3] || '.'; const B = 'http://127.0.0.1:8787'; const res = [];
const check = (n, ok, d = '') => { res.push(!!ok); console.log((ok ? 'PASS ' : 'FAIL ') + n + (d ? ' - ' + d : '')); };
(async () => {
  await fetch('http://127.0.0.1:8799/live?on=1&reset=1');   // live queue + empty request list (SEC-003)
  const b = await chromium.launch(); const pg = await b.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2 }); const errs = []; pg.on('pageerror', e => errs.push(e.message));
  await pg.goto(B + '/', { waitUntil: 'networkidle' }); await pg.waitForTimeout(800);
  check('help card is on the portal', await pg.isVisible('#assist-open'));
  check('no sideways scrolling with the card', await pg.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1));
  await pg.screenshot({ path: out + '/patient-card.png' });
  await pg.click('#ticket-button'); await pg.fill('#ticket', '2064'); await pg.click('#ticket-form button[type=submit]'); await pg.waitForTimeout(800);
  await pg.click('#assist-open'); await pg.waitForTimeout(300);
  check('dialog opens with the ticket number prefilled', await pg.isVisible('#assist-dialog') && (await pg.inputValue('#assist-ticket')) === '2064');
  check('device question hidden until a device type is chosen', !(await pg.locator('#assist-dialog fieldset').nth(1).isVisible()));
  const submit = () => pg.click('#assist-dialog button[type=submit]');
  await submit(); check('empty form asks for the type first', /Pilih jenis bantuan/.test(await pg.textContent('.assist-err')));
  await pg.check('input[name=type][value=device_check]'); check('device choice appears for device types', await pg.locator('#assist-dialog fieldset').nth(1).isVisible());
  await submit(); check('device type needs a device', /pilih salah satu/i.test(await pg.textContent('.assist-err')));
  await pg.check('input[name=sub][value=inhaler]'); check('no phone field on the form', (await pg.locator('#assist-phone, input[type=tel]').count()) === 0 && !/nombor telefon \(pilihan\)/i.test(await pg.textContent('#assist-dialog')));
  check('dialog no longer promises to contact the patient', !/menghubungi/.test(await pg.textContent('#assist-dialog')) && /memanggil nombor tiket atau nama anda/.test(await pg.textContent('#assist-dialog')));
  check('notice tells patients not to enter a phone number', /Jangan masukkan nombor telefon/.test(await pg.textContent('.assist-notice')));
  await pg.fill('#assist-ticket', '12'); await submit(); check('bad ticket is flagged', /4 hingga 6 digit/.test(await pg.textContent('.assist-err')));
  await pg.fill('#assist-ticket', '2064'); await submit(); check('consent is required', /persetujuan/.test(await pg.textContent('.assist-err')));
  await pg.fill('#assist-name', 'Aini'); await pg.fill('#assist-note', 'Cara guna inhaler'); await pg.screenshot({ path: out + '/patient-dialog.png' });
  await pg.route('**/api/request', r => r.abort()); await pg.check('#assist-consent'); await submit(); await pg.waitForTimeout(400);
  check('network failure says go to the counter and keeps the form', /kaunter/i.test(await pg.textContent('.assist-err')) && (await pg.inputValue('#assist-name')) === 'Aini');
  await pg.unroute('**/api/request'); await submit(); await pg.waitForTimeout(800);
  const ok = await pg.textContent('.assist-ok'); const ref = (ok.match(/\d{6}-\d{2}/) || [])[0];
  check('success shows a reference code', !!ref && /Permintaan diterima/.test(ok) && !/menghubungi/.test(ok) && /memanggil nombor tiket atau nama anda/.test(ok), ref);
  await pg.screenshot({ path: out + '/patient-success.png' });
  const list = await (await fetch(B + '/api/tasks', { headers: { authorization: 'Bearer ' + key } })).json();
  const row = list.requests.find(r => r.ref === ref);
  check('staff list has exactly what the patient entered', row && row.type === 'device_check' && row.device_kind === 'inhaler' && row.ticket === '2064' && row.name === 'Aini' && !row.phone && row.note === 'Cara guna inhaler' && row.status === 'baru');
  await pg.click('.assist-ok button'); await pg.waitForTimeout(200); check('Tutup closes the dialog', !(await pg.isVisible('#assist-dialog')));
  await pg.click('#assist-open'); await pg.waitForTimeout(200); check('re-opening starts with a clean form', (await pg.inputValue('#assist-name')) === '' && (await pg.locator('input[name=type]:checked').count()) === 0);
  for (let i = 0; i < 3; i++) { await pg.fill('#assist-ticket', String(2090 + i)); await pg.check('input[name=type][value=enquiry]'); await pg.check('#assist-consent'); await submit(); await pg.waitForTimeout(600); if (await pg.isVisible('.assist-ok button')) { await pg.click('.assist-ok button'); await pg.click('#assist-open'); await pg.waitForTimeout(200); } }
  check('too many requests from one phone get a polite refusal', /Terlalu banyak/.test((await pg.textContent('#assist-dialog')) || ''));
  await pg.screenshot({ path: out + '/patient-limit.png' });
  check('no script errors', errs.length === 0, errs.join('|'));
  await b.close(); process.exit(res.every(Boolean) ? 0 : 1);
})();
