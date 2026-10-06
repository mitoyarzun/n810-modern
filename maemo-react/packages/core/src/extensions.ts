// The props of a scale and of a combo box that are not GObject properties.
import type { ElementExt, ExtContext, ExtInstance } from './elements.js';

type Props = Record<string, unknown>;

const num = (v: unknown, fallback: number) => (typeof v === 'number' ? v : fallback);

/** min, max, step, value and onChangeValue of a GtkHScale or a GtkVScale. */
export const RANGE_EXT: ElementExt = {
  props: new Set(['min', 'max', 'step', 'value', 'onChangeValue']),
  update(ctx: ExtContext, inst: ExtInstance, prev: Props | null, next: Props) {
    const b = ctx.bridge;
    const h = inst.handle;
    const min = num(next.min, 0);
    const max = num(next.max, 100);
    const step = num(next.step, 1);
    if (!prev) {
      // GTK changes the value when the user releases the slider, not during
      // the drag (the HA Remote spec, section 4). A key press also changes it.
      b.set(h, 'update-policy', 'discontinuous');
      b.connect(h, 'value-changed', () => {
        const fn = inst.props.onChangeValue;
        if (inst.muted || typeof fn !== 'function') return;
        ctx.run(() => fn(b.call(h, 'range.getValue'), inst.target));
      });
    }
    if (!prev || num(prev.min, 0) !== min || num(prev.max, 100) !== max) b.call(h, 'range.setRange', min, max);
    if (!prev || num(prev.step, 1) !== step) b.call(h, 'range.setIncrements', step, step * 10);
    if (typeof next.value === 'number' && b.call(h, 'range.getValue') !== next.value) {
      inst.muted = true; // a value from React is not a user change
      try {
        b.call(h, 'range.setValue', next.value);
      } finally {
        inst.muted = false;
      }
    }
  },
};

const sameItems = (a: unknown, b: readonly string[]) => Array.isArray(a) && a.length === b.length && a.every((x, i) => x === b[i]);

/** items of a GtkComboBox: the text rows of its model. */
export const COMBO_EXT: ElementExt = {
  props: new Set(['items']),
  update(ctx: ExtContext, inst: ExtInstance, prev: Props | null, next: Props) {
    const b = ctx.bridge;
    const items = (next.items ?? []) as readonly string[];
    if (prev && sameItems(prev.items, items)) return;
    inst.muted = true; // new rows reset the active row; that is not a user change
    try {
      b.call(inst.handle, 'comboBox.setItems', items);
      // Apply active again now: the generic loop sees no change in the prop.
      if (typeof next.active === 'number') b.set(inst.handle, 'active', next.active);
    } finally {
      inst.muted = false;
    }
  },
};
