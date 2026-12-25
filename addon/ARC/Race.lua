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

local function label(parent, template, justify)
	local f = parent:CreateFontString(nil, "OVERLAY", template)
	f:SetJustifyH(justify or "CENTER")
	return f
end

function R:ShowHUD()
	local h = self.hud
	if not h then
		h = CreateFrame("Frame", "ARC_RaceHUD", UIParent)
		self.hud = h
		h:SetSize(300, 118)
		h:SetPoint("TOP", UIParent, "TOP", 0, -28)
		h:SetFrameStrata("MEDIUM")
		h:SetMovable(true)
		h:EnableMouse(true)
		h:RegisterForDrag("LeftButton")
		h:SetScript("OnDragStart", h.StartMoving)
		h:SetScript("OnDragStop", h.StopMovingOrSizing)
		h:SetClampedToScreen(true)
		local bg = h:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints()
		bg:SetColorTexture(DARK[1], DARK[2], DARK[3], 0.72)
		local band = h:CreateTexture(nil, "BORDER")
		band:SetPoint("TOPLEFT")
		band:SetPoint("TOPRIGHT")
		band:SetHeight(3)
		band:SetColorTexture(YELLOW[1], YELLOW[2], YELLOW[3], 1)
		h.title = label(h, "GameFontNormal")
		h.title:SetPoint("TOP", 0, -8)
		h.time = label(h, "NumberFontNormalHuge")
		h.time:SetPoint("TOP", h.title, "BOTTOM", 0, -4)
		h.delta = label(h, "GameFontNormalLarge")
		h.delta:SetPoint("LEFT", h.time, "RIGHT", 10, 0)
		h.status = label(h, "GameFontHighlight")
		h.status:SetPoint("TOP", h.time, "BOTTOM", 0, -6)
		h.next = label(h, "GameFontHighlightSmall")
		h.next:SetPoint("TOP", h.status, "BOTTOM", 0, -4)
		h.arrow = { h:CreateLine(nil, "OVERLAY"), h:CreateLine(nil, "OVERLAY"), h:CreateLine(nil, "OVERLAY") }
		for _, l in ipairs(h.arrow) do
			l:SetColorTexture(YELLOW[1], YELLOW[2], YELLOW[3], 1)
			l:SetThickness(3)
		end
		local stop = CreateFrame("Button", nil, h, "UIPanelCloseButton")
		stop:SetPoint("TOPRIGHT", 2, 2)
		stop:SetScript("OnClick", function() R:Stop() end)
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
	h:Show()
	self:UpdateHUD()
end

function R:Flash(text, color)
	local f = self.hud and self.hud.flash
	if not f then return end
	f:SetText(text)
	f:SetTextColor(color[1], color[2], color[3])
	f:Show()
	self.flashAt = GetTime()
end

-- an arrow on the HUD pointing to (x, y), relative to the way you face
local function pointArrow(h, x, y)
	local px, py = position()
	local f = GetPlayerFacing and GetPlayerFacing()
	if not px or not f then
		for _, l in ipairs(h.arrow) do l:Hide() end
		return
	end
	local bearing = math.atan2(y - py, x - px) - f -- 0 = straight ahead, positive = to the left
	local s, c = math.sin(bearing), math.cos(bearing)
	local function at(fx, lx) return -(lx * c + fx * s) * 1, (fx * c - lx * s) end -- screen x right, y up
	local pts = { { 12, 0 }, { -8, 7 }, { -8, -7 } }
	local function P(i) local a, b = at(pts[i][1], pts[i][2]); return a, b end
	for i, l in ipairs(h.arrow) do
		local x1, y1 = P(i)
		local x2, y2 = P(i % 3 + 1)
		l:SetStartPoint("CENTER", h, -118 + x1, -6 + y1)
		l:SetEndPoint("CENTER", h, -118 + x2, -6 + y2)
		l:Show()
	end
end

function R:UpdateHUD()
	local h = self.hud
	if not h or not self.stage then return end
	local stage = self.stage
	local now = GetTime()
	if self.flashAt and now - self.flashAt > 2.5 then h.flash:Hide() end

	-- title: stage, lap or gate count
	local lap = ""
	if stage.type == "circuit" then
		local n = #stage.gates
		local done = math.max(0, self.next - 2)
		lap = "   " .. T["Lap %d/%d"]:format(math.min(stage.laps, math.floor(done / n) + 1), stage.laps)
	end
	h.title:SetText(stage.name .. lap)
	h.time:SetText(A.FormatTime(self:Elapsed()))

	local split = self.lastSplit
	if self.state == "finished" then
		local d, c = A.FormatDelta(self.result.delta)
		h.delta:SetText(d)
		h.delta:SetTextColor(c[1], c[2], c[3])
		h.status:SetText(self.result.newBest and T["New best time!"] or T["Finish"])
		h.next:SetText(T["Run back to the start, or:"])
		h.again:Show()
		for _, l in ipairs(h.arrow) do l:Hide() end
		if now - (self.finishedAt or now) > 20 then self:Stop(true) end
		return
	end
	h.again:Hide()
	if split and now - split.at < 4 then
		local d, c = A.FormatDelta(split.delta)
		h.delta:SetText(d)
		h.delta:SetTextColor(c[1], c[2], c[3])
	else
		h.delta:SetText("")
	end

	local g, i = self:NextGate()
	local px, py = position()
	local dist = (g and px) and round(math.sqrt((g.x - px) ^ 2 + (g.y - py) ^ 2)) or 0
	if self.state == "approach" then
		h.status:SetText(T["Go to the start gate"])
		h.next:SetText(T["%d yd"]:format(dist) .. (self.best and ("   ·   " .. T["Best: %s"]:format(A.FormatTime(self.best.time))) or ""))
	else
		local total = #self.seq
		h.status:SetText(i == total and T["Next: FINISH"] or T["Next: gate %d"]:format(self.seq[i]))
		h.next:SetText(T["%d yd"]:format(dist) .. "   ·   " .. T["Checkpoint %d of %d"]:format(i - 1, total - 1))
	end
	if g then pointArrow(h, g.x, g.y) end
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
