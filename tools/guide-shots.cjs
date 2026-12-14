// Clean staff-list screenshot for the guide. usage: node guide-shots.cjs <keyfile> <out.png>
const { chromium } = require('playwright'); const fs = require('fs');
const key = fs.readFileSync(process.argv[2], 'utf8').trim(), out = process.argv[3]; const B = 'http://127.0.0.1:8787';
(async () => {
  await fetch('http://127.0.0.1:8799/live?on=1&reset=1');   // live queue + empty request list (SEC-003)
  const opts = (await (await fetch(B + '/api/link-editor', { headers: { authorization: 'Bearer ' + key } })).json()).content.assistance.options; const o = l => opts.find(x => x.label.startsWith(l));
  const seed = [[{ type: o('Kaunseling peranti').id, sub: o('Kaunseling peranti').subs[1].id, ticket: '2064', name: 'Pn Siti', note: 'Mahu semak cara guna inhaler' }],
    [{ type: o('MyUbat').id, sub: o('MyUbat').subs[1].id, ticket: '2071', name: 'Encik Ramli', note: '' }], [{ type: o('Kaunseling ubat').id, ticket: '2075', name: 'Pn Mei' }]];
  for (const [i, [m]] of seed.entries()) await fetch(B + '/api/request', { method: 'POST', headers: { 'content-type': 'application/json', 'cf-connecting-ip': '10.5.' + i + '.1' }, body: JSON.stringify({ consent: true, ...m }) });
  const b = await chromium.launch(); const pg = await b.newPage({ viewport: { width: 1000, height: 720 } });
  await pg.goto(B + '/tasks'); await pg.fill('#key', key); await pg.click('#lock-form button'); await pg.waitForTimeout(1500);
  await pg.fill('#who', 'Aini'); await pg.getByRole('button', { name: 'Ambil' }).last().click(); await pg.waitForTimeout(1200); await pg.fill('input.remark', 'Beri leaflet'); await pg.screenshot({ path: out }); await b.close();
})();
