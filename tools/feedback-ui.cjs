// Opens the generated portal in Chromium and counts feedback elements. usage: node feedback-ui.cjs <expectVisible 0|1>
const { chromium } = require('playwright');
(async () => {
  const want = true; // Setup no longer has a feedback option: the baseline link must always be present
  const b = await chromium.launch(); const pg = await b.newPage();
  await pg.goto('http://127.0.0.1:8787/'); await pg.waitForTimeout(1500);
  const cards = await pg.locator('.feedback-card').count();
  const href = cards ? await pg.locator('.feedback-card').first().getAttribute('href') : null;
  const slot = (await pg.locator('#feedback-slot').innerText()).trim();
  const html = await pg.content();
  const stray = /docs\.google\.com\/forms|Suara anda/.test(html);
  console.log(JSON.stringify({ cards, href, slotText: slot, strayFormText: stray }));
  const ok = want ? (cards === 1 && href && href.startsWith('https://docs.google.com/forms/d/e/1FAIpQLSf36')) : (false);
  console.log(ok ? 'PASS' : 'FAIL'); await b.close(); process.exit(ok ? 0 : 1);
})();
