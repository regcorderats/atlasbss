const Types = require("@s/types")
const State = require("@s/state")
const Config = require("@s/core/config")
const StateConfig = Config.State

const Movement = require("@s/movement")
const Walk = require("@s/movement/walk")
const Shops = require("@s/movement/shops")

const Equipment = require("@s/features/equipment")
const Toys = require("@s/features/toys")
const Selection = require("@s/features/rbc_selection")
const DebugLog = require("@s/utils/debug_log")

const Remotes = require("@s/remotes")
const Services = require("@s/services")
const Player = Services.LocalPlayer
const WaitWhile = Services.WaitWhile

const DRIVE_BUNDLES = Selection.DRIVE_BUNDLES
const DRIVE_BUY_ORDER = { "Glitched", "Red", "Blue", "White" }

const RBC_MATERIAL_LIST: { { Name: string, EggKey: string, DefaultMinRound: number, Cooldown: number } } = {
	{ Name = "Red Drive", EggKey = "RedDrive", DefaultMinRound = 15, Cooldown = 300 },
	{ Name = "Blue Drive", EggKey = "BlueDrive", DefaultMinRound = 15, Cooldown = 300 },
	{ Name = "White Drive", EggKey = "WhiteDrive", DefaultMinRound = 15, Cooldown = 300 },
	{ Name = "Glitched Drive", EggKey = "GlitchedDrive", DefaultMinRound = 20, Cooldown = 300 },
	{ Name = "Stinger", EggKey = "Stinger", DefaultMinRound = 5, Cooldown = 30 },
	{ Name = "Enzymes", EggKey = "Enzymes", DefaultMinRound = 10, Cooldown = 600 },
	{ Name = "Oil", EggKey = "Oil", DefaultMinRound = 10, Cooldown = 600 },
	{ Name = "Glue", EggKey = "Glue", DefaultMinRound = 15, Cooldown = 600 },
	{ Name = "Red Extract", EggKey = "RedExtract", DefaultMinRound = 15, Cooldown = 600 },
	{ Name = "Blue Extract", EggKey = "BlueExtract", DefaultMinRound = 15, Cooldown = 600 },
	{ Name = "Tropical Drink", EggKey = "TropicalDrink", DefaultMinRound = 15, Cooldown = 600 },
	{ Name = "Purple Potion", EggKey = "PurplePotion", DefaultMinRound = 20, Cooldown = 900 },
	{ Name = "Super Smoothie", EggKey = "SuperSmoothie", DefaultMinRound = 20, Cooldown = 1200 },
	{ Name = "Cloud Vial", EggKey = "CloudVial", DefaultMinRound = 15, Cooldown = 180 },
	{ Name = "Jelly Beans", EggKey = "JellyBeans", DefaultMinRound = 15, Cooldown = 30 },
}

const DRIVE_USE_MAP: { { Color: string, Name: string, EggKey: string } } = {
	{ Color = "Red", Name = "Red Drive", EggKey = "RedDrive" },
	{ Color = "Blue", Name = "Blue Drive", EggKey = "BlueDrive" },
	{ Color = "White", Name = "White Drive", EggKey = "WhiteDrive" },
	{ Color = "Glitched", Name = "Glitched Drive", EggKey = "GlitchedDrive" },
}

local last_pass_buy = 0
local drive_buy_cooldown_until = 0
local drive_buy_failures = 0
local round_drives_used: { [string]: number } = {}
local last_material_round = 0

Config.Subscribe("rbc_buy_drives", function()
	drive_buy_cooldown_until = 0
	drive_buy_failures = 0
end)

const function is_point_in_part(pos: Vector3, part: BasePart): boolean
	const rel = part.CFrame:PointToObjectSpace(pos)
	const half = part.Size * 0.5
	return math.abs(rel.X) <= half.X and math.abs(rel.Y) <= half.Y and math.abs(rel.Z) <= half.Z
end

const function get_drive_shop_terrain(): BasePart?
	const shops_folder = workspace:FindFirstChild("Shops")
	if not shops_folder then
		return nil
	end

	const rbc_shop = shops_folder:FindFirstChild("RoboBearChallenge")
	if rbc_shop then
		const terrain: Instance? = rbc_shop:FindFirstChild("Terrain")
		if terrain and terrain:IsA("BasePart") then
			return terrain
		elseif terrain and terrain:IsA("ObjectValue") then
			const terrain_val = terrain.Value
			if terrain_val and terrain_val:IsA("BasePart") then
				return terrain_val
			end
		end
	end

	return nil
end

const function get_drive_shop_pos(): (Vector3, BasePart?)
	const fallback = Shops.DigitalBeeShop
	const terrain = get_drive_shop_terrain()
	if not terrain then
		return fallback, nil
	end

	if is_point_in_part(fallback, terrain) then
		return fallback, terrain
	end

	const rel = terrain.CFrame:PointToObjectSpace(fallback)
	const half = terrain.Size * 0.5
	const mx = math.min(1.5, half.X * 0.5)
	const my = math.min(1, half.Y * 0.5)
	const mz = math.min(1.5, half.Z * 0.5)
	const clamped = Vector3.new(
		math.clamp(rel.X, -half.X + mx, half.X - mx),
		math.clamp(rel.Y, -half.Y + my, half.Y - my),
		math.clamp(rel.Z, -half.Z + mz, half.Z - mz)
	)
	return terrain.CFrame:PointToWorldSpace(clamped), terrain
end

const function can_afford_drive_item(item: any, data: Types.ClientStatCache): boolean
	if type(item) == "table" and item.Category == "Honey" and type(item.Amount) == "number" then
		return Player.CoreStats.Honey.Value >= item.Amount
	end
	return Remotes.ItemPackages.PlayerHas(item, data) == true
end

const function find_affordable_drive(data: Types.ClientStatCache): { Color: string, Bundle: string, EggKey: string }?
	const wanted = StateConfig.rbc_buy_drives
	const ItemPackages = Remotes.ItemPackages

	for _, color in DRIVE_BUY_ORDER do
		if not wanted[color] then
			continue
		end

		const info = DRIVE_BUNDLES[color]
		if not info or (data.Eggs[info.EggKey] or 0) >= 5 then
			continue
		end

		const pack = { Category = "Bundle", Type = info.Bundle, Amount = 1 }
		if not ItemPackages.CanPurchase(pack, data) or not ItemPackages.CanGive(pack, data) then
			continue
		end

		const cost = ItemPackages.GetCost(pack, data)
		if type(cost) == "table" then
			local afford = true
			for _, item in cost do
				if not can_afford_drive_item(item, data) then
					afford = false
					break
				end
			end
			if afford then
				return { Color = color, Bundle = info.Bundle, EggKey = info.EggKey }
			end
		end
	end

	return nil
end

const function BuyDrives(context: Types.Context, data: Types.ClientStatCache): boolean
	if not next(StateConfig.rbc_buy_drives) then
		return true
	end

	if os.clock() < drive_buy_cooldown_until then
		return true
	end

	if not find_affordable_drive(data) then
		return true
	end

	const console = assert(State.Console)
	console.Status(true, "Buying RBC Drives")

	const shop_pos, shop_terrain = get_drive_shop_pos()
	if not Movement.Move(shop_pos, "Digital Bee Shop", nil, true) then
		if context.Cancelled then
			return false
		end
		drive_buy_failures += 1
		drive_buy_cooldown_until = os.clock() + math.min(30 * 2 ^ (drive_buy_failures - 1), 180)
		console.Warn("Could not reach Digital Bee Shop, skipping drive buy temporarily")
		return true
	end

	const humanoid, root = State.Humanoid, State.Root
	const outside_shop = if shop_terrain
		then not is_point_in_part(root.Position, shop_terrain)
		else (root.Position - shop_pos).Magnitude > 2.5
	if outside_shop then
		Walk.WalkTo(humanoid, root, shop_pos, 2, false)
		humanoid:Move(Vector3.zero, false)
	end

	task.wait(0.25)

	local purchased_any = false
	local failed_purchase = false

	for _ = 1, 20 do
		if context.Cancelled then
			return false
		end

		const live = Remotes.Cache()
		const entry = find_affordable_drive(live)
		if not entry then
			break
		end

		const before = live.Eggs[entry.EggKey] or 0
		const pack: Types.EquipData = {
			Category = "Bundle",
			Type = entry.Bundle,
			Amount = 1,
		}

		console.Log(`Buying {entry.Color} Drive`)
		DebugLog.Record("RBC", `BuyDrive attempt: {entry.Color}`)
		local ok_call, bought = pcall(Remotes.Event.ItemPackageEvent, "Purchase", pack)

		if (not ok_call or not bought) and not context.Cancelled then
			Walk.WalkTo(humanoid, root, shop_pos, 1.5, false)
			humanoid:Move(Vector3.zero, false)
			task.wait(0.25)
			ok_call, bought = pcall(Remotes.Event.ItemPackageEvent, "Purchase", pack)
		end

		if not ok_call or not bought then
			Remotes.RefreshStat("Eggs")
			Remotes.RefreshStat("Totals")
			const in_shop = if shop_terrain then is_point_in_part(root.Position, shop_terrain) else true
			console.Warn(`Drive purchase rejected ({entry.Color}, in_shop={in_shop}), backing off before retry`)
			failed_purchase = true
			break
		end

		purchased_any = true
		WaitWhile(function()
			return not context.Cancelled and (Remotes.Cache().Eggs[entry.EggKey] or 0) == before
		end, 1.5)

		if (Remotes.Cache().Eggs[entry.EggKey] or 0) == before then
			Remotes.RefreshStat("Eggs")
			if (Remotes.Cache().Eggs[entry.EggKey] or 0) == before then
				console.Warn(`Drive count did not increase after buying {entry.Color}, backing off before retry`)
				failed_purchase = true
				break
			end
		end
	end

	if failed_purchase then
		drive_buy_failures += 1
		drive_buy_cooldown_until = os.clock() + math.min(30 * 2 ^ (drive_buy_failures - 1), 180)
	elseif purchased_any then
		drive_buy_failures = 0
		drive_buy_cooldown_until = 0
	end

	return not context.Cancelled
end

const function BuyRoboPass(context: Types.Context, data: Types.ClientStatCache): boolean
	if not StateConfig.rbc_buy_pass or (data.Eggs.RoboPass or 0) > 0 then
		return true
	end

	const cd_seconds = StateConfig.rbc_pass_cooldown * 60
	if cd_seconds > 0 and last_pass_buy > 0 and os.clock() - last_pass_buy < cd_seconds then
		return false
	end

	const toy = workspace.Toys:FindFirstChild("Robo Pass Dispenser")
	const platform = if toy then toy:FindFirstChild("Platform") else nil
	if not toy or not platform or not platform:IsA("BasePart") then
		return false
	end

	const cost_val = toy:FindFirstChild("CostAmount")
	const cost = if cost_val and cost_val:IsA("NumberValue") then cost_val.Value else 50
	if (data.Eggs.Ticket or 0) < cost then
		return false
	end

	const ok = Toys.DoToy("Robo Pass Dispenser", { Instance = toy, Position = platform.Position })
	if ok and not context.Cancelled then
		last_pass_buy = os.clock()
		return true
	end
	return false
end

const function EquipGear(round: number, color: string): boolean
	const char = State.Character

	if StateConfig.rbc_mask and round >= StateConfig.rbc_mask_min_round then
		const mask = if color == "Blue"
			then StateConfig.rbc_blue_mask
			elseif color == "Red" then StateConfig.rbc_red_mask
			else StateConfig.rbc_white_mask

		if mask and not char:FindFirstChild(mask) then
			if not Equipment.Equip(mask) then
				return false
			end
		end
	end

	if StateConfig.rbc_tool and round >= StateConfig.rbc_tool_min_round then
		const tool = if color == "Blue"
			then StateConfig.rbc_blue_tool
			elseif color == "Red" then StateConfig.rbc_red_tool
			else StateConfig.rbc_white_tool

		const equipped = Remotes.Cache().EquippedCollector
		if tool and equipped ~= tool then
			if not Equipment.Equip(tool) then
				return false
			end
		end
	end

	return true
end

const function is_drive_capped_for_digital(data: Types.ClientStatCache, egg_key: string): boolean
	const dbc = Remotes.DigitalBeeConstants
	const max_each = dbc.MAX_DRIVES_PER_TYPE or 500
	const cur = dbc.GetDriveEnhancementCount(data, egg_key)
	return type(cur) == "number" and cur >= max_each
end

const function RunDrives(data: Types.ClientStatCache, challenge: any, round: number)
	if not StateConfig.rbc_use_drives or round < StateConfig.rbc_drives_min_round then
		return
	end

	const selected = StateConfig.rbc_drives_to_use
	if not next(selected) then
		return
	end

	const digital_only = StateConfig.rbc_farm_digital_drives
	if digital_only and not Selection.IsDigitalBeeActive(data, challenge) then
		return
	end

	if round ~= last_material_round then
		table.clear(round_drives_used)
		last_material_round = round
	end

	const times = data.PlayerActiveTimes
	const now = workspace:GetServerTimeNow()
	const console = assert(State.Console)

	for _, drive in DRIVE_USE_MAP do
		if not selected[drive.Color] then
			continue
		end

		if (data.Eggs[drive.EggKey] or 0) <= 0 then
			continue
		end

		if round_drives_used[drive.Name] == round then
			continue
		end

		if digital_only and is_drive_capped_for_digital(data, drive.EggKey) then
			continue
		end

		round_drives_used[drive.Name] = round
		console.Log("RBC using drive:", drive.Name)
		Remotes.Event.PlayerActivesCommand({ Name = drive.Name :: any })
		times[drive.Name] = now
	end
end

const function RunMaterials(data: Types.ClientStatCache, round: number, challenge: any?)
	if not StateConfig.rbc_materials then
		return
	end

	if round ~= last_material_round then
		table.clear(round_drives_used)
		last_material_round = round
	end

	const times = data.PlayerActiveTimes
	const now = workspace:GetServerTimeNow()
	const console = assert(State.Console)
	const active_ch = challenge or Selection.GetActiveChallenge(data)
	const digital_only = StateConfig.rbc_farm_digital_drives

	for _, mat in RBC_MATERIAL_LIST do
		const prefix = "rbc_mat_" .. string.lower(mat.EggKey)
		if Config.Values[prefix] ~= true then
			continue
		end

		const min_r = Config.Values[prefix .. "_round"]
		const min_round = if type(min_r) == "number" then min_r else mat.DefaultMinRound
		if round < min_round then
			continue
		end

		if (data.Eggs[mat.EggKey] or 0) <= 0 then
			continue
		end

		const is_drive = string.find(mat.Name, "Drive", 1, true) ~= nil
		if is_drive then
			if
				digital_only
				and (not Selection.IsDigitalBeeActive(data, active_ch) or is_drive_capped_for_digital(data, mat.EggKey))
			then
				continue
			end
			if round_drives_used[mat.Name] == round then
				continue
			end
			round_drives_used[mat.Name] = round
		else
			const last = times[mat.Name]
			if last and now - last < mat.Cooldown then
				continue
			end
		end

		console.Log("RBC using material:", mat.Name)
		Remotes.Event.PlayerActivesCommand({ Name = mat.Name :: any })
		times[mat.Name] = now
	end
end

return {
	MaterialList = RBC_MATERIAL_LIST,
	BuyDrives = BuyDrives,
	BuyRoboPass = BuyRoboPass,
	EquipGear = EquipGear,
	RunDrives = RunDrives,
	RunMaterials = RunMaterials,
}
