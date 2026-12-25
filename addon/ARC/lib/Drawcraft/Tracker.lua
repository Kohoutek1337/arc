-- Tracker.lua (0.44.0): the camera tracker. Where the game camera is, every
-- frame, and the projection of world points through it. Moved out of
-- Drawcraft.lua unchanged in behaviour; the frozen launch files (Camera.lua,
-- Solver.lua, Pilot.lua, Dungeons.lua) are used as they are.
--
-- Outdoors it owns the map waypoint while it runs (the player's comes back on
-- Stop) and solves the camera from the navigation marker (Solver 1, or
-- Solver 2 when chosen). In a known dungeon Pilot.lua (or Solver 2's map
-- pins) gives the camera. Riding and other bodies seed Solver 1's pivot
-- height (Ride). Jumps keep the ground at the take-off height.
--
-- The API Drawcraft's own code uses (and, after 1.0, other addons):
--   Tracker.Project(x, y, h)    screen x, y of a world point h yd above the
--                               ground plane under the player, or nil
--   Tracker.Unproject(sx, sy, h) world x, y on that plane under a screen point
--   Tracker.Pose()              px, py, yaw, plane z (camera space), or nil
--   Tracker.Frame()             the Camera.lua frame of this draw, or nil
--   Tracker.Tracking()          true while a camera is known
--   Tracker.On(event, fn)       "started", "stopped", "found", "lost"
-- World coordinates are the continent's (Camera.MapTransform).
--
-- The host (Drawcraft.lua) drives it: Attach (log, say, status, paint press,
-- foreign pin), Tick each frame, Start, Update, Stop.
local _, addon = ...
local Camera, Solver = addon.Camera, addon.Solver

local Tracker = {}
addon.Tracker = Tracker

local hooks = {
    log = function() end,
    say = function() end,
    status = function() end,               -- the debug status line's text
    paintOwnsPress = function() return false end,
    foreignPin = nil,                      -- someone else set a map pin while Drawcraft runs
    yield = nil,                           -- (message) another addon fights over the marker: back off
}
function Tracker.Attach(given) for key, value in pairs(given) do hooks[key] = value end end
local function Log(message) hooks.log(message) end
local function Say(message) hooks.say(message) end

local function Number(value)
    return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- The host's clock (seconds since Drawcraft started running), frame count and last
-- frame time, given each frame by Tick.
local clock, frameNumber, lastElapsed = 0, 0, 0
function Tracker.Tick(now, frame, elapsed) clock, frameNumber, lastElapsed = now, frame, elapsed end

local session   -- the player's waypoint and super-tracking, while Drawcraft owns them
local state     -- this run: solver, pose, frame (Drawcraft.lua's "draw")
local lastNavigationState

function Tracker.State() return state end
function Tracker.HasSession() return session ~= nil end

-- Events -------------------------------------------------------------------

local listeners, tracking = {}, false
function Tracker.On(event, fn)
    local list = listeners[event] or {}
    listeners[event] = list
    list[#list + 1] = fn
end
local function Fire(event, ...)
    local list = listeners[event]
    if not list then return end
    for _, fn in ipairs(list) do
        local ok, problem = pcall(fn, ...)
        if not ok then Log("Tracker " .. event .. " listener failed: " .. tostring(problem)) end
    end
end
local function Found() if not tracking then tracking = true; Fire("found") end end
local function Lost() if tracking then tracking = false; Fire("lost") end end
function Tracker.Tracking() return tracking end

-- Projection ---------------------------------------------------------------

function Tracker.Frame() return state and state.frame end

function Tracker.Pose()
    if not (state and state.frame) then return nil end
    return state.px, state.py, state.yaw, state.z
end

function Tracker.Project(x, y, h)
    local frame = state and state.frame
    if not frame then return nil end
    return Camera.Project(frame, x, y, state.z + (h or 0))
end

function Tracker.Unproject(sx, sy, h)
    local frame = state and state.frame
    if not frame then return nil end
    return Camera.Unproject(frame, sx, sy, state.z + (h or 0))
end

-- The waypoint ---------------------------------------------------------------

local function CopyPoint(point)
    if not point then return nil end
    return {uiMapID = point.uiMapID,
        position = {x = point.position.x, y = point.position.y}, z = point.z}
end

function Tracker.RequireAPIs()
    local available = C_Map and C_Map.GetUserWaypoint and C_Map.SetUserWaypoint
        and C_Map.ClearUserWaypoint and C_Map.CanSetUserWaypointOnMap
        and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition
        and C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint
        and C_SuperTrack.IsSuperTrackingUserWaypoint
        and C_Navigation and C_Navigation.GetFrame
        and C_Navigation.HasValidScreenPosition and C_Navigation.WasClampedToScreen
    if not available then error("Required waypoint/navigation APIs are missing on this client.") end
end
local RequireAPIs = Tracker.RequireAPIs

-- (0.76.0) Everything the player super-tracks, not only the waypoint and a
-- quest: content, a rare (vignette) and a map pin too, and which of them was on
-- top. Remembered when Drawcraft takes the marker and given back when it stops,
-- the one on top last. Every call is checked and pcall'd: a client without one
-- of these just skips it.
local Track = {}
function Track.Call(name, ...)
    local f = C_SuperTrack and C_SuperTrack[name]
    if not f then return nil end
    local ok, a, b = pcall(f, ...)
    if ok then return a, b end
end
function Track.Type(name)
    local types = Enum and Enum.SuperTrackingType
    return types and types[name]
end
-- What the player super-tracks now.
function Track.Snapshot()
    local Call, t = Track.Call, {}
    t.tracked = Call("IsSuperTrackingUserWaypoint") and true or false
    local quest = Call("GetSuperTrackedQuestID")
    if Number(quest) and quest > 0 then t.quest = quest end
    local kind, id = Call("GetSuperTrackedContent")
    if kind ~= nil and id ~= nil then t.content = {kind, id} end
    local vignette = Call("GetSuperTrackedVignette")
    if vignette then t.vignette = vignette end
    kind, id = Call("GetSuperTrackedMapPin")
    if kind ~= nil and id ~= nil then t.pin = {kind, id} end
    t.top = Call("GetHighestPrioritySuperTrackingType")
    return t
end
-- Puts a snapshot back (inside addon.ownPin): the waypoint untracked first if
-- it wasn't tracked, then each kind, the one that was on top last.
Track.order = {"quest", "content", "vignette", "pin", "tracked"}
Track.kinds = {quest = "Quest", content = "Content", vignette = "Vignette", pin = "MapPin", tracked = "UserWaypoint"}
Track.set = {
    quest = function(v) Track.Call("SetSuperTrackedQuestID", v) end,
    content = function(v) Track.Call("SetSuperTrackedContent", v[1], v[2]) end,
    vignette = function(v) Track.Call("SetSuperTrackedVignette", v) end,
    pin = function(v) Track.Call("SetSuperTrackedMapPin", v[1], v[2]) end,
    tracked = function() Track.Call("SetSuperTrackedUserWaypoint", true) end,
}
function Track.Put(t)
    if not t.tracked then Track.Call("SetSuperTrackedUserWaypoint", false) end
    local last
    for _, key in ipairs(Track.order) do
        local value = t[key]
        if value then
            if t.top ~= nil and Track.Type(Track.kinds[key]) == t.top then last = key
            else Track.set[key](value) end
        end
    end
    if last then Track.set[last](t[last]) end
end
-- True while the marker shows the waypoint.
function Track.Owned()
    if not Track.Call("IsSuperTrackingUserWaypoint") then return false end
    local want, top = Track.Type("UserWaypoint"), Track.Call("GetHighestPrioritySuperTrackingType")
    return want == nil or top == nil or top == want
end

local function BeginSession()
    RequireAPIs()
    if session then return end
    session = Track.Snapshot()
    session.waypoint = CopyPoint(C_Map.GetUserWaypoint())
    session.takes = {}
end

local function SetWaypoint(point)
    if not C_Map.CanSetUserWaypointOnMap(point.uiMapID) then
        error("This map does not allow user waypoints.")
    end
    -- SetUserWaypoint accepts the documented UiMapPoint table shape.
    addon.ownPin = true   -- for Trail.lua and the super-tracking watch: ours
    local ok, accepted = pcall(C_Map.SetUserWaypoint, CopyPoint(point))
    if ok and accepted ~= false then pcall(C_SuperTrack.SetSuperTrackedUserWaypoint, true) end
    addon.ownPin = false
    if not ok then error(accepted, 0) end
    if accepted == false then error("Client rejected the waypoint.") end
end

-- The player's waypoint and super-tracking back as they were.
local function EndSession()
    local previous = session
    session = nil
    if not previous then return end
    addon.ownPin = true
    local ok, problem = pcall(function()
        if previous.waypoint then
            C_Map.SetUserWaypoint(previous.waypoint)
        else
            C_Map.ClearUserWaypoint()
        end
        Track.Put(previous)
    end)
    addon.ownPin = false
    if not ok then Say("Waypoint restoration failed: " .. tostring(problem)) end
end

-- (0.76.0) Someone else took the marker while Drawcraft holds it: their choice
-- is kept to give back on Stop and the marker is taken back. Taken six times
-- in two seconds is another addon fighting over it: Drawcraft backs off (turns
-- itself off, everything given back) instead of fighting every frame.
Track.FIGHT, Track.WINDOW = 6, 2
function Track.Retake(said)
    local takes = session.takes
    takes[#takes + 1] = clock
    while takes[1] and clock - takes[1] > Track.WINDOW do table.remove(takes, 1) end
    if #takes >= Track.FIGHT then
        session.takes = {}
        if hooks.yield then
            pcall(hooks.yield, "Another addon keeps taking the map marker, so Drawcraft turned itself off "
                .. "rather than fight over it. /dcraft on takes it back.")
        end
        return
    end
    if said and not session.told then
        session.told = true
        Say("Drawcraft needs the map marker while it's on; what you track comes back when you turn Drawcraft off.")
    end
    local anchor = state.point
    addon.ownPin = true
    Track.Call("ClearAllSuperTracked")
    Track.Call("ClearSuperTrackedMapPin")
    Track.Call("ClearSuperTrackedContent")
    addon.ownPin = false
    if anchor then pcall(SetWaypoint, anchor) end
end
do
    local function Watching() return not addon.ownPin and state and not state.pilot and not state.s2dungeon and session end
    -- What each call changes in the player's choice.
    local changes = {
        SetSuperTrackedQuestID = function(t, id) t.quest = Number(id) and id > 0 and id or nil; return "quest", t.quest end,
        SetSuperTrackedContent = function(t, kind, id) t.content = {kind, id}; return "content", true end,
        ClearSuperTrackedContent = function(t) t.content = nil; return "content" end,
        SetSuperTrackedVignette = function(t, guid) t.vignette = guid; return "vignette", guid end,
        ClearSuperTrackedVignette = function(t) t.vignette = nil; return "vignette" end,
        SetSuperTrackedMapPin = function(t, kind, id) t.pin = {kind, id}; return "pin", true end,
        ClearSuperTrackedMapPin = function(t) t.pin = nil; return "pin" end,
        SetSuperTrackedUserWaypoint = function(t, on) t.tracked = on and true or false; return "tracked", on end,
        ClearAllSuperTracked = function(t)
            t.quest, t.content, t.vignette, t.pin, t.tracked, t.top = nil, nil, nil, nil, false, nil
        end,
    }
    if hooksecurefunc and C_SuperTrack then
        for name, change in pairs(changes) do
            if C_SuperTrack[name] then
                pcall(hooksecurefunc, C_SuperTrack, name, function(...)
                    if not Watching() then return end
                    local key, set = change(session, ...)
                    if key then
                        local kind = Track.Type(Track.kinds[key])
                        if set then session.top = kind elseif session.top == kind then session.top = nil end
                    end
                    if not Track.Owned() then Track.Retake(true) end
                end)
            end
        end
    end
end

-- (0.36.0) A pin set on the world map while Drawcraft is on becomes the Golden
-- Path's goal, and comes back when Drawcraft stops; Drawcraft's own goes back in the same
-- frame, so tracking never sees the other.
do
    local function Foreign(point)
        if addon.ownPin or not state or state.pilot or not session then return end
        session.waypoint = CopyPoint(point)
        Track.Retake(false)
        if session and point and hooks.foreignPin then hooks.foreignPin(point) end
    end
    if hooksecurefunc and C_Map and C_Map.SetUserWaypoint and C_Map.ClearUserWaypoint then
        pcall(hooksecurefunc, C_Map, "SetUserWaypoint", Foreign)
        pcall(hooksecurefunc, C_Map, "ClearUserWaypoint", function() Foreign(nil) end)
    end
end

function Tracker.ScreenPoint()
    if not C_Navigation.HasValidScreenPosition() then return nil, "no valid screen position" end
    if C_Navigation.WasClampedToScreen() then return nil, "marker is off-screen/clamped" end
    local frame = C_Navigation.GetFrame()
    if not frame then return nil, "navigation frame has not been created" end
    if frame.IsForbidden and frame:IsForbidden() then return nil, "navigation frame is forbidden" end
    local x, y = frame:GetCenter()
    if not Number(x) or not Number(y) then return nil, "frame coordinates unavailable/secret" end
    local scale = frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
    return {x = x*scale, y = y*scale}
end

-- ---------------------------------------------------------------------------
-- v0.5 draw mode: solve the full camera from one navigation waypoint per frame.

function Tracker.Calibration()
    DrawcraftDB = DrawcraftDB or {}
    local c = DrawcraftDB.calibration or {}
    for key, value in pairs(Camera.defaults) do if c[key] == nil then c[key] = value end end
    if c.groundOffset == nil then c.groundOffset = 0 end
    DrawcraftDB.calibration = c
    return c
end
local Calibration = Tracker.Calibration

function Tracker.PlayerWorld(s)
    local position = C_Map.GetPlayerMapPosition(s.map, "player")
    if not position or not Number(position.x) then error("Player map position unavailable.") end
    s.mapX, s.mapY = position.x, position.y
    return s.transform.ToWorld(position.x, position.y)
end
local PlayerWorld = Tracker.PlayerWorld

-- far (Solver 2): a far reference point, set on the continent map (the zone
-- map refuses points outside the zone). Returns false if it can't be set.
function Tracker.MoveAnchor(s, wx, wy, far)
    local point
    if far then
        point = addon.Solver2 and addon.Solver2.Glue and addon.Solver2.Glue.FarPoint(s, wx, wy)
        if not point or not pcall(SetWaypoint, point) then return false end
    else
        local mx, my = s.transform.ToMap(wx, wy)
        point = {uiMapID = s.map, position = {x = mx, y = my}}
        SetWaypoint(point)
    end
    s.point = point
    local impl = s.impl or Solver
    impl.SetAnchor(s.solver, wx, wy, far)
    return true
end
local MoveAnchor = Tracker.MoveAnchor

local function MouseDown(button)
    return IsMouseButtonDown and IsMouseButtonDown(button) or false
end

-- Jumps: the camera and the marker rise with the character, so drawings at
-- "player height" would rise too. While airborne the ground is assumed to stay
-- at the take-off height, following WoW's jump arc (take-off 7.96 yd/s,
-- gravity 19.29 yd/s^2: apex 1.64 yd after 0.41 s). Walking off a ledge is a
-- fall from rest. The plane resets to the player's height on landing.
local JUMP_VELOCITY, GRAVITY = 7.95577, 19.2911
local JUMP_LEAD = -0.015
Tracker.JUMP_LEAD = JUMP_LEAD
local jump = {pressed = nil, start = nil, velocity = 0, falling = false, height = 0}
Tracker.jump = jump
local function OnJumpKey()
    if not (IsSwimming and IsSwimming()) and not (IsFlying and IsFlying()) then jump.pressed = clock end
end
if hooksecurefunc and JumpOrAscendStart then pcall(hooksecurefunc, "JumpOrAscendStart", OnJumpKey) end

local function JumpHeight()
    local falling = IsFalling and IsFalling() or false
    if falling and not jump.falling then
        local jumped = jump.pressed and clock - jump.pressed < 0.25
        -- Where the floor is known, only a jump leaves it: going down steps
        -- may count as falling (0.32.5).
        if jump.floor and not jumped then jump.falling = true; jump.height = 0; return 0 end
        jump.start = jumped and jump.pressed or clock
        jump.velocity = jumped and JUMP_VELOCITY or 0
    elseif not falling then
        jump.start = nil
    end
    jump.falling = falling
    if not (jump.start and DrawcraftDB and DrawcraftDB.jumpCompensation ~= false) then jump.height = 0; return 0 end
    -- Tuned by eye in game (0.8.2): -15 ms looks right; 0 and +25 did not.
    -- The 0.8.1 recording puts the physics take-off within a few ms of the
    -- key press, so the arc start itself is about 1 frame early.
    local t = clock - jump.start + (DrawcraftDB.jumpLead or JUMP_LEAD)
    jump.height = jump.velocity*t - 0.5*GRAVITY*t*t
    return jump.height
end

-- Riding and other bodies (0.43.0). Solver 1 turns the camera about a point
-- 0.993 yd up, fitted on the gnome on foot; its 0.36.1 measuring of the height
-- on a mount never succeeded in game, and its marker hops made riding worse.
-- "seeded" (the default): the heights Solver 2's batch 1 measured (fits RMS
-- <= 0.03 UI units) given to Solver 1 from here, no hops; Solver.lua itself
-- is unchanged. The gnome on foot keeps the calibration (0.993) as before.
-- "learn" (/dcraft ride learn) = 0.36.1 exactly.
local Ride
do
    -- Measured (batch 1, fits RMS <= 0.03 UI units): Gnome 0.986 (the saved
    -- 0.993 is kept), NightElf 2.261, cat/bear 1.695, a gnome on the Blue
    -- Mechanostrider (mount 40) 2.157. The rest (0.43.1) are guesses: in both
    -- measured races the pivot is ~0.94 x the model's height, applied to the
    -- usual model heights (male and female averaged). Solver 1 doesn't learn on
    -- foot, so these stay; a mount's height starts at the race's + 1.17 (the
    -- gnome's 2.157 - 0.986) and Solver 1's learner refines it while riding.
    Ride = {seeds = {NightElf = 2.261, Human = 1.75, Dwarf = 1.35, Orc = 1.85, Scourge = 1.65,
            Tauren = 2.5, Troll = 2.1},
        formSeeds = {[1] = 1.695, [5] = 1.695, [8] = 1.695},
        gnomeMounts = {[40] = 2.157}, mountRise = 1.17, hops = Solver.Height.hops}
    addon.Ride = Ride

    function Ride.Mode() return (DrawcraftDB and DrawcraftDB.ride) or "seeded" end

    -- The mount being ridden (mount journal ID), or nil.
    function Ride.MountID()
        if not (C_MountJournal and C_MountJournal.GetMountIDs) then return nil end
        local found, ids = pcall(C_MountJournal.GetMountIDs)
        if not found or type(ids) ~= "table" then return nil end
        for _, id in ipairs(ids) do
            local got, _, _, _, active = pcall(C_MountJournal.GetMountInfoByID, id)
            if got and active == true then return id end
        end
    end

    -- Each frame before Solver 1's step: input.mountPivot (read by the solver
    -- when mounting) and the calibration it uses on foot.
    function Ride.Fill(s, input, cal)
        local seeded = Ride.Mode() == "seeded"
        Solver.Height.hops = seeded and 0 or Ride.hops
        local body = s.rideBody or {}
        s.rideBody = body
        if not body.race then
            local _, race = nil, nil
            if UnitRace then _, race = UnitRace("player") end
            body.race = race or "?"
        end
        local form = tonumber(GetShapeshiftFormID and GetShapeshiftFormID() or nil) or 0
        if input.mounted ~= body.mounted then
            body.mounted = input.mounted
            body.mount = input.mounted and Ride.MountID() or nil
        end
        if not seeded then
            input.mountPivot = DrawcraftDB.mountPivot
            s.solver.cal = cal
            return
        end
        input.mountPivot = (body.race == "Gnome" and body.mount and Ride.gnomeMounts[body.mount])
            or (Ride.seeds[body.race] or cal.pivotHeight) + Ride.mountRise
        local h = (form ~= 0 and Ride.formSeeds[form]) or Ride.seeds[body.race]
        if h ~= body.h or cal ~= body.from then
            body.h, body.from, body.cal = h, cal, cal
            if h then
                body.cal = {}
                for key, value in pairs(cal) do body.cal[key] = value end
                body.cal.pivotHeight = h
            end
        end
        s.solver.cal = body.cal
        local say = string.format("%s form %d %s: pivot %.2f yd", body.race, form,
            body.mounted and ("mount " .. tostring(body.mount)) or "on foot",
            body.mounted and input.mountPivot or body.cal.pivotHeight)
        if say ~= body.said then
            body.said = say
            Log("Ride (seeded): " .. say)
        end
    end

    function Ride.Command(argument, say)
        if argument == "seeded" or argument == "learn" then
            DrawcraftDB.ride = argument
            say("Riding: " .. argument .. ". Dismount and mount again for it to take effect on a ride.")
        else
            say("Riding: " .. Ride.Mode() .. ". /dcraft ride seeded - measured heights, no hops (new). /dcraft ride learn - 0.36.1 as it was.")
        end
    end
end

-- Field of view (0.19.1): the cameraFov setting, read when tracking starts
-- (login, /reload, loading screens, on) and again after CVAR_UPDATE for it
-- (the host clears s.fovRead). log: say when it changed (outdoors).
local function ReadFov(s, log)
    if s.fovRead then return end
    s.fovRead = true
    local read = (C_CVar and C_CVar.GetCVar) or GetCVar
    local ok, value = false, nil
    if read then ok, value = pcall(read, "cameraFov") end
    local fov = ok and tonumber(value) or nil
    if not log then s.fovScale = Camera.FovScale(fov); return end
    if fov ~= s.fov then
        s.fov, s.fovScale = fov, Camera.FovScale(fov)
        Log(string.format("Field of view: cameraFov %s, focal x%.4f", tostring(fov), s.fovScale))
    end
end

-- The camera frame for a pose: s.frame, s.z (the ground plane, below the
-- marker's while airborne), s.px, s.py, s.yaw.
local function Settle(s, cal, display, px, py)
    s.frame = Camera.Frame(display)
    s.z = cal.groundOffset - JumpHeight()
    s.px, s.py, s.yaw = px, py, display.yaw
    Found()
    return s, px, py
end

-- No camera this frame. text: the debug status line's (nil: unchanged).
local function NoCamera(s, text)
    s.frame = nil
    Lost()
    return false, text
end

-- Outdoors: the marker (last frame's camera) -> this frame's camera.
local function SolveFrame(s, screen, reason)
    local cal = Calibration()
    local px, py = PlayerWorld(s)
    local apiZoom = GetCameraZoom and GetCameraZoom()
    if not Number(apiZoom) then error("GetCameraZoom is unavailable on this client.") end
    local facing = GetPlayerFacing and GetPlayerFacing()
    if not Number(facing) then facing = nil end
    if frameNumber <= s.startFrame then screen = nil; reason = "waiting for first anchor frame" end
    -- A left press taken by the paint overlay draws; it does not drag the camera.
    -- Tracker.cameraTurning (0.61.1): code turning the camera itself
    -- (MoveViewLeftStart: Drawcraft Dev's perf suite) counts as a left drag,
    -- since the camera then leaves the character's facing behind.
    s.leftDown = (MouseDown("LeftButton") and not hooks.paintOwnsPress()) or Tracker.cameraTurning == true
    s.mouselook = IsMouselooking and IsMouselooking() or false
    ReadFov(s, true)
    -- The solver's input (0.28.2: one table, refilled; the solver keeps none of it).
    local input = s.stepIn or {}
    s.stepIn = input
    input.screen, input.px, input.py, input.facing = screen, px, py, facing
    input.mouselook, input.leftDown, input.apiZoom, input.dt = s.mouselook, s.leftDown, apiZoom, lastElapsed
    input.width, input.height, input.fovScale = UIParent:GetWidth(), UIParent:GetHeight(), s.fovScale
    -- (0.36.1) On a mount the camera turns about a higher point, which the
    -- solver measures; kept for the next ride.
    local rides, riding = pcall(IsMounted)
    input.mounted = rides and riding == true
    input.mountPivot = DrawcraftDB.mountPivot
    local impl = s.impl or Solver
    if impl ~= Solver then addon.Solver2.Glue.Input(s, input) else Ride.Fill(s, input, cal) end
    local pose, action = impl.Step(s.solver, input)
    if action.pivot and impl ~= Solver then
        addon.Solver2.Glue.Learned(s, action.pivot)
    elseif action.pivot then
        if math.abs(action.pivot - (s.loggedPivot or 0)) > 0.05 then
            s.loggedPivot = action.pivot
            Log(string.format("Mounted: camera pivot %.2f yd (spread %.2f, %d readings)", action.pivot,
                s.solver.pivotSpread or 0, #s.solver.heights))
        end
        -- (0.43.0) Seeded rides refine within the ride only; nothing is kept.
        if Ride.Mode() ~= "seeded" then DrawcraftDB.mountPivot = action.pivot end
    end
    if action.rejected then Log(string.format("Draw: rejected %.2f rad camera jump", action.rejected)) end
    if action.relocate then
        if not MoveAnchor(s, action.relocate[1], action.relocate[2], action.relocate.far) and impl ~= Solver then
            addon.Solver2.Glue.FarRefused(s)
        end
    end
    local counts = s.solver.counts
    -- For the recorder: was the drawing shown this frame, and if not, why.
    s.shown = pose ~= nil
    s.hideReason = not pose and ((action.rejected and string.format("rejected%.2f", action.rejected))
        or (not screen and "nomarker") or (s.solver.pending and "pending") or "nosolve") or ""
    if not pose then return NoCamera(s, "Drawcraft draw: " .. (reason or "solving camera")) end
    if pose.path ~= s.lastPath then
        Log(string.format("Draw path %s (distance %.2f of %.2f)", pose.path, pose.distance, s.solver.distance))
        s.lastPath = pose.path
    end
    -- The marker showed last frame's camera; draw for this frame's.
    local pin = s.predictIn or {}
    s.predictIn = pin
    pin.px, pin.py, pin.dt, pin.mouselook, pin.leftDown = px, py, lastElapsed, s.mouselook, s.leftDown
    local display = impl.Predict(s.solver, pose, pin)
    if clock - s.lastLog >= 2 then
        Log(string.format("Draw %s api=%.2f facing=%s free=%d locked=%d lost=%d anchorMoves=%d",
            impl.Describe(s.solver, pose), apiZoom, facing and string.format("%.2f", math.deg(facing)) or "?",
            counts.free, counts.locked, counts.lost, counts.relocations))
        s.lastLog = clock
    end
    -- The status line only shows with /dcraft debug; SetText relayouts text, so skip it otherwise.
    if DrawcraftDB.debug then
        hooks.status(string.format("Drawcraft draw: %s | height %+.2f yd", impl.Describe(s.solver, pose), cal.groundOffset))
    end
    return Settle(s, cal, display, px, py)
end

-- Dungeons (0.32.0): Pilot.lua knows where the player and the camera are.
local function PilotFrame(s)
    local Pilot, cal = addon.Pilot, Calibration()
    local ready = Pilot.Step(lastElapsed)
    local px, py = Pilot.Position()
    if not ready then return NoCamera(s) end
    ReadFov(s, false)
    -- In the air the floor under the take-off counts (as in Ground.Frame).
    JumpHeight()
    if not jump.start or not s.feet then s.feet = Pilot.Dungeon():Near(px, py) or s.feet end
    s.pose = Pilot.Camera(s.pose or {}, cal, s.fovScale, s.feet and s.feet + jump.height, lastElapsed)
    return Settle(s, cal, s.pose, px, py)
end

-- Solver 2 in a dungeon (0.39.0): the pose from far map pins.
local function S2DungeonFrame(s)
    local cal = Calibration()
    ReadFov(s, false)
    JumpHeight()
    local pose = addon.Solver2.Glue.DungeonFrame(s, lastElapsed, cal, s.fovScale, jump.height)
    if not pose then return NoCamera(s) end
    return Settle(s, cal, pose, pose.x, pose.y)
end

-- One frame. Returns state, px, py when there is a camera to draw with
-- (state.frame, state.z); false and the status text (nil: leave it) when
-- there is none; nil when not running.
function Tracker.Update()
    if state and state.pilot then return PilotFrame(state) end
    if state and state.s2dungeon then return S2DungeonFrame(state) end
    if not session then return nil end
    local screen, reason = Tracker.ScreenPoint()
    local navigationState = reason or "readable anchor"
    if navigationState ~= lastNavigationState then
        Log("Navigation: " .. navigationState)
        lastNavigationState = navigationState
    end
    if state then return SolveFrame(state, screen, reason) end
end

-- The known dungeon the player is in (Dungeons.lua), or nil.
function Tracker.Instance() return addon.Pilot and addon.Pilot.Instance() end

-- Starts tracking (call Stop first). Returns the state and, in a dungeon, the
-- dungeon (state.pilot or state.s2dungeon). Raises an error where it can't
-- run; the state may then be half made, as before (Tracker.State()).
-- ghost: hide the native waypoint marker.
function Tracker.Start(ghost)
    local instance = Tracker.Instance()
    jump.floor = instance ~= nil
    local S2 = addon.Solver2
    if instance and S2 and S2.Glue and S2.Glue.Which() == 2 and S2.Instance then
        -- Solver 2 inside (0.39.0): hands off, map pins.
        local D = addon.Dungeons.Get(instance)
        state = {s2dungeon = true, transform = {continent = instance}, lastLog = clock, startFrame = frameNumber + 1,
            solver = Solver.New(Calibration())}
        S2.Glue.DungeonStart(state, D)
        Fire("started")
        return state, D
    end
    if instance then
        addon.Pilot.Start(Say)
        state = {pilot = true, transform = {continent = instance}, lastLog = clock, startFrame = frameNumber + 1,
            solver = Solver.New(Calibration())}
        Fire("started")
        return state, addon.Pilot.Dungeon()
    end
    -- (0.49.0) Dungeons and raids need Drawcraft Dungeons (not in the release):
    -- say so plainly instead of "no world map".
    if not addon.Pilot and IsInInstance then
        local inside, kind = IsInInstance()
        if inside and (kind == "party" or kind == "raid" or kind == "scenario") then
            error("Drawcraft pauses inside dungeons and raids, and comes back when you leave.", 0)
        end
    end
    local mapID = C_Map.GetBestMapForUnit("player")
    if not mapID then error("No player map is available.") end
    local transform = Camera.MapTransform(mapID)
    if not transform then error("this area has no world map (instances and some indoor maps).") end
    if not C_Map.CanSetUserWaypointOnMap(mapID) then error("this map doesn't allow waypoints.") end
    local facing = GetPlayerFacing and GetPlayerFacing()
    if not Number(facing) then error("GetPlayerFacing is unavailable here.") end
    if not Number(GetCameraZoom and GetCameraZoom()) then error("GetCameraZoom is unavailable here.") end
    local cal = Calibration()
    Solver.settings.predictFrames = DrawcraftDB.predictFrames or 1
    Solver.settings.predictDragYaw = DrawcraftDB.dragYaw or 0
    BeginSession()
    state = {map = mapID, transform = transform, solver = Solver.New(cal), lastLog = clock,
        startFrame = frameNumber + 1}
    -- Solver 2 (0.38.0) when chosen (/dcraft solver 2).
    if addon.Solver2 and addon.Solver2.Glue then addon.Solver2.Glue.Attach(state, cal) end
    local px, py = PlayerWorld(state)
    MoveAnchor(state, px + 12*math.cos(facing), py + 12*math.sin(facing))
    if ghost and SuperTrackedFrame and SuperTrackedFrame.SetAlpha then
        state.ghosted = pcall(SuperTrackedFrame.SetAlpha, SuperTrackedFrame, 0)
    end
    Fire("started")
    return state
end

-- Stops tracking and gives the player's waypoint back.
function Tracker.Stop()
    local s = state
    if s and s.pilot then addon.Pilot.Stop()
    elseif s and s.s2dungeon then addon.Solver2.Glue.DungeonStop(s)
    elseif s then
        local c = s.solver.counts
        Log(string.format("Draw stopped: free=%d locked=%d lost=%d anchorMoves=%d", c.free, c.locked, c.lost, c.relocations))
        if s.ghosted and SuperTrackedFrame and SuperTrackedFrame.SetAlpha then
            pcall(SuperTrackedFrame.SetAlpha, SuperTrackedFrame, 1)
        end
    end
    state = nil
    local had = session ~= nil
    EndSession()
    Lost()
    if s or had then Fire("stopped") end
end
