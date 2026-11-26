#!/usr/bin/env python3
"""Make device/files/SpriteWallpaper-nowm-<build>.patch for SpriteWallpaper.apk.

Patches the three runtime AI watermark drawing entry points in stored classes.dex:
  - La3/b;->c(Landroid/graphics/Canvas;FFF)V       (WeatherWallpaperService / ThumbnailRenderer)
  - LN2/a;->a(Landroid/graphics/Canvas;)V            (AiWatermarkNode in LayeredWallpaperService)
  - LL2/f;->i(Landroid/graphics/Canvas;ZZ)V          (Base AI watermark drawer for CN/global)

Replaces the exact first instruction of each void method with return-void + nop(s),
recomputes the DEX SHA-1 and Adler-32 checksums, and updates the ZIP local/central CRCs.
Usage:
  nowatermark_patch.py SpriteWallpaper.apk <version> [out.patch] [--out-apk patched.apk]
"""
import argparse
import hashlib
import os
import struct
import zlib


def uleb(d, p):
    r = s = 0
    while True:
        b = d[p]
        p += 1
        r |= (b & 0x7F) << s
        s += 7
        if b < 0x80:
            return r, p


def find_target_insns(d):
    """Locate the target methods inside one DEX buffer.

    Returns a dict mapping (class_desc, method_name, proto_sig) -> (code_off, insns_off, first_bytes).
    """
    u32 = lambda o: struct.unpack_from("<I", d, o)[0]
    u16 = lambda o: struct.unpack_from("<H", d, o)[0]
    strs, typs, prts, mths, clss = u32(60), u32(68), u32(76), u32(92), u32(100)
    ncls = u32(96)

    def string(i):
        _, p = uleb(d, u32(strs + 4 * i))
        return d[p : d.index(b"\0", p)].decode("utf-8", "replace")

    def typ(i):
        return string(u32(typs + 4 * i))

    def proto(i):
        o = prts + 12 * i
        ret = typ(u32(o + 4))
        po = u32(o + 8)
        params = ""
        if po:
            cnt = u32(po)
            params = "".join(typ(u16(po + 4 + 2 * k)) for k in range(cnt))
        return f"({params}){ret}"

    specs = {
        ("La3/b;", "c", "(Landroid/graphics/Canvas;FFF)V"): (4, 0x54),
        ("LN2/a;", "a", "(Landroid/graphics/Canvas;)V"): (6, 0x71),
        ("LL2/f;", "i", "(Landroid/graphics/Canvas;ZZ)V"): (4, 0x54),
    }
    wanted_classes = {k[0] for k in specs}
    found = {}

    for c in range(ncls):
        o = clss + 32 * c
        cn = typ(u32(o))
        if cn not in wanted_classes:
            continue
        p = u32(o + 24)
        assert p, f"{cn} has no class data"
        ns, p = uleb(d, p)
        ni, p = uleb(d, p)
        nd, p = uleb(d, p)
        nv, p = uleb(d, p)
        for _ in range(2 * (ns + ni)):
            _, p = uleb(d, p)
        for n in (nd, nv):
            m = 0
            for _ in range(n):
                diff, p = uleb(d, p)
                _, p = uleb(d, p)
                code, p = uleb(d, p)
                m += diff
                ci, pi, ni_ = struct.unpack_from("<HHI", d, mths + 8 * m)
                key = (cn, string(ni_), proto(pi))
                if key in specs:
                    assert code, f"{key} has no code item"
                    tries = u16(code + 6)
                    units = u32(code + 12)
                    nbytes, expected_op = specs[key]
                    assert tries == 0, f"{key} has tries={tries}, expected 0"
                    assert units * 2 >= nbytes, f"{key} too short ({units * 2} bytes)"
                    base = code + 16
                    assert d[base] == expected_op, (
                        f"{key} unexpected opcode 0x{d[base]:02x} (expected 0x{expected_op:02x})"
                    )
                    found[key] = (code, base, nbytes)
    return found


def patch_apk(apk_path, build_label, out_patch, out_apk=None):
    with open(apk_path, "rb") as f:
        apk = bytearray(f.read())

    stock = hashlib.md5(apk).hexdigest()
    orig = bytes(apk)
    eocd = apk.rindex(b"PK\x05\x06")
    ncd, _, cd = struct.unpack_from("<HII", apk, eocd + 10)

    patched_targets = {}
    for _ in range(ncd):
        assert apk[cd : cd + 4] == b"PK\x01\x02"
        (method,) = struct.unpack_from("<H", apk, cd + 10)
        (size,) = struct.unpack_from("<I", apk, cd + 24)
        nl, el, cl = struct.unpack_from("<HHH", apk, cd + 28)
        (lh,) = struct.unpack_from("<I", apk, cd + 42)
        name = apk[cd + 46 : cd + 46 + nl].decode()
        if name.endswith(".dex") and "/" not in name:
            assert method == 0, f"{name} is compressed; stored dex files are required"
            lnl, lel = struct.unpack_from("<HH", apk, lh + 26)
            start = lh + 30 + lnl + lel
            dex = apk[start : start + size]
            targets = find_target_insns(dex)
            if targets:
                for key, (code, base, nbytes) in targets.items():
                    old_bytes = bytes(dex[base : base + nbytes])
                    replacement = b"\x0e\x00" + b"\x00" * (nbytes - 2)  # return-void + nop(s)
                    dex[base : base + nbytes] = replacement
                    patched_targets[key] = (name, start + base, old_bytes.hex())
                    print(
                        f"{name}: {key[0]}->{key[1]}{key[2]} at file offset {start + base} "
                        f"({old_bytes.hex()} -> {replacement.hex()})"
                    )
                dex[12:32] = hashlib.sha1(dex[32:]).digest()
                dex[8:12] = struct.pack("<I", zlib.adler32(bytes(dex[12:])))
                apk[start : start + size] = dex
                crc = struct.pack("<I", zlib.crc32(bytes(dex)))
                apk[lh + 14 : lh + 18] = crc
                apk[cd + 16 : cd + 20] = crc
        cd += 46 + nl + el + cl

    expected_keys = {
        ("La3/b;", "c", "(Landroid/graphics/Canvas;FFF)V"),
        ("LN2/a;", "a", "(Landroid/graphics/Canvas;)V"),
        ("LL2/f;", "i", "(Landroid/graphics/Canvas;ZZ)V"),
    }
    missing = expected_keys - set(patched_targets.keys())
    assert not missing, f"Missing target method(s) in DEX: {missing}"

    new_md5 = hashlib.md5(apk).hexdigest()
    header = [
        f"# Disable AI watermark: SpriteWallpaper.apk ({build_label}, md5 {stock}) -> md5 {new_md5}",
        "# Patches La3/b;->c, LN2/a;->a, and LL2/f;->i first instruction to return-void + nop(s).",
        "# Other changed bytes are the classes.dex SHA-1, Adler-32, and ZIP local/central CRCs.",
        "# Made by s24plus-weather/tools/nowatermark_patch.py. Format: <zero-based offset> <new byte in octal>",
    ]
    diffs = [f"{i} {b:o}" for i, (a, b) in enumerate(zip(orig, apk)) if a != b]
    os.makedirs(os.path.dirname(os.path.abspath(out_patch)), exist_ok=True)
    with open(out_patch, "w", newline="\n") as f:
        f.write("\n".join(header + diffs) + "\n")

    if out_apk:
        os.makedirs(os.path.dirname(os.path.abspath(out_apk)), exist_ok=True)
        with open(out_apk, "wb") as f:
            f.write(apk)

    print("stock md5  ", stock)
    print("patched md5", new_md5)
    print(len(diffs), "bytes changed")


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("apk", help="Path to stock SpriteWallpaper.apk")
    ap.add_argument("version", help="Version label (e.g. 2.6.74.0)")
    ap.add_argument("out_patch", nargs="?", help="Output .patch file path")
    ap.add_argument("--out-apk", help="Optional path to write patched APK for local verification")
    args = ap.parse_args()
    out_patch = args.out_patch or f"SpriteWallpaper-nowm-{args.version}.patch"
    patch_apk(args.apk, args.version, out_patch, args.out_apk)


if __name__ == "__main__":
    main()
