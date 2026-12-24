#!/usr/bin/env python3
"""Write the version from ./VERSION into every file that carries it.

Usage: python3 tools/set_version.py [X.Y.Z]   (an argument also updates ./VERSION)
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent


def sub(path, pattern, repl):
    p = ROOT / path
    text = p.read_text(encoding="utf-8")
    new, n = re.subn(pattern, repl, text, count=1, flags=re.M)
    if n == 0:
        sys.exit(f"set_version: pattern not found in {path}: {pattern}")
    p.write_text(new, encoding="utf-8", newline="")


def main():
    if len(sys.argv) > 1:
        (ROOT / "VERSION").write_text(sys.argv[1].strip() + "\n", encoding="utf-8")
    version = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        sys.exit(f"set_version: VERSION must look like 1.2.3, got {version!r}")
    sub("addon/ARC/ARC.toc", r"^## Version: .*$", f"## Version: {version}")
    sub("addon/ARC/ARC.lua", r"^-- ARC \S+", f"-- ARC {version}")
    sub("addon/ARC/ARC.lua", r'^local VERSION = "[^"]*"', f'local VERSION = "{version}"')
    print(version)


if __name__ == "__main__":
    main()
