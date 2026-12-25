-- ARC without slash commands:
--  * the stage card: when you come near the start of a stage, a card opens (like the event
--    cards in open-world racing games) with the stage, your best time and a Start button
--  * the ARC menu: from the addon button next to the minimap (or /rally menu)
local _, A = ...
local T = A.T

local U = {}
A.Menu = U

local NEAR, FAR = 25, 45 -- yards: the card opens within NEAR of a start, and may come back after FAR
local YELLOW, DARK = { 1, 0.82, 0.29 }, { 0.11, 0.14, 0.12 }

local function panel(name, w, h)
	local p = CreateFrame("Frame", name, UIParent)
	p:SetSize(w, h)
	p:SetFrameStrata("DIALOG")
	p:EnableMouse(true)
	p:SetMovable(true)
	p:RegisterForDrag("LeftButton")
	p:SetScript("OnDragStart", p.StartMoving)
	p:SetScript("OnDragStop", p.StopMovingOrSizing)
	p:SetClampedToScreen(true)
	local bg = p:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(DARK[1], DARK[2], DARK[3], 0.95)
	local band = p:CreateTexture(nil, "BORDER")
	band:SetPoint("TOPLEFT")
	band:SetPoint("TOPRIGHT")
	band:SetHeight(4)
	band:SetColorTexture(YELLOW[1], YELLOW[2], YELLOW[3], 1)
	local close = CreateFrame("Button", nil, p, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", 2, 2)
	p.close = close
	return p
end

local function text(parent, template, justify)
	local f = parent:CreateFontString(nil, "OVERLAY", template)
	f:SetJustifyH(justify or "LEFT")
	return f
end

local function button(parent, label, w, onClick)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(w, 24)
	b:SetText(label)
	b:SetScript("OnClick", onClick)
	return b
end

-- Stage card -----------------------------------------------------------------------------------

-- a waypoint on the stage's start, so you can find it
function U:Waypoint(stage)
	local g = stage.gates[1]
	local mapID = (WorldMapFrame and WorldMapFrame:IsShown() and WorldMapFrame:GetMapID())
		or (C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player"))
	local u, v = A.Map.ToMap(mapID, g.x, g.y)
	if not u or not (C_Map and C_Map.SetUserWaypoint and UiMapPoint) then return end
	C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, u, v))
	if C_SuperTrack then C_SuperTrack.SetSuperTrackedUserWaypoint(true) end
	A.say(T["Waypoint set: start of %s."], stage.name)
end

function U:ShowCard(stage, fromMap)
	local c = self.card
	if not c then
		c = panel("ARC_StageCard", 320, 190)
		self.card = c
		c.kind = text(c, "GameFontNormalSmall")
		c.kind:SetPoint("TOPLEFT", 14, -14)
		c.name = text(c, "GameFontNormalHuge")
		c.name:SetPoint("TOPLEFT", c.kind, "BOTTOMLEFT", 0, -4)
		c.name:SetWidth(272)
		c.info = text(c, "GameFontHighlight")
		c.info:SetPoint("TOPLEFT", c.name, "BOTTOMLEFT", 0, -8)
		c.info:SetWidth(272)
		c.best = text(c, "GameFontNormalLarge")
		c.best:SetPoint("TOPLEFT", c.info, "BOTTOMLEFT", 0, -10)
		c.start = button(c, T["Start"], 110, function()
			c:Hide()
			if WorldMapFrame and WorldMapFrame:IsShown() and HideUIPanel then HideUIPanel(WorldMapFrame) end
			A.Race:Start(c.stage)
		end)
		c.start:SetPoint("BOTTOMLEFT", 14, 14)
		c.way = button(c, T["Waypoint"], 100, function() U:Waypoint(c.stage) end)
		c.way:SetPoint("LEFT", c.start, "RIGHT", 6, 0)
		c.later = button(c, T["Later"], 74, function()
			c:Hide()
		end)
		c.later:SetPoint("BOTTOMRIGHT", -14, 14)
		c.close:SetScript("OnClick", function() c:Hide() end)
	end
	c.stage = stage
	c:ClearAllPoints()
	if fromMap and WorldMapFrame and WorldMapFrame:IsShown() then
		c:SetFrameStrata("FULLSCREEN_DIALOG")
		c:SetPoint("BOTTOMRIGHT", WorldMapFrame, "BOTTOMRIGHT", -20, 40)
	else
		c:SetFrameStrata("DIALOG")
		c:SetPoint("RIGHT", UIParent, "RIGHT", -120, 60)
	end
	c.kind:SetText((A.STAGE_TYPE_NAME[stage.type] or stage.type):upper())
	c.name:SetText(stage.name)
	local len = stage.line and A.Editor.lineLength(stage.line) or 0
	local parts = { ("%d %s"):format(#stage.gates, T["gates"]) }
	if stage.type == "circuit" then table.insert(parts, T["%d laps"]:format(stage.laps or 1)) end
	if len > 0 then table.insert(parts, T["%d yd"]:format(math.floor(len + 0.5))) end
	c.info:SetText(table.concat(parts, "  ·  "))
	local best = A.Race:Best(stage)
	c.best:SetText(best and T["Your best: %s"]:format(A.FormatTime(best.time)) or T["No time yet - set the first one!"])
	c:Show()
	if not fromMap and PlaySound and SOUNDKIT and SOUNDKIT.IG_QUEST_LIST_OPEN then PlaySound(SOUNDKIT.IG_QUEST_LIST_OPEN) end
end

-- every half second: are you near the start of a stage?
function U:CheckNearby()
	if not A.db or A.db.settings.cards == false then return end
	if (A.Race and A.Race.state) or (A.Editor and A.Editor.active) then
		if self.card then self.card:Hide() end
		return
	end
	local x, y, _, instance = UnitPosition("player")
	if not x then return end
	self.dismissed = self.dismissed or {}
	local nearest, nd
	for id, s in pairs(A.db.stages) do
		local g = s.gates and s.gates[1]
		if g and (not s.instance or s.instance == instance) then
			local d = math.sqrt((g.x - x) ^ 2 + (g.y - y) ^ 2)
			if d > FAR then self.dismissed[id] = nil end -- you left: the card may come again
			if d <= NEAR and (not nd or d < nd) then nearest, nd = s, d end
		end
	end
	local c = self.card
	if nearest then
		if not (c and c:IsShown() and c.stage == nearest) and not self.dismissed[nearest.id] then
			self.dismissed[nearest.id] = true -- once per visit
			self:ShowCard(nearest)
		end
	elseif c and c:IsShown() then
		c:Hide()
	end
end

-- ARC menu -------------------------------------------------------------------------------------

function U:ShowMenu()
	local m = self.menu
	if not m then
		m = panel("ARC_Menu", 240, 320)
		self.menu = m
		m:SetPoint("CENTER", UIParent, "CENTER", 0, 80)
		local title = text(m, "GameFontNormalLarge")
		title:SetPoint("TOPLEFT", 14, -14)
		title:SetText("ARC")
		local sub = text(m, "GameFontHighlightSmall")
		sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -2)
		sub:SetText("Azeroth Rally Championship " .. A.VERSION)
		local race = button(m, T["Race a stage"], 212, function() m:Hide(); A.Race:ShowList() end)
		race:SetPoint("TOPLEFT", 14, -58)
		local edit = button(m, T["Stage Editor"], 212, function() m:Hide(); A.Editor:Start() end)
		local map = button(m, T["Stages on the map"], 212, function()
			m:Hide()
			if ToggleWorldMap then ToggleWorldMap() end
		end)
		map:SetPoint("TOPLEFT", 14, -58)
		race:ClearAllPoints()
		race:SetPoint("TOPLEFT", map, "BOTTOMLEFT", 0, -6)
		edit:SetPoint("TOPLEFT", race, "BOTTOMLEFT", 0, -6)
		m.checks = {}
		local function check(key, label, anchor)
			local cb = CreateFrame("CheckButton", nil, m, "UICheckButtonTemplate")
			cb:SetSize(24, 24)
			cb:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -4)
			local l = text(m, "GameFontHighlight")
			l:SetPoint("LEFT", cb, "RIGHT", 2, 0)
			l:SetText(label)
			cb:SetScript("OnClick", function(self) A.db.settings[key] = self:GetChecked() and true or false end)
			cb.key = key
			table.insert(m.checks, cb)
			return cb
		end
		local c1 = check("trailView", "Trail View", edit)
		c1:SetPoint("TOPLEFT", edit, "BOTTOMLEFT", 0, -12)
		local c2 = check("world", T["Drawing in the world"], c1)
		local c3 = check("minimap", T["Racing line on the minimap"], c2)
		local c4 = check("cards", T["Stage card at the start"], c3)
		local thanks = text(m, "GameFontDisableSmall")
		thanks:SetPoint("TOPLEFT", c4, "BOTTOMLEFT", 2, -10)
		thanks:SetWidth(212)
		thanks:SetText(T["Drawing on the ground thanks to Drawcraft's camera tracker. Thank you, Drawcraft!"])
	end
	for _, cb in ipairs(m.checks) do cb:SetChecked(A.db.settings[cb.key] ~= false and (cb.key ~= "trailView" or A.db.settings.trailView)) end
	m:Show()
end

function U:Init()
	local t = 0
	local f = CreateFrame("Frame")
	f:SetScript("OnUpdate", function(_, dt)
		t = t + dt
		if t < 0.5 then return end
		t = 0
		U:CheckNearby()
	end)
end
