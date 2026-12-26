import { app } from 'electron';
import path from 'node:path';

/** Packaged reads from resources; dev reads from dist, which is where assets land. */
const root = app.isPackaged ? process.resourcesPath : path.join(app.getAppPath(), 'dist');

export const uiPath = (file: string): string => path.join(root, 'ui', 'screens', file);
export const assetPath = (rel: string): string => path.join(root, rel);
