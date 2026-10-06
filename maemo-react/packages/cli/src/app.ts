// The application manifest (app.json) and the install paths on the tablet.
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

export const PREFIX = '/opt/n810-modern';
export const HOST = `${PREFIX}/bin/maemo-react-host`;
export const APPS = `${PREFIX}/share/maemo-react/apps`;
export const RUNTIME_DEPENDS = 'maemo-react-runtime (>= 0.1.0)';

export interface AppManifest {
  /** The Debian package name: a-z, 0-9, "+", "-" and ".". */
  id: string;
  /** The name in the menu. */
  name: string;
  version: string;
  description?: string;
  maintainer?: string;
  /** A PNG file, relative to the application folder. */
  icon?: string;
  deploy?: { host?: string; port?: number; user?: string };
}

export function readManifest(dir: string): AppManifest {
  const path = join(dir, 'app.json');
  let m: AppManifest;
  try {
    m = JSON.parse(readFileSync(path, 'utf8'));
  } catch (e) {
    throw new Error(`cannot read ${path}: ${(e as Error).message}`);
  }
  if (typeof m.id !== 'string' || !/^[a-z0-9][a-z0-9+.-]+$/.test(m.id)) {
    throw new Error(`app.json: "id" must be a Debian package name (a-z, 0-9, + - .), not ${JSON.stringify(m.id)}`);
  }
  if (typeof m.name !== 'string' || m.name === '') throw new Error('app.json: "name" is missing');
  if (typeof m.version !== 'string' || !/^[0-9][A-Za-z0-9.+~-]*$/.test(m.version)) {
    throw new Error(`app.json: "version" must start with a digit, not ${JSON.stringify(m.version)}`);
  }
  return m;
}
