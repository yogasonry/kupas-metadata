const { app, BrowserWindow, shell, Menu } = require('electron');
const path = require('path'), fs = require('fs');
const INSTAGRAM = 'https://www.instagram.com/yogasonry';
let win, timer; const taken = new Set();

function freePath(name) {
  const dir = app.getPath('downloads'), p = path.parse(path.basename(name)); let out, n = 1;
  do { out = path.join(dir, p.name + (n > 1 ? ` (${n})` : '') + p.ext); n++; } while (taken.has(out) || fs.existsSync(out));
  taken.add(out); return out;
}
function open() {
  win = new BrowserWindow({ width: 780, height: 740, backgroundColor: '#efe3cf', minWidth: 480, minHeight: 520, title: 'Kupas Metadata',
    webPreferences: { sandbox: true, contextIsolation: true, nodeIntegration: false } });
  win.webContents.setWindowOpenHandler(({ url }) => { if (url === INSTAGRAM) shell.openExternal(url); return { action: 'deny' }; });
  win.webContents.on('will-navigate', e => e.preventDefault());
  win.webContents.session.setPermissionRequestHandler((_w, p, cb) => cb(p === 'clipboard-sanitized-write'));
  // Saved files go to Downloads; the folder opens once after the last one.
  win.webContents.session.on('will-download', (_e, item) => {
    const out = freePath(item.getFilename()); item.setSavePath(out);
    item.once('done', (_x, state) => { taken.delete(out); if (state !== 'completed') return; clearTimeout(timer); timer = setTimeout(() => shell.showItemInFolder(out), 900); });
  });
  win.loadFile('index.html');
}
if (!app.requestSingleInstanceLock()) app.quit();
else {
  app.on('second-instance', () => { if (win) { if (win.isMinimized()) win.restore(); win.focus(); } });
  app.whenReady().then(() => { if (process.platform !== 'darwin') Menu.setApplicationMenu(null); open(); });
  app.on('window-all-closed', () => app.quit());
}
