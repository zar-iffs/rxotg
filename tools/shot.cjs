const {chromium}=require('playwright');const fs=require('fs');const key=fs.readFileSync(process.argv[2],'utf8').trim();
(async()=>{const b=await chromium.launch();const ed=await b.newPage({viewport:{width:900,height:900}});
await ed.route('https://portal.test/**',async r=>{const u=r.request().url().replace('https://portal.test','http://127.0.0.1:8787');await r.fulfill({response:await r.fetch({url:u})});});
await ed.goto('https://portal.test/editor',{waitUntil:'networkidle'});await ed.fill('#portal-url','https://portal.test/');await ed.fill('#editor-key',key);await ed.click('#connect');await ed.waitForTimeout(2500);
const s=ed.locator('#assist-editor');await s.locator('summary').click();await s.scrollIntoViewIfNeeded();await s.screenshot({path:process.argv[3]+'/editor-bantuan.png'});await b.close();})();
