// Compile-time checks of the types. tsc must accept this file, and each line
// that is marked as an expected error must really be an error.
import { useState } from 'react';
import { render } from '@maemo-react/core';
import { Box, Button, Entry, Label, ScrolledWindow, Window } from '@maemo-react/widgets';
import { request } from 'maemo:http';
import { quit } from 'maemo:app';

function App() {
  const [n, setN] = useState(0);
  const [text, setText] = useState('');
  return (
    <Window title="t">
      <Box vertical spacing={4} homogeneous>
        <Label wrap expand>
          Count {n}
        </Label>
        <Button onClick={() => setN(n + 1)}>+</Button>
        <Entry value={text} onChangeText={setText} maxLength={20} />
        <ScrolledWindow hscrollbarPolicy="never">
          <gtk-vbox />
        </ScrolledWindow>
        <gtk-entry text="x" onChanged={(t) => console.log(t.get('text'))} />
        <gtk-tree-view data={[{ key: 'a', name: 'A', on: true }]} columns={[{ field: 'name', title: 'Name', expand: true }, { field: 'on', kind: 'toggle' }]} selected="a" onSelect={(k) => console.log(k)} onToggle={(k, f, v) => console.log(k, f, v)} headersVisible={false} />
        <gtk-hscale min={0} max={255} step={5} value={n} digits={0} onChangeValue={(v) => setN(v)} />
        <gtk-combo-box items={['heat', 'cool']} active={0} onChanged={(t) => console.log(t.get('active'))} />
        <gtk-toggle-button active onToggled={() => {}}>Favorite</gtk-toggle-button>
        <gtk-check-button active={false}>Check</gtk-check-button>
        {/* @ts-expect-error: a row key is a string */}
        <gtk-tree-view data={[{ key: 1 }]} />
        {/* @ts-expect-error: min is a number */}
        <gtk-hscale min="0" />
        {/* @ts-expect-error: items are strings */}
        <gtk-combo-box items={[1]} />
        {/* @ts-expect-error: GtkLabel has no such property */}
        <gtk-label nope />
        {/* @ts-expect-error: not a GtkPolicyType */}
        <gtk-scrolled-window hscrollbarPolicy="sometimes" />
        {/* @ts-expect-error: spacing is a number */}
        <gtk-vbox spacing="4" />
        {/* @ts-expect-error: an entry has no children */}
        <gtk-entry>text</gtk-entry>
      </Box>
      <gtk-menu>
        <gtk-menu-item onActivate={() => quit(0)}>
          <gtk-label>Quit</gtk-label>
        </gtk-menu-item>
        <gtk-separator-menu-item />
      </gtk-menu>
    </Window>
  );
}

render(<App />);
fetch('https://example.com/').then((r) => r.json());
const u: URL = new URL('https://example.com/');
request({ url: u.href }, (ev) => {
  if (ev.type === 'data') console.log(ev.chunk.byteLength);
});
quit(0);
// @ts-expect-error: there is no DOM on the tablet
document.title = 'x';
