#!/usr/bin/env python3
"""Names the lines of a crash report from a release of Pads, with that
release's symbols download (they ship apart from the app).

A report ends with its addresses as they were, and where crash_report was
loaded:

    === addresses (crash_report at 0x102958930): 0x183830144 0x102be7ae4

With crash_report's address in the symbols, that gives where Pads was
loaded, and so each address's place in the symbols.

    python3 scripts/release/symbolize.py SYMBOLS REPORT

SYMBOLS: Pads.dSYM (macOS, from Pads-<version>-macos-<arch>-symbols.zip)
or pads-<version>-linux-<arch>.debug (Linux). REPORT: a file with the
report (or - for standard input). Needs nm, and atos (macOS),
llvm-symbolizer or addr2line.

Windows: put Pads.pdb (from Pads-<version>-windows-x86_64-symbols.zip)
beside Pads.exe and run it again: the report then names its lines itself.
"""

import os
import re
import shutil
import subprocess
import sys


def die(msg):
    print("symbolize.py:", msg, file=sys.stderr)
    sys.exit(1)


def main():
    if len(sys.argv) != 3:
        die("usage: symbolize.py SYMBOLS REPORT")
    syms, report = sys.argv[1], sys.argv[2]
    text = sys.stdin.read() if report == "-" else open(report, errors="replace").read()
    m = re.search(r"=== addresses \(crash_report at (0x[0-9a-f]+)\):((?: 0x[0-9a-f]+)+)", text)
    if not m:
        die("no '=== addresses' line in the report")
    anchor = int(m.group(1), 16)
    addrs = [int(a, 16) for a in m.group(2).split()]

    macho = syms.rstrip("/").endswith(".dSYM")
    if macho:
        dwarf = os.path.join(syms, "Contents", "Resources", "DWARF")
        files = os.listdir(dwarf) if os.path.isdir(dwarf) else []
        if not files:
            die(f"no DWARF in {syms}")
        obj = os.path.join(dwarf, files[0])
    else:
        obj = syms
    nm = shutil.which("nm") or shutil.which("llvm-nm")
    if not nm:
        die("needs nm")
    static = None
    for line in subprocess.run([nm, obj], capture_output=True, text=True).stdout.splitlines():
        parts = line.split(None, 2)
        if len(parts) == 3 and parts[2].endswith("crash_report") and "crash_reported" not in parts[2]:
            static = int(parts[0], 16)
            break
    if static is None:
        die(f"no crash_report in {obj}'s symbols")
    slide = anchor - static  # where Pads was loaded, past where its symbols say

    if macho and shutil.which("atos"):
        # (atos: the load address of the image, its __TEXT at 0x100000000.)
        load = hex(slide + 0x100000000)
        out = subprocess.run(["atos", "-o", obj, "-l", load] + [hex(a) for a in addrs], capture_output=True, text=True).stdout
        print(out, end="")
        return
    sym = shutil.which("llvm-symbolizer")
    if not sym:
        for d in ["/opt/homebrew/opt/llvm/bin", "/usr/local/opt/llvm/bin"]:
            if os.path.exists(os.path.join(d, "llvm-symbolizer")):
                sym = os.path.join(d, "llvm-symbolizer")
    for i, a in enumerate(addrs):
        at = a - slide
        if at < 0:  # (a system library's: not Pads')
            print(f"#{i} {hex(a)} (not in Pads)")
            continue
        if sym:
            out = subprocess.run([sym, "--obj", obj, "--functions=short", hex(at)], capture_output=True, text=True).stdout.split()
        elif shutil.which("addr2line"):
            out = subprocess.run(["addr2line", "-f", "-e", obj, hex(at)], capture_output=True, text=True).stdout.split()
        else:
            die("needs atos, llvm-symbolizer or addr2line")
        print(f"#{i} " + " at ".join(out[:2]))


if __name__ == "__main__":
    main()
