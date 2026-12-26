import path from 'node:path';
import { app } from 'electron';

/** Reads resolve inside the app directory; asar is transparent to fs and loadFile. */
const root = path.join(app.getAppPath(), 'dist');

export const uiPath = (file: string): string => path.join(root, 'ui', 'screens', file);
export const assetPath = (rel: string): string => path.join(root, rel);