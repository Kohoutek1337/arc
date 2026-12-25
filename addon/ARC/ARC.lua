-- ARC 0.1.2
-- ARC - Azeroth Rally Championship. Core: saved data, settings and the /rally command.
local ADDON, A = ...
local T = A.T

local VERSION = "0.1.2"
A.VERSION = VERSION

-- Saved data. Account-wide: settings and every run. Per character: league and progress.
local DB_VERSION = 1
local DEFAULTS = {
	version = DB_VERSION,
	settings = {
		trailView = false, -- Trail View starts off; players switch it on themselves
		world = true,      -- gates and racing line drawn in the world
		minimap = true,    -- racing line and gates on the minimap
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

function A:Toggle(key, name)
	self.db.settings[key] = not self.db.settings[key]
	say("%s: %s", name, self.db.settings[key] and T["on"] or T["off"])
end

-- Slash command ------------------------------------------------------------------------------

local function help()
	say(T["Commands:"])
	print("  /rally - " .. T["show this help"])
	print("  /rally version - " .. T["show the addon version"])
	print("  /rally trail - " .. T["switch Trail View on or off"])
	print("  /rally menu - " .. T["the ARC menu (also on the addon button by the minimap)"])
	print("  /rally race - " .. T["pick a stage and race it"])
	print("  /rally stop - " .. T["stop the race"])
	print("  /rally edit - " .. T["create a new stage"])
	print("  /rally stages - " .. T["list your stages"])
	print("  /rally world - " .. T["drawing in the world on or off"])
	print("  /rally minimap - " .. T["racing line on the minimap on or off"])
	print("  /rally fov 90 - " .. T["field of view for the drawing in the world, if it sits off"])
	print("  " .. T["ARC is still in early development. The first stages are on their way."])
end

local COMMANDS = {
	[""] = help,
	help = help,
	version = function() say(T["Version %s"], VERSION) end,
	trail = function() A:SetTrailView(not A.db.settings.trailView) end,
	edit = function() A.Editor:Start() end,
	stages = function() A.Editor:List() end,
	race = function() A.Race:ShowList() end,
	menu = function() A.Menu:ShowMenu() end,
	stop = function() A.Race:Stop() end,
	world = function() A:Toggle("world", T["Drawing in the world"]) end,
	minimap = function() A:Toggle("minimap", T["Racing line on the minimap"]) end,
	fov = function(arg)
		local v = tonumber(arg)
		A.db.settings.fov = v and math.max(30, math.min(150, v)) or nil
		say(T["Field of view: %s"], A.db.settings.fov and tostring(A.db.settings.fov) or T["from the game"])
	end,
}

SLASH_ARC_RALLY1 = "/rally"
SlashCmdList.ARC_RALLY = function(input)
	local cmd, arg = (input or ""):match("^%s*(%S*)%s*(.-)%s*$")
	local run = COMMANDS[cmd:lower()]
	if run then run(arg) else say(T["Unknown command. Type /rally for help."]) end
end

-- Key binding names (Bindings.xml)
BINDING_HEADER_ARC = "ARC - Azeroth Rally Championship"
BINDING_NAME_ARC_NEW_GATE = T["Stage Editor"] .. ": " .. T["New checkpoint"]

-- Addon compartment (the addon button next to the minimap)
function ARC_OnAddonCompartmentClick()
	A.Menu:ShowMenu()
end

-- Start --------------------------------------------------------------------------------------

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(self, event, name)
	if event == "ADDON_LOADED" and name == ADDON then
		ARC_DB = fill(type(ARC_DB) == "table" and ARC_DB or {}, DEFAULTS)
		ARC_CharDB = fill(type(ARC_CharDB) == "table" and ARC_CharDB or {}, CHAR_DEFAULTS)
		A.db, A.char = ARC_DB, ARC_CharDB
		A.Editor:Upgrade(A.db.stages)
		A.Minimap:Init()
		A.Menu:Init()
		self:UnregisterEvent("ADDON_LOADED")
	end
end)
