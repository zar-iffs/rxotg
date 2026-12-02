// Minimal Cloudflare D1 adapter over node:sqlite for local simulation (not the real D1 service).
import { DatabaseSync } from 'node:sqlite';

const norm = v => (v instanceof ArrayBuffer ? new Uint8Array(v) : v === undefined ? null : v);

class Stmt {
  constructor(db, sql, params = []) { this.db = db; this.sql = sql; this.params = params; }
  bind(...p) { return new Stmt(this.db, this.sql, p.map(norm)); }
  _exec() {
    const s = this.db.prepare(this.sql);
    if (/^\s*(SELECT|WITH)/i.test(this.sql) || /\bRETURNING\b/i.test(this.sql)) return { rows: s.all(...this.params), changes: 0 };
    const r = s.run(...this.params);
    return { rows: [], changes: Number(r.changes) };
  }
  async first() { const r = this._exec(); return r.rows[0] ?? null; }
  async all() { const r = this._exec(); return { results: r.rows, meta: { changes: r.changes } }; }
  async run() { const r = this._exec(); return { success: true, meta: { changes: r.changes } }; }
}

export class D1 {
  constructor() { this.db = new DatabaseSync(':memory:'); this.statements = 0; }
  prepare(sql) { this.statements++; return new Stmt(this.db, sql); }
  async batch(list) {
    this.db.exec('BEGIN');
    try {
      const out = list.map(s => { const r = s._exec(); return { results: r.rows, meta: { changes: r.changes } }; });
      this.db.exec('COMMIT');
      return out;
    } catch (e) { this.db.exec('ROLLBACK'); throw e; }
  }
}
