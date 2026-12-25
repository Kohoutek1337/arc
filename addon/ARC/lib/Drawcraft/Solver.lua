local _, addon = ...
local Camera = addon.Camera
local Solver = {}
addon.Solver = Solver

-- Per-frame camera tracking from one navigation waypoint (the anchor).
--
-- Timing, measured on Forever 1.60.1 (0.4/0.5 recordings): the marker read on
-- frame k was drawn with the player position from frame k-1 and the camera yaw
-- equal to GetPlayerFacing() from frame k-2 whenever the camera is locked
-- behind the character. GetCameraZoom() is the zoom target: the rendered
-- distance trails it (Camera.StepZoom) and obstacles can pull it in further.
--
-- Two solve paths:
--   "free"    yaw + pitch, distance = eased zoom.  Always available.
--   "locked"  pitch + distance, yaw = facing(k-2) + offset. Used when it shows
--             the camera pulled in by an obstacle (tree, wall, ground), or when
--             the free solve fails.
-- The yaw offset is the camera's angle relative to facing. It is 0 while
-- mouselooking, changes only while the left button drags the camera, and is
-- otherwise constant (keyboard turning carries the camera with the character).

local pi, abs, sqrt, cos, sin, deg = math.pi, math.abs, math.sqrt, math.cos, math.sin, math.deg

local function Wrap(angle) return (angle + pi) % (2*pi) - pi end
Solver.Wrap = Wrap

Solver.settings = {
    -- Switching to the locked solve needs a pull-in of pullMargin yards seen on
    -- pullFrames consecutive frames, plus either a free-solve yaw disagreement
    -- or a large pull-in. Facing timing is noisy during fast mouselook flicks
    -- (real data p90 1.2 deg), so weaker evidence caused false switches.
    pullMargin = 1.5,
    pullFrames = 3,
    yawEvidence = math.rad(1.0),
    bigPull = 3.0,
    releaseMargin = 0.3,
    freeYawTolerance = math.rad(3),            -- stay locked while pulled in by more than this
    -- Largest believable change per frame. Real 0.5 data: solved yaw p99.9 8.1 deg
    -- (facing flicks up to 19 deg), solved pitch p99.9 11.8 deg.
    maxYawStep = math.rad(20),
    maxPitchStep = math.rad(12),
    lostReset = 15,                 -- frames without a solve before reacquiring from scratch
    facingAdoption = true,          -- after an anchor move, pick the waypoint whose reading matches facing
    adoptYawMatch = math.rad(2),
    adoptYawMargin = math.rad(1),
    rateTolerance = 0.3,            -- extra yaw tolerance per rad of facing change last frame
    minCollisionDistance = 0.9,     -- collisions bottom out at ~1 yd; 0.69 yd was a bad solve
    lockedFacingOnly = true,        -- the locked path uses facing(k-1)'s yaw only
    confirmJumps = true,            -- never reject a yaw step that facing confirms
    window = {0.15, 0.85, 0.15, 0.85}, -- relocate when the anchor leaves this screen box
    nearYards = 3,                  -- a camera pulled in to 4 yd only sees ~2-10 yd ahead
    minFreeConditioning = 0.3,
    minLockedConditioning = 0.15,
    minLockedContinuing = 0.07,
    relocateInterval = 0.05,        -- 0.15 was too slow for 400+ deg/s flicks
    recoverInterval = 0.05,
    leadTime = 0.12,                -- seconds of turning to anticipate when placing anchors
    maxLead = math.rad(35),
    dragCoast = 3,
    dragRange = 9, dragShare = 0.3, -- (0.63.7) left-drag anchors: yards from the character (share of the zoom, capped)                  -- (0.63.7) lost frames shown carried on while left-dragging
    recoverRanges = {12, 30, 60, 6},
}

function Solver.New(calibration)
    return {cal = calibration, zoom = Camera.NewZoom(calibration), facing = {}, frame = 0, time = 0,
        offset = nil, lostFrames = 0, recoverIndex = 0, lastRelocate = -1,
        counts = {free = 0, locked = 0, lost = 0, relocations = 0}}
end

function Solver.SetAnchor(state, wx, wy)
    local anchor = {wx, wy, 0}
    if state.anchor then
        state.pending, state.pendingFrame = anchor, state.frame
    else
        state.anchor = anchor
    end
    state.lastRelocate = state.time
    state.counts.relocations = state.counts.relocations + 1
end

local function NewPose(state, input, yaw, pitch, distance)
    return {x = state.pivotX, y = state.pivotY, height = state.pivot or state.cal.pivotHeight, distance = distance,
        yaw = yaw, pitch = pitch, focal = state.cal.focalRatio*(state.fovScale or 1)*input.height, width = input.width,
        height2d = input.height}
end

-- (0.65.2) Scratch poses for guesses that are tried and mostly thrown away (up to 15 a frame in the
-- locked solve): the same fields as NewPose in a reused table; Keep copies the one returned.
local scratch = {}
local function ScratchPose(slot, state, input, yaw, pitch, distance)
    local pose = scratch[slot]
    if not pose then pose = {}; scratch[slot] = pose end
    pose.x, pose.y, pose.height, pose.distance = state.pivotX, state.pivotY, state.pivot or state.cal.pivotHeight, distance
    pose.yaw, pose.pitch, pose.focal = yaw, pitch, state.cal.focalRatio*(state.fovScale or 1)*input.height
    pose.width, pose.height2d, pose.path, pose.conditioning = input.width, input.height, nil, nil
    return pose
end
local function Keep(pose)
    if not pose then return nil end
    local out = {}
    for k, v in pairs(pose) do out[k] = v end
    return out
end

-- Expected camera yaw as an interval. The marker read on frame k shows the
-- yaw of facing(k-1): over 5 recordings (0.5-0.8.1), yaw - facing(k-1) has an
-- sd of 0.13-0.34 deg in mouselook, against 1.6-3.4 deg for facing(k-2).
-- (Until 0.8.4 this was believed to be facing(k-2): the evidence was medians,
-- which frames without turning dominate.) Returns a (the expected end,
-- facing(k-1)) and b (facing(k-2), kept as tolerance), or nil.
local function ExpectedRange(state, input)
    if input.leftDown and not input.mouselook then return nil end
    local a, b = state.facingRecent, state.facingLagged
    if not a then return nil end
    local offset = input.mouselook and 0 or state.offset
    if not offset then return nil end
    return Wrap(a + offset), Wrap((b or a) + offset)
end

-- Facing change over the last frame (rad). At 1000+ deg/s a small timing slip
-- is several degrees, so yaw tolerances grow with it.
local function TurnStep(state)
    local h = state.facing
    if not (h[#h] and h[#h - 1]) then return 0 end
    return abs(Wrap(h[#h] - h[#h - 1]))
end

-- Clamp yaw into the interval [a, b] (shortest arc). Also returns how far outside it was.
local function ClampYaw(yaw, a, b)
    local span = Wrap(b - a)
    if abs(span) < 1e-9 then return a, abs(Wrap(yaw - a)) end
    local t = Wrap(yaw - a)/span
    if t >= 0 and t <= 1 then return yaw, 0 end
    local da, db = abs(Wrap(yaw - a)), abs(Wrap(yaw - b))
    if da < db then return a, da end
    return b, db
end

local function ExpectedYaw(state, input)
    local a = ExpectedRange(state, input)
    return a
end

-- Left-drag (0.63.6): the camera turns while the facing stays put, so facing
-- says nothing about the yaw. Where the camera most likely is `ahead` seconds
-- from now: the last solved pose carried on by the solved turn and tilt rates
-- (the lost time counted, capped). Returns yaw, pitch or nil.
local function Dragging(input) return input.leftDown and not input.mouselook end
local DRAG_CARRY = 0.3   -- seconds of turning carried at most
local function DragPredict(state, ahead)
    local last = state.lastGood
    if not last then return nil end
    local t = math.min(DRAG_CARRY, state.time - last.time + (ahead or 0))
    local pitch = last.pitch + (state.pitchRate or 0)*t
    pitch = pitch < -0.3 and -0.3 or (pitch > 1.55 and 1.55 or pitch)
    return Wrap(last.yaw + (state.yawRate or 0)*t), pitch
end

-- Solve for one anchor. Returns a pose with .path and .conditioning, or nil.
-- Scratch for the guesses (0.28.2: no tables per frame; same order as before).
local GY, GP = {}, {}
local PITCHES = {0.5, 0.2, 0.9, 0}
local BIAS = {0, 0.15, 0.3}
local YAWS, SEEDS = {}, {}

local function SolveAnchor(state, input, anchor, sx, sy)
    local s = Solver.settings
    local previous = state.pose
    local rangeA, rangeB = ExpectedRange(state, input)
    local free
    -- Warm start from the previous camera. When it is stale (frames were lost)
    -- or the warm solve fails, fall back to the yaw known from facing, which
    -- cannot land on the mirror branch the way an arbitrary cold guess can.
    local n = 0
    local fresh = previous and state.lostFrames == 0
    if fresh then n = 1; GY[1], GP[1] = previous.yaw, previous.pitch end
    if rangeA then
        for y = 1, 2 do
            local yaw = y == 1 and rangeB or rangeA
            if previous then
                n = n + 1; GY[n], GP[n] = yaw, previous.pitch
                for k = 1, 3 do n = n + 1; GY[n], GP[n] = yaw, PITCHES[k] end
            else
                for k = 1, 4 do n = n + 1; GY[n], GP[n] = yaw, PITCHES[k] end
            end
        end
    end
    -- (0.63.6) Left-drag after lost frames: first where the turn has carried the camera.
    local carried = 0
    if not fresh and Dragging(input) then
        local yaw, pitch = DragPredict(state, 0)
        if yaw then n = n + 1; GY[n], GP[n] = yaw, pitch; carried = 1 end
    end
    if previous and not fresh then n = n + 1; GY[n], GP[n] = previous.yaw, previous.pitch end
    -- (The carried guess comes before the cold ones, never instead of them.)
    if n == carried then
        local base = state.facingRecent or input.facing or 0
        for k = 1, 4 do n = n + 1; GY[n], GP[n] = base, PITCHES[k] end
    end
    for g = 1, n do
        -- (0.75.0) A guess equal to an earlier one fails as it did (every earlier one
        -- failed, or the loop ended): skipped. Standing still both yaw ends are equal.
        local repeat_ = false
        for e = 1, g - 1 do if GY[e] == GY[g] and GP[e] == GP[g] then repeat_ = true; break end end
        local pose = not repeat_ and NewPose(state, input, GY[g], GP[g], state.distance)
        local yaw, pitch, conditioning
        if pose then yaw, pitch, conditioning = Camera.Solve2(pose, anchor, sx, sy, "yaw", "pitch") end
        if yaw then
            pose.path, pose.conditioning = "free", conditioning
            free = pose
            break
        end
    end
    -- With yaw known, also solve pitch + distance. An obstacle shows up as a
    -- distance clearly shorter than the zoom (mostly as a pitch error in the
    -- free solve, so the free yaw alone cannot detect it). Without a pull-in the
    -- free solve is kept: it does not inherit facing-timing noise.
    if rangeA then
        local continuing = previous and previous.path == "locked"
        local clamped, outside = ClampYaw(free and free.yaw or rangeA, rangeA, rangeB)
        -- The yaw interval is a whole frame of rotation wide in fast turns, and
        -- inside a collision the free yaw cannot pick the right end. While
        -- locked, solve at both ends and keep the most continuous result.
        local yaws, ny = YAWS, 1
        if continuing then YAWS[1], YAWS[2], YAWS[3], ny = rangeA, clamped, rangeB, 3 else YAWS[1] = clamped end
        -- The camera shows facing(k-1) (rangeA): trying k-2 let continuity pick
        -- a yaw a whole frame of rotation off in fast turns (0.8.6 recording).
        if s.lockedFacingOnly then YAWS[1], ny = rangeA, 1 end
        -- The camera shows facing(k-1) (rangeA), so that end is preferred
        -- unless the others are clearly more continuous.
        local bias = BIAS
        local minimum = continuing and s.minLockedContinuing or s.minLockedConditioning
        local best, bestCost
        local slot = 0
        SEEDS[1], SEEDS[2], SEEDS[3], SEEDS[4], SEEDS[5] = previous and previous.distance or state.distance,
            state.distance*0.5, 5, 2, 1
        for index = 1, ny do
            local yaw = yaws[index]
            local pitch = previous and previous.pitch or (free and free.pitch) or 0.4
            -- (0.75.0) A yaw equal to an earlier end gives the same solve with a larger bias
            -- (never strictly cheaper, so never chosen): skipped.
            local again = false
            for e = 1, index - 1 do if yaws[e] == yaw then again = true; break end end
            -- Seeds down to 1 yd: obstacles can push the camera right up to the
            -- character (1.1 yd seen in the 0.6 recording).
            for d = 1, again and 0 or 5 do
                local distance = math.min(SEEDS[d], state.distance)
                -- (0.75.0) A seed equal to an earlier one for this yaw failed as it did: skipped.
                local seen = false
                for e = 1, d - 1 do if math.min(SEEDS[e], state.distance) == distance then seen = true; break end end
                slot = slot + 1
                local pose = ScratchPose(slot, state, input, yaw, pitch, distance)
                local solvedDistance, conditioning
                if not seen then solvedDistance, conditioning = select(2, Camera.Solve2(pose, anchor, sx, sy, "pitch", "distance")) end
                if solvedDistance and solvedDistance <= state.distance + 1 and conditioning >= minimum
                    and solvedDistance >= s.minCollisionDistance then
                    pose.path, pose.conditioning = "locked", conditioning
                    local cost = 0
                    if continuing then
                        -- The engine eases the camera back out (~110 ms), so it
                        -- cannot move outward much faster than that per frame.
                        local frames = state.lostFrames + 1
                        local outward = solvedDistance - previous.distance
                        local allowed = (0.5 + 0.15*math.max(0, state.distance - previous.distance))*frames
                        if outward > allowed then cost = nil
                        else cost = abs(solvedDistance - previous.distance)/math.max(1, previous.distance)
                            + abs(pose.pitch - previous.pitch)/0.05 + bias[index] end
                    end
                    if cost and (not best or cost < bestCost) then best, bestCost = pose, cost end
                    break
                end
            end
        end
        best = Keep(best)
        if continuing then
            if best and state.distance - best.distance > s.releaseMargin then return best end
            -- Released: the camera is back at the zoom distance.
            if best then return free end
            -- Still colliding but no trustworthy solve: hide this frame rather
            -- than draw the free solve, which assumes the full zoom distance.
            return nil
        end
        if best then
            local pulled = state.distance - best.distance
            state.pullCount = pulled > s.pullMargin and (state.pullCount or 0) + 1 or 0
            local evidence = not free or pulled > s.bigPull or outside > s.yawEvidence
            if not free or (state.pullCount >= s.pullFrames and evidence) then return best end
            -- (Re)acquiring with no camera history: nothing argues for the free
            -- solve, so believe a clear pull-in immediately.
            if not previous and pulled > s.pullMargin then return best end
        end
        -- Yaw is known: a free solve far outside the expected interval cannot be
        -- right (usually a collision the locked solve cannot resolve yet).
        -- Hiding a frame is better than drawing in the wrong place.
        if free and outside > s.freeYawTolerance + s.rateTolerance*TurnStep(state) then return nil end
    end
    return free
end

-- Yaw error against facing when the reading is taken as this anchor: a free
-- solve at the last known distance. nil when yaw is unknown or no solve.
local function FacingYawError(state, input, anchor, sx, sy, expected)
    local previous = state.pose
    local pose = ScratchPose(1, state, input, expected, previous and previous.pitch or 0.5,
        previous and previous.distance or state.distance)
    local yaw = Camera.Solve2(pose, anchor, sx, sy, "yaw", "pitch")
    if not yaw then return nil end
    return abs(Wrap(yaw - expected))
end

-- The camera's pivot while mounted (0.36.1) ---------------------------------------
--
-- The camera turns about a point over the ground: 0.993 yd on foot (fitted),
-- higher on a mount, by an amount only the mount knows. A wrong height tilts
-- the solved camera by about (height error)/(distance to the marker), so the
-- drawings slid off as you rode up to the marker and jumped back when it
-- moved on. That jump measures the height: the camera doesn't move when the
-- marker does, so the height is right when the readings just before and just
-- after a move give the same tilt.
local Height = {min = 0.3, max = 7, keep = 9, enough = 3, hops = 6, hopEvery = 0.25}
Solver.Height = Height

-- Yaw and tilt (rad) from a raw marker reading, for a given pivot height.
local function Aim(state, input, reading, height, yaw, pitch)
    local pose = ScratchPose(1, state, input, yaw, pitch, reading.distance)
    pose.x, pose.y, pose.height = reading.x, reading.y, height
    return Camera.Solve2(pose, reading.anchor, reading.sx, reading.sy, "yaw", "pitch")
end

-- Height from the last reading at the old marker and the first at the new
-- one (one frame apart), or nil. before: the reading ahead of the old one, for
-- the tilt change per frame.
function Height.Between(state, input, before, old, new, yaw, pitch)
    local steady = 0
    local y0, p0 = Aim(state, input, old, state.pivot, yaw, pitch)
    if not y0 then return nil end
    if before then
        local _, q = Aim(state, input, before, state.pivot, y0, p0)
        if not q then return nil end
        steady = p0 - q
        if abs(steady) > math.rad(0.4) then return nil end   -- tilting: the move can't be told apart
    end
    local function Off(h)
        local ya, pa = Aim(state, input, old, h, y0, p0)
        if not ya then return nil end
        local yb, pb = Aim(state, input, new, h, ya, pa)
        if not yb then return nil end
        return pb - pa - steady, Wrap(yb - ya)
    end
    local h0 = state.pivot
    local h1 = h0 + 0.5
    local e0, e1 = Off(h0), Off(h1)
    if not e0 or not e1 then return nil end
    local slope = (e1 - e0)/(h1 - h0)
    if abs(slope) < 0.003 then return nil end        -- markers too alike to tell
    for _ = 1, 6 do
        if abs(e1 - e0) < 1e-12 then break end
        local h2 = h1 - e1*(h1 - h0)/(e1 - e0)
        if h2 < -1 or h2 > 12 then return nil end
        h0, e0, h1 = h1, e1, h2
        e1 = Off(h1)
        if not e1 then return nil end
        if abs(h1 - h0) < 1e-4 then break end
    end
    -- The turn across the move has to be the one facing shows: else the
    -- camera was against something, or the marker wasn't where we think.
    local _, turned = Off(h1)
    if not turned or new.facing and old.facing and abs(Wrap(turned - Wrap(new.facing - old.facing))) > math.rad(0.5) then return nil end
    if h1 < Height.min or h1 > Height.max then return nil end
    return h1
end

local sorted = {}
local function Median(list)
    for i = #sorted, 1, -1 do sorted[i] = nil end
    for i = 1, #list do sorted[i] = list[i] end
    table.sort(sorted)
    local m = sorted[math.ceil(#sorted/2)]
    for i = 1, #list do sorted[i] = abs(list[i] - m) end
    table.sort(sorted)
    return m, sorted[math.ceil(#sorted/2)]
end

-- Mounted or not, each frame. mountPivot: the height found on an earlier ride.
local function Mounted(state, input)
    local mounted = input.mounted or false
    if mounted == (state.mounted or false) then return end
    state.mounted, state.heights, state.hops, state.readings = mounted, {}, 0, {}
    state.pivot = mounted and (input.mountPivot or state.cal.pivotHeight) or nil
    state.mountedAt, state.pivotKnown = state.time, mounted and input.mountPivot ~= nil
    state.pivotSpread = nil
end

local function NewHeight(state, input, sx, sy, pose)
    local r = state.readings
    local old = r[#r]
    if not old or old.frame ~= state.frame - 1 or state.time - state.mountedAt < 0.7 then return end
    local before = r[#r - 1]
    if before and before.frame ~= old.frame - 1 then before = nil end
    local h = Height.Between(state, input, before, old, {x = state.pivotX, y = state.pivotY, anchor = state.pending,
        sx = sx, sy = sy, distance = state.distance, facing = state.facingRecent}, pose.yaw, pose.pitch)
    if not h then return end
    local list = state.heights
    list[#list + 1] = h
    if #list > Height.keep then table.remove(list, 1) end
    if #list >= Height.enough then
        local m, spread = Median(list)
        if spread < 0.35 then
            state.pivot, state.pivotKnown, state.pivotSpread = m, true, spread
            return true
        end
    end
end

-- The last two readings of the marker that's up now.
local function Remember(state, sx, sy)
    local r = state.readings
    local entry = #r >= 2 and table.remove(r, 1) or {}
    entry.x, entry.y, entry.anchor, entry.sx, entry.sy = state.pivotX, state.pivotY, state.anchor, sx, sy
    entry.distance, entry.facing, entry.frame = state.distance, state.facingRecent, state.frame
    r[#r + 1] = entry
end

-- Just mounted: move the marker between near and far a few times, so the
-- height is known within a second or two instead of after the first few rides
-- up to a marker.
local function Hop(state, pose)
    local s = Solver.settings
    local w, h = pose.width, pose.height2d
    local frame = Camera.Frame(pose)
    local far = state.hops % 2 == 0
    local bx, by, best
    for _, fx in ipairs({0.4, 0.6}) do
        for _, fy in ipairs({0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8}) do
            local gx, gy = Camera.Unproject(frame, fx*w, fy*h, 0)
            local range = gx and sqrt((gx - pose.x)^2 + (gy - pose.y)^2)
            if range and range > s.nearYards + 1 and range < 70 and (not best or far == (range > best)) then
                bx, by, best = gx, gy, range
            end
        end
    end
    return bx and {bx, by}
end

-- "new", "old" or nil (undecided): which waypoint the marker reading shows.
local function WhichAnchor(state, input, sx, sy)
    local s = Solver.settings
    if not s.facingAdoption then return nil end
    local expected = ExpectedRange(state, input)
    if not expected then return nil end
    local eNew = FacingYawError(state, input, state.pending, sx, sy, expected)
    local eOld = FacingYawError(state, input, state.anchor, sx, sy, expected)
    local good = s.adoptYawMatch + s.rateTolerance*TurnStep(state)
    if eNew and eNew < good and (not eOld or eNew + s.adoptYawMargin < eOld) then return "new" end
    if eOld and eOld < good and (not eNew or eOld + s.adoptYawMargin < eNew) then return "old" end
    return nil
end

local function Jump(a, b)
    if not a or not b then return 0 end
    return abs(Wrap(a.yaw - b.yaw)) + abs(a.pitch - b.pitch)
end

-- frames: frames since the last accepted pose (the real camera keeps moving
-- while tracking is lost, so the allowance grows; 0.6 kept comparing against a
-- stale pose and rejected 16 frames in a row).
local function Implausible(a, b, frames)
    local s = Solver.settings
    return abs(Wrap(a.yaw - b.yaw)) > s.maxYawStep*frames or abs(a.pitch - b.pitch) > s.maxPitchStep*frames
end

-- Choose where to put the anchor: unproject a grid of screen points onto the
-- ground, so candidates are visible by construction at any zoom or pitch (a
-- camera pulled in to 5 yd and pitched down only sees ~10 yd ahead; fixed
-- 12-26 yd candidates landed off-screen). lead (rad) shifts the grid toward
-- where the camera is turning; candidates must still be visible now. Scored
-- by how well both solve paths are conditioned.
function Solver.BestAnchor(state, pose, lead, pitchLead)
    local s = Solver.settings
    lead, pitchLead = lead or 0, pitchLead or 0   -- pitchLead (0.63.6): left-drag tilts
    local ahead = {}
    for key, value in pairs(pose) do ahead[key] = value end
    ahead.yaw = pose.yaw + lead
    ahead.pitch = pose.pitch + pitchLead
    local now, future = Camera.Frame(pose), Camera.Frame(ahead)
    local w, h = pose.width, pose.height2d
    local box = (abs(lead) > 0.05 or abs(pitchLead) > 0.05) and {0.06, 0.94, 0.1, 0.9} or s.window
    local best
    for _, fx in ipairs({0.35, 0.65, 0.25, 0.75, 0.5}) do
        for _, fy in ipairs({0.45, 0.6, 0.75, 0.82, 0.3}) do
            local gx, gy = Camera.Unproject(future, fx*w, fy*h, 0)
            local range = gx and sqrt((gx - pose.x)^2 + (gy - pose.y)^2)
            if range and range >= s.nearYards + 0.5 and range <= 80 then
                local px, py = Camera.Project(now, gx, gy, 0)
                if px and px > box[1]*w and px < box[2]*w and py > box[3]*h and py < box[4]*h then
                    local target = {gx, gy, 0}
                    local free = Camera.Conditioning(pose, target, "yaw", "pitch")
                    local locked = Camera.Conditioning(pose, target, "pitch", "distance")
                    local score = math.min(free, locked*2)
                    if not best or score > best.score then best = {gx, gy, score = score} end
                end
            end
        end
    end
    return best
end

-- (0.63.7) Left-drag anchors: a point a few yards from the character circles
-- the character's spot on screen as the camera orbits it, instead of sweeping
-- across the screen, so fast drags need far fewer anchor moves (the 0.63.6
-- recording: 12 a second, and the frames around a move are where the
-- drawings jumped or blinked). Candidates round the character, visible now
-- and after the turn ahead; the best conditioned for the free solve.
local DRAG_SIDES = {0.6, -0.6, 1.0, -1.0, 0.3, -0.3, 1.4, -1.4}
function Solver.DragAnchor(state, pose, lead, pitchLead)
    local s = Solver.settings
    local ahead = state.dragScratch or {}
    state.dragScratch = ahead
    for key, value in pairs(pose) do ahead[key] = value end
    ahead.yaw, ahead.pitch = pose.yaw + (lead or 0), pose.pitch + (pitchLead or 0)
    local w, h = pose.width, pose.height2d
    local range = math.max(s.nearYards + 1.5, math.min(s.dragRange, s.dragShare*pose.distance))
    local best
    for _, side in ipairs(DRAG_SIDES) do
        local a = pose.yaw + side
        local gx, gy = pose.x + range*cos(a), pose.y + range*sin(a)
        local px, py = Camera.ProjectPose(pose, gx, gy, 0)
        local fx, fy = Camera.ProjectPose(ahead, gx, gy, 0)
        if px and fx and px > 0.1*w and px < 0.9*w and py > 0.1*h and py < 0.9*h
            and fx > 0.1*w and fx < 0.9*w and fy > 0.1*h and fy < 0.9*h then
            local score = Camera.Conditioning(pose, {gx, gy, 0}, "yaw", "pitch")
            if not best or score > best.score then best = {gx, gy, score = score} end
        end
    end
    if best and best.score >= s.minFreeConditioning then return best end
    return nil
end

local function Score(state, pose)
    local target = state.anchor
    return math.min(Camera.Conditioning(pose, target, "yaw", "pitch"),
        Camera.Conditioning(pose, target, "pitch", "distance")*2)
end

-- input: screen ({x,y} or nil), px, py (current player world position), facing,
-- mouselook, leftDown, apiZoom, dt, width, height, fovScale (Camera.FovScale
-- of the cameraFov setting; nil = 1).
-- Returns pose or nil, plus an action table: {relocate = {wx, wy}} when the
-- caller should move the waypoint (then call Solver.SetAnchor).
function Solver.Step(state, input)
    local s = Solver.settings
    state.frame, state.time = state.frame + 1, state.time + (input.dt or 0)
    state.fovScale = input.fovScale or 1
    -- Player position and facing as the marker saw them.
    state.pivotX, state.pivotY = state.lastX or input.px, state.lastY or input.py
    state.lastX, state.lastY = input.px, input.py
    local history = state.facing
    history[#history + 1] = input.facing
    if #history > 3 then table.remove(history, 1) end
    state.facingLagged = history[#history - 2] or history[1]
    state.facingRecent = history[#history - 1] or history[1]
    state.distance = Camera.StepZoom(state.zoom, input.apiZoom, input.dt or 0)
    Mounted(state, input)
    -- Facing rate is the best turn-rate signal while mouselooking (it leads the camera).
    if input.mouselook and history[#history - 1] and (input.dt or 0) > 0 then
        state.facingRate = Wrap(history[#history] - history[#history - 1])/input.dt
    else
        state.facingRate = nil
    end
    local action = {}
    local pose
    -- A move whose new marker is off-screen never gets "seen", so without this
    -- the pending flag stayed set and recovery stopped for as long as the
    -- marker was off-screen (3.5 s with the camera low in the 0.7 test).
    if state.pending and not input.screen and state.frame - state.pendingFrame >= 2 then
        state.anchor, state.pending = state.pending, nil
    end
    -- (0.63.6) What a new solve is judged against: the last pose, or in a left
    -- drag after lost frames where the turn has carried it (the 0.63.5
    -- recording: against the stale pose the mirror solve, 90 deg off, looked
    -- more continuous than the right one and was drawn for 8 frames).
    local ref = state.pose
    if ref and state.lostFrames > 0 and Dragging(input) then
        local yaw, pitch = DragPredict(state, 0)
        if yaw then
            local carried = state.refScratch or {}
            state.refScratch = carried
            for key, value in pairs(ref) do carried[key] = value end
            carried.yaw, carried.pitch = yaw, pitch
            ref = carried
        end
    end
    if input.screen and state.anchor then
        local sx, sy = input.screen.x, input.screen.y
        if state.pending and state.frame > state.pendingFrame then
            -- For a frame the marker may still show the old anchor; keep the
            -- interpretation that continues the previous camera.
            local newPose = SolveAnchor(state, input, state.pending, sx, sy)
            local oldPose = SolveAnchor(state, input, state.anchor, sx, sy)
            local adopt = newPose and (not oldPose or not state.pose
                or Jump(newPose, ref) <= Jump(oldPose, ref)
                or state.frame - state.pendingFrame > 8)
            -- With yaw known from facing, the waypoint the marker shows is the
            -- one whose reading gives that yaw (0.8.5 recording: every blink
            -- came 0-4 frames after an anchor move, from guessing wrong).
            local which = WhichAnchor(state, input, sx, sy)
            if which == "new" and newPose then adopt = true
            elseif which == "old" and oldPose then adopt = false end
            if adopt then
                if state.mounted and not input.leftDown and NewHeight(state, input, sx, sy, newPose) then
                    action.pivot = state.pivot
                    newPose = SolveAnchor(state, input, state.pending, sx, sy) or newPose
                end
                pose, state.anchor, state.pending = newPose, state.pending, nil
            else
                pose = oldPose
            end
        elseif not state.pending then
            pose = SolveAnchor(state, input, state.anchor, sx, sy)
        end
        if state.mounted and (not state.pending or pose) then Remember(state, sx, sy) end
    end
    -- A big yaw step is real when facing confirms it: fast mouse flicks reach
    -- 25 deg per frame (0.8.5 recording), past maxYawStep, and correct solves
    -- were rejected for several frames (blinks).
    local expected = ExpectedRange(state, input)
    local confirmed = s.confirmJumps and pose and state.pose and expected
        and abs(Wrap(pose.yaw - expected)) < s.adoptYawMatch + s.rateTolerance*TurnStep(state)
        and abs(pose.pitch - state.pose.pitch) <= s.maxPitchStep*(state.lostFrames + 1)
    if pose and state.pose and not confirmed and Implausible(pose, ref, state.lostFrames + 1) then
        action.rejected = Jump(pose, ref)
        pose = nil
    end
    if not pose then
        state.counts.lost = state.counts.lost + 1
        state.lostFrames = state.lostFrames + 1
        if state.lostFrames > s.lostReset then state.pose = nil end
        -- Recover: place the anchor where the camera most likely looks now,
        -- cycling through camera hypotheses because the pose is unknown.
        if not state.pending and state.time - state.lastRelocate > s.recoverInterval and Dragging(input)
            and state.lastGood then
            -- (0.63.6) Left-drag: the facing is no guide, and the last pose is stale while the
            -- camera keeps turning (the 0.63.5 recording: anchors chased off-screen for up to
            -- 113 frames). Alternate between the best anchor for where the turn has carried
            -- the camera by the time the new one shows (two frames on) and a point a few
            -- yards from the character, which stays on screen at any yaw.
            local yaw, pitch = DragPredict(state, 2*(input.dt or 0.01))
            state.recoverIndex = state.recoverIndex % 2 + 1
            local best
            if state.recoverIndex == 1 then
                local guess = NewPose(state, input, yaw, pitch, state.lastGood.distance or state.distance)
                guess.x, guess.y = input.px, input.py
                best = Solver.BestAnchor(state, guess, 0)
            end
            if best then
                action.relocate = {best[1], best[2]}
            else
                local range = math.max(s.nearYards + 1.5, math.min(8, 0.25*state.distance))
                local side = (state.recoverCount or 0) % 2 == 0 and 0.5 or -0.5
                state.recoverCount = (state.recoverCount or 0) + 1
                action.relocate = {input.px + range*cos(yaw + side), input.py + range*sin(yaw + side)}
            end
        elseif not state.pending and state.time - state.lastRelocate > s.recoverInterval then
            -- While mouselooking the newest facing is where the camera is going.
            local yaw = (input.mouselook and input.facing) or ExpectedYaw(state, input)
                or (state.pose and state.pose.yaw) or state.facingRecent or input.facing
            if yaw then
                state.recoverIndex = state.recoverIndex % 4 + 1
                local hypothesis = state.recoverIndex
                local lead = math.max(-s.maxLead, math.min(s.maxLead, (state.facingRate or 0)*s.leadTime))
                local best
                if hypothesis <= 3 then
                    local pitch, distance
                    if hypothesis == 1 and state.pose then
                        pitch, distance = state.pose.pitch, state.pose.distance
                    elseif hypothesis == 2 then
                        -- Camera pushed against the ground, looking level or up.
                        pitch, distance = -0.1, math.min(2.5, state.distance)
                    else
                        pitch, distance = 0.35, state.distance
                    end
                    local guess = NewPose(state, input, yaw, pitch, distance)
                    guess.x, guess.y = input.px, input.py
                    best = Solver.BestAnchor(state, guess, lead) or Solver.BestAnchor(state, guess, 0)
                end
                if best then
                    action.relocate = {best[1], best[2]}
                else
                    -- Far ahead, just below the horizon: visible whether the
                    -- camera is level, slightly up, or high and looking down.
                    local side = (state.recoverCount or 0) % 2 == 0 and 0.17 or -0.17
                    state.recoverCount = (state.recoverCount or 0) + 1
                    action.relocate = {input.px + 45*cos(yaw + lead + side), input.py + 45*sin(yaw + lead + side)}
                end
            end
        end
        -- (0.63.7) Left-drag: for up to dragCoast lost frames, show the camera carried on by
        -- the solved turn instead of nothing (a blink became a short glide). The state stays
        -- lost: the next solve is still judged against the carried pose.
        if Dragging(input) and state.lostFrames <= s.dragCoast and state.pose and not action.rejected then
            local yaw, pitch = DragPredict(state, 0)
            if yaw then
                local coast = state.coastScratch or {}
                state.coastScratch = coast
                for key, value in pairs(state.pose) do coast[key] = value end
                coast.yaw, coast.pitch, coast.x, coast.y = yaw, pitch, state.pivotX, state.pivotY
                action.coasting = true
                return coast, action
            end
        end
        return nil, action
    end
    if state.pose and state.lastGoodTime and state.time > state.lastGoodTime then
        local rate = Wrap(pose.yaw - state.pose.yaw)/(state.time - state.lastGoodTime)
        state.yawRate = 0.5*(state.yawRate or rate) + 0.5*rate
        local tilt = (pose.pitch - state.pose.pitch)/(state.time - state.lastGoodTime)   -- (0.63.6)
        state.pitchRate = 0.5*(state.pitchRate or tilt) + 0.5*tilt
    end
    -- (0.63.6) Kept through lost frames (state.pose is dropped after lostReset).
    local last = state.lastGood or {}
    last.yaw, last.pitch, last.distance, last.time = pose.yaw, pose.pitch, pose.distance, state.time
    state.lastGood = last
    state.lastGoodTime = state.time
    state.prevPitch = state.lostFrames == 0 and state.pose and state.pose.pitch or nil
    state.prevYaw = state.lostFrames == 0 and state.pose and state.pose.yaw or nil   -- (0.63.5) predictDragYaw
    state.lostFrames, state.recoverIndex = 0, 0
    state.pose = pose
    state.counts[pose.path] = state.counts[pose.path] + 1
    -- Track the camera's yaw relative to facing.
    if input.mouselook then
        state.offset = 0
    elseif pose.path == "free" and state.facingRecent then
        local measured = Wrap(pose.yaw - state.facingRecent)
        if input.leftDown or not state.offset then
            state.offset = measured
        elseif abs(Wrap(measured - state.offset)) < math.rad(0.5) then
            state.offset = Wrap(state.offset + 0.1*Wrap(measured - state.offset))
        end
    end
    -- Keep the anchor on screen, away from the character and well conditioned.
    if not state.pending and state.time - state.lastRelocate > s.relocateInterval then
        local sx, sy = input.screen.x, input.screen.y
        local w, h = input.width, input.height
        local edge = sx < s.window[1]*w or sx > s.window[2]*w or sy < s.window[3]*h or sy > s.window[4]*h
        -- Anticipate fast turns: where will the anchor be leadTime from now?
        local rate = state.facingRate or state.yawRate or 0
        local lead = math.max(-s.maxLead, math.min(s.maxLead, rate*s.leadTime))
        -- (0.63.6) Left-drag tilts as fast as it turns (90 deg/s in the 0.63.5 recording).
        local pitchLead = 0
        if Dragging(input) and state.pitchRate then
            pitchLead = math.max(-s.maxLead, math.min(s.maxLead, state.pitchRate*s.leadTime))
            local p = pose.pitch + pitchLead
            if p > 1.5 then pitchLead = 1.5 - pose.pitch elseif p < -0.3 then pitchLead = -0.3 - pose.pitch end
        end
        if not edge and (abs(lead) > 0.02 or abs(pitchLead) > 0.02) then
            -- (0.28.2: a scratch pose and ProjectPose, bit-identical to
            -- projecting through Camera.Frame.)
            local ahead = state.aheadScratch or {}
            state.aheadScratch = ahead
            for key, value in pairs(pose) do ahead[key] = value end
            ahead.yaw = pose.yaw + lead
            ahead.pitch = pose.pitch + pitchLead
            local ax, ay = Camera.ProjectPose(ahead, state.anchor[1], state.anchor[2], 0)
            edge = not ax or ax < s.window[1]*w or ax > s.window[2]*w or ay < s.window[3]*h or ay > s.window[4]*h
        end
        local near = sqrt((state.anchor[1] - pose.x)^2 + (state.anchor[2] - pose.y)^2) < s.nearYards
        -- When yaw is known the locked solve must stay usable too, so judge the
        -- anchor by both: a point straight ahead cannot separate pitch from
        -- distance, and one beside the character cannot separate yaw from pitch.
        local weak
        if ExpectedYaw(state, input) then
            weak = Score(state, pose) < s.minFreeConditioning
        else
            weak = pose.conditioning < (pose.path == "free" and s.minFreeConditioning or s.minLockedConditioning)
        end
        if edge or near or weak then
            local best = Dragging(input) and (edge or near) and Solver.DragAnchor(state, pose, lead, pitchLead)
                or Solver.BestAnchor(state, pose, edge and lead or 0, edge and pitchLead or 0)
            -- Only move when it is actually an improvement, to avoid ping-pong.
            if best and (edge or near or best.score > Score(state, pose) + 0.1) then
                action.relocate = {best[1], best[2]}
            elseif not best and (edge or near) then
                -- Off-axis: straight ahead cannot separate pitch from distance.
                local range = math.max(6, math.min(12, pose.distance))
                action.relocate = {pose.x + range*cos(pose.yaw + 0.35), pose.y + range*sin(pose.yaw + 0.35)}
            end
        end
    end
    if state.mounted and not action.relocate and not state.pending and state.hops < Height.hops
        and state.time - state.mountedAt > 0.8 and state.time - state.lastRelocate > Height.hopEvery
        and not input.leftDown and state.prevPitch and abs(pose.pitch - state.prevPitch) < math.rad(0.2) then
        action.relocate = Hop(state, pose)
        state.hops = state.hops + 1
    end
    return pose, action
end

-- The marker read on frame k shows the camera of frame k-1, but drawings are
-- placed for frame k. Predict one frame ahead: the current player position,
-- the facing change since the marker's frame (its camera has facing(k-1)'s
-- yaw, this frame's has the current facing's), and the zoom easing one more
-- step. Pitch has no leading signal: 0.75 of the last solved change.
-- 0.8.4, five recordings (tools/jitter.lua REAL=1): display error RMS
-- 3.0/3.4/4.8/5.4/3.9 -> 2.0/2.4/2.5/3.5/2.9 UI units, p95 roughly halved;
-- remaining mouselook error: yaw 0.08 deg, pitch 0.36 deg.
-- predictFrames scales how far ahead (the in-game eye test, /dcraft tune).
Solver.settings.predict = true
Solver.settings.predictYaw = 1
Solver.settings.predictPitch = 0.75
-- (0.63.5) Left-drag turns leave the facing behind, so the yaw above gets no
-- lead and drawings show the camera a frame late. predictDragYaw > 0 carries
-- the last solved turn on by that fraction (as predictPitch does pitch);
-- 0 = the launch tracker's behaviour (/dcraft debug dragyaw in Dev).
Solver.settings.predictDragYaw = 0
Solver.settings.predictFrames = 1
function Solver.Predict(state, pose, input)
    if not (pose and Solver.settings.predict) then return pose end
    local display = {}
    for key, value in pairs(pose) do display[key] = value end
    local f = Solver.settings.predictFrames
    display.x = pose.x + f*(input.px - pose.x)
    display.y = pose.y + f*(input.py - pose.y)
    local recent, current = state.facingRecent, state.facing[#state.facing]
    if recent and current and not (input.leftDown and not input.mouselook) then
        -- The marker's camera has facing(k-1)'s yaw, so this frame's camera
        -- has the current facing's: add the change. (Replacing the yaw with the
        -- current facing outright is worse: it drops the solve's information.)
        display.yaw = Wrap(pose.yaw + f*Solver.settings.predictYaw*Wrap(current - recent))
    elseif input.leftDown and not input.mouselook and state.prevYaw and Solver.settings.predictDragYaw > 0 then
        display.yaw = Wrap(pose.yaw + f*Solver.settings.predictDragYaw*Wrap(pose.yaw - state.prevYaw))
    end
    if state.prevPitch and Solver.settings.predictPitch > 0 then
        display.pitch = pose.pitch + f*Solver.settings.predictPitch*(pose.pitch - state.prevPitch)
    end
    if pose.path == "free" then
        local zoom = state.zoom
        local nextDelayed = zoom.history[2] or zoom.history[1]
        if nextDelayed and zoom.value then
            display.distance = zoom.value + (nextDelayed - zoom.value)*(1 - math.exp(-(input.dt or 0)/zoom.tau))
        end
    end
    return display
end

function Solver.Describe(state, pose)
    if not pose then return "lost" end
    return string.format("%s yaw %.1f pitch %.1f dist %.1f/%.1f", pose.path, deg(pose.yaw) % 360,
        deg(pose.pitch), pose.distance, state.distance)
end
