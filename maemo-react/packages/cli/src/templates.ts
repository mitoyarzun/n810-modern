// The files of a new application.

export function templateFiles(id: string, name: string): Record<string, string> {
  return {
    'app.json': JSON.stringify({ id, name, version: '0.1.0', description: `${name}, made with maemo-react` }, null, 2) + '\n',
    'package.json':
      JSON.stringify(
        {
          name: id,
          version: '0.1.0',
          private: true,
          type: 'module',
          scripts: {
            build: 'maemo-react build',
            package: 'maemo-react package',
            deploy: 'maemo-react deploy',
            typecheck: 'tsc',
          },
          dependencies: {
            '@maemo-react/core': '^0.1.0',
            '@maemo-react/widgets': '^0.1.0',
            react: '19.3.0',
          },
          devDependencies: {
            '@maemo-react/cli': '^0.1.0',
            '@maemo-react/types': '^0.1.0',
            '@types/react': '19.3.0',
            typescript: '5.9.3',
          },
        },
        null,
        2,
      ) + '\n',
    'tsconfig.json':
      JSON.stringify(
        {
          compilerOptions: {
            target: 'es2020',
            module: 'esnext',
            moduleResolution: 'bundler',
            jsx: 'react-jsx',
            strict: true,
            noEmit: true,
            skipLibCheck: true,
            lib: ['es2023'],
            types: ['@maemo-react/types'],
          },
          include: ['src'],
        },
        null,
        2,
      ) + '\n',
    'src/main.tsx': `import { render } from '@maemo-react/core';
import { App } from './App.js';

render(<App />);
`,
    'src/App.tsx': `import { useState } from 'react';
import { Box, Button, Label, Window } from '@maemo-react/widgets';

export function App() {
  const [count, setCount] = useState(0);
  return (
    <Window title={${JSON.stringify(name)}}>
      <Box vertical spacing={8}>
        <Label>{${JSON.stringify('Hello from ' + name + '!')}}</Label>
        <Label>{'Clicks: ' + count}</Label>
        <Button onClick={() => setCount(count + 1)}>Click me</Button>
      </Box>
    </Window>
  );
}
`,
  };
}
