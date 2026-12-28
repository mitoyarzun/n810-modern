#!/usr/bin/env python3
"""Start the tablet on this computer and save it when the desktop is ready.

    save-state.py [--app PROGRAM [--name NAME]] [--qemu build/browser-qemu/native/qemu-system-arm] [--settle SECONDS]

It needs the files that build-system.py makes in build/, and the native QEMU
that build-qemu.sh makes from the same source as the browser's.
It writes web/desktop.state.gz, or web/NAME.state.gz with that program open, which
the page loads for ?app=NAME. PROGRAM is a file in /usr/share/applications/hildon,
without .desktop, and NAME is the same if it is not given.
It also writes web/sizes.json, for the progress bar and as the list of states.
"""
import argparse, gzip, json, socket, subprocess, sys, tempfile, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
WEB = HERE / 'web'


def ask(connection, command):
    """Send one QMP command and wait for its answer."""
    connection.write(json.dumps({'execute': command}) + '\n')
    connection.flush()
    for line in connection:
        answer = json.loads(line)
        if 'error' in answer:
            sys.exit(f'{command}: {answer["error"]["desc"]}')
        if 'return' in answer:
            return


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--qemu', type=Path, default=HERE.parent / 'build/browser-qemu/native/qemu-system-arm')
    parser.add_argument('--build', type=Path, default=HERE / 'build', help='the folder with zImage, initramfs and card.img')
    parser.add_argument('--app', help='the program to open')
    parser.add_argument('--name', help='its name in the address of the page')
    parser.add_argument('--settle', type=int, default=12, help='seconds from the start of the app until it is complete')
    args = parser.parse_args()

    with tempfile.TemporaryDirectory() as temporary:
        folder = Path(temporary)
        serial = folder / 'serial.log'
        qemu = subprocess.Popen([
            args.qemu, '-M', f'n810,save-state={folder}/state', '-m', '128', '-accel', 'tcg',
            '-kernel', args.build / 'zImage', '-initrd', args.build / 'initramfs',
            '-drive', f'file={args.build}/card.img,if=sd,format=raw',
            '-append', f'console=ttyS0,115200n8 quiet settle={args.settle}' + (f' app={args.app}' if args.app else ''),
            '-serial', f'file:{serial}', '-display', 'none', '-no-reboot',
            '-qmp', f'unix:{folder}/qmp,server,nowait'])
        end = time.monotonic() + 150 + args.settle
        while '@ready' not in (serial.read_text(errors='replace') if serial.exists() else ''):
            if qemu.poll() is not None or time.monotonic() > end:
                qemu.kill()
                sys.exit('the tablet did not get ready:\n' + (serial.read_text(errors='replace') if serial.exists() else ''))
            time.sleep(0.2)
        with socket.socket(socket.AF_UNIX) as control:
            control.connect(str(folder / 'qmp'))
            with control.makefile('rw') as connection:
                connection.readline()
                ask(connection, 'qmp_capabilities')
                ask(connection, 'stop')  # this writes the file
                ask(connection, 'quit')
        qemu.wait(30)
        state = (folder / 'state').read_bytes()

    out = WEB / f'{args.name or args.app or "desktop"}.state.gz'
    out.write_bytes(gzip.compress(state, 9, mtime=0))
    names = ['qemu-system-arm.wasm.gz', 'card.img.gz', *sorted(path.name for path in WEB.glob('*.state.gz'))]
    (WEB / 'sizes.json').write_text(json.dumps({name: (WEB / name).stat().st_size for name in names}) + '\n')
    print(f'{out}: {len(state) / 1e6:.1f} MB, {out.stat().st_size / 1e6:.1f} MB compressed')


if __name__ == '__main__':
    main()
