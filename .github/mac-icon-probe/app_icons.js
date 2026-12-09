'use strict';

// The meeting apps' real icons, read from their own executables (Windows shell icons) or app
// bundles (Mac), as PNG data URLs. The meeting-detected card asks with the call's process id; Settings, Meeting
// detection gets the icons of the apps installed here. A browser's icon says nothing about a
// web call, so a browser process gives no icon, and Google Meet (always in a browser) never
// asks. The pages fall back to the brand logos in workspace/renderer/app_logos.js.

const fs = require('node:fs');
const { execFile } = require('node:child_process');
const os = require('node:os');
const path = require('node:path');
const { app } = require('electron');
const { processImagePath } = require('./win32');

const BROWSERS = /^(chrome|msedge|firefox|brave|opera|opera_gx|vivaldi|arc|iexplore|browser|zen|floorp|librewolf|waterfox|thorium|chromium)\.exe$/i;
const DATA_URL = /^data:image\/png;base64,/;

const icons = new Map();   // app id -> data URL, from an install or a running call

function env(name) { return process.env[name] || ''; }

/** Where each app's executable usually lives (per-user installs first). */
function candidates(id) {
  const local = env('LOCALAPPDATA');
  const roaming = env('APPDATA');
  const pf = env('ProgramFiles');
  const pf86 = env('ProgramFiles(x86)');
  const latest = (dir, exe) => {
    // Squirrel installs (Discord, Slack) keep one app-<version> folder per update
    try {
      const versions = fs.readdirSync(dir).filter((d) => /^app-\d/.test(d)).sort().reverse();
      return versions.map((d) => path.join(dir, d, exe));
    } catch { return []; }
  };
  switch (id) {
    case 'zoom': return [path.join(roaming, 'Zoom', 'bin', 'Zoom.exe'), path.join(pf, 'Zoom', 'bin', 'Zoom.exe'), path.join(pf86, 'Zoom', 'bin', 'Zoom.exe')];
    case 'teams': return [path.join(local, 'Microsoft', 'Teams', 'current', 'Teams.exe')];   // classic Teams
    case 'slack': return [...latest(path.join(local, 'slack'), 'slack.exe'), path.join(pf, 'Slack', 'slack.exe')];
    case 'discord': return [...latest(path.join(local, 'Discord'), 'Discord.exe'), path.join(local, 'Discord', 'Update.exe')];
    default: return [];
  }
}

// New Teams is a Store app: its exe sits in a WindowsApps folder that cannot be listed, so the
// folder comes from the package repository in the registry (no PowerShell, about 30 ms).
const PACKAGES = String.raw`HKCU\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\Repository\Packages`;
const BACKSLASH = String.fromCharCode(92);
function storeAppExe(prefix, exe) {
  return new Promise((resolve) => {
    execFile('reg', ['query', PACKAGES, '/f', prefix, '/k'], { windowsHide: true, timeout: 5000 }, (err, out) => {
      if (err) return resolve([]);
      const keys = String(out).split(/\r?\n/).map((l) => l.trim()).filter((l) => l.includes(BACKSLASH + prefix));
      const folders = keys.map((k) => k.slice(k.lastIndexOf(BACKSLASH) + 1))
        .filter((name) => /^[\w.\-]+$/.test(name))
        .map((name) => path.join(env('ProgramFiles'), 'WindowsApps', name, exe));
      resolve(folders.sort().reverse());
    });
  });
}

async function fromExe(exe) {
  if (!exe || BROWSERS.test(path.basename(exe))) return '';
  try {
    const image = await app.getFileIcon(exe, { size: 'large' });
    const url = image && !image.isEmpty() ? image.toDataURL() : '';
    return DATA_URL.test(url) ? url : '';
  } catch {
    return '';
  }
}

/** The icon of the process running this call, or ''; remembered for Settings. */
async function iconForCall(id, pid) {
  if (process.platform !== 'win32' || id === 'meet' || !Number.isInteger(pid) || pid <= 0) return icons.get(id) || '';
  const url = await fromExe(processImagePath(pid));
  if (url) icons.set(id, url);
  return url || icons.get(id) || '';
}

function macCandidates(id) {
  const homeApps = path.join(env('HOME'), 'Applications');
  const pair = (name) => [path.join('/Applications', name), path.join(homeApps, name)];
  switch (id) {
    case 'zoom': return pair('zoom.us.app');
    case 'teams': return [...pair('Microsoft Teams.app'), ...pair('Microsoft Teams (work or school).app'), ...pair('Microsoft Teams classic.app')];
    case 'slack': return pair('Slack.app');
    case 'discord': return pair('Discord.app');
    default: return [];
  }
}

// Mac: never app.getFileIcon. On macOS 27 Chromium's IconLoader::ReadIcon (icon_loader_mac.mm:62)
// stops the whole app on a worker thread, and Settings reads these icons at every launch, so
// 0.5.0-daybreak.1 quit 1.5 s after opening on any Mac with Zoom, Teams, Slack or Discord installed
// (tester crash report, 2026-12-09). The bundle's own .icns goes through sips in its own process
// instead: if that fails, the page shows the brand logo.
const PNG = Buffer.from([0x89, 0x50, 0x4e, 0x47]);
function run(cmd, args) {
  return new Promise((resolve) => {
    execFile(cmd, args, { timeout: 10000 }, (err, out) => resolve(err ? null : String(out)));
  });
}
async function fromBundle(bundle, exec = run) {
  const name = (await exec('/usr/bin/plutil', ['-extract', 'CFBundleIconFile', 'raw', '-o', '-',
    path.join(bundle, 'Contents', 'Info.plist')]) || '').trim();
  if (!name || name.includes('/') || name.startsWith('.')) return '';
  const icns = path.join(bundle, 'Contents', 'Resources', path.extname(name) ? name : `${name}.icns`);
  if (!fs.existsSync(icns)) return '';
  const png = path.join(os.tmpdir(), `scribe-icon-${process.pid}-${path.basename(bundle, '.app').replace(/\W+/g, '_')}.png`);
  try {
    if (await exec('/usr/bin/sips', ['-s', 'format', 'png', '-Z', '64', icns, '--out', png]) === null) return '';
    const data = fs.readFileSync(png);
    return data.subarray(0, 4).equals(PNG) ? `data:image/png;base64,${data.toString('base64')}` : '';
  } catch {
    return '';
  } finally {
    fs.rm(png, { force: true }, () => {});
  }
}

let installedRead = null;
/** Read the icons of the apps installed here, once. Resolves true when any icon is new. */
function loadInstalled(ids) {
  if (process.platform !== 'win32' && process.platform !== 'darwin') return Promise.resolve(false);
  installedRead ||= (async () => {
    let changed = false;
    for (const id of ids) {
      if (id === 'meet' || icons.has(id)) continue;
      const found = process.platform === 'darwin'
        ? macCandidates(id)
        : (id === 'teams' ? [...await storeAppExe('MSTeams_', 'ms-teams.exe'), ...candidates(id)] : candidates(id));
      for (const exe of found) {
        if (!fs.existsSync(exe)) continue;
        const url = process.platform === 'darwin' ? await fromBundle(exe) : await fromExe(exe);
        if (url) { icons.set(id, url); changed = true; break; }
      }
    }
    return changed;
  })();
  return installedRead;
}

function snapshot() { return Object.fromEntries(icons); }

module.exports = { iconForCall, loadInstalled, snapshot, fromBundle };
