#!/usr/bin/env node
// Start the emulator in Chromium, use the desktop by touch, and save pictures.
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

// Open the page, and wait for the tablet. The name goes before each result.
async function start(name, query) {
  const page = await browser.newPage({ viewport: { width: 1000, height: 900 } });
  page.on('pageerror', (error) => { failed = true; console.error('page error:', error.message); });
  await page.goto(`http://127.0.0.1:${port}/${query}`);
  await page.waitForFunction(() => window.emulatorTiming.ready !== undefined, undefined, { timeout: 60_000 });

  const canvas = page.locator('#screen');
  const pixel = (x, y) => canvas.evaluate((c, [x, y]) => [...c.getContext('2d').getImageData(x, y, 1, 1).data].slice(0, 3), [x, y]);
  const area = (x, y, w, h) => canvas.evaluate((c, box) => c.getContext('2d').getImageData(...box).data.join(), [x, y, w, h]);
  const until = async (what, test, seconds = 20) => {
    const start = performance.now();
    while (!await test()) {
      if (performance.now() - start > seconds * 1000) throw new Error(`${what}: not after ${seconds} seconds`);
      await page.waitForTimeout(20);
    }
    console.log(`${name}, ${what}: ${((performance.now() - start) / 1000).toFixed(1)} s`);
  };
  const is = async (x, y, color) => (await pixel(x, y)).every((value, i) => Math.abs(value - color[i]) < 12);
  const changes = (...box) => area(...box).then((before) => async () => await area(...box) !== before);
  const save = async (file) => {
    const data = await canvas.evaluate((c) => c.toDataURL('image/png'));
    fs.writeFileSync(path.join(out, `${name}-${file}`), Buffer.from(data.split(',')[1], 'base64'));
  };
  const tap = async (x, y) => {
    const box = await canvas.boundingBox();
    await page.mouse.click(box.x + x * box.width / 800, box.y + y * box.height / 480, { delay: 60 });
  };
  const rest = (seconds) => page.waitForTimeout(seconds * 1000);

  // Places on the screen of the tablet.
  const ORANGE = [232, 129, 55], DARK = [16, 23, 38], WHITE = [248, 252, 248];
  const tab = { now: [108, 80], search: [284, 80] };
  const tocata = () => is(...tab.now, ORANGE);
  const desktop = () => is(400, 460, [144, 148, 152]); // the wallpaper
  const menu = [42, 200], minimize = [742, 30], close = [772, 30], runningApp = [40, 280];
  const openFromMenu = async (submenu, item) => {
    await tap(...menu);
    await rest(3);
    await tap(180, submenu);
    await rest(2);
    await save(`menu-${submenu}.png`);
    await tap(600, item);
  };

  return { page, canvas, is, until, changes, save, tap, rest, tocata, desktop, openFromMenu, minimize, close, runningApp, tab, ORANGE, DARK, WHITE };
}

// What each program has on the screen: [submenu, item, test, name].
const programs = {
  tocata: [58, 58, ({ tocata }) => tocata(), 'Tocata'],
  zork1: [275, 58, ({ is }) => is(700, 372, [30, 43, 30]), 'Zork I'],
  2048: [275, 130, ({ is }) => is(590, 277, [143, 122, 102]), '2048'],
};

async function testDesktop(query, program) {
  const tablet = await start('desktop', query);
  const { page, until, save, rest, desktop, openFromMenu } = tablet;
  await until('the wallpaper', desktop);
  console.log(`desktop, seconds after the page opened: ${await page.evaluate(() => (performance.now() / 1000).toFixed(1))}`);
  await rest(1);
  await save('start.png');
  const [submenu, item, test, title] = programs[program];
  await openFromMenu(submenu, item);
  await until(`${title}, opened from the menu`, () => test(tablet), 60);
  await rest(2);
  await save(`${program}.png`);
}

async function testZork() {
  const tablet = await start('zork1', '?app=zork1');
  const { page, until, changes, save, tap, rest } = tablet;
  await until('on the screen, after the state', () => programs.zork1[2](tablet));
  await rest(1);
  await save('start.png');
  // Without a click first: the page gives the keys to the tablet.
  for (const command of ['open mailbox', 'read leaflet']) {
    const moves = await changes(755, 65, 35, 30);
    await page.keyboard.type(command, { delay: 100 });
    await page.keyboard.press('Enter');
    await until(`"${command}": the count of moves changes`, moves);
    await rest(1);
  }
  await save('leaflet.png');
  const entry = [100, 360, 600, 30];
  const letters = await changes(...entry);
  await page.keyboard.down('x');
  await rest(2);
  await page.keyboard.up('x');
  await until('A key that stays down', letters);
  await save('repeat.png');
  const cleared = await changes(...entry);
  await page.keyboard.press('Enter');
  await until('Enter: the line is empty', cleared);
  await rest(2);
  const place = await changes(100, 65, 200, 30);
  await tap(140, 425);
  await until('The button N: another place', place);
  await rest(1);
  await save('north.png');
}

async function test2048() {
  const tablet = await start('2048', '?app=2048');
  const { page, until, changes, save, tap, rest } = tablet;
  await until('on the screen, after the state', () => programs[2048][2](tablet));
  await rest(1);
  await save('start.png');
  const board = [100, 65, 460, 385];
  let changed = await changes(...board);
  for (const key of ['Left', 'Down', 'Right', 'Up']) await page.keyboard.press(`Arrow${key}`, { delay: 60 });
  await until('Arrow keys: the board changes', changed);
  await rest(4);
  await save('moves.png');
  changed = await changes(...board);
  for (const [x, y] of [[600, 415], [671, 415], [745, 415], [671, 345]]) { await tap(x, y); await rest(1); }
  await until('Arrow buttons: the board changes', changed);
  await rest(4);
  await save('touch.png');
}

async function testTocata() {
  const { page, canvas, is, until, changes, save, tap, rest, tocata, desktop, openFromMenu, minimize, close, runningApp, tab, ORANGE, DARK, WHITE } = await start('tocata', '?app=tocata');
  await until('on the screen, after the state', tocata);
  const drawn = await page.evaluate(() => performance.now() / 1000);
  const timing = await page.evaluate(() => window.emulatorTiming);
  console.log('tocata, seconds after the page opened:', JSON.stringify({ ...timing, drawn }, (_, v) => typeof v === 'number' ? Math.round(v * 10) / 10 : v));
  await rest(1);
  await save('tocata.png');
  await page.screenshot({ path: path.join(out, 'page.png') });

  let changed = await changes(414, 126, 300, 34);
  await tap(716, 366);
  await until('Next: a new title', changed);

  await tap(336, 92);
  await until('Search: the tab is orange', () => is(...tab.search, ORANGE));
  await rest(2);
  await tap(300, 146);
  await rest(2);
  changed = await changes(130, 130, 200, 34);
  await page.keyboard.type('Luz 2?', { delay: 100 });
  await until('Search: the text shows', changed);
  await rest(2);
  changed = await changes(90, 180, 600, 100);
  await page.keyboard.press('Enter');
  await until('Search: the results show', changed);
  await rest(2);
  await save('search.png');

  await tap(...minimize);
  await until('Minimize: the desktop', desktop);
  await rest(2);
  await save('desktop.png');
  await tap(...runningApp);
  await until('Back to Tocata', () => is(...tab.search, ORANGE));

  await tap(...close);
  await until('Close: the desktop', desktop);
  await rest(3);
  await openFromMenu(58, 58);
  await until('Tocata, opened from the menu', tocata, 60);
  await rest(2);

  await page.getByRole('button', { name: 'Full screen' }).click();
  await until('Full screen', () => is(30, 15, ORANGE), 30);
  await rest(4);
  await save('full-screen.png');
  await page.getByRole('button', { name: 'Full screen' }).click();
  await until('Full screen ends', tocata, 30);
  await rest(4);

  await openFromMenu(130, 58);
  await until('X Terminal, opened from the menu', async () => await is(700, 300, WHITE) && !await is(700, 200, DARK), 60);
  await rest(8);
  changed = await changes(90, 280, 400, 60);
  await canvas.focus();
  await page.keyboard.type('uname -m', { delay: 100 });
  await page.keyboard.press('Enter');
  await until('X Terminal: the command shows', changed);
  await rest(3);
  await save('terminal.png');
  await tap(...close);
  await until('X Terminal closes', tocata, 30);
}

try {
  // An unknown name must open the desktop too.
  await Promise.all([
    testTocata(),
    testDesktop('', 'tocata').then(() => testDesktop('?app=unknown', 'zork1')).then(() => testDesktop('', '2048')),
    testZork().then(test2048),
  ]);
} catch (error) {
  failed = true;
  console.error(error.message);
  for (const [i, page] of browser.contexts().flatMap((context) => context.pages()).entries()) {
    await page.screenshot({ path: path.join(out, `failed-${i + 1}.png`) });
    console.error(await page.locator('#log').textContent());
  }
} finally {
  await browser.close();
  server.kill();
}
process.exit(failed ? 1 : 0);
