#!/usr/bin/env python3
"""Build every image the dual-boot setup needs from the INOI A75 V6 stock firmware package.

  python3 tools/build_images.py STOCK_DIR WORK_DIR

Outputs in WORK_DIR:
  super_a.raw          stock super (9 GiB), system_a with the Triada loader neutralized
  super_b.raw          24 GiB super for slot B: own LP metadata (device "super_b", partitions *_b),
                       same clean stock content; vendor_b points to metadata_b / userdata_b
  super_b.regions      offset/length/sha256 of every used region of super_b (for on-phone verify)
  vbmeta_disabled.img  stock vbmeta with verification disabled (flags = 3)
  boot.img dtbo.img vbmeta_system.img vbmeta_vendor.img   copied from the stock package

Everything is checked: the stock files must be the exact V6 build, and the outputs must match
the reference build byte for byte (set FORCE=1 to accept a different result at your own risk).
"""
import hashlib, os, shutil, struct, subprocess, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import patch_libandroid_runtime as triada  # noqa: E402

STOCK = {  # INOI A75 V6 (UP1A.231005.007/50826), SP Flash Tool package
    'super.img': 'a7fb2da9dcc5c1c61b264ae449968184413d0a1cd60579148510dff83ca3793e',
    'boot.img': '2fde061adc07df740141bcc87460e007b058b0fe64ae7ff3c82c826ad3831549',
    'vbmeta.img': 'ec2fd522641d3353236880f8efe034304e0b80bf960c3344bcd6fd442cf5ecf7',
    'vbmeta_system.img': '2409f37a87c10f1afa9bc556f977ab47e9315b281717987a2d6d2f23af73aa5c',
    'vbmeta_vendor.img': 'a180472a1ec2fe57820dac1edb7ae2086d85f03c98306905c27140b81aeb5edc',
    'dtbo.img': '9c2d84591663a17b4e8d694a25c82bd1f2b32a58ebadf0bc8a55f3d395674180',
}
REFERENCE = {
    'super_a.raw': 'd0ece17b28780e916bb18f4b1eb611aaafa1866075869324b45190926ed548ee',
    'super_b.raw': 'b13c4d6dff18d79f0bf1aabed732c3d2600aff14e900e733328b6718a5a8c060',
}
SUPER_B_SIZE = 24 << 30
LIBS = [('/system/lib64/libandroid_runtime.so', 64), ('/system/lib/libandroid_runtime.so', 32)]


def stop(msg):
    sys.exit(f'STOP: {msg}')


def sha_file(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for c in iter(lambda: f.read(1 << 24), b''):
            h.update(c)
    return h.hexdigest()


def sha_range(f, off, length):
    h = hashlib.sha256()
    f.seek(off)
    left = length
    while left:
        c = f.read(min(left, 1 << 24))
        if not c:
            stop('short read')
        h.update(c)
        left -= len(c)
    return h.hexdigest()


def run(*cmd, **kw):
    return subprocess.run(cmd, check=True, capture_output=True, **kw).stdout


# ------------------------------------------------------------------ LP (super) metadata
def read_lp(path):
    f = open(path, 'rb')
    f.seek(4096)
    geo = f.read(8192)
    if struct.unpack_from('<I', geo, 0)[0] != 0x616c4467:
        stop(f'{path}: no LP geometry')
    md_max, slots, _ = struct.unpack_from('<III', geo, 40)
    f.seek(12288)
    h = f.read(md_max)
    hsize, = struct.unpack_from('<I', h, 8)
    tsize, = struct.unpack_from('<I', h, 44)
    po, pn, ps, eo, en, es = struct.unpack_from('<12I', h, 80)[:6]
    t = h[hsize:hsize + tsize]
    exts = [struct.unpack_from('<QIQI', t, eo + i * es) for i in range(en)]
    parts = {}
    for i in range(pn):
        b = po + i * ps
        name = t[b:b + 36].split(b'\0')[0].decode()
        attr, fe, ne, _ = struct.unpack_from('<4I', t, b + 36)
        parts[name] = (attr, [exts[fe + j] for j in range(ne)])
    return geo, h[:hsize], md_max, slots, parts


def extent(parts, name):
    ex = parts[name][1]
    if len(ex) != 1:
        stop(f'{name}: expected one extent')
    nsec, _, start, _ = ex[0]
    return start * 512, nsec * 512


def copy_out(src, off, length, dst):
    with open(src, 'rb') as f, open(dst, 'wb') as o:
        f.seek(off)
        left = length
        while left:
            c = f.read(min(left, 1 << 24))
            o.write(c)
            left -= len(c)


def copy_in(img, off, data_path, length):
    with open(img, 'r+b') as f, open(data_path, 'rb') as s:
        f.seek(off)
        left = length
        while left:
            c = s.read(min(left, 1 << 24))
            f.write(c)
            left -= len(c)


# ------------------------------------------------------------------ ext4 in-place file edits
def ext4_replace(img, path, new):
    """Overwrite a file's data blocks in place (same length only)."""
    old = run('debugfs', '-R', f'cat {path}', img)
    if len(old) != len(new):
        stop(f'{path}: length change')
    blocks = [int(b) for b in run('debugfs', '-R', f'blocks {path}', img, text=True).split()]
    if len(blocks) != (len(old) + 4095) // 4096:
        stop(f'{path}: unexpected block list')
    with open(img, 'r+b') as f:
        for i, b in enumerate(blocks):
            f.seek(b * 4096)
            f.write(new[i * 4096:(i + 1) * 4096])
    if run('debugfs', '-R', f'cat {path}', img) != new:
        stop(f'{path}: readback mismatch')
    print(f'  patched {path}')


def samelen_edit(data, edits, label):
    """Text replacements that keep the file length (see README: how slot B works)."""
    import re
    lines = data.decode('latin-1').split('\n')
    debt, hits = 0, {o: 0 for o, _ in edits}
    for i, line in enumerate(lines):
        orig = line
        for old, new in edits:
            line, n = re.subn(old, new, line)
            hits[old] += n
        d = len(line) - len(orig)
        if d > 0:
            q = len(line) // 4
            m = re.search(r'([ \t]{%d,})' % (d + 1), line[q:])
            if m:
                s = q + m.start(1)
                line = line[:s] + line[s + d:]
                d = 0
        debt += d
        lines[i] = line
    for old, n in hits.items():
        if n == 0:
            stop(f'{label}: pattern {old!r} not found')
    if debt > 0:
        for i, line in enumerate(lines):
            if line.startswith('#') and len(line) > debt + 2:
                lines[i] = line[:len(line) - debt]
                debt = 0
                break
    if debt:
        stop(f'{label}: cannot keep length')
    out = '\n'.join(lines).encode('latin-1')
    assert len(out) == len(data)
    return out


FSTAB_EDITS = [(r'by-name/metadata(?=[ \t])', 'by-name/metadata_b'),
               (r'by-name/userdata(?=[ \t])', 'by-name/userdata_b')]
FC_EDITS = [(r'by-name/userdata(?= )', 'by-name/userdata(_b)?'),
            (r'by-name/metadata(?= )', 'by-name/metadata(_b)?'),
            (r'by-name/super(?= )', 'by-name/super(_b)?')]


def e2fsck_ok(img):
    r = subprocess.run(['e2fsck', '-fn', img], capture_output=True, text=True)
    if r.returncode != 0:
        stop(f'e2fsck {img}:\n{r.stdout}{r.stderr}')


# ------------------------------------------------------------------ steps
def build_super_a(stock, work):
    out = f'{work}/super_a.raw'
    print('[1/4] super_a.raw: unpack stock super.img')
    subprocess.run(['simg2img', f'{stock}/super.img', out], check=True)
    _, _, _, _, parts = read_lp(out)
    off, length = extent(parts, 'system_a')
    sysimg = f'{work}/system_a.img'
    copy_out(out, off, length, sysimg)
    print('      neutralize Triada in libandroid_runtime.so (64 + 32 bit)')
    for path, bits in LIBS:
        src, dst = f'{work}/lar{bits}.so', f'{work}/lar{bits}.patched.so'
        open(src, 'wb').write(run('debugfs', '-R', f'cat {path}', sysimg))
        triada.main(src, dst)
        ext4_replace(sysimg, path, open(dst, 'rb').read())
    e2fsck_ok(sysimg)
    copy_in(out, off, sysimg, length)
    for p in [sysimg] + [f'{work}/lar{b}{s}.so' for b in (64, 32) for s in ('', '.patched')]:
        os.remove(p)
    return out


def build_vendor_b(super_a, work):
    print('[2/4] vendor_b: fstab -> metadata_b/userdata_b, SELinux labels for *_b')
    _, _, _, _, parts = read_lp(super_a)
    off, length = extent(parts, 'vendor_a')
    img = f'{work}/vendor_b.img'
    copy_out(super_a, off, length, img)
    fstab = run('debugfs', '-R', 'cat /etc/fstab.mt6789', img)
    ext4_replace(img, '/etc/fstab.mt6789', samelen_edit(fstab, FSTAB_EDITS, 'fstab'))
    fc = run('debugfs', '-R', 'cat /etc/selinux/vendor_file_contexts', img)
    ext4_replace(img, '/etc/selinux/vendor_file_contexts', samelen_edit(fc, FC_EDITS, 'file_contexts'))
    e2fsck_ok(img)
    return img


def build_super_b(super_a, vendor_b, work):
    print('[3/4] super_b.raw: 24 GiB, own LP metadata (device super_b, partitions *_b)')
    geo, hdr0, md_max, slots, parts = read_lp(super_a)
    want = {n[:-2] + '_b': (attr, ex, n) for n, (attr, ex) in parts.items() if n.endswith('_a') and ex}
    order = sorted(want)
    P, E = b'', b''
    for name in order:
        attr, ex, _ = want[name]
        first = len(E) // 24
        for nsec, ttype, tdata, _ in ex:
            E += struct.pack('<QIQI', nsec, ttype, tdata, 0)
        P += struct.pack('<36s4I', name.encode(), attr, first, len(ex), 1)
    G = struct.pack('<36sIQ', b'default', 0, 0) + struct.pack('<36sIQ', b'main_b', 0, SUPER_B_SIZE - (2 << 20))
    B = struct.pack('<QIIQ36sI', 2048, 1 << 20, 0, SUPER_B_SIZE, b'super_b', 0)
    tables = P + E + G + B
    hdr = bytearray(hdr0)
    struct.pack_into('<I', hdr, 44, len(tables))
    hdr[48:80] = hashlib.sha256(tables).digest()
    struct.pack_into('<12I', hdr, 80, 0, len(P) // 52, 52, len(P), len(E) // 24, 24,
                     len(P) + len(E), len(G) // 48, 48, len(P) + len(E) + len(G), 1, 64)
    hdr[12:44] = b'\0' * 32
    hdr[12:44] = hashlib.sha256(bytes(hdr)).digest()
    md = bytes(hdr) + tables
    out = f'{work}/super_b.raw'
    regions = [(0, 12288 + 2 * slots * md_max)]
    with open(out, 'wb') as o, open(super_a, 'rb') as src:
        o.truncate(SUPER_B_SIZE)
        o.seek(4096)
        o.write(geo)
        for s in range(slots):
            for base in (12288, 12288 + slots * md_max):
                o.seek(base + s * md_max)
                o.write(md)
        for name in order:
            _, ex, src_name = want[name]
            for nsec, _, tdata, _ in ex:
                length = nsec * 512
                o.seek(tdata * 512)
                if name == 'vendor_b':
                    if os.path.getsize(vendor_b) != length:
                        stop('vendor_b size')
                    with open(vendor_b, 'rb') as v:
                        shutil.copyfileobj(v, o, 1 << 24)
                else:
                    src.seek(tdata * 512)
                    left = length
                    while left:
                        c = src.read(min(left, 1 << 24))
                        o.write(c)
                        left -= len(c)
                regions.append((tdata * 512, length))
            print(f'      {src_name} -> {name}')
    with open(out, 'rb') as f, open(f'{work}/super_b.regions', 'w') as r:
        for off, length in regions:
            r.write(f'{off} {length} {sha_range(f, off, length)}\n')
    os.remove(vendor_b)
    return out


def main(stock, work):
    os.makedirs(work, exist_ok=True)
    print('[0/4] check stock firmware package')
    for name, want in STOCK.items():
        p = f'{stock}/{name}'
        if not os.path.isfile(p):
            stop(f'{p} not found (is this the INOI A75 V6 SP Flash package folder?)')
        if sha_file(p) != want:
            stop(f'{name} is not the INOI A75 V6 build this guide was made for')
    super_a = build_super_a(stock, work)
    vendor_b = build_vendor_b(super_a, work)
    build_super_b(super_a, vendor_b, work)
    print('[4/4] vbmeta_disabled.img and stock copies')
    v = bytearray(open(f'{stock}/vbmeta.img', 'rb').read())
    struct.pack_into('>I', v, 120, 3)
    open(f'{work}/vbmeta_disabled.img', 'wb').write(v)
    for n in ('boot.img', 'dtbo.img', 'vbmeta_system.img', 'vbmeta_vendor.img'):
        shutil.copyfile(f'{stock}/{n}', f'{work}/{n}')
    print('verify outputs against the reference build')
    bad = 0
    for n, want in REFERENCE.items():
        got = sha_file(f'{work}/{n}')
        ok = got == want
        bad += not ok
        print(f'  {n}: {"OK" if ok else "DIFFERENT " + got}')
    if bad and os.environ.get('FORCE') != '1':
        stop('output differs from the reference build; do not flash it')
    open(f'{work}/BUILD_OK', 'w').write('ok\n')
    print('BUILD OK')


if __name__ == '__main__':
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2]))
