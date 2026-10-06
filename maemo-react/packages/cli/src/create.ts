// maemo-react create: make a new application folder.
import { existsSync, mkdirSync, readdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { iconPng, colorFor } from './png.js';
import { templateFiles } from './templates.js';

export function createApp(dir: string, id: string, name: string): void {
  if (existsSync(dir) && readdirSync(dir).length > 0) throw new Error(`${dir} is not empty`);
  if (!/^[a-z0-9][a-z0-9+.-]+$/.test(id)) throw new Error(`the id must be a Debian package name (a-z, 0-9, + - .), not ${id}`);
  for (const [path, text] of Object.entries(templateFiles(id, name))) {
    mkdirSync(dirname(join(dir, path)), { recursive: true });
    writeFileSync(join(dir, path), text);
  }
  writeFileSync(join(dir, 'icon.png'), iconPng(64, colorFor(id)));
}
