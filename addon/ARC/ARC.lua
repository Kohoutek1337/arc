-- ARC 0.0.2
-- ARC - Azeroth Rally Championship. Core: saved data, settings and the /rally command.
local ADDON, A = ...
local T = A.T

local VERSION = "0.0.2"
A.VERSION = VERSION

-- Saved data. Account-wide: settings and every run. Per character: league and progress.
local DB_VERSION = 1
local DEFAULTS = {
	version = DB_VERSION,
	settings = {
		trailView = false, -- Trail View starts off; players switch it on themselves
	},
	stages = {}, -- stages you made with the editor, by id
	runs = {}, -- runs and ghosts by stage id (later)
}
local CHAR_DEFAULTS = {
	version = DB_VERSION,
	league = "pure",
	stars = {}, -- stars by stage id (later)
}

local function fill(target, defaults)
	for k, v in pairs(defaults) do
		if type(v) == "table" then
			if type(target[k]) ~= "table" then target[k] = {} end
			fill(target[k], v)
		elseif target[k] == nil then
			target[k] = v
		end
	end
	return target
end

local function say(msg, ...)
	if select("#", ...) > 0 then msg = msg:format(...) end
	print("|cffffd24aARC|r " .. msg)
end
A.say = say

-- Settings -----------------------------------------------------------------------------------

function A:SetTrailView(on)
	self.db.settings.trailView = on and true or false
	say(on and T["Trail View is now on."] or T["Trail View is now off."])
end

-- Slash command ------------------------------------------------------------------------------

local function help()
	say(T["Commands:"])
	print("  /rally - " .. T["show this help"])
	print("  /rally version - " .. T["show the addon version"])
	print("  /rally trail - " .. T["switch Trail View on or off"])
	print("  /rally edit - " .. T["create a new stage"])
	print("  /rally stages - " .. T["list your stages"])
	print("  " .. T["ARC is still in early development. The first stages are on their way."])
end

local COMMANDS = {
	[""] = help,
	help = help,
	version = function() say(T["Version %s"], VERSION) end,
	trail = function() A:SetTrailView(not A.db.settings.trailView) end,
	edit = function() A.Editor:Start() end,
	stages = function() A.Editor:List() end,
}

SLASH_ARC_RALLY1 = "/rally"
SlashCmdList.ARC_RALLY = function(input)
	local cmd = (input or ""):match("^%s*(%S*)"):lower()
	local run = COMMANDS[cmd]
	if run then run() else say(T["Unknown command. Type /rally for help."]) end
end

-- Key binding names (Bindings.xml)
BINDING_HEADER_ARC = "ARC - Azeroth Rally Championship"
BINDING_NAME_ARC_SET_GATE = T["Stage Editor"] .. ": " .. T["Set gate"]
BINDING_NAME_ARC_TURN_LEFT = T["Stage Editor"] .. ": " .. T["Turn gate left"]
BINDING_NAME_ARC_TURN_RIGHT = T["Stage Editor"] .. ": " .. T["Turn gate right"]

-- Addon compartment (the addon button next to the minimap)
function ARC_OnAddonCompartmentClick()
	help()
end

-- Start --------------------------------------------------------------------------------------

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(self, event, name)
	if event == "ADDON_LOADED" and name == ADDON then
		ARC_DB = fill(type(ARC_DB) == "table" and ARC_DB or {}, DEFAULTS)
		ARC_CharDB = fill(type(ARC_CharDB) == "table" and ARC_CharDB or {}, CHAR_DEFAULTS)
		A.db, A.char = ARC_DB, ARC_CharDB
		self:UnregisterEvent("ADDON_LOADED")
	end
end)
