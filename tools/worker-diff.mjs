// Readable Worker diff: code lines as-is, embedded assets decoded and pretty-split.
import fs from 'fs'; import { execFileSync } from 'child_process';
const [a, b, outDir] = process.argv.slice(2);
const split = f => { const t = fs.readFileSync(f, 'utf8'); const i = t.indexOf('export default withLinkEditor(makeWorker('); const j = t.indexOf('}),', i);
  const assetsStart = i + 'export default withLinkEditor(makeWorker('.length;
  // assets object is a JSON literal; find its end by brace matching
  let d = 0, k = assetsStart; for (; k < t.length; k++) { if (t[k] === '{') d++; else if (t[k] === '}') { d--; if (d === 0) break; } }
  const assets = JSON.parse(t.slice(assetsStart, k + 1));
  return { code: (t.slice(0, i) + '/*ASSETS*/' + t.slice(k + 1)).replace(/;(?=\S)/g, ';\n'), assets };
};
const A = split(a), B = split(b);
fs.mkdirSync(outDir, { recursive: true });
const w = (n, s) => fs.writeFileSync(outDir + '/' + n, s);
w('a.code', A.code); w('b.code', B.code);
let out = ''; const run = (x, y, label) => { try { execFileSync('diff', ['-u', '--label', 'R5/' + label, '--label', 'R6/' + label, x, y]); return ''; } catch (e) { return e.stdout.toString(); } };
out += run(outDir + '/a.code', outDir + '/b.code', 'RxOTG-Worker.js (code)');
for (const p of Object.keys(B.assets)) {
  const da = A.assets[p] ? Buffer.from(A.assets[p].base64, 'base64') : Buffer.alloc(0), db = Buffer.from(B.assets[p].base64, 'base64');
  if (da.equals(db)) continue;
  if (!/(javascript|html|css|json|text)/.test(B.assets[p].type || B.assets[p].contentType || 'text')) { out += `Binary asset ${p} changed\n`; continue; }
  const pretty = s => s.toString('utf8').replace(/;(?=\S)/g, ';\n').replace(/></g, '>\n<');
  w('a.asset', pretty(da)); w('b.asset', pretty(db)); out += run(outDir + '/a.asset', outDir + '/b.asset', 'asset ' + p);
}
for (const p of Object.keys(A.assets)) if (!B.assets[p]) out += `Asset ${p} removed\n`;
process.stdout.write(out);
