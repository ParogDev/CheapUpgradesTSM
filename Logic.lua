-- The sweep, without the client: walk item IDs in batches, keep gear, leave out random-suffix gear, price the rest
-- with TSM, and build the list Cheap Upgrades takes from a finished scan ({ l = item string, p = copper }).
-- Everything it reads from the game, TSM or Cheap Upgrades comes in through `api`, so busted can drive it.
local _, ns = ...

local Logic = {}
ns.Logic = Logic

Logic.SOURCE = "DBMinBuyout"
Logic.MAX_ITEM_ID = 300000
Logic.ID_BATCH = 5000 -- item IDs looked at per frame (GetItemInfoInstant is local to the client)
Logic.PRICE_BATCH = 400 -- TSM price lookups per frame

-- Slots that are never an upgrade, when Cheap Upgrades' own slot table cannot be read.
local NOT_GEAR = {
	[""] = true,
	INVTYPE_NON_EQUIP_IGNORE = true,
	INVTYPE_BAG = true,
	INVTYPE_QUIVER = true,
	INVTYPE_AMMO = true,
	INVTYPE_TABARD = true,
	INVTYPE_BODY = true,
}

-- equip: Cheap Upgrades' Scoring.EQUIP ([equipLoc] = slot), or nil for the fallback above.
function Logic.isGear(equipLoc, equip)
	if type(equipLoc) ~= "string" then
		return false
	end
	if type(equip) == "table" then
		return equip[equipLoc] ~= nil
	end
	return not NOT_GEAR[equipLoc]
end

-- equipLoc is C_Item.GetItemInfoInstant's 4th value.
-- api: { equipLoc(id) -> string|nil, hasSuffix(id) -> bool, price(id) -> copper|nil, err|nil, equip = table|nil }
function Logic.newJob(api, maxID)
	return {
		api = api,
		nextID = 1,
		maxID = maxID or Logic.MAX_ITEM_ID,
		gear = {}, -- item IDs still to price
		priceAt = 1,
		list = {},
		counters = { ids = 0, gear = 0, suffixSkipped = 0, priced = 0, unpriced = 0, tsmErrors = 0 },
		lastTsmError = nil,
		done = false,
	}
end

-- One frame of work. Returns true when the job is finished.
function Logic.step(job)
	if job.done then
		return true
	end
	local api, c = job.api, job.counters
	if job.nextID <= job.maxID then
		local stop = math.min(job.nextID + Logic.ID_BATCH - 1, job.maxID)
		for id = job.nextID, stop do
			local loc = api.equipLoc(id)
			if loc ~= nil then
				c.ids = c.ids + 1
				if Logic.isGear(loc, api.equip) then
					if api.hasSuffix(id) then
						c.suffixSkipped = c.suffixSkipped + 1
					else
						c.gear = c.gear + 1
						job.gear[#job.gear + 1] = id
					end
				end
			end
		end
		job.nextID = stop + 1
		return false
	end
	local stop = math.min(job.priceAt + Logic.PRICE_BATCH - 1, #job.gear)
	for i = job.priceAt, stop do
		local id = job.gear[i]
		local value, err = api.price(id)
		if type(value) == "number" and value > 0 then
			c.priced = c.priced + 1
			job.list[#job.list + 1] = { l = "item:" .. id, p = math.floor(value) }
		elseif err then
			c.tsmErrors = c.tsmErrors + 1
			job.lastTsmError = tostring(err)
		else
			c.unpriced = c.unpriced + 1
		end
	end
	job.priceAt = stop + 1
	if job.priceAt > #job.gear then
		job.done = true
		job.gear = nil -- the IDs are not needed any more
	end
	return job.done
end

-- Why a finished job must not replace Cheap Upgrades' list, or nil when it may.
function Logic.refusal(job)
	local c = job.counters
	if c.ids == 0 then
		return "C_Item.GetItemInfoInstant knew no item ID at all: the item sweep is broken"
	end
	if c.gear == 0 then
		return "no gear found among " .. c.ids .. " items: the slot table did not match"
	end
	if c.priced == 0 then
		if c.tsmErrors > 0 then
			return "TSM refused every lookup (" .. c.tsmErrors .. " errors), last: " .. tostring(job.lastTsmError)
		end
		return "TSM has no price for any of "
			.. c.gear
			.. " gear items: no AuctionDB data for this realm (run the TSM desktop app and sync)"
	end
	return nil
end

return Logic
