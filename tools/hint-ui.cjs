// Soft ticket hint in Chromium (phone size) against the built Worker in the lab. usage: node hint-ui.cjs <keyfile> <outdir>
const { chromium } = require('playwright'); const fs = require('fs');
const key = fs.readFileSync(process.argv[2], 'utf8').trim(), out = process.argv[3] || '.'; const B = 'http://127.0.0.1:8787'; const res = [];
const check = (n, ok, d = '') => { res.push(ok); console.log((ok ? 'PASS ' : 'FAIL ') + n + (d ? ' - ' + d : '')); };
let clock = 0;
async function up(tickets) { clock = Math.max(clock + 5, Date.now()); const t = clock;
  const counters = tickets.map((x, j) => ({ id: String(j + 1), open: true, current: x, lastCalled: x, lastCalledAt: new Date(t - 2000).toISOString() }));
  const status = { schemaVersion: 1, counterMapping: 'physical', queueSession: 'q-ui', observedAt: new Date(t).toISOString(), counters, calls: [], servedTickets: [], historyComplete: true };
  const r = await fetch(B + '/', { method: 'POST', body: JSON.stringify({ action: 'setStatus', key, owner: '2'.repeat(32), status }) }); return r.status; }
(async () => {
  const b = await chromium.launch(); const ctx = await b.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2 }); const pg = await ctx.newPage();
  const open = async () => { await pg.goto(B + '/'); await pg.waitForTimeout(800); await pg.click('#ticket-button'); await pg.waitForTimeout(200); };
  const submit = async v => { await pg.fill('#ticket', v); await pg.click('#ticket-form button[type=submit]'); await pg.waitForTimeout(900); };
  // 1 no learned data yet
  await open(); await submit('123456');
  check('no learned data: no hint, 6-digit accepted straight away', !(await pg.isVisible('#ticket-hint')) && !(await pg.isVisible('#ticket-dialog')));
  let ok = true; for (let s = 1; s <= 2; s++) for (let i = 0; i < 30; i += 3) ok = ok && (await up([0, 1, 2].map(k => String(s * 1000 + i + k + 1)))) === 200;
  check('seeded 60 called 4-digit numbers through the real upload route', ok);
  await pg.waitForTimeout(61000); // the hint endpoint caches its lengths for 60 s
  await open(); await submit('2500');
  check('same length, series in use (2500): no hint', !(await pg.isVisible('#ticket-dialog')) && !(await pg.isVisible('#ticket-hint')));
  await open(); await submit('3001');
  check('same length, DIFFERENT series (3001): never hinted, accepted', !(await pg.isVisible('#ticket-dialog')) && !(await pg.isVisible('#ticket-hint')));
  await open(); await submit('9876');
  check('same length, far series (9876): never hinted', !(await pg.isVisible('#ticket-dialog')) && !(await pg.isVisible('#ticket-hint')));
  await open(); await submit('123456');
  const shown = await pg.isVisible('#ticket-hint') && await pg.isVisible('#ticket-dialog');
  check('6 digits when the pharmacy uses 4: soft hint shown, dialog stays open', shown, shown ? await pg.textContent('#ticket-hint') : '');
  check('hint names both lengths', /4 digit/.test(await pg.textContent('#ticket-hint')) && /6 digit/.test(await pg.textContent('#ticket-hint')));
  check('button now says Teruskan juga', /Teruskan juga/.test(await pg.textContent('#ticket-form button[type=submit]')));
  await pg.screenshot({ path: out + '/hint-length.png' });
  await pg.fill('#ticket', '1234');
  check('editing the number clears the hint and restores the button', !(await pg.isVisible('#ticket-hint')) && !/Teruskan/.test(await pg.textContent('#ticket-form button[type=submit]')));
  await pg.fill('#ticket', '123456'); await pg.click('#ticket-form button[type=submit]'); await pg.waitForTimeout(900);
  await pg.click('#ticket-form button[type=submit]'); await pg.waitForTimeout(900);
  check('second press continues (never blocked)', !(await pg.isVisible('#ticket-dialog')));
  check('the ticket is then used by the page', /123456/.test(await pg.innerText('body')));
  await open(); await submit('12345');
  check('5 digits also gets the length hint', await pg.isVisible('#ticket-hint'));
  await pg.fill('#ticket', '30A1'); await pg.click('#ticket-form button[type=submit]'); await pg.waitForTimeout(700);
  const lt = await pg.isVisible('#ticket-hint') ? await pg.textContent('#ticket-hint') : '';
  check('letters: clear input error shown, dialog stays open', /hanya mengandungi angka/.test(lt) && await pg.isVisible('#ticket-dialog'), lt);
  await pg.screenshot({ path: out + '/hint-letters.png' });
  await pg.click('#ticket-form button[type=submit]'); await pg.waitForTimeout(700);
  check('letters: pressing again still does not continue', await pg.isVisible('#ticket-dialog') && /hanya mengandungi angka/.test(await pg.textContent('#ticket-hint')));
  for (const bad of ['12 34', '12-34', '٣٠٠١']) { await pg.fill('#ticket', bad); await pg.click('#ticket-form button[type=submit]'); await pg.waitForTimeout(400); check('non-digit input ' + JSON.stringify(bad) + ' is refused with the same message', await pg.isVisible('#ticket-dialog') && /hanya mengandungi angka/.test(await pg.textContent('#ticket-hint'))); }
  await pg.fill('#ticket', '3001'); check('fixing the letters clears the message', !(await pg.isVisible('#ticket-hint')));
  await pg.fill('#ticket', '12'); await pg.click('#ticket-form button[type=submit]'); await pg.waitForTimeout(500);
  check('too short (12): original error, no hint', await pg.isVisible('#ticket-error') && !(await pg.isVisible('#ticket-hint')));
  await pg.route('**/api/ticket-hint*', r => r.abort()); await open(); await submit('123456');
  check('hint service unreachable: 6-digit accepted (fails open)', !(await pg.isVisible('#ticket-dialog')) && !(await pg.isVisible('#ticket-hint')));
  await pg.unroute('**/api/ticket-hint*'); await pg.route('**/api/ticket-hint*', r => r.fulfill({ status: 500, body: 'x' })); await open(); await submit('123456');
  check('hint service errors (500): accepted', !(await pg.isVisible('#ticket-dialog')));
  await b.close(); process.exit(res.every(Boolean) ? 0 : 1);
})();
