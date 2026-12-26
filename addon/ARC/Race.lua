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
-- One clean card: an arrow to the next gate, its name and distance; your time with the split
-- against your best in a coloured pill; a progress bar over all checkpoints. Values glide
-- instead of jumping. Drag it anywhere; the x stops the race. The map lives in Trail View.

local UI = A.UI
local CARD_W, CARD_H = 280, 132

local function pillButton(parent, text, w, onClick)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(w, 26)
	local p = UI.Pill(b, 26, UI.YELLOW, 1)
	p:SetAllPoints()
	local t = UI.Text(b, 15, UI.INK, "CENTER")
	t:SetPoint("CENTER")
	t:SetText(text)
	b:SetScript("OnClick", onClick)
	b:SetScript("OnEnter", function() p:SetColor({ 1, 0.9, 0.5 }, 1) end)
	b:SetScript("OnLeave", function() p:SetColor(UI.YELLOW, 1) end)
	return b
end

function R:ShowHUD()
	local h = self.hud
	if not h then
		h = CreateFrame("Frame", "ARC_RaceHUD", UIParent)
		self.hud = h
		h:SetSize(CARD_W, CARD_H)
		h:SetPoint("TOP", UIParent, "TOP", 0, -40)
		h:SetFrameStrata("MEDIUM")
		h:SetMovable(true)
		h:EnableMouse(true)
		h:RegisterForDrag("LeftButton")
		h:SetScript("OnDragStart", h.StartMoving)
		h:SetScript("OnDragStop", h.StopMovingOrSizing)
		h:SetClampedToScreen(true)
		UI.Round(h, 12, UI.PANEL, 0.88)
		h.accent = UI.Pill(h, 4, UI.YELLOW, 1)
		h.accent:SetWidth(44)
		h.accent:SetPoint("TOP", 0, -6)

		-- row 1: arrow, next gate, distance
		h.dial = h:CreateTexture(nil, "ARTWORK")
		h.dial:SetTexture(UI.MEDIA .. "circle.tga")
		h.dial:SetSize(36, 36)
		h.dial:SetPoint("TOPLEFT", 14, -16)
		h.dial:SetVertexColor(UI.YELLOW[1], UI.YELLOW[2], UI.YELLOW[3])
		h.arrow = h:CreateTexture(nil, "OVERLAY")
		h.arrow:SetTexture(UI.MEDIA .. "arrow.tga")
		h.arrow:SetSize(24, 24)
		h.arrow:SetPoint("CENTER", h.dial)
		h.arrow:SetVertexColor(UI.INK[1], UI.INK[2], UI.INK[3])
		UI.Smooth(h.arrow)
		h.what = UI.Text(h, 21, UI.YELLOW)
		h.what:SetPoint("TOPLEFT", h.dial, "TOPRIGHT", 10, 1)
		h.sub = UI.Text(h, 12, UI.MUTED)
		h.sub:SetPoint("TOPLEFT", h.what, "BOTTOMLEFT", 0, -2)
		h.sub:SetWidth(150)
		h.dist = UI.Text(h, 21, UI.WHITE, "RIGHT")
		h.dist:SetPoint("TOPRIGHT", -30, -20)

		-- row 2: time and split
		h.time = UI.Text(h, 40, UI.WHITE)
		h.time:SetPoint("TOPLEFT", 14, -60)
		h.pill = UI.Pill(h, 26, UI.GREEN, 1)
		h.pill:SetWidth(78)
		h.pill:SetPoint("TOPRIGHT", -14, -68)
		h.pillText = UI.Text(h.pill, 16, UI.WHITE, "CENTER")
		h.pillText:SetPoint("CENTER")
		h.bestText = UI.Text(h, 13, UI.MUTED, "RIGHT")
		h.bestText:SetPoint("TOPRIGHT", -16, -74)

		-- row 3: progress over all checkpoints
		h.track = UI.Pill(h, 6, { 1, 1, 1 }, 0.12)
		h.track:SetWidth(CARD_W - 28)
		h.track:SetPoint("BOTTOMLEFT", 14, 14)
		h.fill = UI.Pill(h, 6, UI.YELLOW, 1)
		h.fill:SetPoint("LEFT", h.track, "LEFT")
		h.fill:SetWidth(6)
		h.lap = UI.Text(h, 12, UI.MUTED, "RIGHT")
		h.lap:SetPoint("BOTTOMRIGHT", h.track, "TOPRIGHT", 0, 4)

		-- close
		local x = CreateFrame("Button", nil, h)
		x:SetSize(18, 18)
		x:SetPoint("TOPRIGHT", -8, -8)
		local xt = UI.Text(x, 16, UI.MUTED, "CENTER")
		xt:SetPoint("CENTER")
		xt:SetText("x")
		x:SetScript("OnClick", function() R:Stop() end)
		x:SetScript("OnEnter", function() xt:SetTextColor(1, 1, 1) end)
		x:SetScript("OnLeave", function() xt:SetTextColor(UI.MUTED[1], UI.MUTED[2], UI.MUTED[3]) end)

		h.again = pillButton(h, T["Race again"], 140, function() local s = R.stage; R:Stop(true); R:Start(s) end)
		h.again:SetPoint("TOP", h, "BOTTOM", 0, -6)
		h.again:Hide()
		h.flash = UI.Text(UIParent, 44, UI.WHITE, "CENTER", "OUTLINE")
		h.flash:SetPoint("CENTER", UIParent, "CENTER", 0, 170)
		h.flash:Hide()
		h:SetScript("OnUpdate", function(_, dt) R:Update(); R:UpdateHUD(dt) end)
	end
	h.ease = {}
	h:Show()
	self:UpdateHUD(0)
end

function R:Flash(text, color)
	local f = self.hud and self.hud.flash
	if not f then return end
	f:SetText(text)
	f:SetTextColor(color[1], color[2], color[3])
	f:SetAlpha(1)
	f:Show()
	self.flashAt = GetTime()
end

function R:UpdateHUD(dt)
	local h = self.hud
	if not h or not self.stage then return end
	dt = dt or 0.016
	local e = h.ease
	local stage = self.stage
	local now = GetTime()
	if self.flashAt then
		local age = now - self.flashAt
		if age > 2.5 then h.flash:Hide() else h.flash:SetAlpha(math.min(1, (2.5 - age) * 2)) end
	end

	h.time:SetText(A.FormatTime(self:Elapsed()))
	local total = #self.seq - 1
	local done = self.state == "finished" and total or math.max(0, self.next - 2)
	if self.state == "approach" then done = 0 end
	e.fill = UI.Ease(e.fill, total > 0 and done / total or 0, dt, 8)
	h.fill:SetWidth(math.max(6, (CARD_W - 28) * e.fill))
	if stage.type == "circuit" then
		local n = #stage.gates
		local lapsDone = self.state == "finished" and stage.laps or math.min(stage.laps, math.floor(math.max(0, self.next - 2) / n) + 1)
		h.lap:SetText(T["Lap %d/%d"]:format(lapsDone, stage.laps))
	else
		h.lap:SetText(T["Checkpoint %d of %d"]:format(done, total))
	end

	if self.state == "finished" then
		local d, c = A.FormatDelta(self.result.delta)
		h.what:SetText(self.result.newBest and T["NEW BEST"] or T["FINISH"])
		h.what:SetTextColor(UI.GREEN[1], UI.GREEN[2], UI.GREEN[3])
		h.sub:SetText(stage.name)
		h.dist:SetText("")
		h.dial:SetVertexColor(UI.GREEN[1], UI.GREEN[2], UI.GREEN[3])
		h.arrow:SetRotation(0)
		h.fill:SetColor(UI.GREEN, 1)
		h.pill:Show(); h.pill:SetColor(c, 1); h.pillText:SetText(d); h.bestText:Hide()
		h.again:Show()
		if now - (self.finishedAt or now) > 20 then self:Stop(true) end
		return
	end
	h.again:Hide()
	h.what:SetTextColor(UI.YELLOW[1], UI.YELLOW[2], UI.YELLOW[3])
	h.dial:SetVertexColor(UI.YELLOW[1], UI.YELLOW[2], UI.YELLOW[3])
	h.fill:SetColor(UI.YELLOW, 1)

	-- split pill for a few seconds after each gate, otherwise your best time
	local split = self.lastSplit
	if split and now - split.at < 5 then
		local d, c = A.FormatDelta(split.delta)
		h.pill:Show(); h.pill:SetColor(c, 1); h.pillText:SetText(d)
		h.pill:SetAlpha(math.min(1, (5 - (now - split.at)) * 2))
		h.bestText:Hide()
	else
		h.pill:Hide()
		h.bestText:Show()
		h.bestText:SetText(self.best and T["Best: %s"]:format(A.FormatTime(self.best.time)) or "")
	end

	local g, i = self:NextGate()
	local px, py = position()
	if self.state == "approach" then
		h.what:SetText("START")
		h.sub:SetText(stage.name)
	else
		h.what:SetText(i == #self.seq and "FINISH" or ("CP " .. (i - 1)))
		h.sub:SetText(stage.name)
	end
	if g and px then
		local dist = math.sqrt((g.x - px) ^ 2 + (g.y - py) ^ 2)
		e.dist = UI.Ease(e.dist, dist, dt, 10)
		h.dist:SetText(T["%d yd"]:format(round(e.dist)))
		local f = GetPlayerFacing and GetPlayerFacing()
		if f then
			local b = math.atan2(g.y - py, g.x - px) - f -- 0 ahead, positive left
			e.angle = UI.EaseAngle(e.angle, b, dt, 14)
			h.arrow:SetRotation(e.angle)
		end
	end
end

local function label(parent, template, justify)
	local f = parent:CreateFontString(nil, "OVERLAY", template)
	f:SetJustifyH(justify or "CENTER")
	return f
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
