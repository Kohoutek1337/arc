#!/usr/bin/env python3
"""Print the CHANGELOG.md section of one version (used for release notes)."""
import pathlib
import re
import sys

version = sys.argv[1]
text = (pathlib.Path(__file__).resolve().parent.parent / "CHANGELOG.md").read_text(encoding="utf-8")
m = re.search(rf"^## {re.escape(version)}\b.*?$(.*?)(?=^## |\Z)", text, flags=re.M | re.S)
if not m:
    sys.exit(f"CHANGELOG.md has no section '## {version}'")
print(f"## ARC {version}\n{m.group(1).strip()}\n")
