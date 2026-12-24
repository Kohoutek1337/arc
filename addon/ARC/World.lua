-- ARC in the world: gates, the racing line, the ghost and floating times drawn over the 3D view.
--
-- How it works: the game puts its waypoint marker exactly on a spot in the world. ARC puts the
-- waypoint on the next gate, reads where the marker is on screen, and from that works out where
-- the camera looks (yaw and pitch). With the camera known, every other point can be placed on
-- screen. The ground is taken as flat at your height, so on slopes drawings can sit a little
-- off. Your own waypoint is put back when the race ends.
local _, A = ...
local T = A.T

local W = {}
A.World = W

local YELLOW, WHITE, DARK, BLUE = { 1, 0.82, 0.29 }, { 0.97, 0.96, 0.92 }, { 0.11, 0.14, 0.12 }, { 0.37, 0.64, 0.88 }
local RED = { 1, 0.36, 0.28 }
local POST = 3.2          -- gate post height in yards
local LINE_AHEAD = 70     -- how far ahead the racing line is drawn
local CHEVRON_STEP = 5

local overlay, lines, texts
local nl, nt = 0, 0
local cam = { yaw = 0, pitch = 0.35, ok = false }
W.cam = cam

local function settings() return A.db and A.db.settings or {} end

-- Waypoint: save the player's own, put ours on the next gate, restore later --------------------

local mapCache = {}
local function mapPos(x, y)
	if not (C_Map and C_Map.GetBestMapForUnit) then return end
	local mapID = C_Map.GetBestMapForUnit("player")
	if not mapID then return end
	local c = mapCache[mapID]
	if not c then
		local _, p0 = C_Map.GetWorldPosFromMapPos(mapID, CreateVector2D(0, 0))
		local _, p1 = C_Map.GetWorldPosFromMapPos(mapID, CreateVector2D(1, 1))
		if not p0 or not p1 then return end
		local a0, b0 = p0:GetXY()
		local a1, b1 = p1:GetXY()
		c = { a0 = a0, b0 = b0, a1 = a1, b1 = b1, swap = false }
		-- check the axis order with your own position
		local pos = C_Map.GetPlayerMapPosition(mapID, "player")
		local px, py = UnitPosition("player")
		if pos and px then
			local u, v = pos:GetXY()
			local u1 = (c.b0 - py) / (c.b0 - c.b1)
			local v1 = (c.a0 - px) / (c.a0 - c.a1)
			c.swap = math.abs(u1 - u) + math.abs(v1 - v) > 0.02
		end
		mapCache[mapID] = c
	end
	local u, v
	if c.swap then
		u = (c.a0 - y) / (c.a0 - c.a1)
		v = (c.b0 - x) / (c.b0 - c.b1)
	else
		u = (c.b0 - y) / (c.b0 - c.b1)
		v = (c.a0 - x) / (c.a0 - c.a1)
	end
	return mapID, u, v
end
W.mapPos = mapPos

function W:SetAnchor(g)
	if not g or self.anchorGate == g then return end
	if not (C_Map and C_Map.SetUserWaypoint and UiMapPoint) then return end
	local mapID, u, v = mapPos(g.x, g.y)
	if not mapID then return end
	C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, u, v))
	if C_SuperTrack then C_SuperTrack.SetSuperTrackedUserWaypoint(true) end
	self.anchorGate = g
end

function W:Begin()
	if self.saved == nil and C_Map and C_Map.HasUserWaypoint then
		self.saved = {
			point = C_Map.HasUserWaypoint() and C_Map.GetUserWaypoint() or false,
			tracked = C_SuperTrack and C_SuperTrack.IsSuperTrackingUserWaypoint and C_SuperTrack.IsSuperTrackingUserWaypoint() or false,
		}
	end
	self.anchorGate = nil
	cam.ok = false
	self:Ensure()
	overlay:Show()
end

function W:End()
	if overlay then overlay:Hide() end
	self.anchorGate = nil
	local s = self.saved
	self.saved = nil
	if s == nil or not C_Map then return end
	if s.point then
		C_Map.SetUserWaypoint(s.point)
		if C_SuperTrack then C_SuperTrack.SetSuperTrackedUserWaypoint(s.tracked) end
	elseif C_Map.ClearUserWaypoint then
		C_Map.ClearUserWaypoint()
	end
end

-- Camera ---------------------------------------------------------------------------------------

local function focal()
	local fov = tonumber(settings().fov) or tonumber(GetCVar and GetCVar("cameraFov")) or 90
	return (UIParent:GetWidth() / 2) / math.tan(math.rad(fov) / 2)
end

-- world point (x north, y west, z up; z = 0 is the ground where you stand) to screen pixels
-- from the middle of the screen, for a camera with this yaw and pitch
local function project(qx, qy, qz, px, py, yaw, pitch, F)
	local D = (GetCameraZoom and GetCameraZoom()) or 10
	local H = tonumber(settings().camHeight) or 1.8
	local cp, sp, cy, sy = math.cos(pitch), math.sin(pitch), math.cos(yaw), math.sin(yaw)
	local fx, fy, fz = cp * cy, cp * sy, -sp          -- forward
	local rx, ry = sy, -cy                            -- right (z = 0)
	local ux, uy, uz = ry * fz, -rx * fz, rx * fy - ry * fx -- up = right x forward
	local cx, cyy, cz = px - D * fx, py - D * fy, H - D * fz -- camera
	local dx, dy, dz = qx - cx, qy - cyy, qz - cz
	local depth = dx * fx + dy * fy + dz * fz
	if depth < 0.5 then return end
	return (dx * rx + dy * ry) / depth * F, (dx * ux + dy * uy + dz * uz) / depth * F, depth
end
W.project = project

-- where is the waypoint marker on screen? (pixels from the middle)
local function anchorOnScreen()
	if not (C_Navigation and C_Navigation.GetFrame) then return end
	local f = C_Navigation.GetFrame()
	if not f or not f:IsShown() then return end
	if C_Navigation.WasClampedToScreen and C_Navigation.WasClampedToScreen() then return end
	local x, y = f:GetCenter()
	if not x then return end
	local s = f:GetEffectiveScale() / UIParent:GetEffectiveScale()
	return x * s - UIParent:GetWidth() / 2, y * s - UIParent:GetHeight() / 2
end

-- find yaw and pitch that put the anchor gate where the marker is (a few Newton steps)
function W:Solve(px, py, F)
	local g = self.anchorGate
	local sx, sy = anchorOnScreen()
	if not g or not sx then
		cam.yaw = (GetPlayerFacing and GetPlayerFacing()) or cam.yaw
		cam.ok = false
		return
	end
	local yaw, pitch = cam.ok and cam.yaw or ((GetPlayerFacing and GetPlayerFacing()) or 0), cam.ok and cam.pitch or 0.35
	for _ = 1, 8 do
		local x0, y0 = project(g.x, g.y, 0, px, py, yaw, pitch, F)
		if not x0 then break end
		local e1, e2 = x0 - sx, y0 - sy
		if math.abs(e1) + math.abs(e2) < 0.5 then break end
		local h = 1e-3
		local xa, ya = project(g.x, g.y, 0, px, py, yaw + h, pitch, F)
		local xb, yb = project(g.x, g.y, 0, px, py, yaw, pitch + h, F)
		if not xa or not xb then break end
		local j11, j21 = (xa - x0) / h, (ya - y0) / h
		local j12, j22 = (xb - x0) / h, (yb - y0) / h
		local det = j11 * j22 - j12 * j21
		if math.abs(det) < 1e-9 then break end
		yaw = yaw - (j22 * e1 - j12 * e2) / det
		pitch = math.max(-1.2, math.min(1.45, pitch - (-j21 * e1 + j11 * e2) / det))
	end
	cam.yaw, cam.pitch, cam.ok = yaw, pitch, true
end

-- Drawing ----------------------------------------------------------------------------------------

function W:Ensure()
	if overlay then return end
	overlay = CreateFrame("Frame", "ARC_WorldOverlay", UIParent)
	overlay:SetAllPoints(UIParent)
	overlay:SetFrameStrata("BACKGROUND")
	overlay:EnableMouse(false)
	lines, texts = {}, {}
	overlay:SetScript("OnUpdate", function() W:Draw() end)
end

local function L(a, b, c, d, color, alpha, thick)
	nl = nl + 1
	local l = lines[nl]
	if not l then
		l = overlay:CreateLine(nil, "ARTWORK")
		lines[nl] = l
	end
	l:SetStartPoint("CENTER", overlay, a, b)
	l:SetEndPoint("CENTER", overlay, c, d)
	l:SetColorTexture(color[1], color[2], color[3], alpha)
	l:SetThickness(thick)
	l:Show()
end

local function Txt(x, y, text, color, size)
	nt = nt + 1
	local f = texts[nt]
	if not f then
		f = overlay:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
		f:SetShadowOffset(2, -2)
		texts[nt] = f
	end
	f:ClearAllPoints()
	f:SetPoint("CENTER", overlay, "CENTER", x, y)
	f:SetText(text)
	f:SetTextColor(color[1], color[2], color[3])
	f:SetTextHeight(math.max(10, math.min(40, size)))
	f:Show()
end

-- hostile, living enemies with a nameplate (they are near you)
local function enemiesNear()
	if not (C_NamePlate and C_NamePlate.GetNamePlates) then return false end
	for _, plate in ipairs(C_NamePlate.GetNamePlates() or {}) do
		local unit = plate.namePlateUnitToken or (plate.UnitFrame and plate.UnitFrame.unit)
		if unit and UnitCanAttack("player", unit) and not UnitIsDead(unit) then return true end
	end
	return false
end

function W:Draw()
	nl, nt = 0, 0
	local R = A.Race
	local s = settings()
	if not overlay then return end
	if s.world == false or not (R and R.state and R.stage) then
		for _, l in ipairs(lines) do l:Hide() end
		for _, f in ipairs(texts) do f:Hide() end
		return
	end
	local px, py = UnitPosition("player")
	if not px then return end
	local stage = R.stage
	local nextGate, idx = R:NextGate()
	self:SetAnchor(nextGate)
	local F = focal()
	self:Solve(px, py, F)
	local yaw, pitch = cam.yaw, cam.pitch
	local function P(x, y, z) return project(x, y, z or 0, px, py, yaw, pitch, F) end
	local function seg(ax, ay, az, bx, by, bz, color, alpha, thick)
		local x1, y1, d1 = P(ax, ay, az)
		local x2, y2, d2 = P(bx, by, bz)
		if not x1 or not x2 then return end
		local w = thick or math.max(1.5, math.min(8, F * 0.12 / ((d1 + d2) / 2)))
		L(x1, y1, x2, y2, color, alpha, w)
	end

	-- racing line ahead of you as chevrons, red where enemies are near
	if stage.line and s.racingLine ~= false then
		local danger = enemiesNear()
		local pts = stage.line
		local best, bi = math.huge, 1
		for i = 1, #pts do
			local d = (pts[i][1] - px) ^ 2 + (pts[i][2] - py) ^ 2
			if d < best then best, bi = d, i end
		end
		local walked, carry = 0, 0
		for i = bi, #pts - 1 do
			local a, b = pts[i], pts[i + 1]
			local dx, dy = b[1] - a[1], b[2] - a[2]
			local len = math.sqrt(dx * dx + dy * dy)
			if len > 0 then
				local ux, uy = dx / len, dy / len
				local t = CHEVRON_STEP - carry
				while t <= len do
					local cx, cy = a[1] + ux * t, a[2] + uy * t
					local ahead = walked + t
					local col = (danger and ahead < 30) and RED or YELLOW
					local lx, ly = -uy * 0.9, ux * 0.9
					seg(cx - ux * 0.9 + lx, cy - uy * 0.9 + ly, 0.05, cx, cy, 0.05, col, 0.85)
					seg(cx - ux * 0.9 - lx, cy - uy * 0.9 - ly, 0.05, cx, cy, 0.05, col, 0.85)
					t = t + CHEVRON_STEP
				end
				carry = len - (t - CHEVRON_STEP)
				walked = walked + len
			end
			if walked > LINE_AHEAD then break end
		end
	end

	-- the next two gates: posts, banner, checkered line, label and the floating time
	local function gate(g, labelText, color, showTime)
		local hx, hy = -math.sin(g.angle) * g.width / 2, math.cos(g.angle) * g.width / 2
		local ax, ay, bx, by = g.x - hx, g.y - hy, g.x + hx, g.y + hy
		seg(ax, ay, 0, ax, ay, POST, color, 1)
		seg(bx, by, 0, bx, by, POST, color, 1)
		seg(ax, ay, POST, bx, by, POST, color, 1)
		seg(ax, ay, POST - 0.7, bx, by, POST - 0.7, color, 0.7)
		local n = 8
		for i = 0, n - 1 do -- checkered line on the ground
			local f1, f2 = i / n, (i + 1) / n
			seg(ax + (bx - ax) * f1, ay + (by - ay) * f1, 0.05, ax + (bx - ax) * f2, ay + (by - ay) * f2, 0.05,
				i % 2 == 0 and WHITE or DARK, 0.95)
		end
		local mx, my, d = P(g.x, g.y, POST - 0.35)
		if mx then
			Txt(mx, my, labelText, color, F * 0.9 / d)
			if showTime then
				local tx, ty = P(g.x, g.y, POST + 1.3)
				if tx then
					local text, c = showTime()
					Txt(tx, ty, text, c, F * 1.1 / d)
				end
			end
		end
	end
	if nextGate then
		local seq = R.seq
		local function name(i)
			if i == 1 and R.state == "approach" then return "START" end
			if i == #seq then return "FINISH" end
			return "CP " .. (i - 1)
		end
		gate(nextGate, name(idx), R.state == "approach" and WHITE or YELLOW, function()
			if R.state == "approach" then
				return R.best and A.FormatTime(R.best.time) or "GO", WHITE
			end
			return A.FormatTime(R:Elapsed()), WHITE
		end)
		local after = seq[idx + 1] and stage.gates[seq[idx + 1]]
		if after and after ~= nextGate then gate(after, name(idx + 1), YELLOW) end
	end
	-- the gate just passed shows the split for a moment: green faster, red slower
	local split = R.lastSplit
	if split and GetTime() - split.at < 3 then
		local g = stage.gates[split.gate]
		local x, y, d = P(g.x, g.y, POST + 1.3)
		if x then
			local text, c = A.FormatDelta(split.delta)
			Txt(x, y, A.FormatTime(split.t) .. "  " .. text, c, F * 1.1 / d)
		end
	end
	-- the ghost: a light figure where your best run was at this time
	if R.state == "running" then
		local gx, gy = R:GhostAt(R:Elapsed())
		if gx then
			seg(gx, gy, 0, gx, gy, 1.9, BLUE, 0.75)
			seg(gx - 0.4, gy, 1.2, gx + 0.4, gy, 1.2, BLUE, 0.75)
			local x, y, d = P(gx, gy, 2.4)
			if x then Txt(x, y, "o", BLUE, F * 0.8 / d) end
		end
	end

	for i = nl + 1, #lines do lines[i]:Hide() end
	for i = nt + 1, #texts do texts[i]:Hide() end
	self.drawn = nl -- lines on screen (for the tests)
end
