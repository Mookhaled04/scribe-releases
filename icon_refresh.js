'use strict';

// Windows keeps a copy of each program's icon, found by the file's path. An update puts the new
// Meet Scribe.exe at the same path, so the taskbar, Start and the desktop kept the old icon (0.5 to
// 0.8, 2026-12-27). This tells Windows that icons changed. Naming only Scribe's own files did not
// help (SHCNE_UPDATEITEM); the general notice did, on a clean Windows with the released installers.
const fs = require('node:fs');
const path = require('node:path');

const SHCNE_ASSOCCHANGED = 0x08000000;
const SHCNF_FLUSH = 0x1000;

/** The first launch after an update. src/updater.js writes the new version there a little later. */
function isNewVersion(userDataDir, version) {
  try {
    const last = JSON.parse(fs.readFileSync(path.join(userDataDir, 'last-version.json'), 'utf8')).version;
    return Boolean(last) && last !== version;
  } catch { return false; }   // a new install: Windows has no old icon of it
}

/** Ask Windows to read its icons again. Off the main thread: the flush waits for the shell. */
function refreshShellIcons({ platform = process.platform, load = () => require('koffi').load('shell32.dll'), log = () => {} } = {}) {
  if (platform !== 'win32') return false;
  try {
    const notify = load().func('void __stdcall SHChangeNotify(int32_t event, uint32_t flags, void *item1, void *item2)');
    notify.async(SHCNE_ASSOCCHANGED, SHCNF_FLUSH, null, null, (err) => log('Icons refreshed after the update', err ? String(err.message || err) : 'ok'));
    return true;
  } catch (err) {
    log('Icon refresh:', err.message);
    return false;
  }
}

module.exports = { isNewVersion, refreshShellIcons };
