// Previews for the 2 Dec batch on a fresh lab DB (default list). usage: node preview-batch.cjs <outdir>
const { chromium, devices } = require('playwright'); const fs = require('fs');
const out = process.argv[2]; fs.mkdirSync(out, { recursive: true }); const B = 'http://127.0.0.1:8787';
(async () => {
  const b = await chromium.launch(); const ctx = await b.newContext({ ...devices['iPhone 13'] }); const pg = await ctx.newPage();
  await pg.goto(B + '/'); await pg.waitForTimeout(1500);
  await pg.locator('.assist-card').scrollIntoViewIfNeeded(); await pg.locator('.assist-card').screenshot({ path: out + '/Bantuan-kad-iPhone.png' });
  await pg.click('#assist-open'); await pg.waitForTimeout(400);
  await pg.check('input[name=type][value=vas]'); await pg.waitForTimeout(200);
  await pg.locator('#assist-dialog').screenshot({ path: out + '/Bantuan-dialog-pilihan.png' });
  await pg.locator('#assist-name').scrollIntoViewIfNeeded(); await pg.waitForTimeout(200); await pg.locator('#assist-dialog').screenshot({ path: out + '/Bantuan-dialog-tanpa-telefon.png' });
  await pg.check('input[name=sub][value=lokar]'); await pg.fill('#assist-ticket', '2064'); await pg.check('#assist-consent');
  await pg.click('#assist-dialog button[type=submit]'); await pg.waitForTimeout(1000);
  await pg.screenshot({ path: out + '/Bantuan-rujukan-tarikh.png' });
  console.log('ref', await pg.textContent('#assist-dialog'));
  await b.close();
})();
