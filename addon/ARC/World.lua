-- ARC in the world: gate cylinders, the racing line, the ghost and floating times on the ground.
--
-- The camera comes from Drawcraft's camera tracker (lib/Drawcraft: Camera.lua, Solver.lua and
-- Tracker.lua, MIT, unchanged). It follows the game's waypoint marker frame by frame, with the
-- timing, zoom easing, camera collisions and mouse dragging measured on WoW Forever, and gives
-- the screen position of any world point. While a race runs it holds the map waypoint and hides
-- its marker; your own waypoint comes back when the race ends.
-- Heights come from ARC's own terrain data (Heights.lua, data/Heights_*.lua): everything stands
-- on the real ground. Where ARC has no data, the ground is the plane under your feet.
local _, A = ...
local T = A.T

local W = {}
A.World = W

local YELLOW, WHITE, DARK, BLUE = { 1, 0.82, 0.29 }, { 0.97, 0.96, 0.92 }, { 0.11, 0.14, 0.12 }, { 0.37, 0.64, 0.88 }
local RED = { 1, 0.36, 0.28 }
local ORANGE, GREEN = { 1, 0.55, 0.15 }, { 0.31, 0.77, 0.42 }
local LINE_AHEAD = 70     -- how far ahead the racing line is drawn
local CHEVRON_STEP = 5

local overlay, lines, texts
local nl, nt = 0, 0
local clock, frames = 0, 0

local function settings() return A.db and A.db.settings or {} end

function W:Ensure()
	if overlay then return end
	overlay = CreateFrame("Frame", "ARC_WorldOverlay", UIParent)
	overlay:SetAllPoints(UIParent)
	overlay:SetFrameStrata("BACKGROUND")
	overlay:EnableMouse(false)
	lines, texts = {}, {}
	overlay:SetScript("OnUpdate", function(_, elapsed) W:Frame(elapsed or 0) end)
	overlay:RegisterEvent("PLAYER_ENTERING_WORLD")
	overlay:RegisterEvent("PLAYER_LOGOUT")
	overlay:SetScript("OnEvent", function() W:StopTracker() end)
	if A.Tracker then
		A.Tracker.Attach({
			say = function(msg) A.say(msg) end,
			yield = function(msg) W:StopTracker(); A.say(T["Another addon is using the map marker: no drawing in the world."]) end,
		})
	end
end

function W:StartTracker()
	if self.tracking or self.problem or not A.Tracker or settings().world == false then return end
	local ok, problem = pcall(A.Tracker.Start, true)
	if ok then
		self.tracking = true
	else
		self.problem = tostring(problem)
		A.say(T["No drawing in the world here: %s"], self.problem)
	end
end

function W:StopTracker()
	if self.tracking and A.Tracker then pcall(A.Tracker.Stop) end
	self.tracking = false
end

function W:Begin()
	self.problem = nil -- try again with every race
	self:Ensure()
	overlay:Show()
	self:StartTracker()
end

function W:End()
	self:StopTracker()
	if overlay then overlay:Hide() end
end

-- Drawing ----------------------------------------------------------------------------------------

local function L(a, b, c, d, color, alpha, thick)
	nl = nl + 1
	local l = lines[nl]
	if not l then
		l = A.UI.Line(overlay)
		lines[nl] = l
	end
	l:SetStartPoint("BOTTOMLEFT", overlay, a, b)
	l:SetEndPoint("BOTTOMLEFT", overlay, c, d)
	l:SetVertexColor(color[1], color[2], color[3], alpha)
	l:SetThickness(thick * 1.4) -- the soft edge takes a little of the width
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
	f:SetPoint("CENTER", overlay, "BOTTOMLEFT", x, y)
	f:SetText(text)
	f:SetTextColor(color[1], color[2], color[3])
	f:SetTextHeight(math.max(10, math.min(40, size)))
	f:Show()
end

-- a tall, static cylinder standing on the ground at x, y: a thick upright band with a ring at
-- the foot and one on top. d = distance from the camera in yards (for its thickness on screen).
local CYL_HEIGHT, CYL_RADIUS = 6, 0.35
local function cylinder(project, x, y, color, alpha, d)
	-- only the part a hill doesn't hide: from the lowest visible height up
	local from
	local vis = W.visible
	for _, h in ipairs({ 0, 1.5, 3, 4.5, CYL_HEIGHT }) do
		if not vis or vis(x, y, h) then from = h; break end
	end
	if not from then return end
	local bx, by = project(x, y, from)
	local tx, ty = project(x, y, CYL_HEIGHT)
	if not bx or not tx then return end
	local k = 1100 / math.max(3, d) -- pixels per yard, about
	L(bx, by, tx, ty, color, alpha * 0.85, math.max(3, 2 * CYL_RADIUS * k))
	for _, h in ipairs(from == 0 and { 0, CYL_HEIGHT } or { CYL_HEIGHT }) do
		local prev
		for i = 0, 10 do
			local a = i / 10 * 2 * math.pi
			local px, py = project(x + math.cos(a) * CYL_RADIUS, y + math.sin(a) * CYL_RADIUS, h)
			if px and prev then L(prev[1], prev[2], px, py, color, alpha, 1.5) end
			prev = px and { px, py } or nil
		end
	end
end
W.CYL_HEIGHT = CYL_HEIGHT

-- hostile, living enemies with a nameplate (they are near you)
local function enemiesNear()
	if not (C_NamePlate and C_NamePlate.GetNamePlates) then return false end
	for _, plate in ipairs(C_NamePlate.GetNamePlates() or {}) do
		local unit = plate.namePlateUnitToken or (plate.UnitFrame and plate.UnitFrame.unit)
		if unit and UnitCanAttack("player", unit) and not UnitIsDead(unit) then return true end
	end
	return false
end

local function hideAll()
	for _, l in ipairs(lines) do l:Hide() end
	for _, f in ipairs(texts) do f:Hide() end
	W.drawn = 0
end

function W:Frame(elapsed)
	if not overlay then return end
	clock, frames = clock + elapsed, frames + 1
	local R, E = A.Race, A.Editor
	local racing = R and R.state and R.stage
	local editing = E and E.active
	if settings().world == false or not (racing or editing) then
		self:StopTracker()
		return hideAll()
	end
	if not self.tracking then self:StartTracker() end
	if not self.tracking then return hideAll() end
	local Tracker = A.Tracker
	Tracker.Tick(clock, frames, elapsed)
	local ok, state, tpx, tpy = pcall(Tracker.Update)
	if not ok then
		self:StopTracker()
		self.problem = tostring(state)
		A.say(T["No drawing in the world here: %s"], self.problem)
		return hideAll()
	end
	if state == false then return hideAll() end -- no camera here (the tracker says why)
	if not state then return end -- no fresh camera this frame: keep the last picture (no flicker)
	-- the tracker's world is the continent's map; ARC's comes from UnitPosition. Line them up.
	-- They are the same up to rounding, so small differences are ignored (they would jitter).
	local ux, uy = UnitPosition("player")
	local ox, oy, swap = 0, 0, false
	if ux and tpx then
		ox, oy = tpx - ux, tpy - uy
		if math.abs(ox) + math.abs(oy) > 50 and math.abs(tpx - uy) + math.abs(tpy - ux) < 50 then
			swap, ox, oy = true, tpx - uy, tpy - ux
		end
		if math.abs(ox) + math.abs(oy) < 3 then ox, oy = 0, 0 end
	end
	-- stand everything on the real ground: height above the ground under you
	local At = A.Heights and A.Heights.At
	local g0 = At and ux and At(ux, uy)
	local function lift(x, y, h)
		local l = h or 0
		if g0 then l = l + ((At(x, y) or g0) - g0) end
		return l
	end
	local function project(x, y, h)
		local l = lift(x, y, h)
		if swap then x, y = y, x end
		return Tracker.Project(x + ox, y + oy, l)
	end
	-- can the camera see this point, or is a hill in the way? (ARC's heights; trees and
	-- buildings are not in them). Walks the sight line in ~3 yard steps.
	local frame = Tracker.Frame and Tracker.Frame()
	local _, _, _, tz = Tracker.Pose()
	local camX, camY, camZ
	if frame and frame.o and tz and g0 then
		camX, camY, camZ = frame.o[1] - ox, frame.o[2] - oy, frame.o[3]
		if swap then camX, camY = camY, camX end
	end
	local function visible(x, y, h)
		if not camX then return true end
		local qz = tz + lift(x, y, h)
		local dx, dy = x - camX, y - camY
		local len = math.sqrt(dx * dx + dy * dy)
		local steps = math.min(60, math.floor(len / 3))
		for i = 1, steps - 1 do
			local t = i / steps
			local sx, sy = camX + dx * t, camY + dy * t
			local ground = At(sx, sy)
			if ground and tz + (ground - g0) > camZ + (qz - camZ) * t + 0.4 then return false end
		end
		return true
	end
	self.visible = visible
	if racing then
		self:Draw(R, project, ux or 0, uy or 0)
	else
		self:DrawEditor(E, project, ux or 0, uy or 0)
	end
end

-- the Stage Editor: the gates you set, the racing line you walked, and the gate you are placing
-- right at your feet, so you see in the world how wide it will be
function W:DrawEditor(E, project, px, py)
	nl, nt = 0, 0
	local zoom = (GetCameraZoom and GetCameraZoom()) or 8
	local function dist(x, y) return math.sqrt((x - px) ^ 2 + (y - py) ^ 2) + zoom end
	local function seg(ax, ay, az, bx, by, bz, color, alpha, thick)
		local x1, y1 = project(ax, ay, az)
		local x2, y2 = project(bx, by, bz)
		if not x1 or not x2 then return end
		L(x1, y1, x2, y2, color, alpha, thick or math.max(1.5, math.min(8, 90 / ((dist(ax, ay) + dist(bx, by)) / 2))))
	end
	local function txt(x, y, h, text, color, size)
		if W.visible and not W.visible(x, y, h) then return end
		local sx, sy = project(x, y, h)
		if sx then Txt(sx, sy, text, color, size * 30 / dist(x, y)) end
	end
	local function ring(x, y, color, alpha) cylinder(project, x, y, color, alpha, dist(x, y)) end
	local function gate(g, color, alpha, r, across)
		local hx, hy = -math.sin(g.angle) * g.width / 2, math.cos(g.angle) * g.width / 2
		ring(g.x - hx, g.y - hy, color, alpha, r)
		ring(g.x + hx, g.y + hy, color, alpha, r)
		if across then -- a dashed line between the two ends: the gate's width on the ground
			local n = math.max(4, math.floor(g.width / 1.5))
			for i = 0, n - 1, 2 do
				local f1, f2 = i / n, (i + 1) / n
				seg(g.x - hx + 2 * hx * f1, g.y - hy + 2 * hy * f1, 0.05, g.x - hx + 2 * hx * f2, g.y - hy + 2 * hy * f2, 0.05, color, alpha * 0.8, 2)
			end
		end
	end
	-- the racing line walked so far
	local line = E.line or {}
	for i = 2, #line do
		local a, b = line[i - 1], line[i]
		if dist(a[1], a[2]) - zoom < 120 then seg(a[1], a[2], 0.05, b[1], b[2], 0.05, BLUE, 0.6, 2) end
	end
	for i, g in ipairs(E.gates or {}) do
		if dist(g.x, g.y) - zoom < 160 then
			gate(g, i == 1 and WHITE or YELLOW, 0.9, 0.5, false)
			txt(g.x, g.y, CYL_HEIGHT + 1, i == 1 and "S" or tostring(i), i == 1 and WHITE or YELLOW, 18)
		end
	end
	if E.placing then -- the gate you are about to set: at your feet, across the way you face
		local me = E:Preview()
		if me then
			local pulse = 0.65 + 0.35 * math.abs(math.sin(GetTime() * 4))
			gate(me, YELLOW, pulse, 0.7, true)
			txt(me.x, me.y, CYL_HEIGHT + 1, T["%d yd wide"]:format(me.width), YELLOW, 20)
		end
	end
	for i = nl + 1, #lines do lines[i]:Hide() end
	for i = nt + 1, #texts do texts[i]:Hide() end
	self.drawn = nl
end

function W:Draw(R, project, px, py)
	nl, nt = 0, 0
	local s = settings()
	local stage = R.stage
	local zoom = (GetCameraZoom and GetCameraZoom()) or 8
	local function dist(x, y) return math.sqrt((x - px) ^ 2 + (y - py) ^ 2) + zoom end
	local function seg(ax, ay, az, bx, by, bz, color, alpha, thick)
		local x1, y1 = project(ax, ay, az)
		local x2, y2 = project(bx, by, bz)
		if not x1 or not x2 then return end
		local d = (dist(ax, ay) + dist(bx, by)) / 2
		L(x1, y1, x2, y2, color, alpha, thick or math.max(1.5, math.min(8, 90 / d)))
	end
	local function txt(x, y, h, text, color, size)
		if W.visible and not W.visible(x, y, h) then return end
		local sx, sy = project(x, y, h)
		if sx then Txt(sx, sy, text, color, size * 30 / dist(x, y)) end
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
					local col = (danger and walked + t < 30) and RED or YELLOW
					local lx, ly = -uy * 0.9, ux * 0.9
					if W.visible and not W.visible(cx, cy, 0.1) then col = nil end
					if col then
						seg(cx - ux * 0.9 + lx, cy - uy * 0.9 + ly, 0.05, cx, cy, 0.05, col, 0.85)
						seg(cx - ux * 0.9 - lx, cy - uy * 0.9 - ly, 0.05, cx, cy, 0.05, col, 0.85)
					end
					t = t + CHEVRON_STEP
				end
				carry = len - (t - CHEVRON_STEP)
				walked = walked + len
			end
			if walked > LINE_AHEAD then break end
		end
	end

	-- gates as two markers on the ground, one at each end: next yellow, coming orange, passed green
	local function marker(x, y, color, alpha) cylinder(project, x, y, color, alpha, dist(x, y)) end
	local nextGate, idx = R:NextGate()
	for i, g in ipairs(stage.gates) do
		local d = dist(g.x, g.y) - zoom
		local state = R:GateState(i)
		if d < 140 or state == "next" then
			local color = state == "next" and YELLOW or (state == "passed" and GREEN or ORANGE)
			local alpha = state == "next" and 1 or 0.75
			local r = state == "next" and 0.7 or 0.5
			local hx, hy = -math.sin(g.angle) * g.width / 2, math.cos(g.angle) * g.width / 2
			marker(g.x - hx, g.y - hy, color, alpha, r)
			marker(g.x + hx, g.y + hy, color, alpha, r)
		end
	end
	if nextGate then
		local seq = R.seq
		local label = (idx == 1 and R.state == "approach") and "START" or (idx == #seq and "FINISH" or ("CP " .. (idx - 1)))
		local timeText = R.state == "approach" and (R.best and A.FormatTime(R.best.time) or "GO") or A.FormatTime(R:Elapsed())
		txt(nextGate.x, nextGate.y, CYL_HEIGHT - 1, label, YELLOW, 18)
		txt(nextGate.x, nextGate.y, CYL_HEIGHT + 1, timeText, WHITE, 22)
	end
	-- the gate just passed shows the split for a moment: green faster, red slower
	local split = R.lastSplit
	if split and GetTime() - split.at < 3 then
		local g = stage.gates[split.gate]
		local d, c = A.FormatDelta(split.delta)
		txt(g.x, g.y, CYL_HEIGHT + 1, A.FormatTime(split.t) .. "  " .. d, c, 18)
	end
	-- the ghost: a light figure where your best run was at this time
	if R.state == "running" then
		local gx, gy = R:GhostAt(R:Elapsed())
		if gx then
			seg(gx, gy, 0, gx, gy, 1.9, BLUE, 0.8)
			seg(gx - 0.45, gy, 1.25, gx + 0.45, gy, 1.25, BLUE, 0.8)
			txt(gx, gy, 2.3, "o", BLUE, 24)
		end
	end

	for i = nl + 1, #lines do lines[i]:Hide() end
	for i = nt + 1, #texts do texts[i]:Hide() end
	self.drawn = nl -- lines on screen (for the tests)
end
