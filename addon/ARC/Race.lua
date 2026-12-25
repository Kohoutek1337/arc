-- ARC race: pick a stage, go to the start gate, run through the gates in order.
-- The clock starts when you cross the start gate the right way and stops at the finish.
-- Your best run keeps its split times and a ghost (your position every 0.2 s).
local _, A = ...
local T = A.T

local R = {}
A.Race = R

local GHOST_STEP = 0.2   -- seconds between ghost samples
local JUMP = 40          -- yards in one update: a teleport or a loading screen, the run ends
local YELLOW, DARK, WHITE = { 1, 0.82, 0.29 }, { 0.11, 0.14, 0.12 }, { 0.97, 0.96, 0.92 }
local GREEN, RED, GREY = { 0.31, 0.77, 0.42 }, { 1, 0.42, 0.34 }, { 0.65, 0.69, 0.66 }

local function position()
	local x, y, _, instance = UnitPosition("player")
	if not x then return end
	return x, y, instance
end

local function round(v) return math.floor(v + 0.5) end

local function sound(kit)
	if PlaySound and SOUNDKIT and SOUNDKIT[kit] then PlaySound(SOUNDKIT[kit]) end
end

-- 1:23.4 / 12.3
function A.FormatTime(t)
	if not t then return "-:--.-" end
	t = math.max(0, t)
	local m = math.floor(t / 60)
	local s = t - m * 60
	return ("%d:%04.1f"):format(m, math.floor(s * 10) / 10)
end
-- +1.8 / -0.6 / ±0.0, with its colour
function A.FormatDelta(d)
	if not d then return "NEW", GREEN end
	local r = math.floor(math.abs(d) * 10 + 0.5) / 10
	if r == 0 then return "±0.0", GREY end
	return (d < 0 and "-" or "+") .. ("%.1f"):format(r), d < 0 and GREEN or RED
end

-- the order of gates to run through: a circuit starts at gate 1 and comes back to it every lap
function R.Sequence(stage)
	local seq = { 1 }
	local n = #stage.gates
	if stage.type == "circuit" then
		for _ = 1, stage.laps or 1 do
			for i = 2, n do table.insert(seq, i) end
			table.insert(seq, 1)
		end
	else
		for i = 2, n do table.insert(seq, i) end
	end
	return seq
end

-- did the move from (ax, ay) to (bx, by) go through the gate, the right way?
function R.Crossed(g, ax, ay, bx, by)
	local dx, dy = math.cos(g.angle), math.sin(g.angle)    -- the way through
	local da = (ax - g.x) * dx + (ay - g.y) * dy             -- signed distance before/after
	local db = (bx - g.x) * dx + (by - g.y) * dy
	if not (da < 0 and db >= 0) then return false end
	local f = da / (da - db)
	local ix, iy = ax + (bx - ax) * f, ay + (by - ay) * f   -- where the move crosses the gate line
	local side = (ix - g.x) * -dy + (iy - g.y) * dx          -- along the gate
	return math.abs(side) <= g.width / 2
end

function R:Best(stage)
	local r = A.db.runs[stage.id]
	return r and r.best
end

-- Starting and stopping -------------------------------------------------------------------------

function R:Start(stage)
	if A.Editor.active then A.Editor:Stop() end
	local x, y, instance = position()
	if not x then
		A.say(T["Your position is not available here."])
		return
	end
	if stage.instance and instance ~= stage.instance then
		A.say(T["This stage is on another continent."])
		return
	end
	self.stage = stage
	self.seq = R.Sequence(stage)
	self.next = 1                -- index in seq of the gate to cross next
	self.state = "approach"      -- approach, running, finished
	self.splits = {}
	self.ghost = {}
	self.best = self:Best(stage)
	self.lastX, self.lastY = x, y
	self.message = nil
	self:ShowHUD()
	if A.World then A.World:Begin() end
	A.say(T["%s: run through the start gate to start the clock."], stage.name)
	sound("IG_MAINMENU_OPTION_CHECKBOX_ON")
end

function R:Stop(silent)
	if not self.state then return end
	self.state = nil
	self.stage = nil
	if self.hud then self.hud:Hide() end
	if A.World then A.World:End() end
	if not silent then A.say(T["Race stopped."]) end
end

function R:Elapsed()
	if self.state == "running" then return GetTime() - self.t0 end
	if self.state == "finished" then return self.result.time end
	return 0
end

-- the gate to cross next, and how far it is
function R:NextGate()
	if not self.stage or self.state == "finished" then return end
	return self.stage.gates[self.seq[self.next]], self.next
end

-- "next", "passed" (this lap) or "coming" for gate number i
function R:GateState(i)
	if not self.stage or not self.seq then return "coming" end
	if self.state ~= "finished" and self.seq[self.next] == i then return "next" end
	if self.state == "approach" then return "coming" end
	local from = 1
	if self.stage.type == "circuit" then
		for k = self.next - 1, 1, -1 do
			if self.seq[k] == 1 then from = k; break end
		end
	end
	local upto = self.state == "finished" and #self.seq or self.next - 1
	for k = from, upto do
		if self.seq[k] == i then return "passed" end
	end
	return "coming"
end

-- where the best run was after t seconds
function R:GhostAt(t)
	local g = self.best and self.best.ghost
	if not g or #g < 2 then return end
	local step = self.best.ghostStep or GHOST_STEP
	local i = math.floor(t / step) + 1
	if i >= #g then return g[#g][1], g[#g][2] end
	local f = t / step - (i - 1)
	local a, b = g[i], g[i + 1]
	return a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f
end

-- Each frame ------------------------------------------------------------------------------------

function R:Update()
	if not self.state or self.state == "finished" then return end
	local x, y = position()
	if not x then return end
	local ax, ay = self.lastX, self.lastY
	self.lastX, self.lastY = x, y
	local moved = math.sqrt((x - ax) ^ 2 + (y - ay) ^ 2)
	if moved > JUMP then
		if self.state == "running" then
			A.say(T["You moved too far at once (teleport or loading screen): the run is over."])
			self:Stop(true)
		end
		return
	end
	local now = GetTime()
	if self.state == "running" then -- ghost samples
		local t = now - self.t0
		while #self.ghost * GHOST_STEP <= t do
			table.insert(self.ghost, { round(x * 10) / 10, round(y * 10) / 10 })
		end
	end
	local g = self.stage.gates[self.seq[self.next]]
	if not R.Crossed(g, ax, ay, x, y) then return end

	-- through a gate
	if self.state == "approach" then
		self.state = "running"
		self.t0 = now
		table.insert(self.ghost, { round(x * 10) / 10, round(y * 10) / 10 })
		self:Flash(T["GO!"], WHITE)
		sound("READY_CHECK")
	else
		local t = now - self.t0
		table.insert(self.splits, t)
		local k = #self.splits
		local best = self.best and self.best.splits and self.best.splits[k]
		self.lastSplit = { t = t, delta = best and (t - best) or nil, at = now, gate = self.seq[self.next] }
		if self.next == #self.seq then
			self:Finish(t)
			return
		end
		sound("UI_EPICLOOT_TOAST")
	end
	self.next = self.next + 1
end

function R:Finish(t)
	local stage = self.stage
	self.state = "finished"
	local run = { time = t, splits = self.splits, ghost = self.ghost, ghostStep = GHOST_STEP, date = time(), laps = stage.laps }
	local rec = A.db.runs[stage.id] or { count = 0 }
	A.db.runs[stage.id] = rec
	rec.count = (rec.count or 0) + 1
	local old = rec.best
	local newBest = not old or t < old.time
	if newBest then rec.best = run end
	self.result = { time = t, delta = old and (t - old.time) or nil, newBest = newBest }
	local d, c = A.FormatDelta(self.result.delta)
	A.say(T["Finish! %s (%s)%s"], A.FormatTime(t), d, newBest and ("  " .. T["New best time!"]) or "")
	self:Flash(newBest and T["NEW BEST"] or T["FINISH"], newBest and GREEN or YELLOW)
	sound(newBest and "UI_WORLDQUEST_COMPLETE" or "UI_EPICLOOT_TOAST")
	self.finishedAt = GetTime()
end

-- HUD -------------------------------------------------------------------------------------------
-- Like the "Kompakt" sketch: a yellow band with the next gate and its distance, the road ahead
-- turning with you (you are the red arrow in the lower third), and a bottom row with the time,
-- the whole course in small and the split against your best. The "-" button folds the road
-- view away (compact: band and bottom row only). Drag it anywhere; X stops the race.

local function label(parent, template, justify)
	local f = parent:CreateFontString(nil, "OVERLAY", template)
	f:SetJustifyH(justify or "CENTER")
	return f
end

local W_HUD, ROAD_H = 300, 210
local INK, PAPER, ROAD, ROADLINE = { 0.11, 0.14, 0.12 }, { 0.80, 0.83, 0.71 }, { 0.90, 0.84, 0.68 }, { 0.75, 0.66, 0.46 }
local ORANGE, PLAYER = { 1, 0.55, 0.15 }, { 0.78, 0.2, 0.12 }

local function pool(parent)
	local p = { parent = parent, n = 0 }
	function p:begin() self.n = 0 end
	function p:line(x1, y1, x2, y2, c, a, t)
		self.n = self.n + 1
		local l = self[self.n]
		if not l then
			l = self.parent:CreateLine(nil, "ARTWORK")
			self[self.n] = l
		end
		l:SetStartPoint("CENTER", self.parent, x1, y1)
		l:SetEndPoint("CENTER", self.parent, x2, y2)
		l:SetColorTexture(c[1], c[2], c[3], a)
		l:SetThickness(t)
		l:Show()
	end
	function p:finish() for i = self.n + 1, #self do self[i]:Hide() end end
	return p
end

-- the racing line, one point every ~3 yards (lighter to draw)
local function simplify(stage)
	local pts, last = {}, nil
	local src = stage.line
	if not src or #src < 2 then
		src = {}
		for _, g in ipairs(stage.gates) do table.insert(src, { g.x, g.y }) end
		if stage.type == "circuit" then table.insert(src, { stage.gates[1].x, stage.gates[1].y }) end
	end
	for _, p in ipairs(src) do
		if not last or (p[1] - last[1]) ^ 2 + (p[2] - last[2]) ^ 2 >= 9 then
			table.insert(pts, p)
			last = p
		end
	end
	if src[#src] ~= last then table.insert(pts, src[#src]) end
	return pts
end

function R:ShowHUD()
	local h = self.hud
	if not h then
		h = CreateFrame("Frame", "ARC_RaceHUD", UIParent)
		self.hud = h
		h:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -220, -40)
		h:SetFrameStrata("MEDIUM")
		h:SetMovable(true)
		h:EnableMouse(true)
		h:RegisterForDrag("LeftButton")
		h:SetScript("OnDragStart", h.StartMoving)
		h:SetScript("OnDragStop", h.StopMovingOrSizing)
		h:SetClampedToScreen(true)
		local bg = h:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints()
		bg:SetColorTexture(INK[1], INK[2], INK[3], 0.92)

		-- band
		h.band = CreateFrame("Frame", nil, h)
		h.band:SetPoint("TOPLEFT")
		h.band:SetPoint("TOPRIGHT")
		h.band:SetHeight(56)
		h.bandBg = h.band:CreateTexture(nil, "BACKGROUND")
		h.bandBg:SetAllPoints()
		h.arrowBox = CreateFrame("Frame", nil, h.band)
		h.arrowBox:SetSize(44, 44)
		h.arrowBox:SetPoint("LEFT", 8, 0)
		h.arrow = pool(h.arrowBox)
		h.what = label(h.band, "GameFontNormalHuge", "LEFT")
		h.what:SetPoint("TOPLEFT", 58, -8)
		h.what:SetTextColor(INK[1], INK[2], INK[3])
		h.sub = label(h.band, "GameFontNormal", "LEFT")
		h.sub:SetPoint("TOPLEFT", h.what, "BOTTOMLEFT", 0, -2)
		h.sub:SetTextColor(INK[1], INK[2], INK[3])
		h.dist = label(h.band, "GameFontNormalHuge", "RIGHT")
		h.dist:SetPoint("RIGHT", -34, 0)
		h.dist:SetTextColor(INK[1], INK[2], INK[3])

		-- the road ahead
		h.road = CreateFrame("Frame", nil, h)
		h.road:SetPoint("TOPLEFT", h.band, "BOTTOMLEFT")
		h.road:SetPoint("TOPRIGHT", h.band, "BOTTOMRIGHT")
		h.road:SetHeight(ROAD_H)
		h.road:SetClipsChildren(true)
		local paper = h.road:CreateTexture(nil, "BACKGROUND")
		paper:SetAllPoints()
		paper:SetColorTexture(PAPER[1], PAPER[2], PAPER[3], 0.95)
		h.roadLines = pool(h.road)

		-- bottom row
		h.bottom = CreateFrame("Frame", nil, h)
		h.bottom:SetPoint("BOTTOMLEFT")
		h.bottom:SetPoint("BOTTOMRIGHT")
		h.bottom:SetHeight(66)
		h.time = label(h.bottom, "NumberFontNormalHuge", "LEFT")
		h.time:SetPoint("LEFT", 12, 0)
		h.overview = CreateFrame("Frame", nil, h.bottom)
		h.overview:SetSize(56, 56)
		h.overview:SetPoint("CENTER", 22, 0)
		h.overLines = pool(h.overview)
		h.deltaLabel = label(h.bottom, "GameFontHighlightSmall", "RIGHT")
		h.deltaLabel:SetPoint("TOPRIGHT", -12, -10)
		h.deltaLabel:SetText(T["Split"])
		h.delta = label(h.bottom, "GameFontNormalHuge", "RIGHT")
		h.delta:SetPoint("BOTTOMRIGHT", -12, 10)

		-- buttons
		local stop = CreateFrame("Button", nil, h, "UIPanelCloseButton")
		stop:SetPoint("TOPRIGHT", 2, 2)
		stop:SetScript("OnClick", function() R:Stop() end)
		h.fold = CreateFrame("Button", nil, h, "UIPanelButtonTemplate")
		h.fold:SetSize(22, 18)
		h.fold:SetPoint("BOTTOMRIGHT", h.band, "BOTTOMRIGHT", -6, 4)
		h.fold:SetScript("OnClick", function()
			A.db.settings.compactHUD = not A.db.settings.compactHUD
			R:LayoutHUD()
		end)
		h.again = CreateFrame("Button", nil, h, "UIPanelButtonTemplate")
		h.again:SetSize(130, 22)
		h.again:SetPoint("TOP", h, "BOTTOM", 0, -4)
		h.again:SetText(T["Race again"])
		h.again:SetScript("OnClick", function() local s = R.stage; R:Stop(true); R:Start(s) end)
		h.again:Hide()
		h.flash = label(UIParent, "GameFontNormalHuge")
		h.flash:SetPoint("CENTER", UIParent, "CENTER", 0, 160)
		h.flash:Hide()
		h:SetScript("OnUpdate", function() R:Update(); R:UpdateHUD() end)
	end
	self.simple = simplify(self.stage)
	-- bounds for the small overview
	local x0, x1, y0, y1 = math.huge, -math.huge, math.huge, -math.huge
	for _, p in ipairs(self.simple) do
		x0, x1 = math.min(x0, p[1]), math.max(x1, p[1])
		y0, y1 = math.min(y0, p[2]), math.max(y1, p[2])
	end
	self.bounds = { x0 = x0, x1 = x1, y0 = y0, y1 = y1 }
	self:LayoutHUD()
	h:Show()
	self:UpdateHUD()
end

function R:LayoutHUD()
	local h = self.hud
	local compact = A.db.settings.compactHUD
	h.road:SetShown(not compact)
	h.fold:SetText(compact and "+" or "-")
	h:SetSize(W_HUD, 56 + (compact and 0 or ROAD_H) + 66)
end

function R:Flash(text, color)
	local f = self.hud and self.hud.flash
	if not f then return end
	f:SetText(text)
	f:SetTextColor(color[1], color[2], color[3])
	f:Show()
	self.flashAt = GetTime()
end

-- an arrow in the band pointing to (x, y), relative to the way you face
local function bandArrow(h, x, y)
	h.arrow:begin()
	local px, py = position()
	local f = GetPlayerFacing and GetPlayerFacing()
	if px and f then
		local b = math.atan2(y - py, x - px) - f -- 0 = straight ahead, positive = to the left
		local s, c = math.sin(b), math.cos(b)
		local function at(fx, lx) return -(lx * c + fx * s), fx * c - lx * s end
		local pts = { { 17, 0 }, { -12, 11 }, { -5, 0 }, { -12, -11 } }
		for i = 1, 4 do
			local a, bb = pts[i], pts[i % 4 + 1]
			local x1, y1 = at(a[1], a[2])
			local x2, y2 = at(bb[1], bb[2])
			h.arrow:line(x1, y1, x2, y2, INK, 1, 4)
		end
	end
	h.arrow:finish()
end

function R:DrawRoad(h)
	local L = h.roadLines
	L:begin()
	local px, py = position()
	local f = GetPlayerFacing and GetPlayerFacing()
	if px and f then
		local k = 2.4 -- pixels per yard
		local oy = -ROAD_H / 2 + 60 -- you: in the lower third
		local cf, sf = math.cos(f), math.sin(f)
		local function at(x, y) -- heading up: ahead = up, left = left
			local dx, dy = x - px, y - py
			local fwd, left = dx * cf + dy * sf, -dx * sf + dy * cf
			return -left * k, fwd * k + oy
		end
		local pts = self.simple
		local vis = {}
		for i, p in ipairs(pts) do
			local d = (p[1] - px) ^ 2 + (p[2] - py) ^ 2
			vis[i] = d < 170 * 170
		end
		for pass = 1, 3 do
			for i = 2, #pts do
				if vis[i] or vis[i - 1] then
					local x1, y1 = at(pts[i - 1][1], pts[i - 1][2])
					local x2, y2 = at(pts[i][1], pts[i][2])
					if pass == 1 then L:line(x1, y1, x2, y2, INK, 1, 16)
					elseif pass == 2 then L:line(x1, y1, x2, y2, ROAD, 1, 12)
					else L:line(x1, y1, x2, y2, ROADLINE, 0.8, 1) end
				end
			end
		end
		-- gates: checkered across the road, coloured by state
		for i, g in ipairs(self.stage.gates) do
			local st = self:GateState(i)
			local col = st == "next" and { 1, 0.82, 0.29 } or (st == "passed" and GREEN or ORANGE)
			local hx, hy = -math.sin(g.angle) * g.width / 2, math.cos(g.angle) * g.width / 2
			local x1, y1 = at(g.x - hx, g.y - hy)
			local x2, y2 = at(g.x + hx, g.y + hy)
			L:line(x1, y1, x2, y2, INK, 1, 6)
			L:line(x1, y1, x2, y2, col, 1, 4)
		end
		-- the ghost: a white arrow
		if self.state == "running" then
			local gx, gy = self:GhostAt(self:Elapsed())
			if gx then
				local x, y = at(gx, gy)
				L:line(x - 5, y - 5, x, y + 6, WHITE, 1, 3)
				L:line(x + 5, y - 5, x, y + 6, WHITE, 1, 3)
			end
		end
		-- you: the red arrow
		L:line(-9, oy - 10, 0, oy + 12, WHITE, 1, 6)
		L:line(9, oy - 10, 0, oy + 12, WHITE, 1, 6)
		L:line(-9, oy - 10, 0, oy + 12, PLAYER, 1, 3.5)
		L:line(9, oy - 10, 0, oy + 12, PLAYER, 1, 3.5)
	end
	L:finish()
end

function R:DrawOverview(h)
	local L = h.overLines
	L:begin()
	local b = self.bounds
	local span = math.max(b.x1 - b.x0, b.y1 - b.y0, 1)
	local k = 50 / span
	local cx, cy = (b.x0 + b.x1) / 2, (b.y0 + b.y1) / 2
	local function at(x, y) return -(y - cy) * k, (x - cx) * k end -- north up
	local pts = self.simple
	for i = 2, #pts do
		local x1, y1 = at(pts[i - 1][1], pts[i - 1][2])
		local x2, y2 = at(pts[i][1], pts[i][2])
		L:line(x1, y1, x2, y2, WHITE, 0.9, 2)
	end
	local function dot(x, y, c, s)
		local sx, sy = at(x, y)
		L:line(sx - s, sy, sx + s, sy, c, 1, s * 2)
	end
	if self.state == "running" then
		local gx, gy = self:GhostAt(self:Elapsed())
		if gx then dot(gx, gy, { 0.37, 0.64, 0.88 }, 3) end
	end
	local px, py = position()
	if px then dot(px, py, PLAYER, 3.5) end
	L:finish()
end

function R:UpdateHUD()
	local h = self.hud
	if not h or not self.stage then return end
	local stage = self.stage
	local now = GetTime()
	if self.flashAt and now - self.flashAt > 2.5 then h.flash:Hide() end

	local lap = ""
	if stage.type == "circuit" then
		local n = #stage.gates
		local done = math.max(0, self.next - 2)
		lap = "  ·  " .. T["Lap %d/%d"]:format(math.min(stage.laps, math.floor(done / n) + 1), stage.laps)
	end
	h.time:SetText(A.FormatTime(self:Elapsed()))

	if self.state == "finished" then
		local d, c = A.FormatDelta(self.result.delta)
		h.bandBg:SetColorTexture(GREEN[1], GREEN[2], GREEN[3], 1)
		h.what:SetText(self.result.newBest and T["NEW BEST"] or T["FINISH"])
		h.sub:SetText(stage.name)
		h.dist:SetText("")
		h.arrow:begin(); h.arrow:finish()
		h.delta:SetText(d)
		h.delta:SetTextColor(c[1], c[2], c[3])
		h.again:Show()
		if not A.db.settings.compactHUD then self:DrawRoad(h) end
		self:DrawOverview(h)
		if now - (self.finishedAt or now) > 20 then self:Stop(true) end
		return
	end
	h.again:Hide()
	h.bandBg:SetColorTexture(1, 0.82, 0.29, 1)

	local split = self.lastSplit
	if split and now - split.at < 6 then
		local d, c = A.FormatDelta(split.delta)
		h.delta:SetText(d)
		h.delta:SetTextColor(c[1], c[2], c[3])
	elseif not split then
		h.delta:SetText(self.best and A.FormatTime(self.best.time) or "--")
		h.delta:SetTextColor(0.75, 0.78, 0.74)
	end
	h.deltaLabel:SetText((split and now - split.at < 6) and T["Split"] or T["Best"])

	local g, i = self:NextGate()
	local px, py = position()
	local dist = (g and px) and round(math.sqrt((g.x - px) ^ 2 + (g.y - py) ^ 2)) or 0
	if self.state == "approach" then
		h.what:SetText("START")
		h.sub:SetText(stage.name)
	else
		h.what:SetText(i == #self.seq and "FINISH" or ("CP " .. (i - 1)))
		h.sub:SetText(stage.name .. lap)
	end
	h.dist:SetText(T["%d yd"]:format(dist))
	if g then bandArrow(h, g.x, g.y) end
	if not A.db.settings.compactHUD then self:DrawRoad(h) end
	self:DrawOverview(h)
end

-- Stage list ------------------------------------------------------------------------------------

function R:ShowList()
	local list = {}
	for _, s in pairs(A.db.stages) do table.insert(list, s) end
	table.sort(list, function(a, b) return (a.created or 0) < (b.created or 0) end)
	if #list == 0 then
		A.say(T["No stages yet. Create one with /rally edit."])
		return
	end
	local p = self.list
	if not p then
		p = CreateFrame("Frame", "ARC_StageList", UIParent)
		self.list = p
		p:SetPoint("CENTER", UIParent, "CENTER", 0, 60)
		p:SetFrameStrata("DIALOG")
		p:EnableMouse(true)
		p:SetMovable(true)
		p:RegisterForDrag("LeftButton")
		p:SetScript("OnDragStart", p.StartMoving)
		p:SetScript("OnDragStop", p.StopMovingOrSizing)
		local bg = p:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints()
		bg:SetColorTexture(DARK[1], DARK[2], DARK[3], 0.95)
		local band = p:CreateTexture(nil, "BORDER")
		band:SetPoint("TOPLEFT")
		band:SetPoint("TOPRIGHT")
		band:SetHeight(4)
		band:SetColorTexture(YELLOW[1], YELLOW[2], YELLOW[3], 1)
		p.title = label(p, "GameFontNormalLarge", "LEFT")
		p.title:SetPoint("TOPLEFT", 12, -12)
		p.title:SetText("ARC  " .. T["Stages"])
		local close = CreateFrame("Button", nil, p, "UIPanelCloseButton")
		close:SetPoint("TOPRIGHT", 2, 2)
		p.rows = {}
	end
	local W = 380
	for i, s in ipairs(list) do
		local row = p.rows[i]
		if not row then
			row = CreateFrame("Frame", nil, p)
			row:SetSize(W - 24, 36)
			row:SetPoint("TOPLEFT", 12, -40 - (i - 1) * 40)
			row.name = label(row, "GameFontHighlight", "LEFT")
			row.name:SetPoint("TOPLEFT", 0, -2)
			row.info = label(row, "GameFontHighlightSmall", "LEFT")
			row.info:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -2)
			row.go = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
			row.go:SetSize(70, 22)
			row.go:SetPoint("RIGHT", -58, 0)
			row.go:SetText(T["Race"])
			row.del = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
			row.del:SetSize(54, 22)
			row.del:SetPoint("RIGHT")
			row.del:SetText(T["Delete"])
			p.rows[i] = row
		end
		local best = self:Best(s)
		row.name:SetText(s.name)
		row.info:SetText(("%s · %d %s · %s"):format(A.STAGE_TYPE_NAME[s.type] or s.type, #s.gates, T["gates"],
			best and (T["Best: %s"]:format(A.FormatTime(best.time))) or T["no time yet"]))
		row.go:SetScript("OnClick", function() p:Hide(); R:Start(s) end)
		row.del:SetScript("OnClick", function()
			if IsShiftKeyDown and IsShiftKeyDown() then
				A.db.stages[s.id] = nil
				A.db.runs[s.id] = nil
				R:ShowList()
			else
				A.say(T["Shift-click Delete to delete %s."], s.name)
			end
		end)
		row:Show()
	end
	for i = #list + 1, #p.rows do p.rows[i]:Hide() end
	p:SetSize(W, 52 + #list * 40)
	p:Show()
end
