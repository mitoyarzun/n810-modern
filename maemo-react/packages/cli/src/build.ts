// Bundle an application: src/main.tsx -> dist/app.js, an ES module for
// maemo-react-host with React inside and the maemo:* modules outside.
import { build } from 'esbuild';
import { join } from 'node:path';

export async function buildApp(dir: string): Promise<string> {
  const outfile = join(dir, 'dist', 'app.js');
  await build({
    entryPoints: [join(dir, 'src', 'main.tsx')],
    bundle: true,
    format: 'esm',
    target: 'es2020',
    platform: 'neutral',
    mainFields: ['module', 'main'],
    external: ['maemo:*'],
    jsx: 'automatic',
    define: { 'process.env.NODE_ENV': '"production"' },
    minify: true,
    outfile,
    logLevel: 'warning',
  });
  return outfile;
}
