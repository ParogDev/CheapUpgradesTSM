-- Minimal WoW client globals so the addon loads under busted, plus stand-ins for TSM_API and Cheap Upgrades.
-- Dumb tables, not a client; the real check is the in-game reload.
local M = {}

local function newFrame()
	local f = { _events = {} }
	function f:RegisterEvent(e)
		self._events[e] = true
	end
	function f:SetScript(k, fn)
		self["_" .. k] = fn
	end
	M.frames[#M.frames + 1] = f
	return f
end

-- items: [id] = equipLoc ("" for an item that is no gear). prices: [id] = copper.
function M.install()
	M.frames = {}
	M.timers = {}
	M.chat = {}
	M.clock = 1000
	M.items = {}
	M.prices = {}
	M.tsmFails = {} -- [id] = error message raised by the lookup
	M.ingested = nil
	_G.CreateFrame = newFrame
	_G.DEFAULT_CHAT_FRAME = {
		AddMessage = function(_, line)
			M.chat[#M.chat + 1] = line
		end,
	}
	_G.SlashCmdList = {}
	_G.WOW_PROJECT_ID = 18
	_G.GetBuildInfo = function()
		return "1.60.1", "70938", "Dec 1 2026", 16001
	end
	_G.C_AddOns = {
		GetAddOnMetadata = function(name)
			if name == "CheapUpgradesTSM" then
				return "@project-version@"
			end
			return "1.0"
		end,
	}
	_G.date = function(fmt)
		return os.date(fmt)
	end
	_G.time = os.time
	_G.GetTime = function()
		return M.clock
	end
	_G.C_Timer = {
		After = function(_, fn)
			M.timers[#M.timers + 1] = fn
		end,
	}
	_G.C_Item = {
		GetItemInfoInstant = function(id)
			local loc = M.items[id]
			if loc == nil then
				return nil
			end
			return id, "Armor", "Cloth", loc, 0, 4, 1
		end,
	}
	_G.TSM_API = {
		IsCustomPriceValid = function(s)
			return s == "DBMinBuyout" or s == "DBMarket"
		end,
		GetCustomPriceValue = function(source, itemString)
			assert(source == "DBMinBuyout" or source == "DBMarket", "bad source")
			local id = tonumber(itemString:match("^i:(%d+)$"))
			if M.tsmFails[id] then
				error(M.tsmFails[id])
			end
			if M.prices[id] == nil then
				return nil, "No value was returned by the custom price for the specified item."
			end
			return M.prices[id]
		end,
	}
	_G.CheapUpgrades = {
		db = { useOtherScans = false },
		Scoring = { EQUIP = { INVTYPE_HEAD = 1, INVTYPE_CHEST = 5, INVTYPE_WEAPON = 16 } },
		SuffixData = { items = {} },
		IngestScan = function(_, list, meta)
			M.ingested = { list = list, meta = meta }
		end,
	}
	_G.CheapUpgradesTSM = nil
	_G.CheapUpgradesTSMDB = nil
	return M
end

-- Loads the addon in TOC order with (ADDON_NAME, namespace) as varargs, then fires ADDON_LOADED and
-- PLAYER_LOGIN the way the client does.
function M.loadAddon(dir, saved)
	local ns = {}
	for _, f in ipairs({ "Logic.lua", "Core.lua" }) do
		local chunk, err = loadfile(dir .. "/" .. f)
		assert(chunk, err)
		chunk("CheapUpgradesTSM", ns)
	end
	_G.CheapUpgradesTSMDB = saved
	M.fire("ADDON_LOADED", "CheapUpgradesTSM")
	M.fire("PLAYER_LOGIN")
	M.ns = ns
	return ns
end

function M.fire(event, ...)
	for _, f in ipairs(M.frames) do
		if f._OnEvent and (f._events[event] or event == "ADDON_LOADED") then
			f._OnEvent(f, event, ...)
		end
	end
end

-- Runs queued timers (frames) until none are left or `limit` ran.
function M.pump(limit)
	local n = 0
	while #M.timers > 0 and n < (limit or 10000) do
		local fn = table.remove(M.timers, 1)
		fn()
		n = n + 1
	end
	return n
end

return M
