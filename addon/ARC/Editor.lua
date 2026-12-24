-- ARC stage editor. New checkpoint: the gate stands where you stand, across the way you face
-- (you run through it the way you look). Mouse wheel sets its width, both sides alike; middle
-- click sets it. The way you walk between gates becomes the racing line. Finish as Circuit
-- (closes back to gate 1), Sprint or Special Stage.
--
-- World coordinates: UnitPosition gives (y, x) in yards; x points north, y points west.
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

local function position()
	local y, x, _, instance = UnitPosition("player")
	if not y then return end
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

-- Editing state ------------------------------------------------------------------------------

function E:Start()
	local x, y, instance = position()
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
	self:ShowPanel()
	self:Refresh()
end

function E:Stop()
	self:EndPlacing()
	self.active = false
	if self.panel then self.panel:Hide() end
end

-- the gate as it would be set now
function E:Preview()
	local x, y = position()
	if not x then return end
	local angle = facing() or 0
	return { x = x, y = y, angle = wrap(angle), width = self.width }
end

-- New checkpoint: while placing, the mouse wheel sets the width and the middle mouse button
-- sets the gate. Override bindings only last while placing; left and right mouse stay as they are.
local holder -- owner of the override bindings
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
	self:Refresh()
end

function E:EndPlacing()
	if holder and not (InCombatLockdown and InCombatLockdown()) then
		ClearOverrideBindings(holder)
	end
	self.placing = false
end

function E:TogglePlacing()
	if self.placing then self:EndPlacing(); self:Refresh() else self:BeginPlacing() end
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
	g.x = math.floor(g.x * 10 + 0.5) / 10
	g.y = math.floor(g.y * 10 + 0.5) / 10
	g.angle = math.floor(g.angle * 1000 + 0.5) / 1000
	table.insert(self.gates, g)
	table.insert(self.line, { g.x, g.y, #self.gates }) -- third value: this point is a gate
	self:EndPlacing()
	self:Refresh()
end

function E:Undo()
	if not self.active or #self.gates == 0 then return end
	table.remove(self.gates)
	-- drop the racing line back to the gate before
	while #self.line > 0 do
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
		table.insert(self.line, { math.floor(x * 10 + 0.5) / 10, math.floor(y * 10 + 0.5) / 10 })
	end
end

function E:Finish(kind)
	if not self.active then return end
	if #self.gates < MIN_GATES[kind] then
		A.say(T["%s needs at least %d gates."], TYPE_NAME[kind], MIN_GATES[kind])
		return
	end
	-- the racing line ends at the last gate; a circuit closes back to gate 1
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

local MAP = 220 -- size of the top-down preview in pixels
local YELLOW, DARK, WHITE, BLUE = { 1, 0.82, 0.29 }, { 0.11, 0.14, 0.12 }, { 0.97, 0.96, 0.92 }, { 0.37, 0.64, 0.88 }

local function button(parent, text, width, onClick)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(width, 22)
	b:SetText(text)
	b:SetScript("OnClick", onClick)
	return b
end

function E:ShowPanel()
	if self.panel then
		self.panel.name:SetText("")
		self.panel:Show()
		return
	end
	local p = CreateFrame("Frame", "ARC_EditorPanel", UIParent)
	self.panel = p
	p:SetSize(MAP + 24, MAP + 196)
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
	bg:SetColorTexture(DARK[1], DARK[2], DARK[3], 0.92)
	local band = p:CreateTexture(nil, "BORDER")
	band:SetPoint("TOPLEFT")
	band:SetPoint("TOPRIGHT")
	band:SetHeight(4)
	band:SetColorTexture(YELLOW[1], YELLOW[2], YELLOW[3], 1)

	local title = p:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 12, -12)
	title:SetText("ARC  " .. T["Stage Editor"])

	local hint = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	hint:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
	hint:SetWidth(MAP)
	hint:SetJustifyH("LEFT")
	hint:SetText(T["Stand where the gate goes and face the way through. Mouse wheel: width. Middle click: set."])

	local name = CreateFrame("EditBox", nil, p, "InputBoxTemplate")
	name:SetSize(MAP - 6, 20)
	name:SetPoint("TOPLEFT", hint, "BOTTOMLEFT", 4, -6)
	name:SetAutoFocus(false)
	name:SetMaxLetters(40)
	name:SetScript("OnEscapePressed", name.ClearFocus)
	name:SetScript("OnEnterPressed", name.ClearFocus)
	p.name = name

	-- top-down preview, north is up
	local map = CreateFrame("Frame", nil, p)
	map:SetSize(MAP, MAP)
	map:SetPoint("TOP", 0, -78)
	local mbg = map:CreateTexture(nil, "BACKGROUND")
	mbg:SetAllPoints()
	mbg:SetColorTexture(0, 0, 0, 0.35)
	p.map = map
	p.lines = {}

	local info = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	info:SetPoint("TOPLEFT", map, "BOTTOMLEFT", 0, -6)
	info:SetWidth(MAP)
	info:SetJustifyH("LEFT")
	p.info = info

	local new = button(p, T["New checkpoint"], MAP - 34, function() E:TogglePlacing() end)
	new:SetPoint("TOPLEFT", info, "BOTTOMLEFT", 0, -6)
	p.new = new
	local undo = button(p, "x", 30, function() E:Undo() end)
	undo:SetPoint("LEFT", new, "RIGHT", 4, 0)

	local circuit = button(p, T["Close circuit"], MAP, function() E:Finish("circuit") end)
	circuit:SetPoint("TOPLEFT", new, "BOTTOMLEFT", 0, -8)
	local sprint = button(p, T["Finish sprint"], MAP / 2 - 2, function() E:Finish("sprint") end)
	sprint:SetPoint("TOPLEFT", circuit, "BOTTOMLEFT", 0, -4)
	local special = button(p, T["Finish special stage"], MAP / 2 - 2, function() E:Finish("special") end)
	special:SetPoint("LEFT", sprint, "RIGHT", 4, 0)
	local cancel = button(p, T["Cancel"], MAP, function() E:Cancel() end)
	cancel:SetPoint("TOPLEFT", sprint, "BOTTOMLEFT", 0, -4)
	p.circuit, p.sprint, p.special = circuit, sprint, special

	local elapsed = 0
	p:SetScript("OnUpdate", function(_, dt)
		elapsed = elapsed + dt
		if elapsed < 0.1 then return end
		elapsed = 0
		E:Track()
		E:Refresh()
	end)
end

local function getLine(p, i)
	local l = p.lines[i]
	if not l then
		l = p.map:CreateLine(nil, "ARTWORK")
		p.lines[i] = l
	end
	l:Show()
	return l
end

-- draws the preview: racing line, gates, the gate you are about to set
function E:Refresh()
	local p = self.panel
	if not self.active or not p or not p:IsShown() then return end
	local preview = self:Preview()
	if not preview then return end

	-- fit everything into the map, the player in the middle
	local cx, cy = preview.x, preview.y
	local range = 40
	for _, g in ipairs(self.gates) do
		range = math.max(range, dist(g.x, g.y, cx, cy) + 10)
	end
	local k = (MAP / 2 - 6) / range
	local function at(x, y) return -(y - cy) * k, (x - cx) * k end

	local n = 0
	local function draw(ax, ay, bx, by, color, alpha, thick)
		n = n + 1
		local l = getLine(p, n)
		local x1, y1 = at(ax, ay)
		local x2, y2 = at(bx, by)
		l:SetStartPoint("CENTER", p.map, x1, y1)
		l:SetEndPoint("CENTER", p.map, x2, y2)
		l:SetColorTexture(color[1], color[2], color[3], alpha)
		l:SetThickness(thick)
	end
	local function gate(g, color, alpha)
		local hx, hy = -math.sin(g.angle) * g.width / 2, math.cos(g.angle) * g.width / 2
		draw(g.x - hx, g.y - hy, g.x + hx, g.y + hy, color, alpha, 3)
		local fx, fy = math.cos(g.angle) * 4, math.sin(g.angle) * 4 -- arrow: the way through
		draw(g.x, g.y, g.x + fx, g.y + fy, color, alpha, 2)
	end

	for i = 2, #self.line do
		local a, b = self.line[i - 1], self.line[i]
		draw(a[1], a[2], b[1], b[2], BLUE, 0.9, 2)
	end
	if #self.gates >= 3 then -- how a circuit would close
		local last, first = self.gates[#self.gates], self.gates[1]
		draw(last.x, last.y, first.x, first.y, WHITE, 0.25, 1)
	end
	for i, g in ipairs(self.gates) do
		gate(g, i == 1 and WHITE or YELLOW, 1)
	end
	if self.placing then gate(preview, YELLOW, 0.45 + 0.35 * math.abs(math.sin(GetTime() * 4))) end
	-- you: a small arrow in the middle
	local fx, fy = math.cos(preview.angle) * 3, math.sin(preview.angle) * 3
	draw(preview.x - fx, preview.y - fy, preview.x + fx, preview.y + fy, WHITE, 0.9, 2)
	for i = n + 1, #p.lines do p.lines[i]:Hide() end

	local deg = math.floor(math.deg(preview.angle) + 0.5) % 360
	p.info:SetText(T["Gates: %d"]:format(#self.gates) .. "   " .. T["Angle: %d°"]:format(deg)
		.. "   " .. T["Width: %d yd"]:format(math.floor(self.width + 0.5))
		.. "\n" .. T["Racing line: %d yd"]:format(math.floor(lineLength(self.line) + 0.5)))
	p.new:SetText(self.placing and T["Cancel checkpoint"] or T["New checkpoint"])
	p.circuit:SetEnabled(#self.gates >= MIN_GATES.circuit)
	p.sprint:SetEnabled(#self.gates >= MIN_GATES.sprint)
	p.special:SetEnabled(#self.gates >= MIN_GATES.special)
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
