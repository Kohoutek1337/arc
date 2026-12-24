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

try:
    import lupa.lua51 as lupa  # the game runs Lua 5.1
except ImportError:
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
-- every widget: the methods the addon needs, any other method does nothing
local Widget = {}
Widget.__index = function(_, k) return Widget[k] or function() end end
function Widget:RegisterEvent(e) self.events[e] = true end
function Widget:UnregisterEvent(e) self.events[e] = nil end
function Widget:SetScript(name, fn) self.scripts[name] = fn; if name == "OnEvent" then self.OnEvent = fn end end
function Widget:GetScript(name) return self.scripts[name] end
function Widget:Show() self.shown = true end
function Widget:Hide() self.shown = false end
function Widget:IsShown() return self.shown end
function Widget:SetText(t) self.text = t end
function Widget:GetText() return rawget(self, "text") or "" end
function Widget:SetEnabled(on) self.enabled = on end
local function widget() return setmetatable({ events = {}, scripts = {}, shown = true }, Widget) end
function Widget:CreateTexture() return widget() end
function Widget:CreateFontString() return widget() end
function Widget:CreateLine() return widget() end
function CreateFrame(kind, name)
    local f = widget()
    frames[#frames + 1] = f
    if name then _G[name] = f end
    return f
end
UIParent = widget()
-- the player: position in yards (x north, y west), facing in radians
PLAYER = { x = 0, y = 0, facing = 0, instance = 0 }
function UnitPosition(unit) return PLAYER.y, PLAYER.x, 0, PLAYER.instance end
function GetPlayerFacing() return PLAYER.facing end
local clock = 1000
function GetTime() clock = clock + 0.1; return clock end
time = os.time
function string.gmatch_compat() end
function IsShiftKeyDown() return false end
function IsControlKeyDown() return false end
IN_COMBAT = false
function InCombatLockdown() return IN_COMBAT end
OVERRIDES = {}
function SetOverrideBindingClick(owner, prio, key, button) OVERRIDES[key] = button end
function ClearOverrideBindings(owner) OVERRIDES = {} end
function _fire(event, ...)
    for _, f in ipairs(frames) do
        if f.events[event] and f.OnEvent then f.OnEvent(f, event, ...) end
    end
end
"""

GAME_GLOBALS = ["print", "GetLocale", "SlashCmdList", "CreateFrame", "UIParent", "UnitPosition", "GetPlayerFacing", "GetTime"]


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
        chunk = lua.eval(f"function(src) return assert((loadstring or load)(src, '@{f}')) end")((ADDON / f).read_text(encoding="utf-8"))
        chunk("ARC", ns)
    for name in GAME_GLOBALS:
        assert lua.eval(f"_G['{name}'] == _before['{name}']"), f"the addon overwrote the game's {name}"
    lua.globals()._fire("ADDON_LOADED", "ARC")
    return lua, ns


def rally(lua, text):
    lua.globals().SlashCmdList.ARC_RALLY(text)
    return lua.globals()._printed()


def walk(lua, ns, to_x, to_y, steps=20):
    """walk in a straight line, the editor tracks as it would every 0.1 s"""
    P = lua.globals().PLAYER
    fx, fy = P.x, P.y
    for i in range(1, steps + 1):
        P.x = fx + (to_x - fx) * i / steps
        P.y = fy + (to_y - fy) * i / steps
        ns.Editor.Track(ns.Editor)


def place(lua, ns, width_steps=0):
    """New checkpoint, mouse wheel, middle click - the way a player does it"""
    g = lua.globals()
    E = ns.Editor
    E.TogglePlacing(E)
    assert E.placing
    assert g.OVERRIDES.BUTTON3 == "ARC_GateSet" and g.OVERRIDES.MOUSEWHEELUP == "ARC_GateWider"
    for _ in range(abs(width_steps)):
        getattr(g, "ARC_GateWider" if width_steps > 0 else "ARC_GateNarrower").scripts.OnClick()
    g.ARC_GateSet.scripts.OnClick()
    assert not E.placing and g.OVERRIDES.BUTTON3 is None, "after setting, the mouse is back to normal"


def editor(lua, ns):
    g = lua.globals()
    E = ns.Editor
    P = g.PLAYER
    P.x, P.y, P.facing = 0, 0, 0
    rally(lua, "edit")
    assert E.active and not E.placing
    E.SetGate(E)
    assert len(E.gates) == 0, "middle click only sets a gate while placing"
    # the gate stands across the way you face, and turns with you until it is set
    E.TogglePlacing(E)
    P.facing = 1.0
    assert abs(E.Preview(E).angle - 1.0) < 1e-9
    E.TogglePlacing(E)  # cancel
    assert not E.placing and g.OVERRIDES.BUTTON3 is None
    place(lua, ns, width_steps=4)
    assert E.gates[1].width == 14 and abs(E.gates[1].angle - 1.0) < 1e-3
    # not enough gates yet: nothing is saved
    g._printed()
    E.Finish(E, "circuit")
    assert "3" in g._printed() and E.active
    walk(lua, ns, 40, 0)
    place(lua, ns, width_steps=-100)
    assert E.gates[2].width == 4, "the width has a lower limit"
    walk(lua, ns, 40, 40)
    place(lua, ns)
    walk(lua, ns, 60, 60)
    place(lua, ns)
    E.Undo(E)  # the last gate and its line go away
    assert len(E.gates) == 3
    last = E.line[len(E.line)]
    assert (last[1], last[2]) == (40, 40), (last[1], last[2])
    walk(lua, ns, 5, 5)  # on the way back to the start
    stage = E.Finish(E, "circuit")
    assert stage and not E.active
    assert stage.type == "circuit" and len(stage.gates) == 3 and stage.laps == 2
    first, end = stage.line[1], stage.line[len(stage.line)]
    assert (end[1], end[2]) == (first[1], first[2]) == (0, 0), "a circuit closes back to gate 1"
    assert ns.Editor.lineLength(stage.line) < 40 + 40 + 60, ns.Editor.lineLength(stage.line)
    # in combat the mouse can't be taken over
    rally(lua, "edit")
    g.IN_COMBAT = True
    E.TogglePlacing(E)
    assert not E.placing
    msg = g._printed()
    assert LOCALE != "enUS" or "combat" in msg.lower(), msg
    g.IN_COMBAT = False
    # special stage: gates only, no line
    place(lua, ns)
    walk(lua, ns, 30, 0)
    place(lua, ns)
    sp = E.Finish(E, "special")
    assert sp.type == "special" and sp.line is None
    out = rally(lua, "stages")
    assert "Circuit" in out and "Special Stage" in out, out
    # sprint with a name from the panel; closing the editor while placing frees the mouse
    rally(lua, "edit")
    E.panel.name.SetText(E.panel.name, "  Abbey Sprint ")
    place(lua, ns)
    walk(lua, ns, 0, 50)
    place(lua, ns)
    spr = E.Finish(E, "sprint")
    assert spr.name == "Abbey Sprint" and len(spr.line) >= 2
    rally(lua, "edit")
    place(lua, ns)
    walk(lua, ns, 10, 10)
    E.TogglePlacing(E)
    E.Refresh(E)
    E.panel.scripts.OnUpdate(E.panel, 0.2)
    E.Cancel(E)
    assert not E.active and not E.placing and g.OVERRIDES.BUTTON3 is None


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

    editor(lua, ns)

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
