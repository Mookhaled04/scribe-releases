// Watches the files Scribe's launch check hashes (Resources/engine, python, scribe-mcp) while the
// app starts, and records every file whose metadata changes: the check fails a file whose dev,
// ino, size, mode, mtime or ctime moves while it runs. macOS writing its own attributes onto a
// quarantined app's files on first launch changes ctime and nothing else.
//
//   node watch_runtime.js <Scribe.app> <out.json> <stop-file>
const fs = require('node:fs');
const path = require('node:path');

const [app, outFile, stopFile] = process.argv.slice(2);
const resources = path.join(app, 'Contents', 'Resources');
const ROOTS = ['engine', 'python', 'scribe-mcp'];
const META = ['dev', 'ino', 'size', 'mode', 'mtimeMs', 'ctimeMs'];

function snapshot() {
  const map = new Map();
  for (const root of ROOTS) {
    const walk = (dir) => {
      let entries;
      try { entries = fs.readdirSync(dir, { withFileTypes: true }); } catch { return; }
      for (const e of entries) {
        const full = path.join(dir, e.name);
        let st;
        try { st = fs.lstatSync(full); } catch { continue; }
        map.set(path.relative(resources, full), META.map((k) => st[k]));
        if (st.isDirectory()) walk(full);
      }
    };
    walk(path.join(resources, root));
  }
  return map;
}

const started = Date.now();
const first = snapshot();
let last = first;
const changes = [];
const added = new Set();
const gone = new Set();
const tick = () => {
  const now = snapshot();
  const t = Date.now() - started;
  for (const [rel, meta] of now) {
    const before = last.get(rel);
    if (!before) { if (!first.has(rel)) added.add(rel); continue; }
    const moved = META.filter((k, i) => before[i] !== meta[i]);
    if (moved.length) changes.push({ t, rel, moved });
  }
  for (const rel of last.keys()) if (!now.has(rel)) gone.add(rel);
  last = now;
};
const write = () => {
  const files = new Set(changes.map((c) => c.rel));
  const fields = {};
  for (const c of changes) for (const k of c.moved) fields[k] = (fields[k] || 0) + 1;
  const summary = {
    nodes: first.size, changedFiles: files.size, changeEvents: changes.length, fields,
    firstChangeMs: changes[0]?.t ?? null, lastChangeMs: changes.at(-1)?.t ?? null,
    added: [...added].slice(0, 50), gone: [...gone].slice(0, 50),
    sample: changes.slice(0, 40),
  };
  fs.writeFileSync(outFile, JSON.stringify(summary, null, 2));
  console.log(JSON.stringify({ ...summary, sample: undefined, added: added.size, gone: gone.size }));
};
const timer = setInterval(() => {
  tick();
  if (fs.existsSync(stopFile)) { clearInterval(timer); write(); }
}, 400);
