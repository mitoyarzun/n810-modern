import type { Bridge, Handle } from '../src/bridge.js';

interface FakeObject {
  type: string;
  props: Record<string, unknown>;
  handlers: Map<string, Array<(...args: unknown[]) => unknown>>;
  parent: Handle | null;
  children: Handle[];
  destroyed: boolean;
  /** For a window: the menu from window.setMenu. */
  menu: Handle | null;
}

/** A bridge that keeps a widget tree in memory and records each operation. */
export function fakeBridge() {
  let next = 1;
  const ops: unknown[][] = [];
  const objects = new Map<Handle, FakeObject>();
  const obj = (h: Handle) => {
    const o = objects.get(h);
    if (!o || o.destroyed) throw new Error('fake bridge: invalid handle ' + h);
    return o;
  };

  const bridge: Bridge = {
    create(type) {
      const h = next++;
      objects.set(h, { type, props: {}, handlers: new Map(), parent: null, children: [], destroyed: false, menu: null });
      ops.push(['create', type, h]);
      return h;
    },
    set(h, prop, value) {
      obj(h).props[prop] = value;
      ops.push(['set', h, prop, value]);
    },
    get(h, prop) {
      return obj(h).props[prop];
    },
    reset(h, prop) {
      delete obj(h).props[prop];
      ops.push(['reset', h, prop]);
    },
    connect(h, signal, fn) {
      const o = obj(h);
      if (!o.handlers.has(signal)) o.handlers.set(signal, []);
      o.handlers.get(signal)!.push(fn);
      ops.push(['connect', h, signal]);
      return o.handlers.get(signal)!.length;
    },
    childSet(parent, child, prop, value) {
      ops.push(['childSet', parent, child, prop, value]);
    },
    call(h, helper, ...args) {
      ops.push(['call', h, helper, ...args]);
      const o = obj(h);
      switch (helper) {
        case 'container.add':
        case 'scrolled.add': {
          const c = args[0] as Handle;
          o.children.push(c);
          obj(c).parent = h;
          return undefined;
        }
        case 'container.indexOf':
          return o.children.indexOf(args[0] as Handle);
        case 'box.reorder':
        case 'menu.reorder': {
          const c = args[0] as Handle;
          let pos = args[1] as number;
          o.children.splice(o.children.indexOf(c), 1);
          if (pos < 0 || pos > o.children.length) pos = o.children.length;
          o.children.splice(pos, 0, c);
          return undefined;
        }
        case 'widget.removeFromParent':
          if (o.parent !== null) {
            const list = obj(o.parent).children;
            list.splice(list.indexOf(h), 1);
            o.parent = null;
          }
          return undefined;
        case 'window.setMenu':
          o.menu = (args[0] as Handle | null) ?? null;
          return undefined;
        case 'window.banner':
          return undefined;
        default:
          return undefined;
      }
    },
    destroy(h) {
      const o = objects.get(h);
      if (!o || o.destroyed) return;
      ops.push(['destroy', h]);
      for (const fn of o.handlers.get('destroy') ?? []) fn();
      o.destroyed = true;
    },
  };

  return {
    bridge,
    ops,
    objects,
    /** Emit a signal as GTK would. Returns the last handler's result. */
    emit(h: Handle, signal: string, ...args: unknown[]) {
      let r: unknown;
      for (const fn of obj(h).handlers.get(signal) ?? []) r = fn(...args);
      return r;
    },
    /** Change a property as GTK would (for example the user types), with no op. */
    poke(h: Handle, prop: string, value: unknown) {
      obj(h).props[prop] = value;
    },
    props: (h: Handle) => obj(h).props,
    childrenOf: (h: Handle) => obj(h).children,
    typeOf: (h: Handle) => obj(h).type,
    ofType: (type: string) => [...objects].filter(([, o]) => o.type === type && !o.destroyed).map(([h]) => h),
    isDestroyed: (h: Handle) => objects.get(h)!.destroyed,
    menuOf: (h: Handle) => obj(h).menu,
  };
}
