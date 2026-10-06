import type { Bridge, Handle, Platform } from './bridge.js';

/** How an element takes children. */
export type ChildModel = 'none' | 'text' | 'single' | 'box' | 'scrolled';

export interface ElementDef {
  /** The GType to create, or a function of the platform. */
  gtype: string | ((platform: Platform) => string);
  children: ChildModel;
  /** For the 'text' model: the property that gets the text. */
  textProp?: string;
  /** A top-level window. */
  toplevel?: boolean;
  /** Runs once, after create. */
  init?: (b: Bridge, h: Handle) => void;
}

/** The intrinsic elements of maemo-react, by JSX name. */
export const ELEMENTS: Record<string, ElementDef> = {
  'hildon-window': {
    gtype: (p) => (p === 'hildon' ? 'HildonWindow' : 'GtkWindow'),
    children: 'single',
    toplevel: true,
  },
  'gtk-vbox': { gtype: 'GtkVBox', children: 'box' },
  'gtk-hbox': { gtype: 'GtkHBox', children: 'box' },
  'gtk-label': { gtype: 'GtkLabel', children: 'text', textProp: 'label' },
  'gtk-button': { gtype: 'GtkButton', children: 'text', textProp: 'label' },
  'gtk-entry': { gtype: 'GtkEntry', children: 'none' },
  'gtk-scrolled-window': {
    gtype: 'GtkScrolledWindow',
    children: 'scrolled',
    init: (b, h) => {
      b.set(h, 'hscrollbar-policy', 'automatic');
      b.set(h, 'vscrollbar-policy', 'automatic');
    },
  },
};

/** "hscrollbarPolicy" -> "hscrollbar-policy"; "DeleteEvent" -> "delete-event". */
export function kebab(name: string): string {
  return name.replace(/[A-Z]/g, (m: string, i: number) => (i ? '-' : '') + m.toLowerCase());
}

/** Properties that GTK also changes (the user types). Set them only when the value differs. */
export const SYNC_PROPS = new Set(['text', 'value', 'active']);

/** Props that become child properties when the parent is a box, with their first values. */
export const CHILD_PROPS: Record<string, { name: string; initial: unknown }> = {
  expand: { name: 'expand', initial: false },
  fill: { name: 'fill', initial: true },
  padding: { name: 'padding', initial: 0 },
  packType: { name: 'pack-type', initial: 'start' },
};

/** Props that the renderer uses itself; they are not GObject properties. */
export const RESERVED = new Set(['children', 'key', 'ref']);
