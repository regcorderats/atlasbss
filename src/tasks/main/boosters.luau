const Manager = require("@s/core/manager")
const State = require("@s/state")

const Config = require("@s/core/config")
const StateConfig = Config.State

const Field = require("@s/movement/field")
const FieldNames = Field.FieldNames
const FieldAvailable = require("@s/features/field_available")

const Remotes = require("@s/remotes")
const GetBuffTile = Remotes.GetBuffTile
const Toys = require("@s/features/toys")
const SmartBooster = require("@s/features/smart_booster")
const ServerTime = require("@s/utils/server_time")
const WaitWhile = require("@s/services").WaitWhile

type DiceName = SmartBooster.DiceName

const MAX_ROLLS_PER_PASS = 8
const GLITTER_COOLDOWN = SmartBooster.GLITTER_COOLDOWN
const DICE_EGG_KEYS = SmartBooster.DICE_EGG_KEYS
const DICE_COOLDOWNS = SmartBooster.DICE_COOLDOWNS

const BOOSTER_TOYS: { { Name: string, Fields: { string } } } = {
	{
		Name = "Field Booster",
		Fields = {
			"Dandelion Field",
			"Sunflower Field",
			"Spider Field",
			"Pineapple Patch",
			"Pumpkin Patch",
			"Cactus Field",
			"Clover Field",
			"Mountain Top Field",
			"Coconut Field",
		},
	},
	{
		Name = "Blue Field Booster",
		Fields = { "Blue Flower Field", "Bamboo Field", "Pine Tree Forest", "Stump Field" },
	},
	{
		Name = "Red Field Booster",
		Fields = { "Mushroom Field", "Strawberry Field", "Rose Field", "Pepper Patch" },
	},
}

local next_wake = 0
const failures: { [string]: number } = {}
const retry_at: { [string]: number } = {}

const function toy_failed(name: string)
	const times = (failures[name] or 0) + 1
	failures[name] = times
	retry_at[name] = os.clock() + math.min(60 * 2 ^ (times - 1), 1800)
end

const function get_best_boost(blacklist: { [string]: boolean? }): (string?, number, number)
	const now = ServerTime.Now()
	const selected = StateConfig.field

	local best_field: string?
	local best_stacks = 0
	local best_time = 0

	for field in FieldNames do
		if blacklist[field] or not FieldAvailable(field) then
			continue
		end

		const tile = GetBuffTile(`{field} Boost`)
		if not tile then
			continue
		end

		const time_left = tile.TimerDur - (now - tile.TimerStart)
		if time_left <= 0 then
			continue
		end

		const stacks = tile.Combo
		const score_time = if field == selected then math.huge else time_left

		if stacks > best_stacks or (stacks == best_stacks and score_time > best_time) then
			best_field = field
			best_stacks = stacks
			best_time = score_time
		end
	end

	if best_field then
		const tile = GetBuffTile(`{best_field} Boost`)
		const actual_time = if tile then math.max(0, tile.TimerDur - (now - tile.TimerStart)) else 0
		return best_field, best_stacks, actual_time
	end

	return nil, 0, 0
end

const function has_allowed_pool(fields: { string }, blacklist: { [string]: boolean? }): boolean
	for _, field in fields do
		if not blacklist[field] and FieldAvailable(field) then
			return true
		end
	end
	return false
end

const function get_target_field(best_field: string?, blacklist: { [string]: boolean? }): string?
	if best_field then
		return best_field
	end

	const selected = StateConfig.field
	if selected and not blacklist[selected] and FieldAvailable(selected) then
		return selected
	end

	for field in FieldNames do
		if not blacklist[field] and FieldAvailable(field) then
			return field
		end
	end

	return nil
end

const function is_satisfied(stacks: number, time_left: number, wanted: number, dice_time: number): boolean
	if stacks < wanted then
		return false
	end
	if dice_time > 0 and time_left <= dice_time then
		return false
	end
	return true
end

const function get_dice_order(needed: number): { DiceName }
	if needed >= 3 then
		return { "Loaded Dice", "Smooth Dice", "Field Dice" }
	elseif needed == 2 then
		return { "Smooth Dice", "Loaded Dice", "Field Dice" }
	end
	return { "Field Dice", "Smooth Dice", "Loaded Dice" }
end

Manager.Add("boosters", function(context, rbc)
	if StateConfig.boosters_smart and not rbc then
		return SmartBooster.Run(context, Remotes.Cache())
	end

	if os.clock() < next_wake and not rbc then
		return true
	end

	if StateConfig.rbc_booster_srbc and not rbc then
		return true
	end

	const allowed = StateConfig.boosters_allowed
	const blacklist = StateConfig.boosters_fields_bl
	const wanted = StateConfig.boosters_wanted
	const dice_time = StateConfig.boosters_dice_time
	const require_booster = StateConfig.boosters_required

	local best_field, best_stacks, best_time = get_best_boost(blacklist)
	if is_satisfied(best_stacks, best_time, wanted, dice_time) then
		const margin = if dice_time > 0 then best_time - dice_time else best_time
		next_wake = os.clock() + math.clamp(margin, 5, 60)
		return true
	end

	const data = Remotes.Cache()
	local min_toy_cd = 60

	-- Phase 1: Free Field Booster toys
	for _, entry in BOOSTER_TOYS do
		const name = entry.Name
		if not allowed[name] or not has_allowed_pool(entry.Fields, blacklist) then
			continue
		end

		const toy = workspace.Toys:FindFirstChild(name)
		const plat = if toy then toy:FindFirstChild("Platform") else nil
		if not toy or not plat or not plat:IsA("BasePart") then
			continue
		end

		const retry_cd = (retry_at[name] or 0) - os.clock()
		const cd = math.max(Toys.GetCooldown(name, toy, data), retry_cd)

		if cd > 0 then
			min_toy_cd = math.min(min_toy_cd, cd)
			continue
		end

		const ok = Toys.DoToy(name, { Instance = toy, Position = plat.Position })
		if context.Cancelled then
			return false
		end

		if not ok then
			toy_failed(name)
			continue
		end
		failures[name] = nil

		WaitWhile(function()
			const _, new_stacks, new_time = get_best_boost(blacklist)
			return not context.Cancelled and new_stacks == best_stacks and math.abs(new_time - best_time) < 5
		end, 2)

		if context.Cancelled then
			return false
		end

		best_field, best_stacks, best_time = get_best_boost(blacklist)
		if is_satisfied(best_stacks, best_time, wanted, dice_time) then
			const margin = if dice_time > 0 then best_time - dice_time else best_time
			next_wake = os.clock() + math.clamp(margin, 5, 60)
			return true
		end
	end

	if require_booster and best_stacks == 0 then
		next_wake = os.clock() + math.clamp(min_toy_cd, 10, 60)
		return true
	end

	const times = data.PlayerActiveTimes
	const console = assert(State.Console)

	-- Phase 2: Glitter (guaranteed +1 stack & 15m refresh on standing field)
	if allowed.Glitter and (data.Eggs.Glitter or 0) > 0 then
		const now = ServerTime.Now()
		const last = times.Glitter
		if not last or now - last >= GLITTER_COOLDOWN then
			const target = get_target_field(best_field, blacklist)
			if target and SmartBooster.MoveIntoField(target) then
				if context.Cancelled then
					return false
				end

				console.Status(true, `Using Glitter in {target}`)
				Remotes.Event.PlayerActivesCommand({ Name = "Glitter" })
				times.Glitter = ServerTime.Now()

				WaitWhile(function()
					const _, new_stacks, new_time = get_best_boost(blacklist)
					return not context.Cancelled and new_stacks == best_stacks and math.abs(new_time - best_time) < 5
				end, 2)

				if context.Cancelled then
					return false
				end

				best_field, best_stacks, best_time = get_best_boost(blacklist)
				if is_satisfied(best_stacks, best_time, wanted, dice_time) then
					const margin = if dice_time > 0 then best_time - dice_time else best_time
					next_wake = os.clock() + math.clamp(margin, 5, 60)
					return true
				end
			elseif context.Cancelled then
				return false
			end
		end
	end

	-- Phase 3: Dice (Loaded Dice biased toward standing field)
	const has_loaded = allowed["Loaded Dice"] and (data.Eggs.LoadedDice or 0) > 0
	const has_smooth = allowed["Smooth Dice"] and (data.Eggs.SmoothDice or 0) > 0
	const has_field = allowed["Field Dice"] and (data.Eggs.FieldDice or 0) > 0

	if not (has_loaded or has_smooth or has_field) then
		next_wake = os.clock() + math.clamp(min_toy_cd, 15, 60)
		return true
	end

	if has_loaded then
		const target = get_target_field(best_field, blacklist)
		if target and not SmartBooster.MoveIntoField(target) then
			if context.Cancelled then
				return false
			end
		end
	end

	for _ = 1, MAX_ROLLS_PER_PASS do
		if context.Cancelled then
			return false
		end

		best_field, best_stacks, best_time = get_best_boost(blacklist)
		if is_satisfied(best_stacks, best_time, wanted, dice_time) then
			const margin = if dice_time > 0 then best_time - dice_time else best_time
			next_wake = os.clock() + math.clamp(margin, 5, 60)
			return true
		end

		const needed = if best_stacks < wanted then wanted - best_stacks else 1
		const order = get_dice_order(needed)

		local chosen: DiceName?
		for _, dice_name in order do
			if allowed[dice_name] and (data.Eggs[DICE_EGG_KEYS[dice_name]] or 0) > 0 then
				chosen = dice_name
				break
			end
		end

		if not chosen then
			break
		end

		const cd = DICE_COOLDOWNS[chosen]
		const last = times[chosen]
		const now = ServerTime.Now()
		const wait_cd = if last then cd - (now - last) else 0

		if wait_cd > 0 then
			WaitWhile(function()
				return not context.Cancelled
			end, wait_cd)

			if context.Cancelled then
				return false
			end
		end

		console.Status(true, `Rolling {chosen}`)
		Remotes.Event.PlayerActivesCommand({ Name = chosen })
		times[chosen] = ServerTime.Now()

		WaitWhile(function()
			const _, new_stacks, new_time = get_best_boost(blacklist)
			return not context.Cancelled and new_stacks == best_stacks and math.abs(new_time - best_time) < 5
		end, 2.2)
	end

	next_wake = os.clock() + 15
	return not context.Cancelled
end, { "Passive" })

const function refresh()
	table.clear(failures)
	table.clear(retry_at)
	next_wake = 0
	SmartBooster.Reset()

	const smart = StateConfig.boosters_smart
	const enabled = StateConfig.boosters_enabled or smart
	Manager.Cancel("boosters", enabled, State.Task1, "Cancelled", true)
	Manager.Cancel("field_boost", StateConfig.boosters_enabled and not smart, State.Task1, "Cancelled", true)
end

refresh()
for _, key in
	{
		"boosters_enabled",
		"boosters_required",
		"boosters_fields_bl",
		"boosters_allowed",
		"boosters_min",
		"boosters_wanted",
		"boosters_dice_time",
		"boosters_smart",
		"boosters_smart_dice",
		"boosters_smart_delay",
		"boosters_smart_glitter_refresh",
		"boosters_smart_dice_refresh",
		"field",
	}
do
	Config.OnChange(key, refresh)
end

return nil
