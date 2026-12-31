const Manager = require("@s/core/manager")
const State = require("@s/state")

const Config = require("@s/core/config")
const StateConfig = Config.State

const Movement = require("@s/movement")
const Shops = require("@s/movement/shops")

const Remotes = require("@s/remotes")
const CyclingShopTools = Remotes.CyclingShopTools
const ItemPackages = Remotes.ItemPackages
const Beequips = require("@s/features/beequips")
const WaitWhile = require("@s/services").WaitWhile

local next_buy_wake = 0
local next_del_wake = 0
local failures = 0

const function can_afford_cost(cost: any, data: any): boolean
	if not cost then
		return false
	end

	if not cost[1] then
		return ItemPackages.PlayerHas(cost, data) == true
	end

	for _, item in cost do
		if not ItemPackages.PlayerHas(item, data) then
			return false
		end
	end
	return true
end

const function get_bundle_beequip(info: any): string?
	const packs = info and info.Packs
	if type(packs) ~= "table" then
		return nil
	end

	for _, pack in packs do
		if pack.Category == "Beequip" then
			return if pack.File then pack.File.T else pack.Type
		end
	end
	return nil
end

type ShopTarget = {
	Bundle: string,
	Beequip: string,
}

const function get_buyable_bundles(data: any): ({ ShopTarget }, number)
	const targets: { ShopTarget } = {}
	const buy_list = Config.Values.bqs_buy
	if type(buy_list) ~= "table" or not next(buy_list) then
		return targets, 60
	end

	const now = workspace:GetServerTimeNow()
	const max_slots = math.clamp(StateConfig.dapper_slots, 1, 5)
	local soonest_refresh = 300

	for slot = 1, max_slots do
		const bundle = `Dapper Bundle {slot}`
		const info = CyclingShopTools.GetBundleInfo(bundle)
		if not info then
			soonest_refresh = math.min(soonest_refresh, 15)
			continue
		end

		if type(info.NextUpdate) == "number" and info.NextUpdate > now then
			soonest_refresh = math.min(soonest_refresh, info.NextUpdate - now + 2)
		end

		if info.CycleCount >= info.CycleLimit then
			continue
		end

		const bq_name = get_bundle_beequip(info)
		if not bq_name or not buy_list[bq_name] then
			continue
		end

		const pack = { Category = "Bundle", Type = bundle, Amount = 1 }
		if not ItemPackages.CanPurchase(pack, data) then
			continue
		end

		const cost = ItemPackages.GetCost(pack, data)
		if can_afford_cost(cost, data) then
			table.insert(targets, { Bundle = bundle, Beequip = bq_name })
		end
	end

	return targets, math.clamp(soonest_refresh, 20, 300)
end

Manager.Add("dapper_shop", function(context)
	const now = os.clock()
	const data = Remotes.Cache()

	-- Auto Delete Beequips (works anywhere)
	if StateConfig.bq_del and now >= next_del_wake then
		const deleted = Beequips.DeleteConfigured(context, data)
		if context.Cancelled then
			return false
		end
		next_del_wake = os.clock() + if deleted > 0 then 5 else 25
	end

	-- Auto Buy Beequips from Dapper Bear's Shop
	if not StateConfig.dapper or os.clock() < next_buy_wake then
		return true
	end

	const cache = CyclingShopTools.GetCache()
	if not cache or not next(cache) then
		Remotes.Event.CyclingShopEvent()
		WaitWhile(function()
			const c = CyclingShopTools.GetCache()
			return not context.Cancelled and (not c or not next(c))
		end, 3)

		if context.Cancelled then
			return false
		end
	end

	const targets, wait_s = get_buyable_bundles(data)
	if #targets == 0 then
		next_buy_wake = os.clock() + wait_s
		return true
	end

	const console = assert(State.Console)
	console.Status(true, "Moving to Dapper Bear Shop")

	if not Movement.Move(Shops.DapperBeequipShop, "Dapper Bear Shop", nil, true) then
		if not context.Cancelled then
			failures += 1
			next_buy_wake = os.clock() + math.min(60 * 2 ^ (failures - 1), 1800)
		end
		return false
	end

	if context.Cancelled then
		return false
	end
	failures = 0

	for _, target in targets do
		if context.Cancelled then
			return false
		end

		const pack = { Category = "Bundle", Type = target.Bundle, Amount = 1 }
		const cost = ItemPackages.GetCost(pack, data)
		if not ItemPackages.CanPurchase(pack, data) or not can_afford_cost(cost, data) then
			continue
		end

		console.Status(true, `Buying {target.Beequip} (Dapper Shop)`)
		const bought = Remotes.Event.ItemPackageEvent("Purchase", {
			Category = "Bundle",
			Type = target.Bundle,
			Amount = 1,
		})

		if bought then
			console.Log("Purchased Beequip:", target.Beequip)
		end

		WaitWhile(function()
			return not context.Cancelled
		end, 0.6)
	end

	if StateConfig.bq_del and not context.Cancelled then
		Beequips.DeleteConfigured(context, data)
	end

	next_buy_wake = os.clock() + 30
	return not context.Cancelled
end, { "Passive" })

const function refresh()
	failures = 0
	next_buy_wake = 0
	next_del_wake = 0

	const enabled = StateConfig.dapper or StateConfig.bq_del
	Manager.Cancel("dapper_shop", enabled, State.Task1, "Cancelled", true)
end

refresh()
for _, key in { "dapper", "dapper_slots", "bqs_buy", "bq_del", "bqs_del", "bq_del_max_stars", "bq_del_unwaxed" } do
	Config.OnChange(key, refresh)
end

return nil
