import { app, Menu, clipboard, shell, type BrowserWindow } from 'electron';
import { buildDiagnostics } from '../provision/diagnostics.js';
import { logPath } from '../provision/log.js';
import { BUILD } from '../buildinfo.js';
import { crashDir, ensureCrashDir } from '../crash.js';

export function installMenu(win: BrowserWindow): void {
  const diag = async () => {
    win.webContents.send('help:busy', true);
    try {
      const zip = await buildDiagnostics();
      shell.showItemInFolder(zip);
      win.webContents.send('help:done', 'Diagnostics saved');
    } catch (e) {
      win.webContents.send('help:done', `Could not collect: ${(e as Error).message}`);
    } finally {
      win.webContents.send('help:busy', false);
    }
  };

  Menu.setApplicationMenu(Menu.buildFromTemplate([
    { label: 'File', submenu: [{ role: 'quit' }] },
    { label: 'Edit', submenu: [{ role: 'copy' }, { role: 'paste' }] },
    { label: 'View', submenu: [{ role: 'reload' }, { role: 'toggleDevTools' }, { type: 'separator' }, { role: 'resetZoom' }, { role: 'zoomIn' }, { role: 'zoomOut' }] },
    {
      label: 'Help',
      submenu: [
        { label: 'Save diagnostics…', click: diag },
        { label: 'Open logs folder', click: () => shell.showItemInFolder(logPath('provision')) },
        { label: 'Open crash reports folder', click: async () => { await ensureCrashDir(); shell.showItemInFolder(crashDir()); } },
        { label: 'Copy version info', click: () => clipboard.writeText(`BarrelCFD ${app.getVersion()} (${BUILD.commit.slice(0, 8)}, ${BUILD.date})`) },
        { type: 'separator' },
        { label: 'About BarrelCFD', click: () => win.webContents.send('help:about', { version: app.getVersion(), build: BUILD }) },
      ],
    },
  ]));
}
