#!/usr/bin/env python3
"""Load the addon in a small WoW stand-in and try its basics.

Checks: the files in the TOC load, saved data is set up (and old data is kept),
/rally and its sub-commands work, every language loads, and no game global is overwritten.
Needs: pip install lupa.  Language: ARC_LOCALE=deDE python3 tools/test_addon.py
"""
import os
import pathlib
import re
import sys

import lupa

ROOT = pathlib.Path(__file__).resolve().parent.parent
ADDON = ROOT / "addon" / "ARC"
LOCALE = os.environ.get("ARC_LOCALE", "enUS")

STANDIN = r"""
local printed = {}
function print(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    printed[#printed + 1] = table.concat(parts, " ")
end
function _printed() local p = printed; printed = {}; return table.concat(p, "\n") end
function GetLocale() return LOCALE end
SlashCmdList = {}
local frames = {}
function CreateFrame()
    local f = { events = {} }
    function f:RegisterEvent(e) self.events[e] = true end
    function f:UnregisterEvent(e) self.events[e] = nil end
    function f:SetScript(name, fn) self[name] = fn end
    frames[#frames + 1] = f
    return f
end
function _fire(event, ...)
    for _, f in ipairs(frames) do
        if f.events[event] and f.OnEvent then f.OnEvent(f, event, ...) end
    end
end
"""

GAME_GLOBALS = ["print", "GetLocale", "SlashCmdList", "CreateFrame"]


def toc_files():
    toc = (ADDON / "ARC.toc").read_text(encoding="utf-8")
    return [l.strip() for l in toc.splitlines() if l.strip() and not l.startswith("#")]


def start(saved=None):
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)
    lua.globals().LOCALE = LOCALE
    lua.execute(STANDIN)
    lua.execute("_before = {}; for _, n in ipairs({%s}) do _before[n] = _G[n] end" % ", ".join(f'"{n}"' for n in GAME_GLOBALS))
    if saved:
        lua.execute(saved)
    ns = lua.table()
    for f in toc_files():
        chunk = lua.eval(f"function(src) return assert(load(src, '@{f}')) end")((ADDON / f).read_text(encoding="utf-8"))
        chunk("ARC", ns)
    for name in GAME_GLOBALS:
        assert lua.eval(f"_G['{name}'] == _before['{name}']"), f"the addon overwrote the game's {name}"
    lua.globals()._fire("ADDON_LOADED", "ARC")
    return lua, ns


def rally(lua, text):
    lua.globals().SlashCmdList.ARC_RALLY(text)
    return lua.globals()._printed()


def main():
    lua, ns = start()
    g = lua.globals()
    assert g.SLASH_ARC_RALLY1 == "/rally"
    assert g.ARC_DB.settings.trailView is False, "Trail View must start off"
    assert g.ARC_CharDB.league == "pure"

    out = rally(lua, "")
    assert "/rally version" in out, out
    out = rally(lua, "version")
    assert ns.VERSION in out, out
    rally(lua, "trail")
    assert g.ARC_DB.settings.trailView is True
    rally(lua, "TRAIL")
    assert g.ARC_DB.settings.trailView is False
    out = rally(lua, "nonsense")
    assert "/rally" in out, out
    g.ARC_OnAddonCompartmentClick()
    assert "/rally" in g._printed()

    # saved data from an earlier session is kept, missing parts are added
    lua, _ = start('ARC_DB = { settings = { trailView = true }, runs = { x = 1 } }')
    assert lua.globals().ARC_DB.settings.trailView is True
    assert lua.globals().ARC_DB.runs.x == 1
    assert lua.globals().ARC_DB.version == 1

    # every text the code uses is in the language files
    used = set()
    for f in ADDON.glob("*.lua"):
        if f.name != "Locales.lua":
            used |= set(re.findall(r'T\["([^"]+)"\]', f.read_text(encoding="utf-8")))
    known = set((ROOT / "tools/locales/enUS.txt").read_text(encoding="utf-8").splitlines())
    missing = used - known
    assert not missing, f"texts missing in tools/locales/enUS.txt: {sorted(missing)}"
    print(f"ok ({LOCALE})")


if __name__ == "__main__":
    try:
        main()
    except AssertionError as e:
        sys.exit(f"FAILED ({LOCALE}): {e}")
