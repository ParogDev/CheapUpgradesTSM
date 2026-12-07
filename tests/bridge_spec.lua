local mock = require("tests.wow_mock")

local function loadLogic()
	local ns = {}
	assert(loadfile("Logic.lua"))("CheapUpgradesTSM", ns)
	return ns.Logic
end

local function api(items, prices, suffix, equip)
	return {
		equip = equip,
		equipLoc = function(id)
			return items[id]
		end,
		hasSuffix = function(id)
			return suffix[id] == true
		end,
		price = function(id)
			return prices[id]
		end,
	}
end

local function runJob(Logic, job)
	for _ = 1, 1000 do
		if Logic.step(job) then
			return job
		end
	end
	error("job never finished")
end

describe("Logic", function()
	local Logic
	before_each(function()
		Logic = loadLogic()
	end)

	it("keeps priced gear, leaves out suffix gear and non-gear", function()
		local items =
			{ [1] = "INVTYPE_HEAD", [2] = "", [3] = "INVTYPE_CHEST", [4] = "INVTYPE_BAG", [5] = "INVTYPE_WEAPON" }
		local prices = { [1] = 1500.7, [2] = 99, [3] = 2000, [5] = nil }
		local job = runJob(Logic, Logic.newJob(api(items, prices, { [3] = true }), 10))
		assert.same({ { l = "item:1", p = 1500 } }, job.list)
		local c = job.counters
		assert.equal(5, c.ids)
		assert.equal(2, c.gear) -- 1 and 5; 3 is suffix gear, 2 and 4 are no gear
		assert.equal(1, c.suffixSkipped)
		assert.equal(1, c.priced)
		assert.equal(1, c.unpriced)
		assert.is_nil(Logic.refusal(job))
	end)

	it("uses Cheap Upgrades' slot table when it is there", function()
		local items = { [1] = "INVTYPE_HEAD", [2] = "INVTYPE_CLOAK" }
		local job = runJob(Logic, Logic.newJob(api(items, { [1] = 5, [2] = 5 }, {}, { INVTYPE_HEAD = 1 }), 5))
		assert.equal(1, job.counters.gear)
		assert.is_false(Logic.isGear("INVTYPE_CLOAK", { INVTYPE_HEAD = 1 }))
		assert.is_true(Logic.isGear("INVTYPE_CLOAK", nil))
		assert.is_false(Logic.isGear(nil, nil))
	end)

	it("works in batches across frames", function()
		Logic.ID_BATCH, Logic.PRICE_BATCH = 3, 2
		local items, prices = {}, {}
		for id = 1, 10 do
			items[id], prices[id] = "INVTYPE_HEAD", id * 10
		end
		local job = Logic.newJob(api(items, prices, {}), 10)
		local frames = 0
		repeat
			frames = frames + 1
		until Logic.step(job)
		assert.equal(4 + 5, frames) -- 4 frames of IDs, 5 of prices
		assert.equal(10, #job.list)
	end)

	it("counts TSM errors apart from missing prices", function()
		local a = api({ [1] = "INVTYPE_HEAD" }, {}, {})
		a.price = function()
			return nil, "no such item"
		end
		local job = runJob(Logic, Logic.newJob(a, 2))
		assert.equal(1, job.counters.tsmErrors)
		assert.matches("TSM refused every lookup %(1 errors%), last: no such item", Logic.refusal(job))
	end)

	it("names the broken link when nothing could be priced", function()
		local job = runJob(Logic, Logic.newJob(api({}, {}, {}), 3))
		assert.matches("GetItemInfoInstant knew no item ID", Logic.refusal(job))
		job = runJob(Logic, Logic.newJob(api({ [1] = "" }, {}, {}), 3))
		assert.matches("no gear found among 1 items", Logic.refusal(job))
		job = runJob(Logic, Logic.newJob(api({ [1] = "INVTYPE_HEAD" }, {}, {}), 3))
		assert.matches("no AuctionDB data for this realm", Logic.refusal(job))
	end)
end)

describe("Core", function()
	local m
	before_each(function()
		m = mock.install()
		m.items = { [1] = "INVTYPE_HEAD", [2] = "INVTYPE_CHEST", [3] = "INVTYPE_WEAPON", [4] = "" }
		m.prices = { [1] = 1200, [2] = 800, [3] = 5000, [4] = 1 }
		_G.CheapUpgrades.SuffixData.items[3] = 7
	end)

	local function login(saved)
		local ns = mock.loadAddon(".", saved or { config = { maxItemID = 10 } })
		mock.pump()
		return ns
	end

	it("hands TSM-priced gear to Cheap Upgrades after login", function()
		local ns = login()
		assert.is_table(m.ingested)
		assert.same({ { l = "item:1", p = 1200 }, { l = "item:2", p = 800 } }, m.ingested.list)
		assert.equal("TSM DBMinBuyout", m.ingested.meta.source)
		assert.equal(2, m.ingested.meta.total)
		assert.is_nil(ns.status)
		assert.is_true(ns.last.ingested)
		assert.equal(1, ns.last.counters.suffixSkipped)
	end)

	it("writes the selftest with the version and the last sweep", function()
		local ns = login()
		local st = ns.selftest.snapshot("logout")
		assert.equal("0.1.0", st.version)
		assert.equal("1.0", st.cheapUpgradesVersion)
		assert.equal("Cheap Upgrades' SuffixData", st.links.suffixData)
		assert.equal(2, st.last.counters.priced)
		assert.is_false(st.running)
	end)

	it("names the missing addon and hands nothing over", function()
		_G.TSM_API = nil
		local ns = login()
		assert.is_nil(m.ingested)
		assert.matches("TSM_API absent", ns.status)
		_G.TSM_API = {}
		ns.run("test")
		assert.matches("GetCustomPriceValue absent", ns.status)
	end)

	it("notices when Cheap Upgrades no longer takes a scan the same way", function()
		_G.CheapUpgrades.IngestScan = nil
		local ns = login()
		assert.is_nil(m.ingested)
		assert.matches("IngestScan absent", ns.status)
	end)

	it("keeps Cheap Upgrades' list when TSM has no prices", function()
		m.prices = {}
		local ns = login()
		assert.is_nil(m.ingested)
		assert.matches("no AuctionDB data", ns.status)
		assert.is_false(ns.last.ingested)
		assert.equal(2, ns.last.counters.unpriced) -- TSM's "no value" message is no error
		assert.equal(0, ns.last.counters.tsmErrors)
	end)

	it("counts a lookup TSM raised an error for", function()
		m.tsmFails[2] = "bad item string"
		local ns = login()
		assert.equal(1, ns.last.counters.tsmErrors)
		assert.equal(0, ns.last.counters.unpriced) -- item 3 is suffix gear, item 4 no gear
		assert.same({ { l = "item:1", p = 1200 } }, m.ingested.list)
	end)

	it("does not sweep at login when turned off, and /cutsm run still works", function()
		local ns = login({ config = { maxItemID = 10, enabled = false } })
		assert.is_nil(m.ingested)
		SlashCmdList.CHEAPUPGRADESTSM("run")
		mock.pump()
		assert.is_table(m.ingested)
		assert.is_nil(ns.status)
	end)

	it("takes another TSM price source and refuses one TSM does not know", function()
		local ns = login()
		SlashCmdList.CHEAPUPGRADESTSM("source nonsense")
		assert.equal("DBMinBuyout", ns.db.config.source)
		SlashCmdList.CHEAPUPGRADESTSM("source DBMarket")
		assert.equal("DBMarket", ns.db.config.source)
		SlashCmdList.CHEAPUPGRADESTSM("run")
		mock.pump()
		assert.equal("TSM DBMarket", m.ingested.meta.source)
	end)

	it("hints when Cheap Upgrades would replace the list with another addon's scan", function()
		_G.CheapUpgrades.db.useOtherScans = true
		login()
		assert.matches("/cu others off", m.chat[#m.chat])
	end)
end)
