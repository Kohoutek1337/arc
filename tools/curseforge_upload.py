#!/usr/bin/env python3
"""Upload a ZIP to CurseForge (WoW) via the official upload API.

Environment:
  CF_API_KEY       CurseForge API token (https://authors.curseforge.com/account/api-tokens)
  CF_PROJECT_ID      numeric project id (shown on the project page)
  CF_GAME_VERSIONS   optional: comma separated game version ids, e.g. "17053".
                     When empty, the versions come from the addon's TOC ("## Interface:
                     16001, 16002" -> 1.60.1 and 1.60.2), so the file shows up for players on
                     the live game and on the test realm. Fallback: the newest Forever version.
Usage:
  curseforge_upload.py <zip> <version> <release|beta|alpha> <notes.md>
  curseforge_upload.py --list-versions [filter]
"""
import json
import os
import sys
import urllib.error
import urllib.request
import uuid

API = "https://wow.curseforge.com/api"


def token():
    t = os.environ.get("CF_API_KEY")
    if not t:
        sys.exit("CF_API_KEY is not set")
    return t


FOREVER_TYPE = 88568


def fetch_versions():
    req = urllib.request.Request(f"{API}/game/versions", headers={"X-Api-Token": token()})
    with urllib.request.urlopen(req) as r:
        return json.load(r)


def newest_of_type(type_id):
    def key(v):
        return tuple(int(p) if p.isdigit() else 0 for p in v["name"].split("."))
    found = [v for v in fetch_versions() if v["gameVersionTypeID"] == type_id]
    if not found:
        sys.exit(f"No CurseForge game version of type {type_id} found")
    best = max(found, key=key)
    print(f"Using game version {best['name']} (id {best['id']})")
    return [best["id"]]


def toc_versions(type_id):
    """CurseForge ids for the game versions the TOC's Interface line names."""
    import pathlib, re
    toc = pathlib.Path(__file__).resolve().parent.parent / "addon/ARC/ARC.toc"
    m = re.search(r"^## Interface:\s*(.+)$", toc.read_text(encoding="utf-8"), re.M)
    if not m:
        return []
    names = []
    for n in (int(x) for x in re.findall(r"\d+", m.group(1))):
        names.append(f"{n // 10000}.{(n // 100) % 100}.{n % 100}")
    by_name = {v["name"]: v["id"] for v in fetch_versions() if v["gameVersionTypeID"] == type_id}
    ids = [by_name[n] for n in names if n in by_name]
    print("Using game versions", ", ".join(f"{n} (id {by_name[n]})" for n in names if n in by_name))
    return ids


def list_versions(flt):
    for v in fetch_versions():
        if not flt or flt.lower() in v["name"].lower():
            print(f'{v["id"]:>8}  {v["name"]}  (type {v["gameVersionTypeID"]})')


def upload(zip_path, version, release_type, notes_path):
    project = os.environ.get("CF_PROJECT_ID") or "1899871"
    if not project:
        sys.exit("CF_PROJECT_ID must be set (see README, 'CurseForge setup')")
    game_versions = [int(x) for x in os.environ.get("CF_GAME_VERSIONS", "").replace(" ", "").split(",") if x]
    vtype = int(os.environ.get("CF_GAME_VERSION_TYPE") or FOREVER_TYPE)
    if not game_versions:
        game_versions = toc_versions(vtype) or newest_of_type(vtype)
    metadata = {
        "changelog": open(notes_path, encoding="utf-8").read(),
        "changelogType": "markdown",
        "displayName": f"ARC {version}",
        "gameVersions": game_versions,
        "releaseType": release_type,
    }
    boundary = uuid.uuid4().hex
    with open(zip_path, "rb") as f:
        data = f.read()
    body = (
        f"--{boundary}\r\nContent-Disposition: form-data; name=\"metadata\"\r\n\r\n"
        f"{json.dumps(metadata)}\r\n"
        f"--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"{os.path.basename(zip_path)}\"\r\n"
        f"Content-Type: application/zip\r\n\r\n"
    ).encode() + data + f"\r\n--{boundary}--\r\n".encode()
    req = urllib.request.Request(
        f"{API}/projects/{project}/upload-file", data=body, method="POST",
        headers={"X-Api-Token": token(), "Content-Type": f"multipart/form-data; boundary={boundary}"})
    try:
        with urllib.request.urlopen(req) as r:
            print("CurseForge upload OK:", r.read().decode())
    except urllib.error.HTTPError as e:
        sys.exit(f"CurseForge upload failed: {e.code} {e.read().decode()}")


if __name__ == "__main__":
    if len(sys.argv) >= 2 and sys.argv[1] == "--list-versions":
        list_versions(sys.argv[2] if len(sys.argv) > 2 else "")
    elif len(sys.argv) == 5:
        upload(*sys.argv[1:])
    else:
        sys.exit(__doc__)
