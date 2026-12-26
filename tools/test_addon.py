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
function Widget:GetWidth() return rawget(self, "w") or 200 end
function Widget:GetHeight() return rawget(self, "h") or 200 end
function Widget:GetEffectiveScale() return 1 end
function Widget:GetZoom() return 0 end
function Widget:GetFrameLevel() return 1 end
function Widget:SetSize(w, h) self.w, self.h = w, h end
function Widget:SetWidth(w) self.w = w end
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
UIParent.w, UIParent.h = 1920, 1080
Minimap = widget()
Minimap.w, Minimap.h = 140, 140
GameTooltip = widget()
function GetCVar(name) return nil end
function IsIndoors() return false end
-- the game's waypoint marker: ARC draws the next gate around it
NAV = { x = 1010, y = 640, shown = true }
local navFrame = setmetatable({ events = {}, scripts = {} }, Widget)
function navFrame:GetCenter() return NAV.x, NAV.y end
function navFrame:IsShown() return NAV.shown end
C_Navigation = { GetFrame = function() return navFrame end, WasClampedToScreen = function() return false end,
    GetDistance = function() return 30 end }
function UnitCanAttack() return false end
function UnitIsDead() return false end
-- the player: position in yards (x north, y west), facing in radians
PLAYER = { x = 0, y = 0, facing = 0, instance = 0 }
function UnitPosition(unit) return PLAYER.x, PLAYER.y, 0, PLAYER.instance end
function GetPlayerFacing() return PLAYER.facing end
CLOCK = 1000
function GetTime() return CLOCK end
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
    return [l.strip().replace("\\", "/") for l in toc.splitlines()
            if l.strip() and not l.startswith("#") and not l.strip().endswith(".xml")]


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
    """walk in a straight line; every 0.1 s the addon looks where you are"""
    g = lua.globals()
    P = g.PLAYER
    fx, fy = P.x, P.y
    for i in range(1, steps + 1):
        P.x = fx + (to_x - fx) * i / steps
        P.y = fy + (to_y - fy) * i / steps
        g.CLOCK = g.CLOCK + 0.1
        ns.Editor.Track(ns.Editor)
        hud = ns.Race.hud
        if hud and hud.shown:
            hud.scripts.OnUpdate(hud)
        ns.Minimap.Draw(ns.Minimap)
        ns.World.Frame(ns.World, 0.1)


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
    # in the world: the gate you place stands at your feet, its width as a dashed line
    top = lua.eval("function(x, y, h) return 960 - y * 10, 540 + x * 10 end")
    ns.World.DrawEditor(ns.World, E, top, P.x, P.y)
    assert ns.World.drawn >= 20, ns.World.drawn
    E.TogglePlacing(E)  # cancel
    assert not E.placing and g.OVERRIDES.BUTTON3 is None
    ns.World.DrawEditor(ns.World, E, top, P.x, P.y)
    assert ns.World.drawn == 0, "nothing placed, nothing set: nothing drawn"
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


def race(lua, ns):
    import math
    g = lua.globals()
    R = ns.Race
    P = g.PLAYER
    stage = lua.eval("""{ id = "t1", name = "Test Loop", type = "circuit", laps = 2, format = 2, instance = 0,
        gates = { { x = 0, y = 0, angle = 0, width = 10 }, { x = 40, y = 20, angle = math.pi / 2, width = 10 },
                  { x = 0, y = 40, angle = math.pi, width = 10 } },
        line = { { 0, 0 }, { 40, 0 }, { 40, 40 }, { 0, 40 }, { 0, 0 } } }""")
    g.ARC_DB.stages.t1 = stage
    seq = R.Sequence(stage)
    assert list(seq.values()) == [1, 2, 3, 1, 2, 3, 1], list(seq.values())
    # the right way through a gate counts, the wrong way and beside it do not
    g1 = stage.gates[1]
    assert R.Crossed(g1, -1, 0, 1, 0)
    assert not R.Crossed(g1, 1, 0, -1, 0)
    assert not R.Crossed(g1, -1, 8, 1, 8)

    def run(steps_per_leg):
        P.x, P.y, P.facing = -5, 0, 0
        R.Start(R, stage)
        assert R.state == "approach"
        walk(lua, ns, -5, 3, 3)   # wandering around before the start: the clock does not run
        walk(lua, ns, -5, 0, 3)
        assert R.state == "approach"
        walk(lua, ns, 5, 0, 4)
        assert R.state == "running", R.state
        assert [R.GateState(R, i) for i in (1, 2, 3)] == ["passed", "next", "coming"]
        # with a camera (here: straight down, 10 px per yard) the gates, chevrons and ghost are drawn
        top = lua.eval("function(x, y, h) return 960 - y * 10, 540 + x * 10 end")
        ns.World.Draw(ns.World, R, top, P.x, P.y)
        assert ns.World.drawn >= 30, ns.World.drawn
        for _ in range(2):
            for (x, y) in [(40, 0), (40, 40), (-5, 40), (-5, 0), (5, 0)]:
                walk(lua, ns, x, y, steps_per_leg)
        assert R.state == "finished", (R.state, R.next)
        return R.result

    first = run(10)
    assert first.newBest and first.delta is None
    rec = g.ARC_DB.runs.t1
    assert len(rec.best.splits) == 6 and len(rec.best.ghost) > 10
    second = run(8)  # faster
    assert second.newBest and second.delta < 0, second.delta
    third = run(12)  # slower: the best stays
    assert not third.newBest and third.delta > 0
    assert g.ARC_DB.runs.t1.count == 3
    # the ghost is where the best run was
    R.best = g.ARC_DB.runs.t1.best
    gx, gy = R.GhostAt(R, 0)
    assert abs(gx - 1) < 3 and abs(gy) < 1, (gx, gy)
    # leaving by teleport ends the run
    P.x, P.y = -5, 0
    R.Start(R, stage)
    walk(lua, ns, 5, 0, 4)
    P.x = 500
    g.CLOCK = g.CLOCK + 0.1
    R.Update(R)
    assert R.state is None
    # time formats
    assert g.ARC_DB and ns.FormatTime(83.46) == "1:23.4" and ns.FormatTime(5.05) == "0:05.0"
    assert ns.FormatDelta(-0.64)[0] == "-0.6" and ns.FormatDelta(1.8)[0] == "+1.8"
    # the list and the commands
    rally(lua, "race")
    assert ns.Race.list.shown
    rally(lua, "stop")
    rally(lua, "world")
    assert g.ARC_DB.settings.world is False
    rally(lua, "world")
    rally(lua, "trail")
    walk(lua, ns, 0, 0, 2)  # Trail View draws


def card(lua, ns):
    """near the start of a stage a card opens; Start begins the race; no slash command needed"""
    g = lua.globals()
    U, R = ns.Menu, ns.Race
    P = g.PLAYER
    R.Stop(R, True)
    P.x, P.y = 300, 300
    U.CheckNearby(U)
    assert not (U.card and U.card.shown)
    P.x, P.y = -10, 0   # 10 yards from the start of the test loop
    U.CheckNearby(U)
    assert U.card.shown and U.card.stage.gates[1].x == 0  # the nearest start (several stages start here)
    U.card.later.scripts.OnClick()
    U.CheckNearby(U)
    assert not U.card.shown, "Later: the card stays away until you leave"
    P.x, P.y = 300, 300
    U.CheckNearby(U)
    P.x, P.y = -10, 0
    U.CheckNearby(U)
    assert U.card.shown
    U.card.start.scripts.OnClick()
    assert R.state == "approach" and not U.card.shown
    U.CheckNearby(U)
    assert not U.card.shown, "no card while racing"
    R.Stop(R, True)
    g.ARC_OnAddonCompartmentClick()
    assert U.menu.shown
    U.menu.checks[1].scripts.OnClick(U.menu.checks[1])


def heights(lua, ns):
    """ARC's own terrain data: Northshire has ground heights, smooth from yard to yard"""
    H = ns.Heights
    h = H.At(-8914, -136)  # Northshire Abbey
    assert h is not None and 50 < h < 250, h
    for x, y in [(-8800, -100), (-9000, -300), (-9460, 60)]:  # valley, mine side, Goldshire
        a, b = H.At(x, y), H.At(x + 1, y)
        assert a is not None and abs(a - b) < 3, (x, y, a, b)
    assert H.At(0, 0) is None, "no data far away"
    # with heights, a point on a hill is drawn higher than the flat plane would put it
    # (the projection adds the ground height difference)


def worldmap(lua, ns):
    """stages on the world map: a pin at the start, the Cup panel lists them, click opens the card"""
    lua.execute("""
        local function vec(a, b) return { GetXY = function() return a, b end } end
        CreateVector2D = function(u, v) return { u = u, v = v } end
        local L, R, T, B = 1535.4166, -1935.4166, -7939.583, -10254.166  -- Elwynn Forest
        C_Map = {
            GetBestMapForUnit = function() return 1429 end,
            GetWorldPosFromMapPos = function(id, p) return 0, vec(T + (B - T) * p.v, L + (R - L) * p.u) end,
            GetPlayerMapPosition = function(id, unit)
                return vec((L - PLAYER.y) / (L - R), (T - PLAYER.x) / (T - B)) end,
            GetMapInfo = function() return { name = "Elwynn Forest" } end,
        }
        WorldMapFrame = setmetatable({ events = {}, scripts = {}, shown = true }, getmetatable(UIParent))
        WorldMapFrame.ScrollContainer = setmetatable({ events = {}, scripts = {}, shown = true }, getmetatable(UIParent))
        WorldMapFrame.ScrollContainer.Child = setmetatable({ events = {}, scripts = {}, shown = true, w = 1000, h = 667 }, getmetatable(UIParent))
        function WorldMapFrame:GetMapID() return 1429 end
        function WorldMapFrame:GetCanvasScale() return 1 end
    """)
    g = lua.globals()
    P = g.PLAYER
    P.x, P.y = -8900, -100
    g.ARC_DB.stages.ns1 = lua.eval("""{ id = "ns1", name = "Abbey Loop", type = "sprint", laps = 1, format = 2,
        instance = 0, created = 1, gates = { { x = -8900, y = -100, angle = 0, width = 10 },
        { x = -8860, y = -100, angle = 0, width = 10 } } }""")
    M = ns.Map
    u, v = M.ToMap(1429, -8900, -100)
    assert 0.4 < u < 0.6 and 0.3 < v < 0.5, (u, v)
    M.Init(M)
    M.Refresh(M)
    panel = g.ARC_MapPanel
    assert panel.rows[1].stage.id == "ns1", "the Cup panel lists the stage on this map"
    panel.rows[1].scripts.OnClick(panel.rows[1])
    assert ns.Menu.card.shown and ns.Menu.card.stage.id == "ns1"
    panel.tab.scripts.OnClick()
    assert g.ARC_DB.settings.mapPanel is False, "folded"
    M.Refresh(M)
    panel.tab.scripts.OnClick()
    # the HUD: road view and compact mode
    R = ns.Race
    P.x = -8905
    R.Start(R, g.ARC_DB.stages.ns1)
    walk(lua, ns, -8890, -100, 5)
    walk(lua, ns, -8850, -100, 5)
    assert R.state == "finished", R.state
    assert R.hud.again.shown, "Race again after the finish"
    R.Stop(R, True)
    g.C_Map = None


def projection(lua, ns):
    """Drawcraft's camera model: a point straight ahead lands in the middle, left is left"""
    import math
    Cam = ns.Camera
    pose = lua.eval("""{ x = 0, y = 0, height = 1, yaw = 0, pitch = 0, distance = 8, focal = 1000,
        width = 1920, height2d = 1080 }""")
    frame = Cam.Frame(pose)
    x, y = Cam.Project(frame, 20, 0, 1)
    assert abs(x - 960) < 1e-6 and abs(y - 540) < 1e-6, (x, y)
    x, y = Cam.Project(frame, 20, 5, 0)   # 5 yards west and on the ground: left and lower
    assert x < 960 and y < 540
    assert ns.Tracker and ns.Solver, "Drawcraft's tracker is loaded"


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
    assert ns.Menu.menu.shown, "the addon button opens the ARC menu"

    editor(lua, ns)
    race(lua, ns)
    card(lua, ns)
    projection(lua, ns)
    heights(lua, ns)
    worldmap(lua, ns)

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
