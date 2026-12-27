// Starts QEMU's N810 machine in this page and connects it to the canvas.
//
// QEMU runs in Web Workers. ui/browser.c (in qemu-n810.patch) shares its
// pixels in memory: this file copies them when browser_frame() changes, and
// sends pointer and key events back through browser_pointer/browser_key.
(() => {
  const $ = (id) => document.getElementById(id);
  const canvas = $('screen'), cover = $('cover'), progress = $('progress'), log = $('log');
  const context = canvas.getContext('2d', { alpha: false });
  const started = performance.now();
  // For the tests: seconds from the start of the page to each event.
  const timing = (window.emulatorTiming = {});
  const mark = (name) => { timing[name] ??= (performance.now() - started) / 1000; };
  const say = (text) => { $('status').textContent = text; };
  const query = new URLSearchParams(location.search);

  // The keys of the N810 that have no character, by KeyboardEvent.code.
  // QEMU's names are QKeyCodes, and Fn is "alt" there.
  const keys = {
    Enter: 'ret', Backspace: 'backspace', Escape: 'esc', Space: 'spc',
    ArrowUp: 'up', ArrowDown: 'down', ArrowLeft: 'left', ArrowRight: 'right',
    ShiftLeft: 'shift', ShiftRight: 'shift', ControlLeft: 'ctrl', ControlRight: 'ctrl',
    F4: 'f4', F6: 'f6', F7: 'f7', F8: 'f8',
  };
  // The characters, where Nokia's US layout has them: [key, 'fn' or 'shift'].
  const characters = {
    "'": ['apostrophe'], '?': ['apostrophe', 'shift'], ';': ['semicolon'], ':': ['semicolon', 'shift'],
    '-': ['minus'], '_': ['minus', 'shift'], '+': ['equal'], '=': ['equal', 'shift'],
    ',': ['comma'], '<': ['comma', 'shift'], '.': ['dot'], '>': ['dot', 'shift'],
  };
  [...'1234567890'].forEach((character, i) => { characters[character] = ['qwertyuiop'[i], 'fn']; });
  [...'!"@#\\/()*'].forEach((character, i) => { characters[character] = ['asdfghjkl'[i], 'fn']; });
  [...'^~%&$'].forEach((character, i) => { characters[character] = ['xcvbn'[i], 'fn']; });

  async function download(name, onBytes) {
    const response = await fetch(name);
    if (!response.ok) throw new Error(`${name}: HTTP ${response.status}`);
    const counter = new TransformStream({
      transform(chunk, controller) { onBytes(chunk.byteLength); controller.enqueue(chunk); },
    });
    let body = response.body.pipeThrough(counter);
    // Unpacked here, because the browser does it much faster than the guest.
    if (name.endsWith('.gz')) body = body.pipeThrough(new DecompressionStream('gzip'));
    return new Uint8Array(await new Response(body).arrayBuffer());
  }

  function connectScreen(Module) {
    let last = 0;
    const paint = () => {
      requestAnimationFrame(paint);
      const frame = Module._browser_frame();
      if (frame === last) return;
      last = frame;
      const width = Module._browser_width(), height = Module._browser_height();
      if (canvas.width !== width) canvas.width = width;
      if (canvas.height !== height) canvas.height = height;
      const shared = new Uint8ClampedArray(HEAPU8.buffer, Module._browser_pixels(), width * height * 4);
      // ImageData does not accept shared memory.
      context.putImageData(new ImageData(new Uint8ClampedArray(shared), width, height), 0, 0);
      timing.frames = (timing.frames ?? 0) + 1;
    };
    paint();
  }

  function connectInput(Module) {
    // A click is shorter than a finger's tap, and the driver of the tablet
    // needs some samples before it reports a touch. So a press has a minimum
    // time, and what comes after it waits.
    const PRESS_MS = 200;
    let down = false, freeAt = 0;
    const waiting = [];
    const flush = () => {
      while (waiting.length && performance.now() >= freeAt) {
        const [x, y, isDown, first] = waiting.shift();
        Module._browser_pointer(x, y, isDown ? 1 : 0);
        if (first) freeAt = performance.now() + PRESS_MS;
      }
      if (waiting.length) setTimeout(flush, freeAt - performance.now());
    };
    const point = (event, first = false) => {
      const box = canvas.getBoundingClientRect();
      const clamp = (value, max) => Math.max(0, Math.min(max - 1, Math.round(value)));
      const x = clamp((event.clientX - box.left) / box.width * canvas.width, canvas.width);
      const y = clamp((event.clientY - box.top) / box.height * canvas.height, canvas.height);
      waiting.push([x, y, down, first]);
      if (waiting.length === 1) flush();
    };
    canvas.addEventListener('pointerdown', (event) => {
      if (event.button !== 0 || !event.isPrimary) return;
      down = true;
      canvas.setPointerCapture(event.pointerId);
      point(event, true);
    });
    canvas.addEventListener('pointermove', (event) => { if (down && event.isPrimary) point(event); });
    for (const type of ['pointerup', 'pointercancel']) {
      canvas.addEventListener(type, (event) => {
        if (!down || !event.isPrimary) return;
        down = false;
        point(event);
      });
    }

    const code = (name) => Module.ccall('browser_qcode', 'number', ['string'], [name]);
    const held = new Set();
    const send = (name, isDown) => {
      if (isDown === held.has(name)) return; // the guest makes its own repeats
      if (isDown) held.add(name); else held.delete(name);
      Module._browser_key(code(name), isDown ? 1 : 0);
    };
    // Type one character: Shift can be down here when the N810 must not have it.
    const type = ([name, modifier]) => {
      const key = (which, isDown) => Module._browser_key(code(which), isDown ? 1 : 0);
      const shifted = held.has('shift'), wanted = modifier === 'shift';
      if (shifted !== wanted) key('shift', wanted);
      if (modifier === 'fn') key('alt', true);
      key(name, true);
      key(name, false);
      if (modifier === 'fn') key('alt', false);
      if (shifted !== wanted) key('shift', shifted);
    };
    // What each key of this keyboard has down, because its letter can change
    // between keydown and keyup.
    const pressed = new Map();
    canvas.addEventListener('keydown', (event) => {
      if (event.metaKey || (event.altKey && !characters[event.key])) return;
      const name = keys[event.code] ?? (/^[a-z]$/i.test(event.key) ? event.key.toLowerCase() : undefined);
      if (!name && !characters[event.key]) return; // Tab too: it leaves the canvas
      event.preventDefault();
      if (!name) { type(characters[event.key]); return; }
      pressed.set(event.code, name);
      send(name, true);
    });
    canvas.addEventListener('keyup', (event) => {
      const name = pressed.get(event.code);
      if (!name) return;
      pressed.delete(event.code);
      send(name, false);
    });
    canvas.addEventListener('blur', () => { pressed.clear(); for (const name of [...held]) send(name, false); });
    for (const button of $('keys').querySelectorAll('button')) {
      const name = button.dataset.key;
      button.addEventListener('click', () => { send(name, true); setTimeout(() => send(name, false), 60); });
    }
  }

  function readSerial(line) {
    log.textContent += line + '\n';
    const event = /^@(\w+)/.exec(line);
    if (event) mark(event[1]);
    if (event?.[1] === 'x') say('Starting the app…');
    if (event?.[1] === 'app') cover.hidden = true;
    if (line.includes('Kernel panic')) { cover.hidden = false; say('The kernel stopped. Reload the page to start again.'); }
  }

  async function start() {
    await window.isolating;
    if (!window.crossOriginIsolated) throw new Error('This browser does not allow shared memory here.');
    const sizes = await (await fetch('sizes.json')).json();
    // The saved state has Tocata ready on the screen. ?boot starts Linux instead.
    const boot = query.has('boot') || query.has('append');
    const files = ['qemu-system-arm.wasm.gz', ...(boot ? ['zImage.gz', 'system.cpio.gz'] : ['tocata.state.gz'])];
    const total = files.reduce((sum, name) => sum + sizes[name], 0);
    let bytes = 0;
    const onBytes = (count) => {
      bytes += count;
      progress.value = Math.min(1, bytes / total);
      say(`Downloading… ${(bytes / 1e6).toFixed(1)} of ${(total / 1e6).toFixed(1)} MB`);
    };
    const [wasm, ...images] = await Promise.all(files.map((name) => download(name, onBytes)));
    mark('downloaded');
    say(boot ? 'Starting the kernel…' : 'Waking up the tablet…');
    progress.removeAttribute('value');

    window.Module = {
      wasmBinary: wasm,
      mainScriptUrlOrBlob: 'qemu-system-arm.js',
      arguments: [
        '-m', '128', '-accel', 'tcg,tb-size=100',
        ...(boot ? ['-M', 'n810', '-kernel', '/zImage', '-initrd', '/system.cpio',
          '-append', `console=ttyS0,115200n8 quiet ${query.get('append') ?? ''}`]
          // QEMU wants a kernel, and the saved memory replaces it.
          : ['-M', 'n810,load-state=/state', '-kernel', '/nothing']),
        '-serial', 'file:/dev/stdout', '-monitor', 'none', '-display', 'browser', '-no-reboot',
      ],
      preRun: [() => {
        if (boot) {
          Module.FS.writeFile('/zImage', images[0]);
          Module.FS.writeFile('/system.cpio', images[1]);
        } else {
          Module.FS.writeFile('/state', images[0], { canOwn: true });
          Module.FS.writeFile('/nothing', new Uint8Array(4096));
        }
        images.length = 0;
      }],
      onRuntimeInitialized: () => { mark('qemu'); connectScreen(Module); connectInput(Module); },
      onAbort: () => { cover.hidden = false; say('The emulator stopped. Reload the page to start again.'); },
      print: readSerial,
      printErr: (line) => console.warn(line),
    };
    const script = document.createElement('script');
    script.src = 'qemu-system-arm.js';
    script.onerror = () => say('Could not load the emulator.');
    document.body.append(script);
  }

  start().catch((error) => { progress.hidden = true; say(`The emulator cannot start: ${error.message}`); });
})();
