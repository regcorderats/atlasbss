const Types = require("@s/types")
const State = require("@s/state")
const Listeners = require("@s/core/listeners")

const Config = require("@s/core/config")
const StateConfig = Config.State

const Field = require("@s/movement/field")
const FieldNames = Field.FieldNames
const FieldAvailable = require("@s/features/field_available")
const Movement = require("@s/movement")
const Walk = require("@s/movement/walk")
const Shops = require("@s/movement/shops")

const Equipment = require("@s/features/equipment")
const Toys = require("@s/features/toys")

const Remotes = require("@s/remotes")
const Events = Remotes.Events
const Services = require("@s/services")
const Player = Services.LocalPlayer
const WaitWhile = Services.WaitWhile

const STARTER_FIELDS: { [string]: boolean } = {
	["Sunflower Field"] = true,
	["Dandelion Field"] = true,
	["Mushroom Field"] = true,
	["Blue Flower Field"] = true,
}

const COG_UPGRADES: { [string]: number } = {
	["Stack Overflow"] = 100,
	Monetize = 96,
	NFT = 92,
	Crypto = 90,
	Credit = 88,
	Botnet = 80,
	RAM = 76,
	Subscribe = 74,
	beeBay = 72,
	Fission = 70,
}

-- Exact marginal +Cogs/round per stack from ReplicatedStorage.RBCUpgrades.
-- Monetize scales dynamically with active Hive Combos (+1 Cog/round per active combo).
const COG_PER_ROUND_GAIN: { [string]: number } = {
	["Stack Overflow"] = 10,
	NFT = 4,
	Crypto = 3,
	Credit = 2,
	Botnet = 1,
	RAM = 1,
	Subscribe = 1,
	beeBay = 1,
	Fission = 1,
}

const NEGATIVE_COG_UPGRADES: { [string]: boolean } = {
	GPU = true,
	Multithread = true,
	["White Noise"] = true,
	Furnace = true,
	["Pop-Up"] = true,
	F5 = true,
}

const UNIVERSAL_UPGRADES: { [string]: number } = {
	["Multi-Core"] = 100,
	Autocomplete = 98,
	DDoS = 95,
	["Stack Overflow"] = 92,
	Overclock = 90,
	Optimize = 88,
	Corrupt = 86,
	["Pseudo-RNG"] = 85,
	Reboot = 82,
	Bruteforce = 80,
	F5 = 78,
	Fission = 76,
	Multithread = 74,
	Synchronize = 72,
	Network = 70,
	Bandwidth = 68,
	Expansion = 66,
	Iterate = 62,
	Homepage = 60,
	Router = 58,
	FOV = 56,
	APM = 55,
	Proxy = 54,
	Codec = 52,
	Saturate = 50,
	Equalize = 48,
	Sharpen = 45,
	Defragment = 42,
}

const PRESET_UPGRADES: { [string]: { [string]: number } } = {
	Red = {
		["Overfit: Red"] = 86,
		["SSD: Red"] = 84,
		["Respec: Red"] = 82,
		Furnace = 88,
		Inject = 76,
		Trojan = 74,
		Malware = 72,
		Demarcate = 70,
		Commit = 64,
		["Overfit: Blue"] = -50,
		["SSD: Blue"] = -40,
		["Respec: Blue"] = -50,
		["Overfit: White"] = -30,
		["Respec: White"] = -40,
	},
	Blue = {
		["Overfit: Blue"] = 86,
		["SSD: Blue"] = 84,
		["Respec: Blue"] = 82,
		["Blue Screen"] = 90,
		Bluetooth = 85,
		["Fluid Simulation"] = 82,
		Torrent = 76,
		["The Cloud"] = 74,
		Dynamo = 70,
		["Overfit: Red"] = -50,
		["SSD: Red"] = -40,
		["Respec: Red"] = -50,
		["Overfit: White"] = -30,
		["Respec: White"] = -40,
	},
	White = {
		["Overfit: White"] = 86,
		["SSD: White"] = 84,
		["Respec: White"] = 82,
		["White Noise"] = 88,
		Demarcate = 84,
		["Pop-Up"] = 76,
		["Client-Side"] = 74,
		["Overfit: Red"] = -40,
		["Overfit: Blue"] = -40,
		["Respec: Red"] = -50,
		["Respec: Blue"] = -50,
	},
}

const PRESET_BEES: { [string]: { [string]: number } } = {
	Red = {
		Digital = 100,
		Precise = 95,
		Spicy = 92,
		Bear = 90,
		Vector = 85,
		Tabby = 84,
		Fuzzy = 80,
		Music = 78,
		Baby = 74,
		Festive = 72,
		Gummy = 70,
		Riley = 68,
		Shy = 66,
		Demon = 64,
		Rage = 62,
		Vicious = 60,
		Carpenter = 58,
		Photon = 56,
		Crimson = 55,
	},
	Blue = {
		Digital = 100,
		Buoyant = 95,
		Tadpole = 94,
		Bear = 90,
		Tabby = 86,
		Fuzzy = 82,
		Music = 80,
		Baby = 76,
		Diamond = 74,
		Ninja = 72,
		Cobalt = 70,
		Bucko = 68,
		Frosty = 66,
		Bubble = 64,
		Gummy = 62,
		Vicious = 60,
		Festive = 58,
		Commander = 56,
	},
	White = {
		Digital = 100,
		Vector = 95,
		Precise = 92,
		Bear = 90,
		Gummy = 88,
		Tabby = 86,
		Fuzzy = 82,
		Carpenter = 80,
		Music = 78,
		Baby = 74,
		Windy = 72,
		Lion = 70,
		Photon = 68,
		Festive = 66,
		Vicious = 60,
		Commander = 58,
	},
}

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

const DRIVE_BUNDLES: { [string]: { Bundle: string, EggKey: string } } = {
	Red = { Bundle = "Robo Bear Red Drive", EggKey = "RedDrive" },
	Blue = { Bundle = "Robo Bear Blue Drive", EggKey = "BlueDrive" },
	White = { Bundle = "Robo Bear White Drive", EggKey = "WhiteDrive" },
	Glitched = { Bundle = "Robo Bear Glitched Drive", EggKey = "GlitchedDrive" },
}

local last_pass_buy = 0
local last_claim_attempt = 0
local drive_buy_cooldown_until = 0
local drive_buy_failures = 0
local prompt_seq = 0
local round_drives_used: { [string]: number } = {}
local last_material_round = 0

Config.Subscribe("rbc_buy_drives", function()
	drive_buy_cooldown_until = 0
	drive_buy_failures = 0
end)

const function GetActiveChallenge(data: Types.ClientStatCache?): any?
	const d = data or Remotes.Cache()
	const rc = d.RoboChallenges
	return if rc then rc.ActiveChallenge else nil
end

const function IsActive(data: Types.ClientStatCache?): boolean
	return GetActiveChallenge(data) ~= nil
end

const function IsRoundRunning(data: Types.ClientStatCache?): boolean
	const ch = GetActiveChallenge(data)
	if not ch then
		return false
	end
	const state = ch.RoundState
	return state ~= nil and state ~= "Complete" and state ~= "Lost"
end

const function GetRound(data: Types.ClientStatCache?): number
	const ch = GetActiveChallenge(data)
	return if ch and type(ch.Round) == "number" then ch.Round else 0
end

const function GetUpgradeLevel(challenge: any, name: string): number
	if not challenge or type(challenge.ActiveUpgrades) ~= "table" then
		return 0
	end
	for _, entry in challenge.ActiveUpgrades do
		if entry[1] == name then
			return entry[2] or 0
		end
	end
	return 0
end

const function HasDigitalBeeInHive(data: Types.ClientStatCache): boolean
	const comb = data.Honeycomb
	if type(comb) ~= "table" then
		return false
	end
	for _, col in comb do
		if type(col) == "table" then
			for _, cell in col do
				if type(cell) == "table" and cell.Type == "Digital" then
					return true
				end
			end
		end
	end
	return false
end

const function IsDigitalBeeActive(data: Types.ClientStatCache, challenge: any): boolean
	if not challenge or type(challenge.ActiveBees) ~= "table" then
		return false
	end
	for col, rows in challenge.ActiveBees do
		if type(rows) == "table" then
			for row in rows do
				const bee = Remotes.StatTools.GetBeeFile(data, col, row)
				if bee and bee.Type == "Digital" then
					return true
				end
			end
		end
	end
	return false
end

const function GetBestField(color: string): string?
	local configured: string?
	local list: { string }

	if color == "Blue" then
		configured, list = StateConfig.rbc_best_blue_field, Field.ListBlue()
	elseif color == "Red" then
		configured, list = StateConfig.rbc_best_red_field, Field.ListRed()
	elseif color == "White" then
		configured, list = StateConfig.rbc_best_white_field, Field.ListWhite()
	else
		return StateConfig.field
	end

	if configured and configured ~= "None" and FieldNames[configured] and FieldAvailable(configured) then
		return configured
	end

	for i = #list, 1, -1 do
		const f = list[i]
		if FieldAvailable(f) then
			return f
		end
	end

	return StateConfig.field
end

const function get_quest_color(quest: any): (string?, boolean, boolean)
	const tasks = quest and quest.Tasks
	if type(tasks) ~= "table" then
		return nil, false, false
	end

	local color_counts: { [string]: number } = { Red = 0, Blue = 0, White = 0 }
	local has_convert = false
	local all_starter = #tasks > 0

	for _, t in tasks do
		if t.Type == "Convert Pollen" then
			has_convert = true
			all_starter = false
		else
			if t.Zone then
				if not STARTER_FIELDS[t.Zone] then
					all_starter = false
				end
				const fc = Field.FieldColors[t.Zone]
				if fc and color_counts[fc] ~= nil then
					color_counts[fc] += 1
				end
			else
				all_starter = false
			end

			if t.Color and color_counts[t.Color] ~= nil then
				color_counts[t.Color] += 1
			end
		end
	end

	local best_color: string?
	local best_count = 0
	for c, n in color_counts do
		if n > best_count then
			best_color = c
			best_count = n
		end
	end

	return best_color, has_convert, all_starter
end

const function score_quest(quest: any, challenge: any): number
	const preset = StateConfig.rbc_preset
	const round = challenge.Round or 1
	const reward = quest.Reward or 0
	const color, has_convert, all_starter = get_quest_color(quest)

	local score = reward * 2

	if has_convert and not StateConfig.rbc_cog_convert then
		score -= 200
	end

	if StateConfig.rbc_homepage and all_starter then
		const hp_lvl = GetUpgradeLevel(challenge, "Homepage")
		if hp_lvl >= StateConfig.rbc_homepage_min then
			score += 120
		end
	end

	if color == preset then
		score += 80
	elseif color ~= nil then
		score -= 30
	end

	if StateConfig.rbc_highest_cog and round <= StateConfig.rbc_cog_max_round then
		if not has_convert or StateConfig.rbc_cog_convert then
			score += reward * 10
		end
	end

	if type(quest.Tasks) == "table" then
		for _, t in quest.Tasks do
			if t.Zone == "Ant Field" then
				score -= 100
			elseif t.Zone and FieldNames[t.Zone] and not FieldAvailable(t.Zone) then
				score -= 150
			end
		end
	end

	return score
end

const function ChooseQuest(quest_options: { any }, max_rerolls: number?): number | "reroll"
	const data = Remotes.Cache()
	const challenge = GetActiveChallenge(data)
	if not challenge or #quest_options == 0 then
		return 1
	end

	const round = challenge.Round or 1
	const preset = StateConfig.rbc_preset
	const can_reroll = StateConfig.rbc_reroll_quests
		and round >= StateConfig.rbc_reroll_quests_min
		and type(max_rerolls) == "number"
		and (challenge.QuestRerolls or 0) < max_rerolls

	if can_reroll then
		local matches_preset = false
		for _, q in quest_options do
			const color, has_convert, all_starter = get_quest_color(q)
			if
				(color == preset or (StateConfig.rbc_homepage and all_starter))
				and (not has_convert or StateConfig.rbc_cog_convert)
			then
				matches_preset = true
				break
			end
		end

		if not matches_preset then
			return "reroll"
		end
	end

	local best_idx = 1
	local best_score = -math.huge

	for i, q in quest_options do
		const s = score_quest(q, challenge)
		if s > best_score then
			best_score = s
			best_idx = i
		end
	end

	return best_idx
end

const function score_bee(bee_file: any): number
	if not bee_file then
		return -100
	end

	const bee_type = bee_file.Type
	const preset = StateConfig.rbc_preset
	const preset_table = PRESET_BEES[preset] or PRESET_BEES.Red
	const custom_prio = Config.Values.rbc_bee_priority

	local score = preset_table[bee_type] or 30
	if type(custom_prio) == "table" and custom_prio[bee_type] == true then
		score += 60
	end

	if Remotes.BeeStats.HasTrait(bee_file, "Gifted") then
		score += 5
	end
	score += (bee_file.Lvl or 1) * 0.2
	if Remotes.BeeStats.GetBeequip(bee_file) then
		score += 2
	end

	return score
end

const function ChooseBee(bee_options: { { number } }): number | "reroll"
	const data = Remotes.Cache()
	const challenge = GetActiveChallenge(data)
	if not challenge or #bee_options == 0 then
		return 1
	end

	local has_digital_opt = false
	local best_idx = 1
	local best_score = -math.huge

	for i, coord in bee_options do
		const bee = Remotes.StatTools.GetBeeFile(data, coord[1], coord[2])
		if bee and bee.Type == "Digital" then
			has_digital_opt = true
		end

		const s = score_bee(bee)
		if s > best_score then
			best_score = s
			best_idx = i
		end
	end

	if
		not has_digital_opt
		and StateConfig.rbc_reroll_bees
		and (challenge.RoundBeeRerolls or 0) < StateConfig.rbc_reroll_bees_max
		and HasDigitalBeeInHive(data)
		and not IsDigitalBeeActive(data, challenge)
	then
		const cost = Remotes.RoboBearConstants.GetBeeRerollCost(challenge.RoundBeeRerolls or 0, challenge.Round or 1)
		if (data.Eggs.Cog or 0) >= cost then
			return "reroll"
		end
	end

	return best_idx
end

const function has_drive_buy_goal(data: Types.ClientStatCache): boolean
	for color, enabled in StateConfig.rbc_buy_drives do
		if enabled then
			const info = DRIVE_BUNDLES[color]
			if info and (data.Eggs[info.EggKey] or 0) < 5 then
				return true
			end
		end
	end
	return false
end

const function estimate_monetize_total_cogs(
	data: Types.ClientStatCache,
	challenge: any,
	round: number,
	target_round: number
): number
	const payout_rounds = target_round - round + 1
	if payout_rounds <= 0 then
		return 0
	end

	const hc_mod = Remotes.HiveCombos
	if hc_mod and hc_mod.Enabled == false then
		return 0
	end

	const hc_data = (data :: any).HiveCombos
	const saved_active = if type(hc_data) == "table" and type(hc_data.Active) == "table" then hc_data.Active else nil
	if not saved_active or #saved_active == 0 then
		return 0
	end

	const ok_from, combos = pcall(hc_mod.FromSaved, saved_active)
	if not ok_from or type(combos) ~= "table" or #combos == 0 then
		return 0
	end

	const active_bees_map = if challenge and type(challenge.ActiveBees) == "table" then challenge.ActiveBees else {}
	local active_bee_count = 0
	for _, rows in active_bees_map do
		if type(rows) == "table" then
			for _ in rows do
				active_bee_count += 1
			end
		end
	end

	local total_bees = 0
	const comb = data.Honeycomb
	if type(comb) == "table" then
		for _, col in comb do
			if type(col) == "table" then
				for _, cell in col do
					if type(cell) == "table" and type(cell.Type) == "string" then
						total_bees += 1
					end
				end
			end
		end
	end
	const remaining_pool = math.max(1, math.max(total_bees, State.Bees) - active_bee_count)

	const missing_counts: { number } = {}
	for _, entry in combos do
		const slots = if type(entry) == "table" then entry.Slots else nil
		if type(slots) == "table" and #slots > 0 then
			local missing = 0
			for _, coord in slots do
				const col_key = "x" .. tostring(coord[1])
				const row_key = "y" .. tostring(coord[2])
				const col_tbl = active_bees_map[col_key]
				if not (type(col_tbl) == "table" and col_tbl[row_key]) then
					missing += 1
				end
			end
			table.insert(missing_counts, missing)
		end
	end

	if #missing_counts == 0 then
		return 0
	end

	local expected_total = 0
	for r = round, target_round do
		const p = math.clamp((2 * (r - round)) / remaining_pool, 0, 1)
		for _, missing in missing_counts do
			if missing == 0 then
				expected_total += 1
			elseif p > 0 then
				expected_total += p ^ missing
			end
		end
	end

	return expected_total
end

const function estimate_cog_net_profit(
	name: string,
	cost: number,
	round: number,
	target_round: number,
	data: Types.ClientStatCache,
	challenge: any
): number?
	if name == "Monetize" then
		return estimate_monetize_total_cogs(data, challenge, round, target_round) - cost
	end

	const per_round = COG_PER_ROUND_GAIN[name]
	if not per_round then
		return nil
	end

	const payout_rounds = math.max(0, target_round - round + 1)
	return per_round * payout_rounds - cost
end

const function score_upgrade(
	name: string,
	round: number,
	cost: number,
	saving_for_drives: boolean,
	data: Types.ClientStatCache,
	challenge: any
): number
	const custom_enabled = StateConfig.rbc_upgrades
	const custom_map = Config.Values.rbc_custom_upgrades
	const is_cog_upg = StateConfig.rbc_cog_upgrades and COG_UPGRADES[name] ~= nil
	const smart_cog = StateConfig.rbc_cog_upgrades and StateConfig.rbc_smart_cog_buy
	const target_round = StateConfig.rbc_smart_cog_target_round

	if is_cog_upg then
		if smart_cog then
			const net_profit = estimate_cog_net_profit(name, cost, round, target_round, data, challenge)
			if net_profit and net_profit >= 1 then
				const roi = net_profit / math.max(1, cost)
				return 105 + math.min(50, net_profit * 2 + roi * 10)
			end
		elseif round <= 15 then
			return COG_UPGRADES[name] + 25
		end
	end

	if custom_enabled then
		if type(custom_map) == "table" and custom_map[name] then
			const preset_map = PRESET_UPGRADES[StateConfig.rbc_preset]
			return (if preset_map then preset_map[name] else nil) or UNIVERSAL_UPGRADES[name] or 60
		end
		return -10
	end

	-- When saving Cogs for Drives and Buy Custom Upgrades is OFF, only buy Cog upgrades
	if saving_for_drives then
		return -10
	end

	const neg_cutoff = if smart_cog then math.max(1, target_round - 2) else 12
	if StateConfig.rbc_cog_upgrades and round <= neg_cutoff and NEGATIVE_COG_UPGRADES[name] then
		return -10
	end

	const preset_map = PRESET_UPGRADES[StateConfig.rbc_preset]
	if preset_map and preset_map[name] then
		return preset_map[name]
	end

	return UNIVERSAL_UPGRADES[name] or -10
end

const function ProcessUpgrades(upgrade_options: { any })
	const data = Remotes.Cache()
	const challenge = GetActiveChallenge(data)
	if not challenge then
		return
	end

	const round = challenge.Round or 1
	const cogs = data.Eggs.Cog or 0
	const saving_for_drives = has_drive_buy_goal(data)

	local best_buy_idx: number?
	local best_buy_score = 0
	local best_lock_idx: number?
	local best_lock_score = 75

	for i, opt in upgrade_options do
		if opt == "None" or type(opt) ~= "table" then
			continue
		end

		const name = opt[1]
		const cost = opt[2] or 999
		const locked = opt[3] == true
		const score = score_upgrade(name, round, cost, saving_for_drives, data, challenge)

		if score <= 0 then
			continue
		end

		if cost <= cogs and score > best_buy_score then
			best_buy_score = score
			best_buy_idx = i
		elseif cost > cogs and not locked then
			-- Locking delays purchase until next round (1 fewer payout round for Cog ROI)
			const lock_score = score_upgrade(name, round + 1, cost, saving_for_drives, data, challenge)
			if lock_score >= best_lock_score then
				best_lock_score = lock_score
				best_lock_idx = i
			end
		end
	end

	if best_buy_idx then
		State.RoboBearPendingUntil = os.clock() + 5
		Remotes.Event.RoboBearUpgradeSelect(best_buy_idx)
		return
	end

	if best_lock_idx then
		State.RoboBearPendingUntil = os.clock() + 5
		Remotes.Event.RoboBearUpgradeLock(best_lock_idx, true)
		task.wait(0.35)
	end

	const skip_late_cog_reroll = saving_for_drives
		and not StateConfig.rbc_upgrades
		and StateConfig.rbc_cog_upgrades
		and StateConfig.rbc_smart_cog_buy
		and round > StateConfig.rbc_smart_cog_target_round - 2

	if
		not skip_late_cog_reroll
		and StateConfig.rbc_reroll_upgrades
		and (challenge.RoundUpgradeRerolls or 0) < StateConfig.rbc_reroll_upgrades_max
	then
		const reroll_cost = Remotes.RoboBearConstants.GetUpgradeRerollCost(challenge.RoundUpgradeRerolls or 0, round)
		if cogs >= reroll_cost + 8 then
			State.RoboBearPendingUntil = os.clock() + 5
			Remotes.Event.RoboBearReroll()
			return
		end
	end

	State.RoboBearPendingUntil = os.clock() + 5
	Remotes.Event.RoboBearRoundStart()
end

const function handle_cog_amulet()
	if not StateConfig.amulet_cog_old and not StateConfig.amulet_cog then
		return
	end

	const gui = Player.PlayerGui:FindFirstChild("ScreenGui")
	const popup_ui = if gui then gui:FindFirstChild("RewardsPopUp") else nil
	if popup_ui and popup_ui:IsA("GuiObject") then
		WaitWhile(function()
			return State.Active and not popup_ui.Visible
		end, 3.5)
		if not popup_ui.Visible then
			return
		end
		-- Wait past RewardsPopUp's 0.5s click guard (tick() - u7 < 0.5)
		task.wait(0.6)
	else
		task.wait(0.8)
	end

	const popup = Remotes.RewardsPopUp
	if not popup then
		return
	end

	-- Keep old Cog Amulet automatically if configured so RBC doesn't stall
	const ok, upvalues = pcall(debug.getupvalues, popup.Show)
	if not ok or type(upvalues) ~= "table" then
		return
	end

	local pending: any = nil
	local pending_idx: number? = nil
	for idx, val in upvalues do
		if type(val) == "table" and val.Category == "Amulet" and type(val.Type) == "string" then
			pending = val
			pending_idx = idx
			break
		end
	end

	if not pending then
		return
	end

	if string.find(pending.Type, "Cog", 1, true) then
		const group = Remotes.Amulets.GetGroup(pending.Type)
		if group then
			Remotes.Event.ClientRejectAmulet(group, pending.Type)
			if pending_idx then
				pcall(debug.setupvalue, popup.Show, pending_idx, nil)
			end
			pcall(popup.Close)
		end
	end
end

const function ClaimEndScreenIfOpen(): boolean
	const gui = Player.PlayerGui:FindFirstChild("ScreenGui")
	const prompt = if gui then gui:FindFirstChild("RoboBearPrompt") else nil
	if not prompt or not prompt:IsA("GuiObject") or not prompt.Visible then
		return false
	end

	const end_screen = prompt:FindFirstChild("EndScreen", true)
	if not end_screen or not end_screen:IsA("GuiObject") or not end_screen.Visible then
		return false
	end

	const now = os.clock()
	if now - last_claim_attempt < 1.5 then
		return true
	end
	last_claim_attempt = now

	-- Fire BSS's own "CLAIM REWARDS!" button handler (StartRoundButton.MouseButton1Click)
	-- so RoboBearGui both sends RoboBearClaimRewards AND calls ClosePromptBox() to unfreeze
	-- movement, remove RBC blur, and restore normal music.
	const claim_btn = prompt:FindFirstChild("StartRoundButton", true)
	if claim_btn and claim_btn:IsA("GuiButton") then
		for _, conn in getconnections(claim_btn.MouseButton1Click) do
			const fn = conn.Function
			if fn then
				pcall(Remotes.SecureCall, fn, Services.ReplicatedStorage.Gui.RoboBearGui)
			end
		end
	end

	WaitWhile(function()
		return State.Active and prompt.Visible
	end, 0.6)

	-- Fallback in case the button click was debounced or failed to close the prompt box
	if prompt.Visible then
		Remotes.Event.RoboBearClaimRewards()
		pcall(Remotes.RoboBearGui.ClosePromptBox)
		pcall(Remotes.MusicPlayer.SetClientOverrideSong, nil)
	end

	task.spawn(handle_cog_amulet)
	return true
end

const function CloseInfoBoxIfOpen()
	pcall(Remotes.RoboBearGui.CloseInfoBox)
	pcall(Remotes.MusicPlayer.SetClientOverrideSong, nil)

	task.delay(0.35, function()
		if not IsRoundRunning() then
			const gui = Player.PlayerGui:FindFirstChild("ScreenGui")
			const ch_info = if gui then gui:FindFirstChild("ChallengeInfo") else nil
			const rb_info = if ch_info then ch_info:FindFirstChild("RBChallengeInfo") else nil
			if rb_info and rb_info:IsA("GuiObject") and rb_info.Visible then
				rb_info.Visible = false
			end
		end
	end)
end

const function SyncStateFromServer(): boolean
	const was_running = IsRoundRunning()
	const ok = Remotes.RefreshStat("RoboChallenges")
	if not ok then
		return false
	end

	if was_running and not IsRoundRunning() then
		State.RoboBearPendingUntil = nil
		CloseInfoBoxIfOpen()
		const console = State.Console
		if console then
			console.Warn("RBC round end desync detected, synced state from server")
		end
		if not IsActive() then
			task.spawn(function()
				task.wait(0.4)
				if not ClaimEndScreenIfOpen() then
					pcall(Remotes.RoboBearGui.ClosePromptBox)
					handle_cog_amulet()
				end
			end)
		end
	end

	return true
end

const function is_finish_button_ready(): boolean
	const gui = Player.PlayerGui:FindFirstChild("ScreenGui")
	const ch_info = if gui then gui:FindFirstChild("ChallengeInfo") else nil
	const rb_info = if ch_info then ch_info:FindFirstChild("RBChallengeInfo") else nil
	if not rb_info or not rb_info:IsA("GuiObject") or not rb_info.Visible then
		return true
	end
	const main_frame = rb_info:FindFirstChild("MainFrame")
	const btn = if main_frame then main_frame:FindFirstChild("EndRoundButton") else nil
	const txt = if btn then btn:FindFirstChild("Text1") else nil
	if txt and txt:IsA("TextLabel") then
		return txt.Text == "FINISH"
	end
	return true
end

const function EndRound(context: Types.Context, quit: boolean): boolean
	if not quit then
		-- Wait for BSS UI to flip QUIT -> FINISH and let final pollen/mob callbacks settle
		WaitWhile(function()
			return not context.Cancelled and IsRoundRunning() and not is_finish_button_ready()
		end, 1.5)

		WaitWhile(function()
			return not context.Cancelled and IsRoundRunning()
		end, 0.6)

		if context.Cancelled or not IsRoundRunning() then
			return true
		end
	end

	Remotes.Event.RoboBearRoundEnd(quit)
	WaitWhile(function()
		return not context.Cancelled and IsRoundRunning()
	end, 4)

	if context.Cancelled or not IsRoundRunning() then
		return true
	end

	SyncStateFromServer()
	if not IsRoundRunning() then
		return true
	end

	-- Server still reports the round active: sync Totals in case client quest progress drifted ahead
	if not quit then
		Remotes.RefreshStat("Totals")
	end
	return false
end

const function SetPromptListeners(enabled: boolean)
	if not enabled then
		Listeners.Disconnect("rbc_quest_sel")
		Listeners.Disconnect("rbc_bee_sel")
		Listeners.Disconnect("rbc_upg_sel")
		Listeners.Disconnect("rbc_round_start")
		Listeners.Disconnect("rbc_round_end")
		Listeners.Disconnect("rbc_end")
		State.RoboBearPendingUntil = nil
		return
	end

	if Listeners.Get("rbc_quest_sel") then
		return
	end

	Listeners.Add(
		"rbc_quest_sel",
		Events.RoboBearQuestSelect.OnClientEvent:Connect(function(options, max_rerolls)
			if not StateConfig.rbc_enabled or not State.Active then
				return
			end
			State.RoboBearPendingUntil = os.clock() + 5
			prompt_seq += 1
			const seq = prompt_seq
			task.spawn(function()
				task.wait(0.45)
				if seq ~= prompt_seq or not StateConfig.rbc_enabled or not State.Active then
					return
				end
				const ok, choice = pcall(ChooseQuest, options, max_rerolls)
				if not ok or seq ~= prompt_seq or not StateConfig.rbc_enabled then
					return
				end

				if choice == "reroll" then
					State.RoboBearPendingUntil = os.clock() + 5
					Remotes.Event.RoboBearReroll()
				elseif type(choice) == "number" then
					State.RoboBearPendingUntil = os.clock() + 5
					Remotes.Event.RoboBearQuestSelect(choice)
				end
			end)
		end)
	)

	Listeners.Add(
		"rbc_bee_sel",
		Events.RoboBearBeeSelect.OnClientEvent:Connect(function(options)
			if not StateConfig.rbc_enabled or not State.Active then
				return
			end
			State.RoboBearPendingUntil = os.clock() + 5
			prompt_seq += 1
			const seq = prompt_seq
			task.spawn(function()
				task.wait(0.45)
				if seq ~= prompt_seq or not StateConfig.rbc_enabled or not State.Active then
					return
				end
				const ok, choice = pcall(ChooseBee, options)
				if not ok or seq ~= prompt_seq or not StateConfig.rbc_enabled then
					return
				end

				if choice == "reroll" then
					State.RoboBearPendingUntil = os.clock() + 5
					Remotes.Event.RoboBearReroll()
				elseif type(choice) == "number" then
					State.RoboBearPendingUntil = os.clock() + 5
					Remotes.Event.RoboBearBeeSelect(choice)
				end
			end)
		end)
	)

	Listeners.Add(
		"rbc_upg_sel",
		Events.RoboBearUpgradeSelect.OnClientEvent:Connect(function(options)
			if not StateConfig.rbc_enabled or not State.Active then
				return
			end
			State.RoboBearPendingUntil = os.clock() + 5
			prompt_seq += 1
			const seq = prompt_seq
			task.spawn(function()
				task.wait(0.45)
				if seq ~= prompt_seq or not StateConfig.rbc_enabled or not State.Active then
					return
				end
				pcall(ProcessUpgrades, options)
			end)
		end)
	)

	Listeners.Add(
		"rbc_round_start",
		Events.RoboBearRoundStart.OnClientEvent:Connect(function()
			State.RoboBearPendingUntil = nil
		end)
	)

	Listeners.Add(
		"rbc_round_end",
		Events.RoboBearRoundEnd.OnClientEvent:Connect(function()
			State.RoboBearPendingUntil = nil
		end)
	)

	Listeners.Add(
		"rbc_end",
		Events.RoboBearChallengeEnd.OnClientEvent:Connect(function()
			State.RoboBearPendingUntil = nil
			if not StateConfig.rbc_enabled or not State.Active then
				return
			end
			task.spawn(function()
				task.wait(0.8)
				if not ClaimEndScreenIfOpen() then
					Remotes.Event.RoboBearClaimRewards()
					pcall(Remotes.RoboBearGui.ClosePromptBox)
					pcall(Remotes.MusicPlayer.SetClientOverrideSong, nil)
					handle_cog_amulet()
				end
			end)
		end)
	)
end

const DRIVE_BUY_ORDER = { "Glitched", "Red", "Blue", "White" }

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

	-- RoboBearChallenge.Terrain is a 3D bounding volume (not a thin Floor pad).
	-- Prefer Shops.DigitalBeeShop when inside Terrain so we stay on the walkable alcove floor.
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
	-- Movement.Move accepts up to 9 studs away; step into RoboBearChallenge.Terrain if outside it
	const outside_shop = if shop_terrain
		then not is_point_in_part(root.Position, shop_terrain)
		else (root.Position - shop_pos).Magnitude > 2.5
	if outside_shop then
		Walk.WalkTo(humanoid, root, shop_pos, 2, false)
		humanoid:Move(Vector3.zero, false)
	end

	-- Let server receive our updated alcove position before calling ItemPackageEvent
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

const DRIVE_USE_MAP: { { Color: string, Name: string, EggKey: string } } = {
	{ Color = "Red", Name = "Red Drive", EggKey = "RedDrive" },
	{ Color = "Blue", Name = "Blue Drive", EggKey = "BlueDrive" },
	{ Color = "White", Name = "White Drive", EggKey = "WhiteDrive" },
	{ Color = "Glitched", Name = "Glitched Drive", EggKey = "GlitchedDrive" },
}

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
	if digital_only and not IsDigitalBeeActive(data, challenge) then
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
	const active_ch = challenge or GetActiveChallenge(data)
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
				and (not IsDigitalBeeActive(data, active_ch) or is_drive_capped_for_digital(data, mat.EggKey))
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
	GetActiveChallenge = GetActiveChallenge,
	IsActive = IsActive,
	IsRoundRunning = IsRoundRunning,
	IsDigitalBeeActive = IsDigitalBeeActive,
	GetRound = GetRound,
	GetBestField = GetBestField,
	SetPromptListeners = SetPromptListeners,
	ClaimEndScreenIfOpen = ClaimEndScreenIfOpen,
	CloseInfoBoxIfOpen = CloseInfoBoxIfOpen,
	SyncStateFromServer = SyncStateFromServer,
	EndRound = EndRound,
	BuyDrives = BuyDrives,
	BuyRoboPass = BuyRoboPass,
	EquipGear = EquipGear,
	RunDrives = RunDrives,
	RunMaterials = RunMaterials,
}
