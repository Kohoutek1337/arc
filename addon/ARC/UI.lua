-- ARC's small UI kit: clean rounded panels and pills from three textures, smooth values.
local _, A = ...

local UI = {}
A.UI = UI

local MEDIA = "Interface\\AddOns\\ARC\\Media\\"
UI.MEDIA = MEDIA
UI.FONT = "Fonts\\ARIALN.TTF" -- narrow and clean, good for numbers
UI.YELLOW = { 1, 0.82, 0.29 }
UI.INK = { 0.07, 0.09, 0.08 }
UI.PANEL = { 0.09, 0.11, 0.10 }
UI.WHITE = { 0.97, 0.96, 0.92 }
UI.MUTED = { 0.62, 0.66, 0.62 }
UI.GREEN = { 0.30, 0.78, 0.45 }
UI.RED = { 0.95, 0.38, 0.32 }
UI.ORANGE = { 1, 0.55, 0.15 }

-- a rounded rectangle (9 pieces) filling `frame`; returns a setter for its colour
function UI.Round(frame, r, color, alpha, layer)
	layer = layer or "BACKGROUND"
	local parts = {}
	local function tex(l, t, rr, b)
		local x = frame:CreateTexture(nil, layer)
		x:SetTexture(MEDIA .. "corner.tga")
		x:SetTexCoord(l, rr, t, b)
		x:SetSize(r, r)
		table.insert(parts, x)
		return x
	end
	local tl = tex(0, 0, 1, 1); tl:SetPoint("TOPLEFT")
	local tr = tex(1, 0, 0, 1); tr:SetPoint("TOPRIGHT")
	local bl = tex(0, 1, 1, 0); bl:SetPoint("BOTTOMLEFT")
	local br = tex(1, 1, 0, 0); br:SetPoint("BOTTOMRIGHT")
	local function solid() local x = frame:CreateTexture(nil, layer); x:SetColorTexture(1, 1, 1, 1); table.insert(parts, x); return x end
	local top = solid(); top:SetPoint("TOPLEFT", tl, "TOPRIGHT"); top:SetPoint("BOTTOMRIGHT", tr, "BOTTOMLEFT")
	local bottom = solid(); bottom:SetPoint("TOPLEFT", bl, "TOPRIGHT"); bottom:SetPoint("BOTTOMRIGHT", br, "BOTTOMLEFT")
	local mid = solid(); mid:SetPoint("TOPLEFT", tl, "BOTTOMLEFT"); mid:SetPoint("BOTTOMRIGHT", br, "TOPRIGHT")
	local function set(c, a)
		for _, p in ipairs(parts) do p:SetVertexColor(c[1], c[2], c[3], a or 1) end
	end
	set(color, alpha)
	return set
end

-- a pill (fully round ends) of height h; returns the frame and a colour setter
function UI.Pill(parent, h, color, alpha)
	local f = CreateFrame("Frame", nil, parent)
	f:SetHeight(h)
	local l = f:CreateTexture(nil, "ARTWORK")
	l:SetTexture(MEDIA .. "circle.tga"); l:SetTexCoord(0, 0.5, 0, 1); l:SetSize(h / 2, h); l:SetPoint("LEFT")
	local r = f:CreateTexture(nil, "ARTWORK")
	r:SetTexture(MEDIA .. "circle.tga"); r:SetTexCoord(0.5, 1, 0, 1); r:SetSize(h / 2, h); r:SetPoint("RIGHT")
	local m = f:CreateTexture(nil, "ARTWORK")
	m:SetColorTexture(1, 1, 1, 1); m:SetPoint("TOPLEFT", l, "TOPRIGHT"); m:SetPoint("BOTTOMRIGHT", r, "BOTTOMLEFT")
	function f:SetColor(c, a)
		for _, t in ipairs({ l, r, m }) do t:SetVertexColor(c[1], c[2], c[3], a or 1) end
	end
	f:SetColor(color, alpha)
	return f
end

function UI.Text(parent, size, color, justify, flags)
	local t = parent:CreateFontString(nil, "OVERLAY")
	t:SetFont(UI.FONT, size, flags or "")
	t:SetJustifyH(justify or "LEFT")
	local c = color or UI.WHITE
	t:SetTextColor(c[1], c[2], c[3])
	t:SetShadowOffset(1, -1)
	t:SetShadowColor(0, 0, 0, 0.6)
	return t
end

-- move `cur` towards `target` (frame-rate independent smoothing)
function UI.Ease(cur, target, dt, speed)
	if not cur then return target end
	local k = 1 - math.exp(-(speed or 12) * (dt or 0.016))
	return cur + (target - cur) * k
end

-- the shortest way between two angles
function UI.EaseAngle(cur, target, dt, speed)
	if not cur then return target end
	local d = (target - cur + math.pi) % (2 * math.pi) - math.pi
	return cur + d * (1 - math.exp(-(speed or 14) * (dt or 0.016)))
end

-- smooth lines and textures: a soft-edged line texture (no jagged edges) and no snapping to
-- the pixel grid (that makes moving drawings step and flutter)
function UI.Smooth(region)
	if region.SetSnapToPixelGrid then region:SetSnapToPixelGrid(false) end
	if region.SetTexelSnappingBias then region:SetTexelSnappingBias(0) end
	return region
end

function UI.Line(parent, layer)
	local l = parent:CreateLine(nil, layer or "ARTWORK")
	l:SetTexture(MEDIA .. "line.tga")
	UI.Smooth(l)
	return l
end

-- colour a soft line (use instead of SetColorTexture)
function UI.Color(l, c, a)
	l:SetVertexColor(c[1], c[2], c[3], a or 1)
end
