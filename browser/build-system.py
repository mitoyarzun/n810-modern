#!/usr/bin/env python3
"""Build the tablet's system: web/card.img.gz, and the files that start it.

    build-system.py --firmware ROOTFS --modules DIR --kernel ZIMAGE PACKAGE.deb...

The system is the desktop of Maemo 4.1, on an emulated memory card. The
license texts of its packages also go to web/notices.txt. It takes
only free software: the packages in system.manifest, which it downloads, the
packages on the command line, and the files in FIRMWARE and MODULES out of the
firmware. It needs root, for chroot and for the owners of the files.

save-state.py needs the two other files, build/zImage and build/initramfs.
"""
import argparse, gzip, hashlib, os, re, shutil, stat, subprocess, sys, tempfile, urllib.parse, urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
MIRROR = 'https://maemo.wunderwungiel.pl/repository.maemo.org/'

# Programs of the firmware, their licenses, and where the source is.
FIRMWARE = {
    'usr/bin/Xomap': 'MIT/X11, source package xorg-server',
    'bin/busybox': 'GPL-2, source package busybox',
}
MODULES = ['mbcache.ko', 'ext2.ko']  # GPL-2, source package kernel-source-diablo

DEVICES = [  # name, major, minor, mode
    ('console', 5, 1, 0o600), ('tty', 5, 0, 0o666), ('tty0', 4, 0, 0o600), ('tty1', 4, 1, 0o600),
    ('tty2', 4, 2, 0o600), ('ttyS0', 4, 64, 0o600), ('null', 1, 3, 0o666), ('zero', 1, 5, 0o666),
    ('mem', 1, 1, 0o600), ('random', 1, 8, 0o666), ('urandom', 1, 9, 0o666), ('ptmx', 5, 2, 0o666),
    ('fb0', 29, 0, 0o666), ('input/mice', 13, 63, 0o666),
] + [(f'input/event{i}', 13, 64 + i, 0o666) for i in range(6)]

FOLDERS = """
    dev proc sys tmp rw mnt/initfs media/mmc1 media/mmc2 home/haldaemon
    home/user/MyDocs/.images home/user/MyDocs/.documents home/user/MyDocs/.sounds home/user/MyDocs/.videos
    var/run/dbus var/run/hal var/run/mce var/log var/tmp var/lock var/lib/gconf/system/osso var/lib/xkb var/lib/hal
    var/lib/dpkg/info var/lib/hildon-application-manager var/cache/fontconfig var/cache/hald
    var/cache/apt/archives/partial var/lib/apt/lists/partial etc/gconf/gconf.xml.defaults etc/gconf/gconf.xml.mandatory
""".split()
EMPTY_FILES = ['etc/apt/sources.list', 'var/lib/dpkg/status', 'var/lib/dpkg/available']
OWNERS = {  # the numbers are in system/etc/passwd
    'home/user': 29999, 'var/lib/gconf': 30000, 'var/run/dbus': 30000, 'var/run/hal': 30001, 'home/haldaemon': 30001,
}

# What the desktop does not use, to make the download smaller.
UNUSED = """
    usr/share/locale/[!e]* usr/share/locale/e[!n]* usr/share/X11/locale/[!Cel]*
    usr/share/gtk-doc usr/share/info usr/share/aclocal usr/share/xml/libglade usr/share/lintian usr/share/hildon-games
    usr/share/fonts/truetype/ttf-dejavu/*Serif* usr/share/fonts/truetype/ttf-dejavu/*Light*
    usr/share/fonts/truetype/ttf-dejavu/*Oblique* usr/share/fonts/truetype/ttf-dejavu/DejaVuSans.ttf
    usr/share/fonts/truetype/ttf-dejavu/DejaVuSans-Bold.ttf
    usr/lib/pkgconfig usr/lib/microb-engine usr/lib/libgtkembedmoz* usr/lib/libsmb* usr/lib/gnome-vfs-2.0/modules/libsmb*
    usr/lib/libvte4/interpret usr/lib/libvte4/slowcat usr/lib/libvte4/iso2022
    usr/bin/*perl* usr/lib/perl* usr/share/perl* usr/lib/libperl* usr/bin/smb* usr/bin/gst*
    opt/n810-modern/bin/openssl opt/n810-modern/bin/stunnel* opt/n810-modern/bin/wcurl opt/n810-modern/bin/c_rehash
""".split()
CHARACTER_SETS = ['ISO8859-1', 'ISO8859-15', 'UTF-16', 'UTF-32', 'UNICODE', 'CP1252', 'UTF-7']
GAMES = ['maemo-react-zork1', 'maemo-react-2048']
# Libraries that programs load by name.
LOADED_BY_NAME = re.compile(r'lib(nss_|gcc_s|sapwood|Xcursor|nsl|resolv|pthread|c[.-])')


def unpack(deb, root):
    tar = subprocess.Popen(['dpkg-deb', '--fsys-tarfile', deb], stdout=subprocess.PIPE)
    subprocess.run(['tar', '-x', '-C', root, '--keep-directory-symlink', '--exclude=./usr/share/man',
                    '--exclude=./usr/share/zoneinfo', '--exclude=./usr/include',
                    '--exclude=*.a'], stdin=tar.stdout, check=True)
    if tar.wait():
        sys.exit(f'cannot unpack {deb}')


def download(manifest, folder):
    folder.mkdir(parents=True, exist_ok=True)
    for line in manifest.read_text().splitlines():
        if not line or line.startswith('#'):
            continue
        _, _, md5, path = line.split('\t')
        deb = folder / urllib.parse.unquote(os.path.basename(path))
        if not deb.exists():
            print(f'downloading {deb.name}')
            with urllib.request.urlopen(MIRROR + path) as response:
                deb.write_bytes(response.read())
        if hashlib.md5(deb.read_bytes()).hexdigest() != md5:
            sys.exit(f'{deb}: wrong MD5')
        yield deb


def link(root, name, to):
    """Make a link in the tree. A path that starts with / is one of the tablet,
    and the link is relative, so that it cannot lead out of the tree here."""
    path = root / name
    if not os.path.lexists(path):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.symlink_to(os.path.relpath(f'{root}{to}', path.parent) if to.startswith('/') else to)


def remove(path):
    if path.is_dir() and not path.is_symlink():
        shutil.rmtree(path)
    else:
        path.unlink()


def files(root):
    for folder, _, names in os.walk(root):
        for name in names:
            path = Path(folder, name)
            if not path.is_symlink():
                yield path


def keep_links_inside(root):
    """Make the packages' absolute links relative. Some versions of tar do not
    make such links at all, and save a small file with the path in it."""
    for folder, folders, names in os.walk(root):
        for path in [Path(folder, name) for name in folders + names]:
            if path.is_symlink():
                to = os.readlink(path)
            elif path.is_file() and 3 < path.stat().st_size < 90:
                to = path.read_bytes().decode(errors='replace')
            else:
                continue
            if re.fullmatch(r'/[!-~]+', to):
                path.unlink()
                link(root, path.relative_to(root), to)


def run(root, *command, output=None):
    """Run a program of the tablet on this computer, in a chroot with QEMU."""
    result = subprocess.run(['chroot', root, '/qemu-arm-static', '-cpu', 'arm1136', *command], capture_output=True,
                            env={'PATH': '/usr/bin:/bin:/usr/sbin:/sbin', 'HOME': '/root', 'LANG': 'C',
                                 'LD_LIBRARY_PATH': '/opt/n810-modern/lib'})
    if result.returncode:
        sys.exit(f"{command[0]}: {result.stderr.decode(errors='replace')}")
    if output:
        (root / output).parent.mkdir(parents=True, exist_ok=True)
        (root / output).write_bytes(result.stdout)


def compile_keys(root):
    """Compile keys.c against the C and X11 libraries of the tablet."""
    subprocess.run(['arm-linux-gnueabi-gcc', '-Os', '-march=armv6', '-marm', '-fno-stack-protector', '-nostdlib',
                    '-idirafter', '/usr/include', '-Wall', '-s', '-o', root / 'usr/bin/n810-keys', HERE / 'keys.c',
                    root / 'usr/lib/libX11.so.6', root / 'usr/lib/libXtst.so.6', root / 'lib/libc.so.6', '-lgcc',
                    f'-Wl,-rpath-link,{root}/usr/lib:{root}/lib', '-Wl,--dynamic-linker=/lib/ld-linux.so.3'], check=True)


def draw_icons(root):
    """Maemo's icons are closed, so these are own drawings."""
    theme = root / 'usr/share/icons/hicolor'
    for drawing in sorted((HERE / 'icons').glob('*.svg')):
        width = re.search(r'width="(\d+)"', drawing.read_text())[1]
        for size in ['26', '64'] if drawing.name.startswith('qgn_list_') else [width]:
            folder = theme / f'{size}x{size}/hildon'
            folder.mkdir(parents=True, exist_ok=True)
            subprocess.run(['rsvg-convert', '-w', size, '-h', size, '-o', folder / f'{drawing.stem}.png', drawing], check=True)
    folders = [(size, kind) for size in ['16', '26', '40', '50', '64'] for kind in ['hildon', 'apps']]
    (theme / 'index.theme').write_text(
        '[Icon Theme]\nName=Hicolor\nComment=Icons\n'
        f'Directories={",".join(f"{size}x{size}/{kind}" for size, kind in folders)}\n\n' +
        ''.join(f'[{size}x{size}/{kind}]\nSize={size}\nContext=Applications\nType=Threshold\n\n' for size, kind in folders))


def set_up(root, firmware):
    """Do here what the packages' install scripts do on a tablet."""
    for name in FOLDERS:
        (root / name).mkdir(parents=True, exist_ok=True)
    for name in EMPTY_FILES:
        (root / name).parent.mkdir(parents=True, exist_ok=True)
        (root / name).write_text('')
    link(root, 'bin/sh', 'busybox')
    programs = ['bin', 'sbin', 'usr/bin', 'usr/sbin']
    present = {name for folder in programs for name in os.listdir(root / folder)}
    for folder in programs:
        for name in os.listdir(firmware / folder):
            path = firmware / folder / name
            if name not in present and path.is_symlink() and os.readlink(path).endswith('busybox'):
                link(root, f'{folder}/{name}', '/bin/busybox')

    link(root, 'usr/share/themes/default', '/usr/share/themes/plankton')
    link(root, 'usr/share/backgrounds/default.desktop', 'plankton.desktop')
    link(root, 'usr/share/user-icons/xcursor-transparent', '/usr/share/icons/xcursor-transparent')
    link(root, 'home/user/.icons', '/usr/share/user-icons')
    link(root, 'etc/osso-af-init/gconf-dir', '/var/lib/gconf')
    for name in ['current-gtk-theme', 'current-gtk-key-theme']:
        shutil.copy(root / f'etc/osso-af-init/{name}.default', root / 'home/user/.osso' / name)
    draw_icons(root)

    loaders = 'usr/lib/gtk-2.0/2.10.0/loaders'
    run(root, '/sbin/ldconfig')
    run(root, '/usr/bin/gdk-pixbuf-query-loaders',
        *[f'/{loaders}/{name}' for name in sorted(os.listdir(root / loaders)) if name.endswith('.so')],
        output='etc/gtk-2.0/gdk-pixbuf.loaders')
    run(root, '/usr/bin/pango-querymodules', output='etc/pango/pango.modules')
    run(root, '/usr/bin/update-mime-database', '/usr/share/mime')
    run(root, '/usr/bin/xkbcomp', '-w', '0', '-R/usr/share/X11/xkb', '-xkm', '/etc/n810.xkb', '/etc/n810.xkm')
    share = 'opt/n810-modern/share/maemo-react/apps'
    for script in ['opt/n810-modern/lib/maemo-react/prelude.js'] + [f'{share}/{app}/app.js' for app in os.listdir(root / share)]:
        run(root, '/opt/n810-modern/bin/maemo-react-host', '--compile', f'/{script}')


def set_up_menu(root):
    """Tocata is first in the menu, with invented music. The games are under
    Extras, as on a tablet. No submenu is empty."""
    entry = root / 'usr/share/applications/hildon/tocata.desktop'
    entry.write_text(entry.read_text().replace('app.js', 'app.js --demo'))
    menu = root / 'etc/xdg/menus/applications.menu'
    text = menu.read_text()
    first = '<Filename>navicore.desktop</Filename>'
    if first not in text:
        sys.exit(f'{menu}: not the menu that this script knows')
    text = text.replace(first, '<Filename>tocata.desktop</Filename>')
    # <All/> would also show the settings that belong to the Control panel.
    text, count = re.subn(r'<All/>\s*<Include>.*?</Include>',
                          '<Include>' + ''.join(f'<Filename>{name}.desktop</Filename>' for name in GAMES) + '</Include>',
                          text, flags=re.S)
    if count != 1:
        sys.exit(f'{menu}: not the menu that this script knows')
    for name in ['internet', 'communication']:
        text = re.sub(rf'\s*// \w+ submenu ?\n\s*<Menu>\s*<Name>tana_fi_{name}</Name>.*?</Menu>', '', text, flags=re.S)
    menu.write_text(text)


def dynamic(path, tag):
    out = subprocess.run(['readelf', '-d', path], capture_output=True, text=True, check=True).stdout
    return re.findall(rf'\({tag}\).*\[(.*)\]', out)


def notices(root):
    """The licenses ask that their texts go with the copies."""
    documents = root / 'usr/share/doc'
    for path in list(files(documents)):
        if path.name != 'copyright':
            path.unlink()
    texts = sorted(documents.glob('*/copyright')) + sorted((root / 'usr/share/common-licenses').glob('*'))
    return '\n'.join(f'{"=" * 78}\n{path.relative_to(root / "usr/share")}\n{"=" * 78}\n\n' +
                     path.read_text(errors='replace') for path in texts if path.is_file() and not path.is_symlink())


def trim(root):
    for pattern in UNUSED:
        for path in list(root.glob(pattern)):
            remove(path)
    for path in (root / 'usr/lib/gconv').glob('*.so'):
        if path.stem not in CHARACTER_SETS:
            path.unlink()
    while True:  # a library can be the only user of another one
        needed = set()
        for path in files(root):
            with open(path, 'rb') as file:
                if file.read(4) != b'\x7fELF':
                    continue
            needed.update(dynamic(path, 'NEEDED'))
        unused = [path for folder in ['lib', 'usr/lib'] for path in (root / folder).glob('lib*.so*')
                  if path.is_file() and not path.is_symlink() and not LOADED_BY_NAME.match(path.name)
                  and (name := dynamic(path, 'SONAME')) and name[0] not in needed]
        if not unused:
            break
        for path in unused:
            path.unlink()
    for path in (root / 'usr/lib').rglob('*'):  # links to what is gone
        if path.is_symlink():
            if not os.path.lexists(path.parent / os.readlink(path)):
                path.unlink()
    run(root, '/usr/bin/fc-cache', '-f')
    run(root, '/sbin/ldconfig')
    for path in (root / 'usr/bin').glob('fc-*'):
        path.unlink()


def make_card(root, image, size):
    subprocess.run(['chown', '-R', '0:0', root], check=True)
    for name, owner in OWNERS.items():
        subprocess.run(['chown', '-R', f'{owner}:{owner}', root / name], check=True)
    for name in ['tmp', 'var/tmp']:
        (root / name).chmod(0o1777)
    with open(image, 'wb') as file:
        file.truncate(size)
    subprocess.run(['mke2fs', '-q', '-t', 'ext2', '-O', 'none,filetype,sparse_super', '-b', '4096', '-I', '128',
                    '-m', '0', '-d', root, image], check=True)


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


def make_initramfs(root, modules):
    cpio = Cpio()
    for name in ['bin', 'lib', 'dev', 'dev/input', 'dev/pts', 'proc', 'new']:
        cpio.add(name, stat.S_IFDIR | 0o755)
    cpio.add('init', stat.S_IFREG | 0o755, (HERE / 'initramfs-init').read_bytes())
    cpio.add('bin/sh', stat.S_IFLNK | 0o777, b'busybox')
    names = ['bin/busybox', 'lib/ld-linux.so.3'] + [f'lib/{name}' for name in dynamic(root / 'bin/busybox', 'NEEDED')]
    for name in names:
        cpio.add(name, stat.S_IFREG | 0o755, (root / name).read_bytes())
    for name in MODULES:
        cpio.add(name, stat.S_IFREG | 0o644, (modules / name).read_bytes())
    for name, major, minor, mode in DEVICES:
        cpio.add(f'dev/{name}', stat.S_IFCHR | mode, major=major, minor=minor)
    return cpio.finish()


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--debs', type=Path, default=HERE.parent / '.deb-cache', help='where the downloads stay')
    parser.add_argument('--firmware', type=Path, required=True, help='the unpacked root file system of the firmware')
    parser.add_argument('--modules', type=Path, required=True, help="the folder of the firmware's initfs with ext2.ko")
    parser.add_argument('--kernel', type=Path, required=True, help="the zImage of n810-modern's kernel package")
    parser.add_argument('--build', type=Path, default=HERE / 'build', help='for the files that the page does not need')
    parser.add_argument('--size', type=int, default=128, help='of the card, in MiB: a power of two')
    parser.add_argument('packages', nargs='+', type=Path)
    args = parser.parse_args()

    args.build.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as temporary:
        root = Path(temporary, 'root')
        root.mkdir()
        for deb in [*download(HERE / 'system.manifest', args.debs), *args.packages]:
            unpack(deb, root)
        for name in FIRMWARE:
            shutil.copy2(args.firmware / name, root / name)
        keep_links_inside(root)
        qemu = root / 'qemu-arm-static'
        shutil.copy2(shutil.which('qemu-arm-static') or sys.exit('install qemu-user-static'), qemu)
        subprocess.run(['cp', '-r', '--no-preserve=ownership', '--remove-destination', f'{HERE}/system/.', root], check=True)
        set_up(root, args.firmware)
        set_up_menu(root)
        compile_keys(root)
        trim(root)
        (HERE / 'web/notices.txt').write_text(notices(root))
        qemu.unlink()

        (args.build / 'initramfs').write_bytes(make_initramfs(root, args.modules))
        shutil.copy(args.kernel, args.build / 'zImage')
        make_card(root, args.build / 'card.img', args.size << 20)
    out = HERE / 'web/card.img.gz'
    out.write_bytes(gzip.compress((args.build / 'card.img').read_bytes(), 9, mtime=0))
    print(f'{out}: {out.stat().st_size / 1e6:.1f} MB')


if __name__ == '__main__':
    main()
