#!/usr/bin/env python3
"""Neutralize the Triada loader in INOI A75 V6 libandroid_runtime.so (arm64 + arm32).

Hook sites (legit AOSP code calling injected code through the PLT) become NOPs,
and the injected entry functions return immediately as a second line of defence.
Every patch checks the original bytes first, so a different build is refused.
"""
import hashlib, struct, sys

A64_NOP = struct.pack('<I', 0xd503201f)
A64_RET = struct.pack('<I', 0xd65f03c0)
T2_NOP = bytes.fromhex('aff30080')   # nop.w
T_BXLR = bytes.fromhex('7047')       # bx lr

def a64_bl(src, dst):
    return struct.pack('<I', 0x94000000 | (((dst - src) >> 2) & 0x3ffffff))

def t2_blx(src, dst):
    # Thumb BLX imm (to ARM PLT): target = Align(PC,4) + imm32
    off = dst - ((src + 4) & ~3)
    s = (off >> 24) & 1
    i1 = (off >> 23) & 1
    i2 = (off >> 22) & 1
    j1 = (~(i1 ^ s)) & 1
    j2 = (~(i2 ^ s)) & 1
    imm10h = (off >> 12) & 0x3ff
    imm10l = (off >> 2) & 0x3ff
    hw1 = 0xf000 | (s << 10) | imm10h
    hw2 = 0xc000 | (j1 << 13) | (j2 << 11) | (imm10l << 1)
    return struct.pack('<HH', hw1, hw2)

TARGETS = {
    # sha256 of infected file: (file-offset delta, [(vaddr, expected, replacement, note)])
    '0a009598815a0d83767ef9d5954f7653bbbed5a0f8e6d91d046dcd0b89fa57cd': (0, [
        (0xf3954, a64_bl(0xf3954, 0x24f2d0), A64_NOP, 'SystemProperties.get -> ___log_init'),
        (0xf8fe0, a64_bl(0xf8fe0, 0x24f680), A64_NOP, 'Log.println_native -> ___log_println'),
        (0x23bb88, None, A64_RET, 'load_jm_model'),
        (0x23d3e0, None, A64_RET, 'DEXNewClassLoaderExt'),
        (0x23bd90, None, A64_RET, '___log_init'),
        (0x23bd48, None, A64_RET, '___log_println'),
        (0x23ccac, None, A64_RET, '___andver_log_init'),
    ]),
    '1a2a9ea70915532453d30f3a211585e4bb8c5e0f667caa230591a2de7170ba5c': (0x1000, [
        (0x9cc82, t2_blx(0x9cc82, 0x189900), T2_NOP, 'SystemProperties.get -> ___log_init'),
        (0xa04fe, t2_blx(0xa04fe, 0x189cb0), T2_NOP, 'Log.println_native -> ___log_println'),
        (0x179d74, None, T_BXLR, 'load_jm_model'),
        (0x17ae30, None, T_BXLR, 'DEXNewClassLoaderExt'),
        (0x179ee8, None, T_BXLR, '___log_init'),
        (0x179eb4, None, T_BXLR, '___log_println'),
        (0x17aa10, None, T_BXLR, '___andver_log_init'),
    ]),
}

def main(src, dst):
    data = bytearray(open(src, 'rb').read())
    h = hashlib.sha256(data).hexdigest()
    if h not in TARGETS:
        sys.exit(f'{src}: unknown build (sha256 {h}), refusing to patch')
    delta, patches = TARGETS[h]
    for va, expect, repl, note in patches:
        off = va - delta
        cur = bytes(data[off:off + len(repl)])
        if expect is not None and cur != expect:
            sys.exit(f'{note}: expected {expect.hex()} at 0x{va:x}, found {cur.hex()}')
        data[off:off + len(repl)] = repl
        print(f'0x{va:x}: {cur.hex()} -> {repl.hex()}  ({note})')
    open(dst, 'wb').write(data)
    print(f'{dst}: sha256 {hashlib.sha256(data).hexdigest()}')

if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
