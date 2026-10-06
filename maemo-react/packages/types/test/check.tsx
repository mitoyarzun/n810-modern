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
        {/* @ts-expect-error: GtkLabel has no such property */}
        <gtk-label nope />
        {/* @ts-expect-error: not a GtkPolicyType */}
        <gtk-scrolled-window hscrollbarPolicy="sometimes" />
        {/* @ts-expect-error: spacing is a number */}
        <gtk-vbox spacing="4" />
        {/* @ts-expect-error: an entry has no children */}
        <gtk-entry>text</gtk-entry>
      </Box>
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
