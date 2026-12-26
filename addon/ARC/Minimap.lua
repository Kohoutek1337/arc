-- ARC map views while you edit or race:
--  * Minimap: racing line, gates and ghost over the game's minimap (follows its zoom and the
--    "rotate minimap" setting).
--  * Trail View: a see-through track in the middle of the screen that turns with you
--    (/rally trail, off at first).
local _, A = ...
local T = A.T

local M = {}
A.Minimap = M

-- minimap diameter in yards for each zoom level (outdoors / indoors)
local OUTDOOR = { [0] = 466 + 2 / 3, 400, 333 + 1 / 3, 266 + 2 / 3, 200, 133 + 1 / 3 }
local INDOOR = { [0] = 300, 240, 180, 120, 80, 50 }
local YELLOW, WHITE, BLUE, GREEN = { 1, 0.82, 0.29 }, { 0.97, 0.96, 0.92 }, { 0.37, 0.64, 0.88 }, { 0.31, 0.77, 0.42 }
local ORANGE = { 1, 0.55, 0.15 }
local TRAIL_SIZE, TRAIL_YARDS = 380, 50 -- Trail View: pixels across, yards from the middle to the edge

-- clip the segment a-b to a circle of radius r around 0,0; nil when it lies outside
local function clip(ax, ay, bx, by, r)
	local dx, dy = bx - ax, by - ay
	local A2 = dx * dx + dy * dy
	local B = 2 * (ax * dx + ay * dy)
	local C = ax * ax + ay * ay - r * r
	if A2 == 0 then
		if C <= 0 then return ax, ay, bx, by end
		return
	end
	local disc = B * B - 4 * A2 * C
	if disc < 0 then return end
	local s = math.sqrt(disc)
	local u1, u2 = math.max(0, (-B - s) / (2 * A2)), math.min(1, (-B + s) / (2 * A2))
	if u1 > u2 then return end
	return ax + dx * u1, ay + dy * u1, ax + dx * u2, ay + dy * u2
end
M.clip = clip

-- what to show: the race, else the editor
local function content()
	local E, R = A.Editor, A.Race
	if R and R.state and R.stage then
		local ghostX, ghostY
		if R.state == "running" then ghostX, ghostY = R:GhostAt(R:Elapsed()) end
		return R.stage.gates, R.stage.line, (R:NextGate()), ghostX, ghostY
	elseif E and E.active then
		return E.gates, E.line
	end
end

-- a canvas: a frame with a pool of lines
local function canvas(parent)
	local c = CreateFrame("Frame", nil, parent)
	c.lines, c.used = {}, 0
	return c
end

local function begin(c) c.used = 0 end
local function finish(c) for i = c.used + 1, #c.lines do c.lines[i]:Hide() end end

-- draw a world segment on canvas c (x north, y west), seen from (px, py), turned by rot
local function segment(c, view, ax, ay, bx, by, color, alpha, thick)
	local x1, y1 = view.at(ax, ay)
	local x2, y2 = view.at(bx, by)
	x1, y1, x2, y2 = clip(x1, y1, x2, y2, view.r)
	if not x1 then return end
	c.used = c.used + 1
	local l = c.lines[c.used]
	if not l then
		l = A.UI.Line(c, "OVERLAY")
		c.lines[c.used] = l
	end
	l:SetStartPoint("CENTER", c, x1, y1)
	l:SetEndPoint("CENTER", c, x2, y2)
	if view.fade then -- Trail View: fainter towards the edge
		local d = math.sqrt(((x1 + x2) / 2) ^ 2 + ((y1 + y2) / 2) ^ 2) / view.r
		alpha = alpha * math.max(0, 1 - d * d)
	end
	l:SetVertexColor(color[1], color[2], color[3], alpha)
	l:SetThickness(thick * 1.4)
	l:Show()
end

local function makeView(px, py, k, rot, r, fade)
	local cr, sr = math.cos(rot), math.sin(rot)
	return {
		r = r, fade = fade,
		at = function(x, y)
			local east, north = -(y - py), x - px
			return (east * cr + north * sr) * k, (-east * sr + north * cr) * k
		end,
	}
end

local function drawTrack(c, view, gates, path, nextGate, gx, gy, k, borders)
	if path then
		if borders then -- Trail View: two light, smooth edges around the racing line
			local pts, last = {}, nil
			for _, p in ipairs(path) do -- every ~4 yards, so the edges don't zigzag
				if not last or (p[1] - last[1]) ^ 2 + (p[2] - last[2]) ^ 2 >= 16 then
					table.insert(pts, p)
					last = p
				end
			end
			if path[#path] ~= last then table.insert(pts, path[#path]) end
			local function normal(i)
				local a, b = pts[math.max(1, i - 1)], pts[math.min(#pts, i + 1)]
				local dx, dy = b[1] - a[1], b[2] - a[2]
				local len = math.sqrt(dx * dx + dy * dy)
				if len == 0 then return 0, 0 end
				return -dy / len * 2.5, dx / len * 2.5
			end
			for i = 2, #pts do
				local a, b = pts[i - 1], pts[i]
				local ax, ay = normal(i - 1)
				local bx, by = normal(i)
				segment(c, view, a[1] + ax, a[2] + ay, b[1] + bx, b[2] + by, WHITE, 0.6, 1.5)
				segment(c, view, a[1] - ax, a[2] - ay, b[1] - bx, b[2] - by, WHITE, 0.6, 1.5)
			end
		else
			for i = 2, #path do
				local a, b = path[i - 1], path[i]
				segment(c, view, a[1], a[2], b[1], b[2], BLUE, 0.9, 2)
			end
		end
	end
	local R = A.Race
	local racing = R and R.state and R.stage and R.stage.gates == gates
	for i, g in ipairs(gates) do
		local hx, hy = -math.sin(g.angle) * g.width / 2, math.cos(g.angle) * g.width / 2
		local col, thick = (i == 1 and WHITE or YELLOW), 3
		if racing then -- next yellow, coming orange, passed green (as in the world)
			local st = R:GateState(i)
			col = st == "next" and YELLOW or (st == "passed" and GREEN or ORANGE)
			thick = st == "next" and 4 or 2.5
		end
		segment(c, view, g.x - hx, g.y - hy, g.x + hx, g.y + hy, col, 1, thick)
	end
	if gx then -- the ghost: a small diamond
		local s = 3 / k
		segment(c, view, gx - s, gy, gx, gy + s, BLUE, 0.95, 2)
		segment(c, view, gx, gy + s, gx + s, gy, BLUE, 0.95, 2)
		segment(c, view, gx + s, gy, gx, gy - s, BLUE, 0.95, 2)
		segment(c, view, gx, gy - s, gx - s, gy, BLUE, 0.95, 2)
	end
end

local mini, trail

local lastT
function M:Draw()
	local gates, path, nextGate, gx, gy = content()
	-- a smoothed facing, so turning views glide instead of stepping
	local now = GetTime()
	local dt = lastT and math.min(0.1, now - lastT) or 0.016
	lastT = now
	local f = GetPlayerFacing and GetPlayerFacing()
	if f then M.face = A.UI.EaseAngle(M.face, f, dt, 18) end
	local px, py = UnitPosition("player")
	local s = A.db and A.db.settings or {}

	-- minimap
	if mini then
		begin(mini)
		if px and s.minimap ~= false then
			local zoom = Minimap:GetZoom() or 0
			local yards = ((IsIndoors and IsIndoors()) and INDOOR or OUTDOOR)[zoom] or 466
			local radius = Minimap:GetWidth() / 2
			local k = radius / (yards / 2)
			local rot = (GetCVar and GetCVar("rotateMinimap") == "1") and (M.face or 0) or 0
			local view = makeView(px, py, k, rot, radius - 2)
			if gates then
				drawTrack(mini, view, gates, path, nextGate, gx, gy, k)
			end
			-- not racing or editing: the starts of stages as ARC pins (at the edge when further away)
			local used = 0
			if not gates and A.db and A.db.stages then
				for _, st in pairs(A.db.stages) do
					local g = st.gates and st.gates[1]
					if g then
						local d = math.sqrt((g.x - px) ^ 2 + (g.y - py) ^ 2)
						if d < 1500 then
							local sx, sy = view.at(g.x, g.y)
							local r = math.sqrt(sx * sx + sy * sy)
							local edge = r > radius - 9
							if edge then sx, sy = sx / r * (radius - 9), sy / r * (radius - 9) end
							used = used + 1
							local t = mini.pins[used]
							if not t then
								t = mini:CreateTexture(nil, "OVERLAY")
								t:SetTexture("Interface\\AddOns\\ARC\\Media\\pin.tga")
								mini.pins[used] = t
							end
							t:ClearAllPoints()
							t:SetPoint("CENTER", mini, "CENTER", sx, sy)
							t:SetSize(edge and 13 or 18, edge and 13 or 18)
							t:SetAlpha(edge and 0.75 or 1)
							t:Show()
						end
					end
				end
			end
			for i = used + 1, #mini.pins do mini.pins[i]:Hide() end
		end
		finish(mini)
	end

	-- Trail View: heading up, in the middle of the screen
	if trail then
		begin(trail)
		local on = gates and px and s.trailView
		if on then
			local k = (TRAIL_SIZE / 2) / TRAIL_YARDS
			local view = makeView(px, py, k, M.face or 0, TRAIL_SIZE / 2, true)
			drawTrack(trail, view, gates, path, nextGate, gx, gy, k, true)
			trail:SetAlpha((InCombatLockdown and InCombatLockdown()) and 0.3 or 0.9)
		end
		finish(trail)
	end
end

function M:Init()
	if Minimap and not mini then
		mini = canvas(Minimap)
		mini.pins = {}
		mini:SetAllPoints(Minimap)
		mini:SetFrameLevel((Minimap:GetFrameLevel() or 1) + 5)
	end
	if not trail then
		trail = canvas(UIParent)
		trail:SetSize(TRAIL_SIZE, TRAIL_SIZE)
		trail:SetPoint("CENTER", UIParent, "CENTER", 0, -40) -- around your character
		trail:SetFrameStrata("BACKGROUND")
		trail:EnableMouse(false)
	end
	local driver = CreateFrame("Frame")
	driver:SetScript("OnUpdate", function() M:Draw() end)
end
