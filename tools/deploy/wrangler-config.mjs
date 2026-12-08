// Writes a wrangler.json that keeps the live Worker's runtime settings exactly as they are now.
// Input: the result of GET /accounts/{id}/workers/scripts/{name}/settings (Cloudflare API).
// Refuses to continue if the live Worker has bindings this deploy would not carry over,
// so a deploy can never silently drop the D1 database or another binding.
// Usage: node wrangler-config.mjs <settings.json> <worker-name> <main-file> <out.json>
import { readFileSync, writeFileSync } from 'node:fs';

const [settingsPath, name, main, out] = process.argv.slice(2);
const fail = (m) => { console.log(`::error::${m}`); process.exit(1); };
const body = JSON.parse(readFileSync(settingsPath, 'utf8'));
if (body.success === false) fail(`Cloudflare API refused: ${JSON.stringify(body.errors)}`);
const s = body.result ?? body;

const bindings = s.bindings ?? [];
// Kept by wrangler without being listed: secrets (UPDATE_KEY). Must be listed: D1.
const allowed = new Set(['d1', 'secret_text']);
const extra = bindings.filter((b) => !allowed.has(b.type));
if (extra.length) fail(`Live Worker has bindings this workflow does not carry over: ${extra.map((b) => `${b.name} (${b.type})`).join(', ')}. Not deploying.`);
const db = bindings.find((b) => b.type === 'd1' && b.name === 'DB');
if (!db?.id) fail('Live Worker has no D1 binding named DB. Not deploying.');
if (!bindings.some((b) => b.type === 'secret_text' && b.name === 'UPDATE_KEY')) fail('Live Worker has no UPDATE_KEY secret. Not deploying.');
if (!s.compatibility_date) fail('Live Worker has no compatibility date.');
if ((s.tail_consumers ?? []).length) fail('Live Worker has tail consumers; this workflow does not carry them over. Not deploying.');

const cfg = {
  name,
  main,
  no_bundle: true,            // upload the file exactly as built, no esbuild rewrite
  workers_dev: true,          // keep the *.workers.dev address
  keep_vars: true,
  compatibility_date: s.compatibility_date,
  compatibility_flags: s.compatibility_flags ?? [],
  d1_databases: [{ binding: 'DB', database_id: db.id }],
};
if (s.logpush !== undefined) cfg.logpush = s.logpush;
if (s.observability) cfg.observability = s.observability;
if (s.placement?.mode) cfg.placement = { mode: s.placement.mode };
if (s.limits?.cpu_ms) cfg.limits = { cpu_ms: s.limits.cpu_ms };

writeFileSync(out, JSON.stringify(cfg, null, 2));
console.log(`Kept from live Worker: compatibility_date=${cfg.compatibility_date}, flags=[${cfg.compatibility_flags.join(', ')}], D1 binding DB, secret UPDATE_KEY (kept by Cloudflare).`);
