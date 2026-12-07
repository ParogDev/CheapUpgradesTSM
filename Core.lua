-- Addon entry: SavedVariables, the selftest contract, the links to TSM and Cheap Upgrades, the sweep across frames
-- and /cutsm. Cheap Upgrades is someone else's addon: this file only calls the one function its scans end in
-- (CheapUpgrades:IngestScan) and reads two of its tables (Scoring.EQUIP, SuffixData).
local ADDON, ns = ...

CheapUpgradesTSM = ns

local Logic = ns.Logic

ns.VERSION = "0.1.0"
local LOGIN_DELAY = 5 -- seconds after login, so TSM and Cheap Upgrades have finished their own start

local DEFAULTS = { enabled = true, source = Logic.SOURCE }

local function print(line)
	DEFAULT_CHAT_FRAME:AddMessage("|cff33bbffCU-TSM|r " .. line)
end

local selftest = {}
ns.selftest = selftest

local function version()
	local ok, v = pcall(C_AddOns.GetAddOnMetadata, ADDON, "Version")
	if not ok or type(v) ~= "string" or v:find("@", 1, true) then
		return ns.VERSION
	end
	return v
end

local function addonVersion(name)
	local ok, v = pcall(C_AddOns.GetAddOnMetadata, name, "Version")
	return ok and v or nil
end

function ns.initDB(saved)
	local db = type(saved) == "table" and saved or {}
	db.config = type(db.config) == "table" and db.config or {}
	for k, v in pairs(DEFAULTS) do
		if db.config[k] == nil then
			db.config[k] = v
		end
	end
	db.selftest = db.selftest or {}
	ns.db = db
	CheapUpgradesTSMDB = db
	return db
end

local function guard(where, fn, ...)
	local ok, err = pcall(fn, ...)
	if not ok then
		selftest.lastError = { where = where, error = tostring(err), at = date("%Y-%m-%d %H:%M:%S") }
		ns.status = where .. " failed: " .. tostring(err)
	end
	return ok
end

-- ---------------------------------------------------------------------------------------------------------
-- The links. Each returns nil when it holds, or the sentence that names where it broke.
-- ---------------------------------------------------------------------------------------------------------
function ns.brokenLink()
	if type(TSM_API) ~= "table" then
		return "TSM_API absent: TradeSkillMaster is not loaded"
	end
	if type(TSM_API.GetCustomPriceValue) ~= "function" then
		return "TSM_API.GetCustomPriceValue absent: TSM changed its API"
	end
	local cu = _G.CheapUpgrades
	if type(cu) ~= "table" then
		return "CheapUpgrades global absent: Cheap Upgrades is not loaded"
	end
	if type(cu.IngestScan) ~= "function" then
		return "CheapUpgrades.IngestScan absent: Cheap Upgrades changed how a scan is taken in"
	end
	if type(cu.db) ~= "table" then
		return "CheapUpgrades.db absent: Cheap Upgrades has not finished loading"
	end
	return nil
end

-- What the sweep reads, from the client, TSM and Cheap Upgrades.
function ns.api(source)
	local cu = _G.CheapUpgrades
	local suffix = type(cu.SuffixData) == "table" and type(cu.SuffixData.items) == "table" and cu.SuffixData.items
	local equip = type(cu.Scoring) == "table" and type(cu.Scoring.EQUIP) == "table" and cu.Scoring.EQUIP or nil
	ns.linkNotes = {
		suffixData = suffix and "Cheap Upgrades' SuffixData" or "absent: random-suffix gear is not left out",
		slots = equip and "Cheap Upgrades' Scoring.EQUIP" or "absent: own slot list",
	}
	return {
		equip = equip,
		equipLoc = function(id)
			local _, _, _, loc = C_Item.GetItemInfoInstant(id)
			return loc
		end,
		hasSuffix = function(id)
			return suffix and suffix[id] ~= nil or false
		end,
		price = function(id)
			-- TSM returns (nil, "No value was returned ...") for an item it has no price for: that is "not
			-- listed", not an error. Only a lookup that raises counts as a TSM error.
			local ok, value = pcall(TSM_API.GetCustomPriceValue, source, "i:" .. id)
			if not ok then
				return nil, value
			end
			return value
		end,
	}
end

-- ---------------------------------------------------------------------------------------------------------
-- The sweep: one Logic.step per frame, then the list goes to Cheap Upgrades.
-- ---------------------------------------------------------------------------------------------------------
function ns.finish(job, started)
	ns.job = nil
	ns.last = {
		at = date("%Y-%m-%d %H:%M:%S"),
		seconds = math.floor((GetTime() - started) * 10 + 0.5) / 10,
		source = ns.db.config.source,
		counters = job.counters,
		lastTsmError = job.lastTsmError,
	}
	local why = Logic.refusal(job)
	if why then
		ns.status = why
		ns.last.ingested = false
		print("not handed to Cheap Upgrades: " .. why)
		return
	end
	local broken = ns.brokenLink()
	if broken then
		ns.status = broken
		ns.last.ingested = false
		print("not handed to Cheap Upgrades: " .. broken)
		return
	end
	local cu = _G.CheapUpgrades
	cu:IngestScan(job.list, { time = time(), source = "TSM " .. ns.db.config.source, total = #job.list })
	ns.last.ingested = true
	ns.status = nil
	print(
		("%d gear items priced by TSM %s went to Cheap Upgrades (%d random-suffix items left out)."):format(
			job.counters.priced,
			ns.db.config.source,
			job.counters.suffixSkipped
		)
	)
	if cu.db.useOtherScans then
		print(
			"Cheap Upgrades still reads other addons' scans at the auction house, which replaces this list: /cu others off"
		)
	end
end

function ns.run(reason)
	if ns.job then
		print("a sweep is already running.")
		return false
	end
	local broken = ns.brokenLink()
	if broken then
		ns.status = broken
		print(broken)
		return false
	end
	if not TSM_API.IsCustomPriceValid(ns.db.config.source) then
		ns.status = "TSM does not accept the price source '" .. ns.db.config.source .. "'"
		print(ns.status .. ": /cutsm source <TSM price string>")
		return false
	end
	ns.reason = reason
	local job = Logic.newJob(ns.api(ns.db.config.source), ns.db.config.maxItemID)
	local started = GetTime()
	ns.job = job
	local function tick()
		if ns.job ~= job then
			return
		end
		local ok, finished = pcall(Logic.step, job)
		if not ok then
			ns.job = nil
			selftest.lastError = { where = "step", error = tostring(finished), at = date("%Y-%m-%d %H:%M:%S") }
			ns.status = "the sweep stopped: " .. tostring(finished)
			print(ns.status)
		elseif finished then
			guard("finish", ns.finish, job, started)
		else
			C_Timer.After(0, tick)
		end
	end
	tick()
	return true
end

-- ---------------------------------------------------------------------------------------------------------
-- selftest
-- ---------------------------------------------------------------------------------------------------------
function selftest.snapshot(phase)
	local okB, buildVersion, buildNumber, _, interface = pcall(GetBuildInfo)
	ns.db.selftest = {
		phase = phase,
		version = version(),
		build = okB and (tostring(buildVersion) .. "." .. tostring(buildNumber)) or "GetBuildInfo failed",
		interface = okB and interface or nil,
		project = WOW_PROJECT_ID,
		loadedAt = selftest.loadedAt,
		savedAt = date("%Y-%m-%d %H:%M:%S"),
		-- the broken link, or nil when the last sweep reached Cheap Upgrades
		status = ns.status,
		enabled = ns.db.config.enabled,
		source = ns.db.config.source,
		tsmVersion = addonVersion("TradeSkillMaster"),
		cheapUpgradesVersion = addonVersion("CheapUpgrades"),
		links = ns.linkNotes,
		running = ns.job ~= nil,
		last = ns.last,
		lastError = selftest.lastError,
	}
	return ns.db.selftest
end

-- ---------------------------------------------------------------------------------------------------------
-- /cutsm
-- ---------------------------------------------------------------------------------------------------------
function ns.statusLines()
	local out = {
		("Cheap Upgrades TSM %s: %s, price source %s"):format(
			version(),
			ns.db.config.enabled and "on at login" or "off at login",
			ns.db.config.source
		),
	}
	local l = ns.last
	if ns.job then
		out[#out + 1] = "  sweeping now..."
	elseif l then
		local c = l.counters
		out[#out + 1] = ("  last sweep %s (%.1f s): %d gear, %d priced, %d without a price, %d random-suffix left out, %d TSM errors"):format(
			l.at,
			l.seconds,
			c.gear,
			c.priced,
			c.unpriced,
			c.suffixSkipped,
			c.tsmErrors
		)
		out[#out + 1] = "  " .. (l.ingested and "handed to Cheap Upgrades" or "not handed to Cheap Upgrades")
	end
	if ns.status then
		out[#out + 1] = "  " .. ns.status
	end
	return out
end

SLASH_CHEAPUPGRADESTSM1 = "/cutsm"
SlashCmdList.CHEAPUPGRADESTSM = function(msg)
	msg = type(msg) == "string" and msg or ""
	local cmd, rest = msg:match("^(%S*)%s*(.-)%s*$")
	cmd = cmd:lower()
	local c = ns.db.config
	if cmd == "run" or cmd == "refresh" then
		ns.run("command")
	elseif cmd == "source" and rest ~= "" then
		if type(TSM_API) == "table" and TSM_API.IsCustomPriceValid and not TSM_API.IsCustomPriceValid(rest) then
			print("TSM does not accept '" .. rest .. "' as a price.")
			return
		end
		c.source = rest
		print("price source is " .. rest .. " (/cutsm run to use it now)")
	elseif cmd == "source" then
		c.source = Logic.SOURCE
		print("price source back to " .. Logic.SOURCE)
	elseif cmd == "on" or cmd == "off" then
		c.enabled = cmd == "on"
		print("sweep at login " .. cmd)
	else
		for _, line in ipairs(ns.statusLines()) do
			print(line)
		end
		if cmd ~= "" then
			print("  /cutsm run | source <TSM price string> | source (back to DBMinBuyout) | on | off")
		end
	end
end

-- ---------------------------------------------------------------------------------------------------------
-- Wiring
-- ---------------------------------------------------------------------------------------------------------
local frame = CreateFrame("Frame")
ns.frame = frame
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_LOGOUT")
frame:SetScript("OnEvent", function(_, event, ...)
	if event == "ADDON_LOADED" then
		if ... == ADDON then
			ns.initDB(CheapUpgradesTSMDB)
		end
	elseif event == "PLAYER_LOGIN" then
		selftest.loadedAt = date("%Y-%m-%d %H:%M:%S")
		if ns.db.config.enabled then
			C_Timer.After(LOGIN_DELAY, function()
				guard("run", ns.run, "login")
			end)
		else
			ns.status = "off at login (/cutsm on)"
		end
		guard("snapshot", selftest.snapshot, "login")
	elseif event == "PLAYER_LOGOUT" then
		guard("snapshot", selftest.snapshot, "logout")
	end
end)
