import { describe, expect, test } from 'vitest';
import { createRenderer } from '../../core/src/renderer.js';
import { fakeBridge } from '../../core/test/fakeBridge.js';
import { Box, Button, Entry, Label, List, ScrolledWindow, Window } from '../src/index.js';

function setup() {
  const fake = fakeBridge();
  const renderer = createRenderer(fake.bridge, 'hildon', { onError: (e) => { throw e; } });
  return { ...fake, renderer };
}

describe('widgets', () => {
  test('Box is a row by default and a column when vertical', () => {
    const t = setup();
    t.renderer.render(
      <Window>
        <Box vertical spacing={2}>
          <Box />
        </Box>
      </Window>,
    );
    expect(t.ofType('GtkVBox')).toHaveLength(1);
    expect(t.ofType('GtkHBox')).toHaveLength(1);
    expect(t.props(t.ofType('GtkVBox')[0]).spacing).toBe(2);
  });

  test('Button calls onClick on clicked', () => {
    const t = setup();
    let n = 0;
    t.renderer.render(
      <Window>
        <Button onClick={() => n++}>Go</Button>
      </Window>,
    );
    const [b] = t.ofType('GtkButton');
    expect(t.props(b).label).toBe('Go');
    t.emit(b, 'clicked');
    expect(n).toBe(1);
  });

  test('Entry gives the new text to onChangeText', () => {
    const t = setup();
    let got = '';
    t.renderer.render(
      <Window>
        <Entry value="a" onChangeText={(s) => (got = s)} />
      </Window>,
    );
    const [e] = t.ofType('GtkEntry');
    expect(t.props(e).text).toBe('a');
    t.poke(e, 'text', 'ab');
    t.emit(e, 'changed');
    expect(got).toBe('ab');
  });

  test('Label and ScrolledWindow pass their props', () => {
    const t = setup();
    t.renderer.render(
      <Window title="w">
        <ScrolledWindow vscrollbarPolicy="always">
          <Label wrap>hello</Label>
        </ScrolledWindow>
      </Window>,
    );
    const [s] = t.ofType('GtkScrolledWindow');
    expect(t.props(s)['vscrollbar-policy']).toBe('always');
    expect(t.props(t.ofType('GtkLabel')[0])).toMatchObject({ label: 'hello', wrap: true });
    expect(t.props(t.ofType('HildonWindow')[0]).title).toBe('w');
  });

  test('List: a scrolled tree view, the row in onSelect and onToggle, headers from the titles', () => {
    const t = setup();
    const got: unknown[] = [];
    const data = [
      { key: 'a', name: 'Lamp', on: false },
      { key: 'b', name: 'Fan', on: true },
    ];
    t.renderer.render(
      <Window>
        <Box vertical>
          <List
            data={data}
            columns={[{ field: 'name', title: 'Name' }, { field: 'on', kind: 'toggle' }]}
            expand
            onSelect={(key, row) => got.push(['select', key, row])}
            onToggle={(key, field, value, row) => got.push(['toggle', key, field, value, row])}
          />
        </Box>
      </Window>,
    );
    const [scrolled] = t.ofType('GtkScrolledWindow');
    const [tv] = t.ofType('GtkTreeView');
    expect(t.childrenOf(scrolled)).toEqual([tv]);
    expect(t.ops).toContainEqual(['childSet', t.ofType('GtkVBox')[0], scrolled, 'expand', true]);
    expect(t.props(tv)['headers-visible']).toBe(true);
    t.tap(tv, 1);
    t.emit(t.ofType('GtkCellRendererToggle')[0], 'toggled', '0');
    expect(got).toEqual([
      ['select', 'b', data[1]],
      ['toggle', 'a', 'on', true, data[0]],
    ]);
  });

  test('List without titles hides the headers', () => {
    const t = setup();
    t.renderer.render(
      <Window>
        <List data={[]} columns={[{ field: 'name' }]} />
      </Window>,
    );
    expect(t.props(t.ofType('GtkTreeView')[0])['headers-visible']).toBe(false);
  });
});
