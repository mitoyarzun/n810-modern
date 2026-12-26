#!/usr/bin/env python3
"""Build web/system.cpio.gz: a small Maemo 4.1 system that starts one app.

    build-system.py --firmware ROOTFS --kernel ZIMAGE PACKAGE.deb...

It takes only open-source files: the packages in system.manifest, which it
downloads, the packages on the command line, and two programs out of the
firmware (see FIRMWARE). An initramfs is one download and needs no flash.
It also writes web/zImage.gz, and web/sizes.json for the progress bar.
"""
import argparse, gzip, hashlib, json, os, re, shutil, stat, subprocess, sys, tempfile, urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
MIRROR = 'https://maemo.wunderwungiel.pl/repository.maemo.org/'

# Programs of the firmware, their licenses, and where the source is.
FIRMWARE = {
    'usr/bin/Xomap': 'MIT/X11, source package xorg-server',
    'bin/busybox': 'GPL-2, source package busybox',
}

PROGRAMS = [
    'usr/bin/Xomap', 'bin/busybox', 'usr/bin/matchbox-window-manager',
    'usr/bin/xkbcomp', 'opt/n810-modern/bin/maemo-react-host',
    'usr/lib/gtk-2.0/2.10.0/loaders/libpixbufloader-png.so',
    'usr/lib/gtk-2.0/2.10.0/loaders/libpixbufloader-bmp.so',
    'usr/lib/gtk-2.0/2.10.0/engines/libsapwood.so',
    'usr/lib/sapwood/sapwood-server',
    'usr/bin/gdk-pixbuf-query-loaders', 'usr/bin/pango-querymodules', 'usr/bin/fc-cache',
]

# Files that no program names as a library.
DATA = [
    'usr/lib/pango', 'usr/share/X11/xkb', 'usr/share/X11/XErrorDB', 'usr/share/X11/XKeysymDB',
    'usr/share/X11/locale/locale.alias', 'usr/share/X11/locale/locale.dir', 'usr/share/X11/locale/compose.dir',
    'usr/share/X11/locale/C',
    'usr/lib/ts', 'etc/fonts', 'usr/share/themes/plankton', 'usr/share/fonts/truetype/ttf-dejavu/DejaVuSansCondensed.ttf',
    'usr/share/fonts/truetype/ttf-dejavu/DejaVuSansCondensed-Bold.ttf',
    'opt/n810-modern/lib/maemo-react', 'opt/n810-modern/share/maemo-react',
]

LIBRARY_DIRS = ['opt/n810-modern/lib', 'lib', 'usr/lib']

DEVICES = [  # name, major, minor, mode
    ('console', 5, 1, 0o600), ('tty', 5, 0, 0o666), ('tty0', 4, 0, 0o600), ('tty1', 4, 1, 0o600),
    ('tty2', 4, 2, 0o600), ('ttyS0', 4, 64, 0o600), ('null', 1, 3, 0o666), ('zero', 1, 5, 0o666),
    ('mem', 1, 1, 0o600), ('random', 1, 8, 0o666), ('urandom', 1, 9, 0o666), ('ptmx', 5, 2, 0o666),
    ('fb0', 29, 0, 0o666), ('input/mice', 13, 63, 0o666),
] + [(f'input/event{i}', 13, 64 + i, 0o666) for i in range(6)]


def needed(path):
    out = subprocess.run(['readelf', '-d', path], capture_output=True, text=True, check=True).stdout
    return re.findall(r'\(NEEDED\).*\[(.*)\]', out)


def unpack(deb, root):
    tar = subprocess.Popen(['dpkg-deb', '--fsys-tarfile', deb], stdout=subprocess.PIPE)
    subprocess.run(['tar', '-x', '-C', root, '--exclude=./usr/share/doc', '--exclude=./usr/share/locale',
                    '--exclude=./usr/share/zoneinfo', '--exclude=./usr/lib/gconv'],
                   stdin=tar.stdout, stderr=subprocess.DEVNULL, check=True)
    if tar.wait():
        sys.exit(f'cannot unpack {deb}')


def copy(source, target, name):
    """Copy a file or a folder, and what its links point to in the tree."""
    src, dst = source / name, target / name
    if os.path.lexists(dst) and not dst.is_dir():
        return
    if src.is_symlink():
        link = os.readlink(src)
        dst.parent.mkdir(parents=True, exist_ok=True)
        os.symlink(link, dst)
        to = link.lstrip('/') if link.startswith('/') else os.path.normpath(os.path.join(os.path.dirname(name), link))
        if (source / to).exists():
            copy(source, target, to)
    elif src.is_dir():
        for child in sorted(os.listdir(src)):
            copy(source, target, f'{name}/{child}')
    else:
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)


def add_programs(source, target):
    queue, seen = [name for name in PROGRAMS], set()
    while queue:
        name = queue.pop()
        if name in seen:
            continue
        seen.add(name)
        if not (source / name).exists():
            sys.exit(f'missing: {name}')
        copy(source, target, name)
        for library in needed(source / name):
            found = next((f'{d}/{library}' for d in LIBRARY_DIRS if (source / d / library).exists()), None)
            if not found:
                sys.exit(f'{name} needs {library}, which no package has')
            queue.append(found)
    # Libraries that glibc and the modules load by name.
    for name in ['lib/libnss_files.so.2', 'lib/libgcc_s.so.1']:
        if (source / name).exists():
            copy(source, target, name)
    for module in (source / 'usr/lib/pango').rglob('*.so'):
        for library in needed(module):
            for d in LIBRARY_DIRS:
                if (source / d / library).exists():
                    copy(source, target, f'{d}/{library}')
                    break


def compile_panel(source, target):
    """Compile panel.c against the C and X11 libraries of the tablet."""
    subprocess.run(['arm-linux-gnueabi-gcc', '-Os', '-march=armv6', '-marm', '-fno-stack-protector', '-nostdlib',
                    '-idirafter', '/usr/include', '-Wall', '-s', '-o', target / 'usr/bin/panel', HERE / 'panel.c',
                    source / 'usr/lib/libX11.so.6', source / 'usr/lib/libXtst.so.6', source / 'lib/libc.so.6', '-lgcc',
                    f'-Wl,-rpath-link,{source}/usr/lib:{source}/lib', '-Wl,--dynamic-linker=/lib/ld-linux.so.3'], check=True)


def run(target, *command, output=None):
    """Run a program of the target on this computer, in a chroot with QEMU."""
    result = subprocess.run(['chroot', target, '/qemu-arm-static', '-cpu', 'arm1136', *command],
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            env={'PATH': os.environ['PATH'], 'LD_LIBRARY_PATH': '/opt/n810-modern/lib', 'HOME': '/root', 'LANG': 'C'})
    if result.returncode:
        sys.exit(f"{command[0]}: {result.stderr.decode(errors='replace')}")
    if output:
        (target / output).parent.mkdir(parents=True, exist_ok=True)
        (target / output).write_bytes(result.stdout)


def prepare(target):
    """Do the work of the packages' postinst scripts here, and not at each start."""
    qemu = shutil.which('qemu-arm-static') or sys.exit('install qemu-user-static')
    shutil.copy2(qemu, target / 'qemu-arm-static')
    loaders = 'usr/lib/gtk-2.0/2.10.0/loaders'
    run(target, '/usr/bin/gdk-pixbuf-query-loaders',
        *[f'/{loaders}/{name}' for name in sorted(os.listdir(target / loaders))], output='etc/gtk-2.0/gdk-pixbuf.loaders')
    run(target, '/usr/bin/pango-querymodules', output='etc/pango/pango.modules')
    run(target, '/usr/bin/fc-cache', '-f')
    run(target, '/usr/bin/xkbcomp', '-w', '0', '-R/usr/share/X11/xkb', '-xkm', '/etc/n810.xkb', '/etc/n810.xkm')
    share = 'opt/n810-modern/share/maemo-react/apps'
    for script in ['opt/n810-modern/lib/maemo-react/prelude.js'] + [f'{share}/{app}/app.js' for app in os.listdir(target / share)]:
        run(target, '/opt/n810-modern/bin/maemo-react-host', '--compile', f'/{script}')
    for name in ['qemu-arm-static', 'usr/bin/gdk-pixbuf-query-loaders', 'usr/bin/pango-querymodules', 'usr/bin/fc-cache']:
        (target / name).unlink()


class Cpio:
    """The "newc" format of the kernel. Own code, because device nodes and
    owners must not depend on who runs the build."""

    def __init__(self):
        self.data, self.inode = bytearray(), 0

    def add(self, name, mode, body=b'', major=0, minor=0):
        self.inode += 1
        encoded = name.encode() + b'\0'
        fields = (self.inode, mode, 0, 0, 1, 0, len(body), 0, 0, major, minor, len(encoded), 0)
        self.data += b'070701' + b''.join(b'%08X' % field for field in fields) + encoded
        self.pad()
        self.data += body
        self.pad()

    def pad(self):
        self.data += b'\0' * (-len(self.data) % 4)

    def finish(self):
        self.add('TRAILER!!!', 0)
        return bytes(self.data)


def pack(target):
    cpio = Cpio()
    for folder, folders, files in os.walk(target):
        folders.sort()
        base = os.path.relpath(folder, target)
        if base != '.':
            cpio.add(base, stat.S_IFDIR | (0o1777 if base == 'tmp' else 0o755))
        for name in sorted(files + [f for f in folders if os.path.islink(os.path.join(folder, f))]):
            path = os.path.join(folder, name)
            inside = os.path.normpath(os.path.join(base, name))
            if os.path.islink(path):
                cpio.add(inside, stat.S_IFLNK | 0o777, os.readlink(path).encode())
            else:
                executable = os.stat(path).st_mode & 0o111
                cpio.add(inside, stat.S_IFREG | (0o755 if executable else 0o644), Path(path).read_bytes())
    for name, major, minor, mode in DEVICES:
        cpio.add(f'dev/{name}', stat.S_IFCHR | mode, major=major, minor=minor)
    return cpio.finish()


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--debs', type=Path, default=HERE.parent / '.deb-cache', help='where the downloads stay')
    parser.add_argument('--firmware', type=Path, required=True, help='the unpacked root file system of the firmware')
    parser.add_argument('--kernel', type=Path, required=True, help="the zImage of n810-modern's kernel package")
    parser.add_argument('--manifest', type=Path, default=HERE / 'system.manifest')
    parser.add_argument('--out', type=Path, default=HERE / 'web')
    parser.add_argument('packages', nargs='+', type=Path)
    args = parser.parse_args()

    with tempfile.TemporaryDirectory() as temporary:
        source, target = Path(temporary, 'source'), Path(temporary, 'target')
        source.mkdir(), target.mkdir()
        for line in args.manifest.read_text().splitlines():
            if not line or line.startswith('#'):
                continue
            _, _, md5, path = line.split('\t')
            deb = args.debs / os.path.basename(path)
            if not deb.exists():
                print(f'downloading {deb.name}')
                args.debs.mkdir(parents=True, exist_ok=True)
                with urllib.request.urlopen(MIRROR + path) as response:
                    deb.write_bytes(response.read())
            if hashlib.md5(deb.read_bytes()).hexdigest() != md5:
                sys.exit(f'{deb}: wrong MD5')
            unpack(deb, source)
        for package in args.packages:
            unpack(package, source)
        for name in FIRMWARE:
            (source / name).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(args.firmware / name, source / name)

        add_programs(source, target)
        for name in DATA:
            if not (source / name).exists():
                sys.exit(f'missing: {name}')
            copy(source, target, name)
        compile_panel(source, target)
        shutil.copytree(HERE / 'system', target, dirs_exist_ok=True)
        for name in ['proc', 'sys', 'tmp', 'dev/pts', 'dev/input', 'dev/shm', 'root', 'var/log', 'var/lib/xkb', 'var/cache/fontconfig']:
            (target / name).mkdir(parents=True, exist_ok=True)

        # The X server starts xkbcomp through a shell.
        (target / 'bin/sh').symlink_to('busybox')

        prepare(target)
        image = pack(target)
        out = args.out / 'system.cpio.gz'
        out.write_bytes(gzip.compress(image, 9, mtime=0))
        (args.out / 'zImage.gz').write_bytes(gzip.compress(args.kernel.read_bytes(), 9, mtime=0))
        names = ['qemu-system-arm.wasm.gz', 'zImage.gz', 'system.cpio.gz']
        if not (args.out / names[0]).exists():
            sys.exit('run build-qemu.sh first, and then this again')
        (args.out / 'sizes.json').write_text(json.dumps({name: (args.out / name).stat().st_size for name in names}) + '\n')
        print(f'{out}: {len(image) / 1e6:.1f} MB, {out.stat().st_size / 1e6:.1f} MB compressed')


if __name__ == '__main__':
    main()
