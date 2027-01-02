const Types = require("@s/types")
const State = require("@s/state")
const Config = require("@s/core/config")
const StateConfig = Config.State

const Field = require("@s/movement/field")
const FieldNames = Field.FieldNames
const FieldAvailable = require("@s/features/field_available")
const Remotes = require("@s/remotes")

const STARTER_FIELDS: { [string]: boolean } = {
	["Sunflower Field"] = true,
	["Dandelion Field"] = true,
	["Mushroom Field"] = true,
	["Blue Flower Field"] = true,
}

const DRIVE_BUNDLES: { [string]: { Bundle: string, EggKey: string } } = {
	Red = { Bundle = "Robo Bear Red Drive", EggKey = "RedDrive" },
	Blue = { Bundle = "Robo Bear Blue Drive", EggKey = "BlueDrive" },
	White = { Bundle = "Robo Bear White Drive", EggKey = "WhiteDrive" },
	Glitched = { Bundle = "Robo Bear Glitched Drive", EggKey = "GlitchedDrive" },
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

const function GetActiveChallenge(data: Types.ClientStatCache?): any?
	const d = data or Remotes.Cache()
	const rc = d.RoboChallenges
	return if rc then rc.ActiveChallenge else nil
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

return {
	DRIVE_BUNDLES = DRIVE_BUNDLES,
	GetActiveChallenge = GetActiveChallenge,
	GetUpgradeLevel = GetUpgradeLevel,
	HasDigitalBeeInHive = HasDigitalBeeInHive,
	IsDigitalBeeActive = IsDigitalBeeActive,
	GetBestField = GetBestField,
	ChooseQuest = ChooseQuest,
	ChooseBee = ChooseBee,
	ProcessUpgrades = ProcessUpgrades,
}
