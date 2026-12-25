-- ARC stage editor.
-- "New checkpoint": the gate stands where you stand, across the way you face, so you run
-- through it the way you look. Mouse wheel sets its width (both sides alike), middle click
-- sets it. The way you walk between gates becomes the racing line. The first gate is the
-- start, the last gate you set is the finish; a circuit runs from the last gate back to gate 1.
--
-- World coordinates in yards: x points north, y points west (UnitPosition returns x first).
-- Gate angle = direction of travel through the gate, like GetPlayerFacing: 0 = north,
-- counter-clockwise (towards west) is positive.
local _, A = ...
local T = A.T

local E = {}
A.Editor = E

local GATE_WIDTH = 10        -- yards, default
local MIN_WIDTH, MAX_WIDTH = 4, 40
local LINE_STEP = 2          -- record a racing line point every 2 yards
local MIN_GATES = { circuit = 3, sprint = 2, special = 2 }
local TYPE_NAME = { circuit = "Circuit", sprint = "Sprint", special = "Special Stage" }
A.STAGE_TYPE_NAME = TYPE_NAME
A.STAGE_FORMAT = 2           -- 1: north and west were swapped (first 0.0.2 test build)

local function position()
	local x, y, _, instance = UnitPosition("player")
	if not x then return end
	return x, y, instance
end

local function facing()
	return GetPlayerFacing and GetPlayerFacing() or nil
end

local function wrap(a)
	local tau = 2 * math.pi
	a = a % tau
	if a < 0 then a = a + tau end
	return a
end

local function dist(ax, ay, bx, by)
	local dx, dy = ax - bx, ay - by
	return math.sqrt(dx * dx + dy * dy)
end

local function lineLength(line)
	local total = 0
	for i = 2, #line do
		total = total + dist(line[i - 1][1], line[i - 1][2], line[i][1], line[i][2])
	end
	return total
end
E.lineLength = lineLength

local function round(v) return math.floor(v + 0.5) end

local function sound(kit)
	if PlaySound and SOUNDKIT and SOUNDKIT[kit] then PlaySound(SOUNDKIT[kit]) end
end

-- Editing state ------------------------------------------------------------------------------

function E:Start()
	local x, _, instance = position()
	if not x then
		A.say(T["Your position is not available here."])
		return
	end
	self.active = true
	self.instance = instance
	self.gates = {}
	self.line = {}
	self.width = GATE_WIDTH
	self.placing = false
	self.zoom = nil
	if A.World then A.World:Begin() end -- gates and the gate you place, drawn in the world
	self:ShowPanel()
	self:Refresh()
end

function E:Stop()
	self:EndPlacing()
	self.active = false
	if A.World and not (A.Race and A.Race.state) then A.World:End() end
	if self.panel then self.panel:Hide() end
end

-- the gate as it would be set now: where you stand, across the way you face
function E:Preview()
	local x, y = position()
	if not x then return end
	return { x = x, y = y, angle = wrap(facing() or 0), width = self.width }
end

-- While placing, the mouse wheel sets the width and the middle mouse button sets the gate.
-- These override bindings last only while placing; left and right mouse stay as they are.
local holder
local function hiddenButton(name, onClick)
	local b = CreateFrame("Button", name, UIParent)
	b:Hide()
	b:SetScript("OnClick", onClick)
	return b
end

function E:BeginPlacing()
	if not self.active or self.placing then return end
	if InCombatLockdown and InCombatLockdown() then
		A.say(T["Not possible in combat."])
		return
	end
	if not holder then
		holder = CreateFrame("Frame", nil, UIParent)
		hiddenButton("ARC_GateSet", function() E:SetGate() end)
		hiddenButton("ARC_GateWider", function() E:Widen(1) end)
		hiddenButton("ARC_GateNarrower", function() E:Widen(-1) end)
	end
	SetOverrideBindingClick(holder, true, "BUTTON3", "ARC_GateSet")
	SetOverrideBindingClick(holder, true, "MOUSEWHEELUP", "ARC_GateWider")
	SetOverrideBindingClick(holder, true, "MOUSEWHEELDOWN", "ARC_GateNarrower")
	self.placing = true
	sound("IG_MAINMENU_OPTION_CHECKBOX_ON")
	self:Refresh()
end

function E:EndPlacing()
	if holder and not (InCombatLockdown and InCombatLockdown()) then
		ClearOverrideBindings(holder)
	end
	self.placing = false
	if self.banner then self.banner:Hide() end
end

function E:TogglePlacing()
	if self.placing then
		self:EndPlacing()
		self:Refresh()
	else
		self:BeginPlacing()
	end
end

function E:Widen(direction)
	if not self.active then return end
	self.width = math.max(MIN_WIDTH, math.min(MAX_WIDTH, self.width + direction))
	self:Refresh()
end

function E:SetGate()
	if not self.active or not self.placing then return end
	local g = self:Preview()
	if not g then return end
	g.x = round(g.x * 10) / 10
	g.y = round(g.y * 10) / 10
	g.angle = round(g.angle * 1000) / 1000
	table.insert(self.gates, g)
	table.insert(self.line, { g.x, g.y, #self.gates }) -- third value: this point is a gate
	self:EndPlacing()
	sound("UI_EPICLOOT_TOAST")
	if #self.gates == 1 then A.say(T["Start gate set."]) else A.say(T["Gate %d set."], #self.gates) end
	self:Refresh()
end

function E:Undo()
	if not self.active or #self.gates == 0 then return end
	table.remove(self.gates)
	while #self.line > 0 do -- drop the racing line back to the gate before
		local p = table.remove(self.line)
		if p[3] then break end
	end
	if #self.gates > 0 then
		local last = self.gates[#self.gates]
		table.insert(self.line, { last.x, last.y, #self.gates })
	end
	self:Refresh()
end

-- called often: extends the racing line while you walk
function E:Track()
	if not self.active or #self.gates == 0 then return end
	local x, y = position()
	if not x then return end
	local last = self.line[#self.line]
	if dist(x, y, last[1], last[2]) >= LINE_STEP then
		table.insert(self.line, { round(x * 10) / 10, round(y * 10) / 10 })
	end
end

function E:Finish(kind)
	if not self.active then return end
	if #self.gates < MIN_GATES[kind] then
		A.say(T["%s needs at least %d gates."], TYPE_NAME[kind], MIN_GATES[kind])
		return
	end
	-- the last gate you set is the finish: the racing line ends there (a circuit closes to gate 1)
	local line = {}
	for _, p in ipairs(self.line) do
		table.insert(line, { p[1], p[2] })
		if p[3] == #self.gates then break end
	end
	if kind == "circuit" then
		table.insert(line, { self.gates[1].x, self.gates[1].y })
	end
	local db = A.db.stages
	local n = 1
	for _ in pairs(db) do n = n + 1 end
	local name = self.panel and self.panel.name:GetText() or ""
	name = name:gsub("^%s+", ""):gsub("%s+$", "")
	if name == "" then name = ("My Stage %d"):format(n) end
	local id = ("u%d-%d"):format(time(), math.random(1000, 9999))
	db[id] = {
		id = id,
		format = A.STAGE_FORMAT,
		name = name,
		type = kind,
		laps = kind == "circuit" and 2 or 1,
		instance = self.instance,
		gates = self.gates,
		line = kind ~= "special" and line or nil, -- a special stage has no set line
		created = time(),
	}
	A.say(T["Saved: %s (%s, %d gates)."], name, TYPE_NAME[kind], #self.gates)
	self:Stop()
	return db[id]
end

function E:Cancel()
	if not self.active then return end
	self:Stop()
	A.say(T["Editor closed without saving."])
end

-- Key binding (Bindings.xml): start a new checkpoint without clicking the panel
function ARC_Editor_NewGate() E:TogglePlacing() end

-- Panel --------------------------------------------------------------------------------------

local MAP = 240 -- size of the top-down preview in pixels
local YELLOW, DARK, WHITE, BLUE = { 1, 0.82, 0.29 }, { 0.11, 0.14, 0.12 }, { 0.97, 0.96, 0.92 }, { 0.37, 0.64, 0.88 }

local function button(parent, text, width, onClick, tip)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(width, 22)
	b:SetText(text)
	b:SetScript("OnClick", onClick)
	if tip then
		b:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText(tip, 1, 1, 1, 1, true)
			GameTooltip:Show()
		end)
		b:SetScript("OnLeave", function() GameTooltip:Hide() end)
	end
	return b
end

local function label(parent, template, text)
	local f = parent:CreateFontString(nil, "OVERLAY", template)
	f:SetJustifyH("LEFT")
	if text then f:SetText(text) end
	return f
end

function E:ShowPanel()
	if self.panel then
		self.panel.name:SetText("")
		self.panel:Show()
		return
	end
	local p = CreateFrame("Frame", "ARC_EditorPanel", UIParent)
	self.panel = p
	p:SetSize(MAP + 24, MAP + 310)
	p:SetPoint("RIGHT", UIParent, "RIGHT", -40, 0)
	p:SetFrameStrata("MEDIUM")
	p:SetMovable(true)
	p:EnableMouse(true)
	p:RegisterForDrag("LeftButton")
	p:SetScript("OnDragStart", p.StartMoving)
	p:SetScript("OnDragStop", p.StopMovingOrSizing)
	p:SetClampedToScreen(true)

	local bg = p:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(DARK[1], DARK[2], DARK[3], 0.94)
	local band = p:CreateTexture(nil, "BORDER")
	band:SetPoint("TOPLEFT")
	band:SetPoint("TOPRIGHT")
	band:SetHeight(4)
	band:SetColorTexture(YELLOW[1], YELLOW[2], YELLOW[3], 1)

	local title = label(p, "GameFontNormalLarge", "ARC  " .. T["Stage Editor"])
	title:SetPoint("TOPLEFT", 12, -12)

	-- name of the stage
	local nameLabel = label(p, "GameFontNormalSmall", T["Stage name"])
	nameLabel:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -10)
	local name = CreateFrame("EditBox", nil, p, "InputBoxTemplate")
	name:SetSize(MAP - 6, 20)
	name:SetPoint("TOPLEFT", nameLabel, "BOTTOMLEFT", 4, -2)
	name:SetAutoFocus(false)
	name:SetMaxLetters(40)
	name:SetScript("OnEscapePressed", name.ClearFocus)
	name:SetScript("OnEnterPressed", name.ClearFocus)
	p.name = name

	-- what to do now
	local step = label(p, "GameFontHighlight")
	step:SetPoint("TOPLEFT", name, "BOTTOMLEFT", -4, -10)
	step:SetWidth(MAP)
	p.step = step

	-- top-down preview on the zone map, north up
	local map = CreateFrame("Frame", nil, p)
	map:SetSize(MAP, MAP)
	map:SetPoint("TOP", 0, -120)
	map:SetClipsChildren(true)
	map:EnableMouseWheel(true)
	map:SetScript("OnMouseWheel", function(_, delta) -- zoom the preview
		E.zoom = math.max(20, math.min(400, (E.zoom or E.autoRange or 50) * (delta > 0 and 0.8 or 1.25)))
		E:Refresh()
	end)
	local mbg = map:CreateTexture(nil, "BACKGROUND", nil, -8)
	mbg:SetAllPoints()
	mbg:SetColorTexture(0.05, 0.06, 0.05, 1)
	local shade = map:CreateTexture(nil, "BORDER")
	shade:SetAllPoints()
	shade:SetColorTexture(0, 0, 0, 0.25)
	p.map = map
	p.tiles, p.lines, p.marks = {}, {}, {}
	local north = label(p, "GameFontNormalSmall", "N")
	north:SetPoint("TOP", map, "TOP", 0, -3)

	local info = label(p, "GameFontHighlightSmall")
	info:SetPoint("TOPLEFT", map, "BOTTOMLEFT", 0, -6)
	info:SetWidth(MAP)
	p.info = info

	local new = button(p, T["New checkpoint"], MAP * 0.6, function() E:TogglePlacing() end)
	new:SetPoint("TOPLEFT", info, "BOTTOMLEFT", 0, -8)
	p.new = new
	local undo = button(p, T["Undo last gate"], MAP * 0.4 - 4, function() E:Undo() end,
		T["Removes the last gate you set, and the racing line since then."])
	undo:SetPoint("LEFT", new, "RIGHT", 4, 0)
	p.undo = undo

	local finishLabel = label(p, "GameFontNormalSmall", T["Save the stage - the last gate you set is the finish:"])
	finishLabel:SetPoint("TOPLEFT", new, "BOTTOMLEFT", 0, -12)
	finishLabel:SetWidth(MAP)
	local circuit = button(p, "Circuit " .. T["(back to gate 1)"], MAP, function() E:Finish("circuit") end,
		T["Laps: from the last gate back through gate 1. At least 3 gates."])
	circuit:SetPoint("TOPLEFT", finishLabel, "BOTTOMLEFT", 0, -4)
	local sprint = button(p, "Sprint", MAP / 2 - 2, function() E:Finish("sprint") end,
		T["From gate 1 to the last gate, once. At least 2 gates."])
	sprint:SetPoint("TOPLEFT", circuit, "BOTTOMLEFT", 0, -4)
	local special = button(p, "Special Stage", MAP / 2 - 2, function() E:Finish("special") end,
		T["Gates only, no racing line: players find their own way. At least 2 gates."])
	special:SetPoint("LEFT", sprint, "RIGHT", 4, 0)
	local cancel = button(p, T["Cancel"], MAP, function() E:Cancel() end)
	cancel:SetPoint("TOPLEFT", sprint, "BOTTOMLEFT", 0, -10)
	p.circuit, p.sprint, p.special = circuit, sprint, special

	local elapsed = 0
	p:SetScript("OnUpdate", function(_, dt)
		elapsed = elapsed + dt
		if elapsed < 0.05 then return end
		elapsed = 0
		E:Track()
		E:Refresh()
	end)
end

-- the big hint while placing: which gate, its width as a bar, what to press
function E:ShowBanner()
	local b = self.banner
	if not b then
		b = CreateFrame("Frame", "ARC_EditorBanner", UIParent)
		self.banner = b
		b:SetSize(440, 100)
		b:SetPoint("TOP", UIParent, "TOP", 0, -150)
		b:SetFrameStrata("HIGH")
		local bg = b:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints()
		bg:SetColorTexture(DARK[1], DARK[2], DARK[3], 0.8)
		b.title = label(b, "GameFontNormalLarge")
		b.title:SetPoint("TOP", 0, -10)
		b.title:SetJustifyH("CENTER")
		b.bar = b:CreateTexture(nil, "ARTWORK")
		b.bar:SetHeight(4)
		b.bar:SetPoint("CENTER", 0, -4)
		b.left = b:CreateTexture(nil, "ARTWORK")
		b.left:SetSize(4, 22)
		b.left:SetPoint("RIGHT", b.bar, "LEFT")
		b.right = b:CreateTexture(nil, "ARTWORK")
		b.right:SetSize(4, 22)
		b.right:SetPoint("LEFT", b.bar, "RIGHT")
		for _, t in ipairs({ b.bar, b.left, b.right }) do t:SetColorTexture(YELLOW[1], YELLOW[2], YELLOW[3], 1) end
		b.you = label(b, "GameFontHighlightSmall", "^")
		b.you:SetPoint("TOP", b.bar, "BOTTOM", 0, -1)
		b.width = label(b, "GameFontHighlight")
		b.width:SetPoint("BOTTOM", b.bar, "TOP", 0, 4)
		b.help = label(b, "GameFontHighlightSmall")
		b.help:SetPoint("BOTTOM", 0, 8)
		b.help:SetJustifyH("CENTER")
	end
	local n = #self.gates + 1
	b.title:SetText(n == 1 and T["Start gate"] or T["Checkpoint %d"]:format(n))
	b.bar:SetWidth(self.width * 8)
	b.width:SetText(T["%d yd wide"]:format(self.width))
	b.help:SetText(T["Mouse wheel: width   ·   MIDDLE CLICK: set the gate"])
	b:SetAlpha(0.75 + 0.25 * math.abs(math.sin(GetTime() * 3)))
	b:Show()
end

local function pooled(pool, make)
	return function(i)
		local o = pool[i]
		if not o then
			o = make()
			pool[i] = o
		end
		o:Show()
		return o
	end
end

-- zone map art behind the preview (the same pictures as the world map)
function E:DrawMapArt(k)
	local p = self.panel
	local ok, mapID = pcall(C_Map.GetBestMapForUnit, "player")
	local pos = ok and mapID and C_Map.GetPlayerMapPosition(mapID, "player")
	local layers = pos and C_Map.GetMapArtLayers(mapID)
	local layer = layers and layers[1]
	local w, h
	if layer then w, h = C_Map.GetMapWorldSize(mapID) end
	if not layer or not w or w == 0 then
		for _, t in ipairs(p.tiles) do t:Hide() end
		return
	end
	if p.artMap ~= mapID then
		p.artMap = mapID
		p.art = C_Map.GetMapArtLayerTextures(mapID, 1) or {}
	end
	local px, py = pos:GetXY()
	local cols = math.ceil(layer.layerWidth / layer.tileWidth)
	local tw, th = layer.tileWidth / layer.layerWidth * w * k, layer.tileHeight / layer.layerHeight * h * k
	local tile = pooled(p.tiles, function() return p.map:CreateTexture(nil, "BACKGROUND", nil, -6) end)
	local used = 0
	for i, file in ipairs(p.art) do
		local col, row = (i - 1) % cols, math.floor((i - 1) / cols)
		-- top-left corner of the tile in pixels from you (east = right, north = up)
		local sx = (col * layer.tileWidth / layer.layerWidth - px) * w * k
		local sy = -(row * layer.tileHeight / layer.layerHeight - py) * h * k
		if sx < MAP / 2 and sx + tw > -MAP / 2 and sy > -MAP / 2 and sy - th < MAP / 2 then
			used = used + 1
			local t = tile(used)
			t:SetTexture(file)
			t:SetSize(tw, th)
			t:ClearAllPoints()
			t:SetPoint("TOPLEFT", p.map, "CENTER", sx, sy)
		end
	end
	for i = used + 1, #p.tiles do p.tiles[i]:Hide() end
end

-- draws the preview: map, racing line, numbered gates, the gate you are about to set, you
function E:Refresh()
	local p = self.panel
	if not self.active or not p or not p:IsShown() then return end
	local me = self:Preview()
	if not me then return end

	local cx, cy = me.x, me.y
	local range = 40
	for _, g in ipairs(self.gates) do range = math.max(range, dist(g.x, g.y, cx, cy) + 12) end
	self.autoRange = range
	range = self.zoom or range
	local k = (MAP / 2 - 8) / range -- pixels per yard
	local function at(x, y) return -(y - cy) * k, (x - cx) * k end -- east = right, north = up

	if C_Map and C_Map.GetBestMapForUnit then self:DrawMapArt(k) end

	local lineAt = pooled(p.lines, function() return p.map:CreateLine(nil, "ARTWORK") end)
	local markAt = pooled(p.marks, function()
		local f = p.map:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		f:SetShadowOffset(1, -1)
		return f
	end)
	local n, m = 0, 0
	local function draw(ax, ay, bx, by, color, alpha, thick)
		n = n + 1
		local l = lineAt(n)
		local x1, y1 = at(ax, ay)
		local x2, y2 = at(bx, by)
		l:SetStartPoint("CENTER", p.map, x1, y1)
		l:SetEndPoint("CENTER", p.map, x2, y2)
		l:SetColorTexture(color[1], color[2], color[3], alpha)
		l:SetThickness(thick)
	end
	local function gate(g, color, alpha, text)
		local hx, hy = -math.sin(g.angle) * g.width / 2, math.cos(g.angle) * g.width / 2
		draw(g.x - hx, g.y - hy, g.x + hx, g.y + hy, color, alpha, 4)
		if text then
			m = m + 1
			local f = markAt(m)
			local sx, sy = at(g.x - math.cos(g.angle) * 6 / k * 2, g.y - math.sin(g.angle) * 6 / k * 2)
			f:ClearAllPoints()
			f:SetPoint("CENTER", p.map, "CENTER", sx, sy)
			f:SetText(text)
			f:SetTextColor(color[1], color[2], color[3])
		end
	end

	for i = 2, #self.line do
		local a, b = self.line[i - 1], self.line[i]
		draw(a[1], a[2], b[1], b[2], BLUE, 0.95, 3)
	end
	if #self.gates >= 3 then -- how a circuit would close
		local last, first = self.gates[#self.gates], self.gates[1]
		draw(last.x, last.y, first.x, first.y, WHITE, 0.3, 1)
	end
	for i, g in ipairs(self.gates) do
		gate(g, i == 1 and WHITE or YELLOW, 1, i == 1 and "S" or tostring(i))
	end
	if self.placing then
		gate(me, YELLOW, 0.5 + 0.4 * math.abs(math.sin(GetTime() * 5)), nil)
	end
	-- you: an arrow the way you face, the same size at any zoom
	local fx, fy = math.cos(me.angle), math.sin(me.angle)
	local lx, ly = -fy, fx
	local s = 7 / k
	draw(me.x - fx * s + lx * s * 0.7, me.y - fy * s + ly * s * 0.7, me.x + fx * s, me.y + fy * s, WHITE, 1, 2)
	draw(me.x - fx * s - lx * s * 0.7, me.y - fy * s - ly * s * 0.7, me.x + fx * s, me.y + fy * s, WHITE, 1, 2)
	for i = n + 1, #p.lines do p.lines[i]:Hide() end
	for i = m + 1, #p.marks do p.marks[i]:Hide() end

	-- texts
	local count = #self.gates
	if self.placing then
		p.step:SetText("|cffffd24a" .. T["Not set yet!"] .. "|r " .. T["Middle click sets the gate here. Mouse wheel: width."])
		self:ShowBanner()
	elseif count == 0 then
		p.step:SetText(T["Go to the start and click Set start gate."])
	elseif count == 1 then
		p.step:SetText(T["Start is set. Walk the route to the next gate, then New checkpoint."])
	else
		p.step:SetText(T["%d gates. Keep going, or save below: gate %d is the finish."]:format(count, count))
	end
	p.info:SetText(T["Gates: %d"]:format(count) .. "   ·   " .. T["Racing line: %d yd"]:format(round(lineLength(self.line)))
		.. "\n|cff999999" .. T["Mouse wheel over the map: zoom"] .. "|r")
	p.new:SetText(self.placing and T["Cancel checkpoint"] or (count == 0 and T["Set start gate"] or T["New checkpoint"]))
	p.undo:SetEnabled(count > 0)
	p.circuit:SetEnabled(count >= MIN_GATES.circuit and not self.placing)
	p.sprint:SetEnabled(count >= MIN_GATES.sprint and not self.placing)
	p.special:SetEnabled(count >= MIN_GATES.special and not self.placing)
end

-- Stage list ---------------------------------------------------------------------------------

function E:List()
	local list = {}
	for _, s in pairs(A.db.stages) do table.insert(list, s) end
	if #list == 0 then
		A.say(T["No stages yet. Create one with /rally edit."])
		return
	end
	table.sort(list, function(a, b) return (a.created or 0) < (b.created or 0) end)
	A.say(T["Your stages:"])
	for _, s in ipairs(list) do
		print(("  %s - %s, %d gates%s"):format(s.name, TYPE_NAME[s.type] or s.type, #s.gates,
			s.line and (", " .. math.floor(lineLength(s.line)) .. " yd") or ""))
	end
end

-- Stages saved by the first test build had north and west swapped: fix them once.
function E:Upgrade(stages)
	for _, s in pairs(stages) do
		if (s.format or 1) < 2 then
			for _, g in ipairs(s.gates or {}) do g.x, g.y = g.y, g.x end
			for _, pt in ipairs(s.line or {}) do pt[1], pt[2] = pt[2], pt[1] end
			s.format = 2
		end
	end
end
