-- ARC on the world map (where are the stages?):
--  * a pin with the ARC logo at the start of every stage on the map you look at
--  * hover: name, type and best time; click: the stage card with Start and Waypoint
--  * the selected stage's route drawn on the map
--  * the Cup panel at the map's right edge: the stages of this map with their best times;
--    collapsed it is a small tab and the pins go away
-- Also: start markers of nearby stages on the minimap (see Minimap.lua).
local _, A = ...
local T = A.T

local P = {}
A.Map = P

local YELLOW, DARK, WHITE, BLUE = { 1, 0.82, 0.29 }, { 0.11, 0.14, 0.12 }, { 0.97, 0.96, 0.92 }, { 0.37, 0.64, 0.88 }
local LOGO = "Interface\\AddOns\\ARC\\Media\\logo.tga"

-- world (x north, y west, yards) to a map's 0..1 position -------------------------------------
local corners, swap = {}, nil
function P.ToMap(mapID, x, y)
	if not (C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D) or not mapID then return end
	local c = corners[mapID]
	if c == nil then
		local _, p0 = C_Map.GetWorldPosFromMapPos(mapID, CreateVector2D(0, 0))
		local _, p1 = C_Map.GetWorldPosFromMapPos(mapID, CreateVector2D(1, 1))
		if p0 and p1 then
			local a0, b0 = p0:GetXY()
			local a1, b1 = p1:GetXY()
			c = { a0, b0, a1, b1 }
		else
			c = false
		end
		corners[mapID] = c
	end
	if not c then return end
	if swap == nil then -- which component is north? check once with your own position
		local mine = C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
		local pos = mine and C_Map.GetPlayerMapPosition(mine, "player")
		local px, py = UnitPosition("player")
		local m = mine and corners[mine]
		if m == nil and mine then P.ToMap(mine, 0, 0); m = corners[mine] end
		if pos and px and m then
			local u = pos:GetXY()
			swap = math.abs((m[2] - py) / (m[2] - m[4]) - u) > 0.02
		end
	end
	local a0, b0, a1, b1 = c[1], c[2], c[3], c[4]
	if swap then return (a0 - y) / (a0 - a1), (b0 - x) / (b0 - b1) end
	return (b0 - y) / (b0 - b1), (a0 - x) / (a0 - a1)
end

-- Pins, route and Cup panel ----------------------------------------------------------------------

local overlay, routeFrame, pins, lines, panel
local selected

local function stagesOn(mapID)
	local list = {}
	for _, s in pairs(A.db.stages) do
		local g = s.gates and s.gates[1]
		if g then
			local u, v = P.ToMap(mapID, g.x, g.y)
			if u and u >= 0 and u <= 1 and v >= 0 and v <= 1 then
				table.insert(list, { stage = s, u = u, v = v })
			end
		end
	end
	table.sort(list, function(a, b) return (a.stage.created or 0) < (b.stage.created or 0) end)
	return list
end

local function bestText(s)
	local best = A.Race:Best(s)
	return best and A.FormatTime(best.time) or T["no time yet"]
end

function P:Select(stage)
	selected = stage
	A.Menu:ShowCard(stage, true)
	self:Refresh()
end

local function pin(i)
	local p = pins[i]
	if not p then
		p = CreateFrame("Button", nil, overlay)
		p:SetSize(26, 26)
		p.icon = p:CreateTexture(nil, "ARTWORK")
		p.icon:SetAllPoints()
		p.icon:SetTexture(LOGO)
		p.ring = p:CreateTexture(nil, "BACKGROUND")
		p.ring:SetPoint("CENTER")
		p.ring:SetSize(34, 34)
		p.ring:SetColorTexture(DARK[1], DARK[2], DARK[3], 0.6)
		p:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			local s = self.stage
			GameTooltip:AddLine(s.name, YELLOW[1], YELLOW[2], YELLOW[3])
			GameTooltip:AddLine(("%s · %d %s"):format(A.STAGE_TYPE_NAME[s.type] or s.type, #s.gates, T["gates"]), 1, 1, 1)
			GameTooltip:AddLine(T["Best: %s"]:format(bestText(s)), 1, 1, 1)
			GameTooltip:AddLine(T["Click: stage card"], 0.6, 0.6, 0.6)
			GameTooltip:Show()
		end)
		p:SetScript("OnLeave", function() GameTooltip:Hide() end)
		p:SetScript("OnClick", function(self) P:Select(self.stage) end)
		pins[i] = p
	end
	p:Show()
	return p
end

function P:Refresh()
	if not overlay or not WorldMapFrame:IsShown() then return end
	local mapID = WorldMapFrame:GetMapID()
	local canvas = WorldMapFrame.ScrollContainer.Child
	local w, h = canvas:GetWidth(), canvas:GetHeight()
	local scale = (WorldMapFrame.GetCanvasScale and WorldMapFrame:GetCanvasScale()) or 1
	local show = A.db.settings.mapPanel ~= false
	local list = show and stagesOn(mapID) or {}
	local key = tostring(mapID) .. tostring(show) .. tostring(selected) .. #list
	if provider and self.lastKey ~= key then provider:RefreshAllData() end
	self.lastKey = key
	for i, e in ipairs(provider and {} or list) do
		local p = pin(i)
		p.stage = e.stage
		p:SetScale(1 / scale)
		p:ClearAllPoints()
		p:SetPoint("CENTER", canvas, "TOPLEFT", e.u * w * scale, -e.v * h * scale)
		p.ring:SetColorTexture(e.stage == selected and YELLOW[1] or DARK[1], e.stage == selected and YELLOW[2] or DARK[2],
			e.stage == selected and YELLOW[3] or DARK[3], 0.7)
	end
	for i = (provider and 1 or #list + 1), #pins do pins[i]:Hide() end

	-- the selected stage's route on the map
	local n = 0
	if show and selected then
		local pts = selected.line or {}
		if #pts == 0 then for _, g in ipairs(selected.gates) do table.insert(pts, { g.x, g.y }) end end
		local function at(p)
			local u, v = P.ToMap(mapID, p[1], p[2])
			if u then return u * w, -v * h end
		end
		for i = 2, #pts do
			local x1, y1 = at(pts[i - 1])
			local x2, y2 = at(pts[i])
			if x1 and x2 then
				n = n + 1
				local l = lines[n]
				if not l then
					l = A.UI.Line(routeFrame, "OVERLAY")
					lines[n] = l
				end
				l:SetStartPoint("TOPLEFT", routeFrame, x1, y1)
				l:SetEndPoint("TOPLEFT", routeFrame, x2, y2)
				l:SetVertexColor(BLUE[1], BLUE[2], BLUE[3], 0.95)
				l:SetThickness(4 / scale)
				l:Show()
			end
		end
	end
	for i = n + 1, #lines do lines[i]:Hide() end
	self:RefreshPanel(mapID, list)
end

function P:RefreshPanel(mapID, list)
	local open = A.db.settings.mapPanel ~= false
	panel.body:SetShown(open)
	panel.tab:SetText(open and "ARC  >" or "<  ARC")
	if not open then
		panel:SetSize(70, 26)
		return
	end
	local info = C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
	panel.title:SetText("ARC  ·  " .. ((info and info.name) or ""))
	local timed = 0
	for _, e in ipairs(list) do if A.Race:Best(e.stage) then timed = timed + 1 end end
	panel.sum:SetText(#list == 0 and T["No stages on this map yet."] or T["%d of %d stages with a time"]:format(timed, #list))
	for i, e in ipairs(list) do
		local r = panel.rows[i]
		if not r then
			r = CreateFrame("Button", nil, panel.body)
			r:SetSize(204, 30)
			r:SetPoint("TOPLEFT", 8, -46 - (i - 1) * 32)
			r.bg = r:CreateTexture(nil, "BACKGROUND")
			r.bg:SetAllPoints()
			r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
			r.name:SetPoint("TOPLEFT", 6, -2)
			r.name:SetJustifyH("LEFT")
			r.info = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			r.info:SetPoint("BOTTOMLEFT", 6, 2)
			r.best = r:CreateFontString(nil, "OVERLAY", "GameFontNormal")
			r.best:SetPoint("RIGHT", -6, 0)
			r:SetScript("OnClick", function(self) P:Select(self.stage) end)
			panel.rows[i] = r
		end
		r.stage = e.stage
		r.name:SetText(e.stage.name)
		r.info:SetText(A.STAGE_TYPE_NAME[e.stage.type] or e.stage.type)
		r.best:SetText(bestText(e.stage))
		r.bg:SetColorTexture(1, 1, 1, e.stage == selected and 0.15 or 0.05)
		r:Show()
	end
	for i = #list + 1, #panel.rows do panel.rows[i]:Hide() end
	panel:SetSize(220, 54 + math.max(1, #list) * 32)
end

-- Blizzard's map pin system: a data provider and a pin mixin (MapPins.xml holds the template)
ARC_StagePinMixin = CreateFromMixins and MapCanvasPinMixin and CreateFromMixins(MapCanvasPinMixin) or {}
function ARC_StagePinMixin:OnLoad()
	if self.SetScalingLimits then self:SetScalingLimits(1, 1.0, 1.3) end
	if self.UseFrameLevelType then self:UseFrameLevelType("PIN_FRAME_LEVEL_AREA_POI") end
end
function ARC_StagePinMixin:OnAcquired(stage, u, v)
	self.stage = stage
	self:SetPosition(u, v)
	local sel = stage == selected
	self.Ring:SetVertexColor(sel and YELLOW[1] or DARK[1], sel and YELLOW[2] or DARK[2], sel and YELLOW[3] or DARK[3], 0.85)
end
function ARC_StagePinMixin:OnMouseEnter()
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	local s = self.stage
	GameTooltip:AddLine(s.name, YELLOW[1], YELLOW[2], YELLOW[3])
	GameTooltip:AddLine(("%s · %d %s"):format(A.STAGE_TYPE_NAME[s.type] or s.type, #s.gates, T["gates"]), 1, 1, 1)
	GameTooltip:AddLine(T["Best: %s"]:format(bestText(s)), 1, 1, 1)
	GameTooltip:AddLine(T["Click: stage card"], 0.6, 0.6, 0.6)
	GameTooltip:Show()
end
function ARC_StagePinMixin:OnMouseLeave() GameTooltip:Hide() end
function ARC_StagePinMixin:OnMouseClickAction() P:Select(self.stage) end
ARC_StagePinMixin.OnClick = ARC_StagePinMixin.OnMouseClickAction

local provider
local function makeProvider()
	if not (MapCanvasDataProviderMixin and CreateFromMixins and WorldMapFrame.AddDataProvider) then return end
	-- only if our pin template could be built (it needs Blizzard's map pin template)
	if C_XMLUtil and C_XMLUtil.GetTemplateInfo then
		local ok, info = pcall(C_XMLUtil.GetTemplateInfo, "ARC_StagePinTemplate")
		if not ok or not info then return end
	end
	local dp = CreateFromMixins(MapCanvasDataProviderMixin)
	function dp:RemoveAllData() self:GetMap():RemoveAllPinsByTemplate("ARC_StagePinTemplate") end
	function dp:RefreshAllData()
		self:RemoveAllData()
		if A.db.settings.mapPanel == false then return end
		for _, e in ipairs(stagesOn(self:GetMap():GetMapID())) do
			self:GetMap():AcquirePin("ARC_StagePinTemplate", e.stage, e.u, e.v)
		end
	end
	function dp:OnMapChanged() self:RefreshAllData() end
	WorldMapFrame:AddDataProvider(dp)
	return dp
end

function P:Init()
	if overlay or not WorldMapFrame or not WorldMapFrame.ScrollContainer then return end
	provider = makeProvider()
	local canvas = WorldMapFrame.ScrollContainer.Child
	overlay = CreateFrame("Frame", nil, canvas)
	overlay:SetAllPoints(canvas)
	overlay:SetFrameLevel(canvas:GetFrameLevel() + 20)
	routeFrame = CreateFrame("Frame", nil, canvas)
	routeFrame:SetAllPoints(canvas)
	routeFrame:SetFrameLevel(canvas:GetFrameLevel() + 19)
	pins, lines = {}, {}

	panel = CreateFrame("Frame", "ARC_MapPanel", WorldMapFrame.ScrollContainer)
	panel:SetPoint("TOPRIGHT", WorldMapFrame.ScrollContainer, "TOPRIGHT", -8, -8)
	panel:SetFrameLevel(canvas:GetFrameLevel() + 30)
	local bg = panel:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(DARK[1], DARK[2], DARK[3], 0.88)
	local band = panel:CreateTexture(nil, "BORDER")
	band:SetPoint("TOPLEFT")
	band:SetPoint("TOPRIGHT")
	band:SetHeight(3)
	band:SetColorTexture(YELLOW[1], YELLOW[2], YELLOW[3], 1)
	panel.tab = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	panel.tab:SetSize(62, 20)
	panel.tab:SetPoint("TOPRIGHT", -4, -4)
	panel.tab:SetScript("OnClick", function()
		A.db.settings.mapPanel = A.db.settings.mapPanel == false
		P:Refresh()
	end)
	panel.body = CreateFrame("Frame", nil, panel)
	panel.body:SetAllPoints()
	panel.title = panel.body:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	panel.title:SetPoint("TOPLEFT", 10, -8)
	panel.title:SetWidth(140)
	panel.title:SetJustifyH("LEFT")
	panel.sum = panel.body:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	panel.sum:SetPoint("TOPLEFT", 10, -26)
	panel.rows = {}

	local t = 0
	overlay:SetScript("OnUpdate", function(_, dt)
		t = t + dt
		if t < 0.1 then return end
		t = 0
		P:Refresh()
	end)
	WorldMapFrame:HookScript("OnShow", function() P:Refresh() end)
end
