#!/usr/bin/env python3
"""Package the addon into ./dist.

Usage: python3 tools/package.py

  dist/v.X.Y.Z-ARC.zip    the addon folder ARC/, for GitHub and CurseForge
  dist/SHA256SUMS.txt, dist/RELEASE_NOTES.md
"""
import hashlib
import pathlib
import shutil
import subprocess
import sys
import zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent


def zipdir(src: pathlib.Path, out: pathlib.Path):
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for p in sorted(src.rglob("*")):
            if p.is_file():
                info = zipfile.ZipInfo(str(p.relative_to(src.parent)).replace("\\", "/"), (2026, 1, 1, 0, 0, 0))
                info.compress_type = zipfile.ZIP_DEFLATED
                info.external_attr = 0o644 << 16
                z.writestr(info, p.read_bytes())


def main():
    version = subprocess.check_output([sys.executable, str(ROOT / "tools/set_version.py")], text=True).strip()
    build, dist = ROOT / "build", ROOT / "dist"
    shutil.rmtree(build, ignore_errors=True)
    shutil.rmtree(dist, ignore_errors=True)
    dist.mkdir(parents=True)
    addon = build / "ARC"
    shutil.copytree(ROOT / "addon/ARC", addon)
    shutil.copy(ROOT / "CHANGELOG.md", addon / "CHANGELOG.md")
    shutil.copy(ROOT / "LICENSE", addon / "LICENSE.txt")
    zipdir(addon, dist / f"v.{version}-ARC.zip")

    notes = subprocess.check_output([sys.executable, str(ROOT / "tools/changelog_section.py"), version], text=True)
    (dist / "RELEASE_NOTES.md").write_text(notes, encoding="utf-8")
    sums = [f"{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.name}" for p in sorted(dist.glob("*.zip"))]
    (dist / "SHA256SUMS.txt").write_text("\n".join(sums) + "\n", encoding="utf-8")
    for p in sorted(dist.iterdir()):
        print(f"{p.stat().st_size:>10}  {p.name}")


if __name__ == "__main__":
    main()
