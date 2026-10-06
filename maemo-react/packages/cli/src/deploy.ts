// Copy a .deb to the tablet over SSH and install it as root.
import { execFileSync } from 'node:child_process';
import { basename } from 'node:path';

export interface Target {
  host: string;
  port: number;
  user: string;
}

export type Runner = (cmd: string, args: string[]) => void;

const defaultRunner: Runner = (cmd, args) => {
  execFileSync(cmd, args, { stdio: 'inherit' });
};

export function deploy(deb: string, t: Target, run: Runner = defaultRunner): void {
  const ssh = ['-p', String(t.port), '-o', 'BatchMode=yes', `${t.user}@${t.host}`];
  const dir = '.maemo-react/incoming';
  run('ssh', [...ssh, `mkdir -p ${dir}`]);
  run('scp', ['-P', String(t.port), '-o', 'BatchMode=yes', deb, `${t.user}@${t.host}:${dir}/`]);
  // sudo gainroot needs R&D mode on the tablet; see the n810-modern README.
  run('ssh', [...ssh, `echo 'dpkg -i /home/${t.user}/${dir}/${basename(deb)}' | sudo gainroot`]);
}
