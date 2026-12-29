#!/usr/bin/env python3
"""Makes the icon font Pads' releases carry: Lucide with only the icons the
sources use (about 5% of it).

    python3 scripts/icons_font.py           write vendor/fonts/Lucide/lucide-used.ttf and .txt
    python3 scripts/icons_font.py --check   fail if an icon the sources use isn't in it

Development builds have the whole font, so any `ui.ICON_...` shows at once;
the release scripts check, then build with -define:FIRE_ICONS_USED=true.
Writing needs fontTools' pyftsubset (brew install fonttools); --check needs
only Python.
"""

import os
import re
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LUCIDE = os.path.join(ROOT, "vendor", "fonts", "Lucide")
FONT = os.path.join(LUCIDE, "lucide-used.ttf")
LIST = os.path.join(LUCIDE, "lucide-used.txt")
SOURCES = ["app", "apps", os.path.join("extern", "fire-surface")]


def used():
    """The icons the sources name, with their code points."""
    table_path = os.path.join(ROOT, "app", "ui", "icons.odin")
    with open(table_path, encoding="utf-8") as f:
        table = dict(re.findall(r'^(ICON_\w+)\s*::\s*"\\u([0-9A-Fa-f]{4})"', f.read(), re.M))
    names = set()
    for top in SOURCES:
        for folder, _, files in os.walk(os.path.join(ROOT, top)):
            for name in files:
                path = os.path.join(folder, name)
                if not name.endswith(".odin") or path == table_path:
                    continue
                with open(path, encoding="utf-8") as f:
                    names |= set(re.findall(r"\bICON_\w+", f.read())) & set(table)
    return {n: table[n].upper() for n in sorted(names)}


def main():
    icons = used()
    if "--check" in sys.argv[1:]:
        have = set()
        if os.path.exists(FONT) and os.path.exists(LIST):
            with open(LIST, encoding="utf-8") as f:
                have = {line.split()[0] for line in f if line.strip()}
        missing = [n for n, code in icons.items() if code not in have]
        if missing:
            print("icons_font: not in the release's icon font (run scripts/icons_font.py):", ", ".join(missing), file=sys.stderr)
            return 1
        print(f"icons_font: all {len(icons)} icons used are in the release's font")
        return 0
    tool = shutil.which("pyftsubset")
    if not tool:
        print("icons_font: needs pyftsubset (fontTools)", file=sys.stderr)
        return 1
    codes = ",".join("U+" + c for c in icons.values())
    subprocess.run([tool, os.path.join(LUCIDE, "lucide.ttf"), "--unicodes=" + codes, "--output-file=" + FONT,
                    "--layout-features=", "--no-hinting", "--notdef-outline", "--name-IDs=*"], check=True)
    with open(LIST, "w", encoding="utf-8", newline="\n") as f:
        f.writelines(f"{code} {name}\n" for name, code in icons.items())
    print(f"icons_font: {len(icons)} icons, {os.path.getsize(FONT)} bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
