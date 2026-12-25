local _, addon = ...
local Camera = {}
addon.Camera = Camera

-- Orbit camera model fitted to Forever 1.60.1 recordings (RMS 0.16 UI units):
--   world X north, Y west, Z up (yards); pivot = player + (0, 0, pivotHeight)
--   above the navigation-marker plane; camera = pivot - distance * forward;
--   forward = (cos p cos y, cos p sin y, -sin p), pitch p positive = looking down.
--   Screen = UIParent centre + focal * (camera-space x, y) / depth, focal = focalRatio * UIParent height.
-- distance is GetCameraZoom() eased with a 110 ms time constant after a 3-frame delay.
-- Lowest accepted camera height relative to the marker plane (see Solve2).
-- The ground behind the camera can be lower than the player's feet (stairs,
-- slopes): at -0.25 a camera pressed to the ground at -0.26 yd was refused
-- every frame (0.8.4 Stormwind recording). -1 shows 23 -> 12 and 572 -> 385
-- hidden frames on two recordings with no new error spikes.
Camera.minCameraHeight = -1
Camera.defaults = {focalRatio = 0.98156, pivotHeight = 0.993, zoomTau = 0.110, zoomDelay = 3}

local cos, sin, sqrt, abs = math.cos, math.sin, math.sqrt, math.abs

-- Field of view (0.19.1). focalRatio was fitted with the cameraFov setting at
-- its default, 90, where it gives a 54.0 deg vertical view: 0.6 x the setting
-- (classic WoW's own default, 0.3*pi rad). Recorded on a 16:9 screen, so the
-- setting isn't horizontal degrees (that would fit 0.889, not 0.98156).
-- FovScale(fov) rescales the fitted focal length for another setting and is
-- exactly 1 at 90; an unreadable or absurd value keeps the fit.
Camera.defaultFov = 90
function Camera.FovScale(fov)
    fov = tonumber(fov)
    if not fov or fov ~= fov or fov < 1 or fov > 179 then return 1 end
    return math.tan(math.rad(0.3*Camera.defaultFov))/math.tan(math.rad(0.3*fov))
end

-- Returns basis vectors and camera origin for a pose.
function Camera.Frame(pose)
    local cp, sp, cy, sy = cos(pose.pitch), sin(pose.pitch), cos(pose.yaw), sin(pose.yaw)
    local f = {cp*cy, cp*sy, -sp}
    local r = {sy, -cy, 0}
    local u = {sp*cy, sp*sy, cp}
    local o = {pose.x - pose.distance*f[1], pose.y - pose.distance*f[2], pose.height - pose.distance*f[3]}
    return {f = f, r = r, u = u, o = o, focal = pose.focal, cx = pose.width/2, cy = pose.height2d/2}
end

-- Camera-space coordinates (right, up, depth) of a world point.
function Camera.ToView(frame, x, y, z)
    local rx, ry, rz = x - frame.o[1], y - frame.o[2], z - frame.o[3]
    return rx*frame.r[1] + ry*frame.r[2] + rz*frame.r[3],
        rx*frame.u[1] + ry*frame.u[2] + rz*frame.u[3],
        rx*frame.f[1] + ry*frame.f[2] + rz*frame.f[3]
end

function Camera.ViewToScreen(frame, vx, vy, depth)
    return frame.cx + frame.focal*vx/depth, frame.cy + frame.focal*vy/depth
end

function Camera.Project(frame, x, y, z)
    local vx, vy, depth = Camera.ToView(frame, x, y, z)
    if depth < 0.05 then return nil end
    return Camera.ViewToScreen(frame, vx, vy, depth)
end

-- Generic two-parameter Newton solve: adjusts pose[keyA] and pose[keyB] so the
-- target projects onto (sx, sy). Returns a, b, conditioning or nil. The pose
-- table is left holding the solution (or the last iterate on failure).
-- Conditioning is the sine of the angle between the screen motions caused by
-- the two parameters (computed at the solution): near 0 the single point cannot
-- separate them, so callers should move the anchor before that.
local steps = {yaw = 1e-5, pitch = 1e-5, distance = 1e-4}
local limits = {yaw = 0.3, pitch = 0.3, distance = 8}

-- Camera.Project(Camera.Frame(pose), x, y, z) without building the frame
-- (0.11.0: the solver projects dozens of times a frame). Same arithmetic, in
-- the same order, so results are bit-identical.
function Camera.ProjectPose(pose, x, y, z)
    local cp, sp, cy, sy = cos(pose.pitch), sin(pose.pitch), cos(pose.yaw), sin(pose.yaw)
    local f1, f2, f3 = cp*cy, cp*sy, -sp
    local d = pose.distance
    local rx, ry, rz = x - (pose.x - d*f1), y - (pose.y - d*f2), z - (pose.height - d*f3)
    local depth = rx*f1 + ry*f2 + rz*f3
    if depth < 0.05 then return nil end
    local vx = rx*sy + ry*(-cy) + rz*0
    local vy = rx*(sp*cy) + ry*(sp*sy) + rz*cp
    return pose.width/2 + pose.focal*vx/depth, pose.height2d/2 + pose.focal*vy/depth
end
local ProjectPose = Camera.ProjectPose

-- (0.75.0) The screen error with the pose's fields as arguments and its trig
-- given: ProjectPose's arithmetic in the same order (bit-identical), without
-- the table reads and writes, and with the trig of an angle the step leaves
-- alone shared between the three projections of a Newton step. Failed solves
-- (20 steps each) were 83% of the Lua cost of lost tracking.
local function Err(x0, y0, h0, d, cp, sp, cy, sy, hw, focal, hh, tx, ty, tz, sx, sy0)
    local f1, f2, f3 = cp*cy, cp*sy, -sp
    local rx, ry, rz = tx - (x0 - d*f1), ty - (y0 - d*f2), tz - (h0 - d*f3)
    local depth = rx*f1 + ry*f2 + rz*f3
    if depth < 0.05 then return nil end
    local vx = rx*sy + ry*(-cy) + rz*0
    local vy = rx*(sp*cy) + ry*(sp*sy) + rz*cp
    return hw + focal*vx/depth - sx, hh + focal*vy/depth - sy0
end
local KEYCODE = {yaw = 1, pitch = 2, distance = 3}
local min, max = math.min, math.max

function Camera.Solve2(pose, target, sx, sy, keyA, keyB)
    local tx, ty, tz = target[1], target[2], target[3]
    local ok, conditioning = false, 0
    local ha, hb = steps[keyA], steps[keyB]
    local ca, cb = KEYCODE[keyA], KEYCODE[keyB]
    local la, lb = limits[keyA], limits[keyB]
    local x0, y0, h0, focal = pose.x, pose.y, pose.height, pose.focal
    local hw, hh = pose.width/2, pose.height2d/2
    local yaw, pitch, d = pose.yaw, pose.pitch, pose.distance
    for _ = 1, 20 do
        local cp, sp, cy, sny = cos(pitch), sin(pitch), cos(yaw), sin(yaw)
        local ex, ey = Err(x0, y0, h0, d, cp, sp, cy, sny, hw, focal, hh, tx, ty, tz, sx, sy)
        if not ex then break end
        local a = ca == 1 and yaw or ca == 2 and pitch or d
        local b = cb == 1 and yaw or cb == 2 and pitch or d
        -- keyA stepped by ha, then keyB by hb (the other angle's trig shared)
        local ax, ay, bx, by
        if ca == 1 then local v = a + ha; ax, ay = Err(x0, y0, h0, d, cp, sp, cos(v), sin(v), hw, focal, hh, tx, ty, tz, sx, sy)
        elseif ca == 2 then local v = a + ha; ax, ay = Err(x0, y0, h0, d, cos(v), sin(v), cy, sny, hw, focal, hh, tx, ty, tz, sx, sy)
        else ax, ay = Err(x0, y0, h0, a + ha, cp, sp, cy, sny, hw, focal, hh, tx, ty, tz, sx, sy) end
        if cb == 1 then local v = b + hb; bx, by = Err(x0, y0, h0, d, cp, sp, cos(v), sin(v), hw, focal, hh, tx, ty, tz, sx, sy)
        elseif cb == 2 then local v = b + hb; bx, by = Err(x0, y0, h0, d, cos(v), sin(v), cy, sny, hw, focal, hh, tx, ty, tz, sx, sy)
        else bx, by = Err(x0, y0, h0, b + hb, cp, sp, cy, sny, hw, focal, hh, tx, ty, tz, sx, sy) end
        if not ax or not bx then break end
        local j11, j21, j12, j22 = (ax-ex)/ha, (ay-ey)/ha, (bx-ex)/hb, (by-ey)/hb
        local det = j11*j22 - j12*j21
        local n1, n2 = sqrt(j11*j11 + j21*j21), sqrt(j12*j12 + j22*j22)
        conditioning = (n1 > 0 and n2 > 0) and abs(det)/(n1*n2) or 0
        if abs(ex) < 1e-4 and abs(ey) < 1e-4 then ok = true; break end
        if abs(det) < 1e-12 then break end
        local da = -( j22*ex - j12*ey)/det
        local db = -(-j21*ex + j11*ey)/det
        -- Damp large steps: a big 1-frame change means a bad branch.
        local scale = min(1, la/max(abs(da), 1e-12), lb/max(abs(db), 1e-12))
        local na, nb = a + da*scale, b + db*scale
        if ca == 1 then yaw = na elseif ca == 2 then pitch = na else d = na end
        if cb == 1 then yaw = nb elseif cb == 2 then pitch = nb else d = nb end
    end
    pose.yaw, pose.pitch, pose.distance = yaw, pitch, d   -- left holding the last iterate, as before
    -- WoW allows looking almost straight down (86 deg seen in the 0.6 recording).
    -- A solved distance under 0.3 yd is a bad branch; a known one may be 0
    -- (first person: GetCameraZoom() is 0 and the camera sits at the pivot; 0.18.1).
    if not ok or abs(pose.pitch) > 1.56 then return nil end
    if pose.distance < ((keyA == "distance" or keyB == "distance") and 0.3 or 0) then return nil end
    -- The engine keeps the camera above the terrain; a solution with the camera
    -- below the plane is the mirror branch, not the real camera.
    if pose.height + pose.distance*sin(pose.pitch) < Camera.minCameraHeight then return nil end
    return pose[keyA], pose[keyB], conditioning
end

-- Solve yaw and pitch with the distance known (normal case).
function Camera.Solve(pose, target, sx, sy)
    return Camera.Solve2(pose, target, sx, sy, "yaw", "pitch")
end

-- Conditioning of a two-parameter solve for a target at the current pose.
local function Moved(pose, target, key, x0, y0)
    local saved = pose[key]
    pose[key] = saved + steps[key]
    local x, y = ProjectPose(pose, target[1], target[2], target[3])
    pose[key] = saved
    if not x then return nil end
    return (x - x0)/steps[key], (y - y0)/steps[key]
end

function Camera.Conditioning(pose, target, keyA, keyB)
    local x0, y0 = ProjectPose(pose, target[1], target[2], target[3])
    if not x0 then return 0 end
    local j11, j21 = Moved(pose, target, keyA, x0, y0)
    local j12, j22 = Moved(pose, target, keyB, x0, y0)
    if not j11 or not j12 then return 0 end
    local n1, n2 = sqrt(j11*j11 + j21*j21), sqrt(j12*j12 + j22*j22)
    if n1 == 0 or n2 == 0 then return 0 end
    return abs(j11*j22 - j12*j21)/(n1*n2)
end

-- Clip a world segment to the near plane and project it. Returns screen
-- endpoints or nil if the whole segment is behind the camera.
function Camera.Segment(frame, a, b, near)
    near = near or 0.3
    local ax, ay, ad = Camera.ToView(frame, a[1], a[2], a[3])
    local bx, by, bd = Camera.ToView(frame, b[1], b[2], b[3])
    if ad < near and bd < near then return nil end
    if ad < near then
        local t = (near - ad)/(bd - ad)
        ax, ay, ad = ax + (bx-ax)*t, ay + (by-ay)*t, near
    elseif bd < near then
        local t = (near - bd)/(ad - bd)
        bx, by, bd = bx + (ax-bx)*t, by + (ay-by)*t, near
    end
    local x1, y1 = Camera.ViewToScreen(frame, ax, ay, ad)
    local x2, y2 = Camera.ViewToScreen(frame, bx, by, bd)
    return x1, y1, x2, y2
end

-- Ground point (z) seen at screen (sx, sy), or nil if the ray misses the plane.
function Camera.Unproject(frame, sx, sy, z)
    local dx, dy = (sx - frame.cx)/frame.focal, (sy - frame.cy)/frame.focal
    local ray = {}
    for i = 1, 3 do ray[i] = frame.f[i] + dx*frame.r[i] + dy*frame.u[i] end
    if ray[3] > -1e-6 then return nil end
    local t = (z - frame.o[3])/ray[3]
    if t <= 0 then return nil end
    return frame.o[1] + ray[1]*t, frame.o[2] + ray[2]*t
end

-- Rendered camera distance: GetCameraZoom() delayed by a few frames, then eased.
function Camera.NewZoom(calibration)
    return {history = {}, value = nil, tau = calibration.zoomTau, delay = calibration.zoomDelay}
end

function Camera.StepZoom(state, apiZoom, dt)
    local history = state.history
    history[#history + 1] = apiZoom
    while #history > state.delay + 1 do table.remove(history, 1) end
    local delayed = history[1]
    if not state.value then state.value = apiZoom; return state.value end
    state.value = state.value + (delayed - state.value)*(1 - math.exp(-dt/state.tau))
    return state.value
end

-- World <-> map conversion for one uiMap, built from three probe points.
function Camera.MapTransform(uiMapID)
    if not (C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D) then return nil end
    local points = {{0.4, 0.4}, {0.6, 0.4}, {0.4, 0.6}}
    local world, continent = {}, nil
    for i, p in ipairs(points) do
        local ok, instance, position = pcall(C_Map.GetWorldPosFromMapPos, uiMapID, CreateVector2D(p[1], p[2]))
        if not ok or type(position) ~= "table" or not position.x then return nil end
        world[i] = {position.x, position.y}
        continent = instance
    end
    -- world = origin + A * (map - (0.4, 0.4)) * 5, columns from the two 0.2-wide steps.
    local a11, a21 = (world[2][1]-world[1][1])*5, (world[2][2]-world[1][2])*5
    local a12, a22 = (world[3][1]-world[1][1])*5, (world[3][2]-world[1][2])*5
    local det = a11*a22 - a12*a21
    if abs(det) < 1e-9 then return nil end
    -- World coordinates are shared by every map of one continent/instance.
    local transform = {continent = continent or 0}
    function transform.ToWorld(mx, my)
        local u, v = mx - 0.4, my - 0.4
        return world[1][1] + a11*u + a12*v, world[1][2] + a21*u + a22*v
    end
    function transform.ToMap(wx, wy)
        local dx, dy = wx - world[1][1], wy - world[1][2]
        return 0.4 + (a22*dx - a12*dy)/det, 0.4 + (-a21*dx + a11*dy)/det
    end
    return transform
end

-- Least-squares calibration of focalRatio and pivotHeight from stationary views.
-- views[i] = {x, y, distance, width, height2d, samples = {{target = {x,y,z}, sx, sy}, ...}}
function Camera.Calibrate(views, initial)
    local params = {initial.focalRatio, initial.pivotHeight}
    for _, view in ipairs(views) do
        params[#params + 1] = view.yaw or 0
        params[#params + 1] = view.pitch or 0.5
    end
    local function Residuals(p)
        local out = {}
        for i, view in ipairs(views) do
            local pose = {x = view.x, y = view.y, height = p[2], distance = view.distance,
                yaw = p[1 + 2*i], pitch = p[2 + 2*i], focal = p[1]*view.height2d,
                width = view.width, height2d = view.height2d}
            local frame = Camera.Frame(pose)
            for _, s in ipairs(view.samples) do
                local px, py = Camera.Project(frame, s.target[1], s.target[2], s.target[3])
                if not px then return nil end
                out[#out + 1] = px - s.sx
                out[#out + 1] = py - s.sy
            end
        end
        return out
    end
    local function Cost(r) local c = 0; for _, v in ipairs(r) do c = c + v*v end; return c end
    local r = Residuals(params)
    if not r then return nil, "initial pose sees points behind the camera" end
    local lambda, n = 1e-3, #params
    for _ = 1, 200 do
        local J = {}
        for j = 1, n do
            local saved, h = params[j], 1e-6*math.max(1, abs(params[j]))
            params[j] = saved + h
            local rj = Residuals(params)
            params[j] = saved
            if not rj then return nil, "jacobian failed" end
            J[j] = {}
            for i = 1, #r do J[j][i] = (rj[i] - r[i])/h end
        end
        -- Normal equations (J^T J + lambda diag) step = -J^T r
        local A, g = {}, {}
        for a = 1, n do
            A[a] = {}
            local s = 0
            for i = 1, #r do s = s + J[a][i]*r[i] end
            g[a] = -s
            for b = 1, n do
                local t = 0
                for i = 1, #r do t = t + J[a][i]*J[b][i] end
                A[a][b] = t
            end
        end
        for a = 1, n do A[a][a] = A[a][a]*(1 + lambda) + 1e-12 end
        local step = Camera.SolveLinear(A, g)
        if not step then return nil, "singular calibration" end
        local trial = {}
        for j = 1, n do trial[j] = params[j] + step[j] end
        local rt = Residuals(trial)
        if rt and Cost(rt) < Cost(r) then
            params, r, lambda = trial, rt, lambda*0.3
            local biggest = 0
            for j = 1, n do biggest = math.max(biggest, abs(step[j])) end
            if biggest < 1e-10 then break end
        else
            lambda = lambda*10
            if lambda > 1e12 then break end
        end
    end
    local rms = sqrt(Cost(r)/#r)
    return {focalRatio = params[1], pivotHeight = params[2], rms = rms, params = params}
end

function Camera.SolveLinear(A, b)
    local n = #b
    local M = {}
    for i = 1, n do M[i] = {}; for j = 1, n do M[i][j] = A[i][j] end; M[i][n+1] = b[i] end
    for c = 1, n do
        local p = c
        for r = c+1, n do if abs(M[r][c]) > abs(M[p][c]) then p = r end end
        if abs(M[p][c]) < 1e-14 then return nil end
        M[c], M[p] = M[p], M[c]
        for r = 1, n do
            if r ~= c then
                local factor = M[r][c]/M[c][c]
                for k = c, n+1 do M[r][k] = M[r][k] - factor*M[c][k] end
            end
        end
    end
    local x = {}
    for i = 1, n do x[i] = M[i][n+1]/M[i][i] end
    return x
end
