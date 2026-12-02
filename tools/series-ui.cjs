// Patient page ticket-entry check against the generated Worker. usage: node series-ui.cjs <fixed|none>
const { chromium } = require('playwright');
(async () => {
  const mode = process.argv[2]; const b = await chromium.launch(); const pg = await b.newPage();
  await pg.goto('http://127.0.0.1:8787/'); await pg.waitForTimeout(1200);
  const cfg = await (await pg.request.get('http://127.0.0.1:8787/config.json')).json();
  const tryTicket = async t => { await pg.click('#ticket-button'); await pg.fill('#ticket', t); await pg.click('#ticket-form button[type=submit]'); await pg.waitForTimeout(500);
    const err = (await pg.isVisible('#ticket-error')) || (await pg.isVisible('#ticket-hint') && /hanya mengandungi angka/.test(await pg.textContent('#ticket-hint'))); if (!err) { await pg.reload(); await pg.waitForTimeout(800); } else { await pg.click('#close-ticket'); } return !err; };
  const res = {}; // field has maxlength=6, so a 7-digit entry is truncated to 6 digits and accepted
   for (const t of ['2064', '5555', '123456', '12', '12ab', '1234567', '999']) res[t] = await tryTicket(t);
  console.log(JSON.stringify({ series: cfg.ticketSeries, accepted: res }));
  const exp = mode === 'none' ? { '2064': true, '5555': true, '123456': true, '12': false, '12ab': false, '1234567': true, '999': false }
                              : { '2064': true, '5555': false, '123456': false, '12': false, '12ab': false, '1234567': false, '999': false };
  const ok = JSON.stringify(res) === JSON.stringify(exp) && (mode === 'none' ? cfg.ticketSeries.length === 0 : cfg.ticketSeries.length > 0);
  console.log(ok ? 'PASS' : 'FAIL'); await b.close(); process.exit(ok ? 0 : 1);
})();
