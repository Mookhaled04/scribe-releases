'use strict';
// Perf probe (perf-probe.yml): launch the source app (cwd = hud-electron) on each ANGLE backend, a
// cold then a warm launch with throwaway data, and print numbers only: GPU feature status,
// STARTUP_SUMMARY milestones and the shader caches' file counts. Never prints paths or text.
//   node perf-probe-launch.cjs [--exe <Meet Scribe.exe>]   (default: node_modules electron, source app)
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const http = require('node:http');
const { spawn, spawnSync } = require('node:child_process');

const argv = process.argv.slice(2);
const exeArg = argv.includes('--exe') ? argv[argv.indexOf('--exe') + 1] : null;
const HUD = process.cwd();
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const getJson = (port, p) => new Promise((resolve, reject) => {
  const r = http.get({ host: '127.0.0.1', port, path: p, timeout: 3000 }, (res) => {
    let b = ''; res.on('data', (c) => { b += c; }); res.on('end', () => { try { resolve(JSON.parse(b)); } catch (e) { reject(e); } });
  });
  r.on('error', reject); r.on('timeout', () => r.destroy(new Error('timeout')));
});
async function evalMain(port, expr) {
  const list = await getJson(port, '/json/list');
  const ws = new WebSocket(list[0].webSocketDebuggerUrl);
  await new Promise((res, rej) => { ws.onopen = res; ws.onerror = rej; });
  const out = await new Promise((res) => {
    ws.onmessage = (m) => { const d = JSON.parse(m.data); if (d.id === 1) res(d.result?.result?.value); };
    ws.send(JSON.stringify({ id: 1, method: 'Runtime.evaluate', params: { expression: expr, returnByValue: true } }));
  });
  ws.close(); return out;
}
function dirStats(dir) {
  let files = 0, bytes = 0;
  const walk = (d) => { let l = []; try { l = fs.readdirSync(d, { withFileTypes: true }); } catch { return; }
    for (const e of l) { const p = path.join(d, e.name); if (e.isDirectory()) walk(p); else { files++; try { bytes += fs.statSync(p).size; } catch {} } } };
  walk(dir); return { files, kb: Math.round(bytes / 1024) };
}
function findFiles(root, name, out = []) {
  let l = []; try { l = fs.readdirSync(root, { withFileTypes: true }); } catch { return out; }
  for (const e of l) { const p = path.join(root, e.name); if (e.isDirectory()) findFiles(p, name, out); else if (e.name === name) out.push(p); }
  return out;
}
function startupNumbers(logs) {
  for (const f of logs) {
    const lines = fs.readFileSync(f, 'utf8').split(/\r?\n/).filter((l) => l.includes('STARTUP_SUMMARY'));
    if (!lines.length) continue;
    const nums = {};
    for (const m of lines[lines.length - 1].matchAll(/["']?([A-Za-z_][\w]*)["']?\s*:\s*(-?\d+(?:\.\d+)?)/g)) nums[m[1]] = Number(m[2]);
    return nums;
  }
  return null;
}
(async () => {
  const exe = exeArg || require(path.join(HUD, 'node_modules', 'electron'));
  const base = fs.mkdtempSync(path.join(os.tmpdir(), 'probe-'));
  const report = { electron: exeArg ? 'packaged' : require(path.join(HUD, 'node_modules', 'electron', 'package.json')).version, runs: [] };
  for (const angle of ['d3d11', 'vulkan']) {
    const appData = path.join(base, angle, 'appdata');
    fs.mkdirSync(appData, { recursive: true });
    for (const launch of ['cold', 'warm']) {
      const data = path.join(base, angle, 'data-' + launch); fs.mkdirSync(data, { recursive: true });
      for (const f of [path.join(HUD, 'debug.log')]) try { fs.rmSync(f); } catch {}
      const port = 9600 + Math.floor(Math.random() * 300);
      const env = { ...process.env, APPDATA: appData, LOCALAPPDATA: path.join(base, angle, 'local'), SCRIBE_DATA_DIR: data, SCRIBE_ANGLE: angle,
        SCRIBE_NO_LOGIN_ITEM: '1', SCRIBE_NO_PREWARM: '1' };
      delete env.NODE_OPTIONS;
      const args = exeArg ? [`--inspect=${port}`] : [`--inspect=${port}`, HUD, '--live', '--owner'];
      if (process.platform === 'linux' && process.getuid?.() === 0) args.unshift('--no-sandbox');
      if (process.platform === 'linux') env.XDG_CONFIG_HOME = appData;
      const t0 = Date.now();
      const child = spawn(exe, args, { env, cwd: exeArg ? path.dirname(exe) : HUD, stdio: 'ignore' });
      let gpu = null, nums = null;
      for (let i = 0; i < 60 && !nums; i++) {
        await sleep(1000);
        if (!gpu) gpu = await evalMain(port, "(()=>{const s=process.mainModule.require('electron').app.getGPUFeatureStatus();return {compositing:s.gpu_compositing,raster:s.rasterization,webgl:s.webgl}})()").catch(() => null);
        nums = startupNumbers([path.join(HUD, 'debug.log'), ...findFiles(data, 'debug.log'), ...findFiles(appData, 'debug.log')].filter((f) => fs.existsSync(f)));
      }
      if (process.platform === 'win32') spawnSync('taskkill', ['/PID', String(child.pid), '/T', '/F'], { stdio: 'ignore' }); else child.kill('SIGKILL');
      await sleep(2000);
      const ud = path.join(appData, 'Meet Scribe');
      const pick = (o, keys) => o && Object.fromEntries(keys.filter((k) => k in o).map((k) => [k, o[k]]));
      report.runs.push({ angle, launch, secs: Math.round((Date.now() - t0) / 1000), gpu,
        startup: pick(nums, ['readyDone', 'pagePainted', 'shown', 'listDrawn', 'backendReady', 'backendSpawn', 'r_bridge', 'mainFile']),
        GrShaderCache: dirStats(path.join(ud, 'GrShaderCache')), ShaderCache: dirStats(path.join(ud, 'ShaderCache')), GraphiteDawnCache: dirStats(path.join(ud, 'GraphiteDawnCache')) });
    }
  }
  for (const r of report.runs) console.log(JSON.stringify({ electron: report.electron, ...r }));
  fs.rmSync(base, { recursive: true, force: true });
})().catch((e) => { console.error('probe failed:', e && e.message); process.exit(1); });
