import { useState } from 'react';
import { describe, expect, test } from 'vitest';
import type { Platform } from '../src/bridge.js';
import { createRenderer } from '../src/renderer.js';
import { fakeBridge } from './fakeBridge.js';

function setup(platform: Platform = 'hildon') {
  const fake = fakeBridge();
  const errors: string[] = [];
  let closed = 0;
  const renderer = createRenderer(fake.bridge, platform, {
    onWindowClosed: () => {
      closed++;
    },
    onError: (e) => {
      errors.push(String(e instanceof Error ? e.message : e));
    },
  });
  return { ...fake, renderer, errors, closed: () => closed };
}

describe('mount', () => {
  test('a window with a box, a label and a button', () => {
    const t = setup();
    t.renderer.render(
      <hildon-window title="T">
        <gtk-vbox spacing={4}>
          <gtk-label>Hello</gtk-label>
          <gtk-button>Go</gtk-button>
        </gtk-vbox>
      </hildon-window>,
    );
    const [win] = t.ofType('HildonWindow');
    expect(t.props(win).title).toBe('T');
    const [box] = t.childrenOf(win);
    expect(t.typeOf(box)).toBe('GtkVBox');
    expect(t.props(box).spacing).toBe(4);
    const [label, button] = t.childrenOf(box);
    expect([t.props(label).label, t.props(button).label]).toEqual(['Hello', 'Go']);
    expect(t.ops).toContainEqual(['call', win, 'window.registerProgram']);
    expect(t.ops).toContainEqual(['call', win, 'widget.show']);
    expect(t.ops).toContainEqual(['childSet', box, label, 'expand', false]);
    expect(t.ops).toContainEqual(['childSet', box, label, 'fill', true]);
  });

  test('the desktop platform makes a GtkWindow', () => {
    const t = setup('desktop');
    t.renderer.render(<hildon-window />);
    expect(t.ofType('GtkWindow')).toHaveLength(1);
  });

  test('camelCase props become GObject property names', () => {
    const t = setup();
    t.renderer.render(
      <hildon-window>
        <gtk-scrolled-window hscrollbarPolicy="never" />
      </hildon-window>,
    );
    const [s] = t.ofType('GtkScrolledWindow');
    expect(t.ops).toContainEqual(['set', s, 'hscrollbar-policy', 'never']);
  });

  test('text from mixed children', () => {
    const t = setup();
    t.renderer.render(
      <hildon-window>
        <gtk-label>Count: {3}</gtk-label>
      </hildon-window>,
    );
    expect(t.props(t.ofType('GtkLabel')[0]).label).toBe('Count: 3');
  });

  test('a raw string in a box becomes a label', () => {
    const t = setup();
    t.renderer.render(
      <hildon-window>
        <gtk-vbox>just text</gtk-vbox>
      </hildon-window>,
    );
    expect(t.props(t.ofType('GtkLabel')[0]).label).toBe('just text');
  });
});

describe('errors', () => {
  test('an element inside a label', () => {
    const t = setup();
    t.renderer.render(
      <hildon-window>
        <gtk-label>
          <gtk-button />
        </gtk-label>
      </hildon-window>,
    );
    expect(t.errors.join()).toMatch(/<gtk-label> can contain only text/);
  });

  test('an unknown element', () => {
    const t = setup();
    // @ts-expect-error: not an element
    t.renderer.render(<gtk-nope />);
    expect(t.errors.join()).toMatch(/unknown element <gtk-nope>/);
  });

  test('a widget at the top level', () => {
    const t = setup();
    t.renderer.render(<gtk-label>x</gtk-label>);
    expect(t.errors.join()).toMatch(/only a window can/);
  });

  test('two children in a window', () => {
    const t = setup();
    t.renderer.render(
      <hildon-window>
        <gtk-label>a</gtk-label>
        <gtk-label>b</gtk-label>
      </hildon-window>,
    );
    expect(t.errors.join()).toMatch(/can contain only one child/);
  });
});

describe('updates', () => {
  function Counter() {
    const [n, setN] = useState(0);
    return (
      <hildon-window>
        <gtk-vbox>
          <gtk-label>{'n=' + n}</gtk-label>
          <gtk-button onClicked={() => setN(n + 1)}>+</gtk-button>
        </gtk-vbox>
      </hildon-window>
    );
  }

  test('a click renders before the signal returns, with the newest handler', () => {
    const t = setup();
    t.renderer.render(<Counter />);
    const [button] = t.ofType('GtkButton');
    const [label] = t.ofType('GtkLabel');
    t.emit(button, 'clicked');
    expect(t.props(label).label).toBe('n=1');
    t.emit(button, 'clicked');
    expect(t.props(label).label).toBe('n=2');
    expect(t.ops.filter((o) => o[0] === 'connect' && o[1] === button && o[2] === 'clicked')).toHaveLength(1);
  });

  test('unchanged props are not set again; a removed prop is reset', () => {
    const t = setup();
    const root = t.renderer.render(
      <hildon-window>
        <gtk-vbox spacing={4} homogeneous />
      </hildon-window>,
    );
    const [box] = t.ofType('GtkVBox');
    const before = t.ops.length;
    root.render(
      <hildon-window>
        <gtk-vbox spacing={4} />
      </hildon-window>,
    );
    const after = t.ops.slice(before);
    expect(after).not.toContainEqual(['set', box, 'spacing', 4]);
    expect(after).toContainEqual(['reset', box, 'homogeneous']);
  });

  test('a handler gets the signal arguments, then the target', () => {
    const t = setup();
    let got: unknown;
    t.renderer.render(
      <hildon-window>
        <gtk-entry onChanged={(target: { get(p: string): unknown }) => (got = target.get('text'))} />
      </hildon-window>,
    );
    const [entry] = t.ofType('GtkEntry');
    t.poke(entry, 'text', 'abc');
    t.emit(entry, 'changed');
    expect(got).toBe('abc');
  });

  test('a controlled text is not set again when GTK has it already', () => {
    const t = setup();
    function Field() {
      const [text, setText] = useState('a');
      return (
        <hildon-window>
          <gtk-entry text={text} onChanged={(target: { get(p: string): unknown }) => setText(target.get('text') as string)} />
        </hildon-window>
      );
    }
    t.renderer.render(<Field />);
    const [entry] = t.ofType('GtkEntry');
    t.poke(entry, 'text', 'ab'); // the user types
    t.emit(entry, 'changed');
    expect(t.ops.filter((o) => o[0] === 'set' && o[1] === entry && o[2] === 'text')).toEqual([['set', entry, 'text', 'a']]);
  });

  test('a keyed list keeps the widgets and changes their order', () => {
    const t = setup();
    const list = (keys: string[]) => (
      <hildon-window>
        <gtk-vbox>
          {keys.map((k) => (
            <gtk-label key={k}>{k}</gtk-label>
          ))}
        </gtk-vbox>
      </hildon-window>
    );
    const root = t.renderer.render(list(['a', 'b', 'c']));
    const [box] = t.ofType('GtkVBox');
    const order = () => t.childrenOf(box).map((h) => t.props(h).label);
    root.render(list(['c', 'a', 'b']));
    expect(order()).toEqual(['c', 'a', 'b']);
    root.render(list(['b', 'c', 'a']));
    expect(order()).toEqual(['b', 'c', 'a']);
    expect(t.ofType('GtkLabel')).toHaveLength(3);
  });

  test('a removed element and a removed text are destroyed', () => {
    const t = setup();
    const view = (show: boolean) => (
      <hildon-window>
        <gtk-vbox>
          {show ? <gtk-button>x</gtk-button> : null}
          {show ? 'text' : null}
        </gtk-vbox>
      </hildon-window>
    );
    const root = t.renderer.render(view(true));
    const [button] = t.ofType('GtkButton');
    const [text] = t.ofType('GtkLabel');
    root.render(view(false));
    expect(t.isDestroyed(button)).toBe(true);
    expect(t.isDestroyed(text)).toBe(true);
    expect(t.childrenOf(t.ofType('GtkVBox')[0])).toEqual([]);
  });

  test('a changed child prop goes to the box', () => {
    const t = setup();
    const view = (expand: boolean) => (
      <hildon-window>
        <gtk-vbox>
          <gtk-label expand={expand}>x</gtk-label>
        </gtk-vbox>
      </hildon-window>
    );
    const root = t.renderer.render(view(false));
    const [box] = t.ofType('GtkVBox');
    const [label] = t.ofType('GtkLabel');
    root.render(view(true));
    expect(t.ops[t.ops.length - 1]).toEqual(['childSet', box, label, 'expand', true]);
  });

  test('flushSync renders its updates before it returns', () => {
    const t = setup();
    let set!: (n: number) => void;
    function App() {
      const [n, setN] = useState(0);
      set = setN;
      return (
        <hildon-window>
          <gtk-label>{String(n)}</gtk-label>
        </hildon-window>
      );
    }
    t.renderer.render(<App />);
    t.renderer.flushSync(() => set(5));
    expect(t.props(t.ofType('GtkLabel')[0]).label).toBe('5');
  });
});

describe('windows', () => {
  test('the user closes the window: onWindowClosed', () => {
    const t = setup();
    t.renderer.render(<hildon-window />);
    t.bridge.destroy(t.ofType('HildonWindow')[0]);
    expect(t.closed()).toBe(1);
  });

  test('unmount destroys the window, and it is not a close', () => {
    const t = setup();
    const root = t.renderer.render(<hildon-window />);
    const [win] = t.ofType('HildonWindow');
    root.unmount();
    expect(t.isDestroyed(win)).toBe(true);
    expect(t.closed()).toBe(0);
  });

  test('a ref gives the widget target', () => {
    const t = setup();
    let target: { handle: number } | null = null;
    t.renderer.render(
      <hildon-window>
        <gtk-label ref={(r: { handle: number } | null) => (target = r)}>x</gtk-label>
      </hildon-window>,
    );
    expect(target!.handle).toBe(t.ofType('GtkLabel')[0]);
  });
});
