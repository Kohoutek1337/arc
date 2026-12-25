-- ARC in the world: the next gate drawn at its real spot in the 3D view.
--
-- How it works: the game puts its waypoint marker exactly on a spot in the world and keeps it
-- there however you turn, zoom or walk. ARC puts the waypoint on the next gate and draws the
-- gate (posts, banner, checkered line, label, running time) around that marker, sized by the
-- distance. So the gate stays where it belongs. Your own waypoint is put back after the race.
--
-- The camera model of 0.1.0 also drew the racing line, but it guessed the camera from that one
-- point and slid around as soon as the camera moved. The racing line lives in Trail View and on
-- the minimap until there is a stable way to draw it on the ground.
local _, A = ...

local W = {}
A.World = W

local YELLOW, WHITE, DARK = { 1, 0.82, 0.29 }, { 0.97, 0.96, 0.92 }, { 0.11, 0.14, 0.12 }
local POST = 3.2 -- gate post height in yards

local overlay, lines, texts
local nl, nt = 0, 0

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
W.anchorOnScreen = anchorOnScreen

local function focal()
	local fov = tonumber(settings().fov) or tonumber(GetCVar and GetCVar("cameraFov")) or 90
	return (UIParent:GetWidth() / 2) / math.tan(math.rad(fov) / 2)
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

-- the gate as a sign standing on the marker: ax, ay = marker on screen, k = pixels per yard,
-- facingPart = how much of its width faces you (|cos| of the angle between gate and view)
function W:DrawGate(ax, ay, g, k, facingPart, label, color, timeText, timeColor)
	local half = math.max(0.15, facingPart) * g.width / 2 * k
	local post = POST * k
	local thick = math.max(2, math.min(7, k * 0.25))
	L(ax - half, ay, ax - half, ay + post, color, 1, thick)          -- posts
	L(ax + half, ay, ax + half, ay + post, color, 1, thick)
	L(ax - half, ay + post, ax + half, ay + post, color, 1, thick)   -- banner
	L(ax - half, ay + post * 0.78, ax + half, ay + post * 0.78, color, 0.7, thick * 0.8)
	local n = 8
	for i = 0, n - 1 do                                               -- checkered line
		local x1 = ax - half + 2 * half * i / n
		local x2 = ax - half + 2 * half * (i + 1) / n
		L(x1, ay, x2, ay, i % 2 == 0 and WHITE or DARK, 0.95, thick)
	end
	Txt(ax, ay + post * 0.89, label, color, k * 0.9)
	if timeText then Txt(ax, ay + post + k * 1.2, timeText, timeColor or WHITE, k * 1.1) end
end

function W:Draw()
	if not overlay then return end
	nl, nt = 0, 0
	local R = A.Race
	local s = settings()
	local on = s.world ~= false and R and R.state and R.stage
	local nextGate, idx
	if on then
		nextGate, idx = R:NextGate()
		self:SetAnchor(nextGate)
	end
	local ax, ay
	if on and nextGate then ax, ay = anchorOnScreen() end
	if ax then
		local px, py = UnitPosition("player")
		local dist = (C_Navigation and C_Navigation.GetDistance and C_Navigation.GetDistance())
			or math.sqrt((nextGate.x - px) ^ 2 + (nextGate.y - py) ^ 2)
		local depth = dist + ((GetCameraZoom and GetCameraZoom()) or 5)
		local k = focal() / math.max(2, depth) -- pixels per yard at the gate
		local view = math.atan2(nextGate.y - py, nextGate.x - px)
		local facingPart = math.abs(math.cos(nextGate.angle - view))
		local seq = R.seq
		local label = (idx == 1 and R.state == "approach") and "START" or (idx == #seq and "FINISH" or ("CP " .. (idx - 1)))
		local timeText, timeColor
		local split = R.lastSplit
		if split and GetTime() - split.at < 2.5 then -- just passed one: show the split for a moment
			local d, c = A.FormatDelta(split.delta)
			timeText, timeColor = A.FormatTime(split.t) .. "  " .. d, c
		elseif R.state == "approach" then
			timeText = R.best and A.FormatTime(R.best.time) or "GO"
		else
			timeText = A.FormatTime(R:Elapsed())
		end
		self:DrawGate(ax, ay, nextGate, k, facingPart, label, R.state == "approach" and WHITE or YELLOW, timeText, timeColor)
	end
	for i = nl + 1, #lines do lines[i]:Hide() end
	for i = nt + 1, #texts do texts[i]:Hide() end
	self.drawn = nl -- lines on screen (for the tests)
end
