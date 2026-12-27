#!/usr/bin/env node
// Start the emulator in Chromium, use the app by touch, and save pictures.
//   node smoke.mjs [folder for the pictures]
import { spawn } from 'node:child_process';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import fs from 'node:fs';
const { chromium } = createRequire(import.meta.url)('playwright');

const here = path.dirname(fileURLToPath(import.meta.url));
const out = process.argv[2] ?? path.join(here, 'smoke');
const port = 8097;
fs.mkdirSync(out, { recursive: true });
const server = spawn(process.execPath, [path.join(here, 'serve.mjs'), path.join(here, 'web'), port], { stdio: ['ignore', 'pipe', 'inherit'] });
await new Promise((resolve) => server.stdout.once('data', resolve));
const browser = await chromium.launch();
let failed = false;
try {
  const page = await browser.newPage({ viewport: { width: 1000, height: 900 } });
  page.on('pageerror', (error) => { failed = true; console.error('page error:', error.message); });
  await page.goto(`http://127.0.0.1:${port}/`);
  await page.waitForFunction(() => window.emulatorTiming.app !== undefined, undefined, { timeout: 90_000 });

  const canvas = page.locator('#screen');
  const pixel = (x, y) => canvas.evaluate((c, [x, y]) => [...c.getContext('2d').getImageData(x, y, 1, 1).data].slice(0, 3), [x, y]);
  const area = (x, y, w, h) => canvas.evaluate((c, box) => c.getContext('2d').getImageData(...box).data.join(), [x, y, w, h]);
  const until = async (what, test) => {
    const start = performance.now();
    while (!await test()) {
      if (performance.now() - start > 20_000) throw new Error(`${what}: not after 20 seconds`);
      await page.waitForTimeout(20);
    }
    return Math.round(performance.now() - start);
  };
  const near = (a, b) => a.every((value, i) => Math.abs(value - b[i]) < 12);
  const orange = async (x, y) => near(await pixel(x, y), [232, 129, 55]);
  const save = async (name) => {
    await page.waitForTimeout(4000); // the app draws the rest of the screen
    const data = await canvas.evaluate((c) => c.toDataURL('image/png'));
    fs.writeFileSync(path.join(out, name), Buffer.from(data.split(',')[1], 'base64'));
  };
  const tap = async (x, y) => {
    const box = await canvas.boundingBox();
    await page.mouse.click(box.x + x * box.width / 800, box.y + y * box.height / 480, { delay: 60 });
  };

  await until('the first screen', async () => near(await pixel(690, 375), [41, 57, 82]) && await orange(100, 80));
  const drawn = await page.evaluate(() => performance.now() / 1000);
  const timing = await page.evaluate(() => window.emulatorTiming);
  console.log('seconds after the page opened:', JSON.stringify({ ...timing, drawn }, (_, v) => typeof v === 'number' ? Math.round(v * 10) / 10 : v));
  await save('now.png');
  await page.screenshot({ path: path.join(out, 'page.png') });

  const title = await area(404, 124, 380, 24);
  await tap(733, 391);
  console.log(`Next: a new title after ${await until('Next', async () => await area(404, 124, 380, 24) !== title)} ms`);
  await save('next.png');
  for (const [name, x] of [['Search', 320], ['Queue', 453], ['Devices', 590]]) {
    await tap(x, 91);
    console.log(`${name}: the tab is orange after ${await until(name, () => orange(x - 40, 75))} ms`);
    await save(`${name.toLowerCase()}.png`);
  }
  await tap(320, 91);
  await until('Search', () => orange(280, 75));
  await page.waitForTimeout(1500);
  const cursor = () => area(92, 130, 14, 36);
  const empty = await cursor();
  await tap(300, 150);
  console.log(`Text field: the cursor shows after ${await until('Cursor', async () => await cursor() !== empty)} ms`);
  const text = () => area(108, 130, 200, 36);
  const before = await text();
  await page.keyboard.type('Luz 2?', { delay: 100 });
  console.log(`Keyboard: the text shows after ${await until('Keyboard', async () => await text() !== before)} ms`);
  await page.keyboard.press('Enter');
  await save('typed.png');
} catch (error) {
  failed = true;
  console.error(error.message);
  for (const page of browser.contexts().flatMap((context) => context.pages())) {
    await page.screenshot({ path: path.join(out, 'failed.png') });
    console.error(await page.locator('#log').textContent());
  }
} finally {
  await browser.close();
  server.kill();
}
process.exit(failed ? 1 : 0);
