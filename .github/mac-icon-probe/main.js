// Electron 43.8.3 probe: MODE=old calls app.getFileIcon on a real .app (what 0.5.0-daybreak.1 did),
// MODE=new runs Scribe's fixed loader (app_icons.js loadInstalled + fromBundle).
const { app } = require('electron');
const fs = require('fs');
app.whenReady().then(async () => {
  try {
    if (process.env.MODE === 'old') {
      const img = await app.getFileIcon('/Applications/zoom.us.app', { size: 'large' });
      console.log('OLD getFileIcon returned, empty=' + img.isEmpty());
    } else {
      const icons = require('./app_icons');
      const changed = await icons.loadInstalled(['zoom', 'teams', 'slack', 'discord', 'meet']);
      const snap = icons.snapshot();
      console.log('NEW changed=' + changed + ' zoom=' + (snap.zoom || '').slice(0, 40) + ' bytes=' + (snap.zoom || '').length);
      fs.writeFileSync(process.env.OUTPNG, Buffer.from((snap.zoom || '').split(',')[1] || '', 'base64'));
    }
  } catch (e) { console.log('threw ' + e.message); }
  setTimeout(() => app.quit(), 1500);
});
