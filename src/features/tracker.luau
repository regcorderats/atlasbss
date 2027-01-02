-- Live Bee Honey Estimator & All-Combo Trigger Tracker
-- Tracks:
--   1. Estimated Honey contribution per Bee Type (and per non-bee Source/Effect)
--      from ServerItemPackEvent (Pollen RawAmount/Amount/Converted + Bag-Convert distribution + Direct Honey)
--   2. ALL active Hive Combos (with automatic condition-trigger counting from buffs/tokens/FX/pollen/alerts)
--   3. ALL Gear/SSA/RBC Passives & Combos (exact trigger count, progress, cooldown via PlayerAbilityEvent)

const Services = require("@s/services")
const Player = Services.LocalPlayer
const Remotes = require("@s/remotes")
const Format = require("@s/utils/format")
const FormatNum = Format.FormatNum
const FormatTime = Format.FormatTime

export type HoneyEntry = {
	Key: string, -- Bee name (e.g. "Precise") or Source name (e.g. "Flame", "Tool")
	Label: string, -- Display label (e.g. "Precise Bee", "Flame")
	Kind: "Bee" | "Source",
	RawPollen: number,
	BagPollen: number,
	InstantHoney: number,
	ConvertedBagHoney: number,
	DirectHoney: number,
	Hits: number,
	Crits: number,
	SuperCrits: number,
}

export type HoneyRow = {
	Key: string,
	Label: string,
	Kind: "Bee" | "Source",
	BeeCount: number,
	GiftedCount: number,
	EstimatedHoney: number,
	AvgPerBee: number,
	SharePct: number,
	RawPollen: number,
	InstantHoney: number,
	ConvertedBagHoney: number,
	DirectHoney: number,
	Hits: number,
	Crits: number,
	SuperCrits: number,
}

export type HiveComboRow = {
	Name: string,
	DisplayName: string,
	Color: Color3,
	IsConditional: boolean,
	ConditionLabel: string,
	Triggers: number,
	RatePerMin: number,
	LastTriggered: number?,
	Description: string,
}

export type PassiveComboRow = {
	Name: string,
	Triggers: number,
	Progress: number,
	MaxProgress: number,
	CooldownRem: number,
	RatePerHr: number,
	LastTriggered: number?,
}

export type PetalTrackRow = {
	Color: string,
	Color3: Color3,
	Count: number,
	RatePerHr: number,
	SharePct: number,
}

export type PollenCategoryRow = {
	Name: string,
	Pollen: number,
	SharePct: number,
}

export type AbilityPollenRow = {
	Name: string,
	Pollen: number,
	SharePct: number,
}

export type TrackerSnapshot = {
	Paused: boolean,
	Elapsed: number,
	SessionHoney: number,
	TotalEstimatedHoney: number,
	TotalRawPollen: number,
	TotalInstantHoney: number,
	TotalConvertedBagHoney: number,
	TotalDirectHoney: number,
	Bees: { HoneyRow },
	Sources: { HoneyRow },
	All: { HoneyRow },
	PollenCategories: { PollenCategoryRow },
	TopAbilities: { AbilityPollenRow },
	HiveCombos: { HiveComboRow },
	Passives: { PassiveComboRow },
	TotalHiveComboTriggers: number,
	TotalPassiveTriggers: number,
	TotalPetalsCaught: number,
	PetalsPerHour: number,
	PetalsByColor: { PetalTrackRow },
}

const honey_val = Player.CoreStats.Honey
const pollen_val = Player.CoreStats.Pollen

-- Build exact Bee tag lookup dynamically from BSS BeeTypes
const VALID_BEE_TAG: { [string]: string } = {}
const KNOWN_BEE_NAMES: { [string]: boolean } = {}
pcall(function()
	const types = Remotes.BeeTypes.GetTypes()
	if type(types) == "table" then
		for bee_name in types do
			if type(bee_name) == "string" then
				KNOWN_BEE_NAMES[bee_name] = true
				VALID_BEE_TAG[`{bee_name} Bee`] = bee_name
			end
		end
	end
end)

-- Generic tags that should NOT override a more specific source/effect tag
const SUMMONED_TAGS: { [string]: boolean } = {
	["Summoned Common Bee"] = true,
	["Summoned Rare Bee"] = true,
	["Summoned Epic Bee"] = true,
	["Summoned Legendary Bee"] = true,
	["Summoned Mythic Bee"] = true,
	["Summoned Event Bee"] = true,
}

const GENERIC_TAGS: { [string]: boolean } = {
	Bee = true,
	["Gifted Bee"] = true,
	["Ungifted Bee"] = true,
	["Red Bee"] = true,
	["Blue Bee"] = true,
	["Colorless Bee"] = true,
	["White Bee"] = true,
	["Common Bee"] = true,
	["Rare Bee"] = true,
	["Epic Bee"] = true,
	["Legendary Bee"] = true,
	["Mythic Bee"] = true,
	["Event Bee"] = true,
	["Bee Ability"] = true,
	["Event Bee Ability"] = true,
	["Red Bee Ability"] = true,
	["Blue Bee Ability"] = true,
	["Colorless Bee Ability"] = true,
	["Red Ability"] = true,
	["Blue Ability"] = true,
	["White Ability"] = true,
	Ability = true,
	Pollen = true,
	Tagless = true,
	["Duped Ability"] = true,
	Lob = true,
	["Bee Gather"] = true,
	["Summoned Common Bee"] = true,
	["Summoned Rare Bee"] = true,
	["Summoned Epic Bee"] = true,
	["Summoned Legendary Bee"] = true,
	["Summoned Mythic Bee"] = true,
	["Summoned Event Bee"] = true,
}

-- Direct honey source -> Bee attribution where unambiguous
const DIRECT_SOURCE_TO_BEE: { [string]: string } = {
	["Honey Gift"] = "Honey",
	["Honey Gift+"] = "Honey",
	["Honey Bee"] = "Honey",
	["Festive Gift"] = "Festive",
	["Target Practice"] = "Precise",
	["Precise Bee"] = "Precise",
	["Coin Scatter"] = "Honey",
}

-- Tracker state
local paused = false
local start_clock = os.clock()
local paused_accum = 0
local pause_started: number? = nil
local start_honey = honey_val.Value

const entries: { [string]: HoneyEntry } = {}
const bag_pool: { [string]: number } = {}
local bag_pool_total = 0
local pending_convert_shares: { [string]: number }? = nil
local pending_convert_ts = 0

local total_raw_pollen = 0
local total_bag_pollen = 0
local total_instant_honey = 0
local total_converted_bag_honey = 0
local total_direct_honey = 0

const pollen_categories: { [string]: number } = {}
const ability_pollen: { [string]: number } = {}

-- Hive Combo tracking state
type TrackedHiveCombo = {
	Name: string,
	DisplayName: string,
	Color: Color3,
	IsConditional: boolean,
	ConditionLabel: string,
	Signals: { [string]: boolean },
	Description: string,
	Triggers: number,
	LastTriggered: number?,
	LastSignalClock: number,
}

const active_hive_combos: { [string]: TrackedHiveCombo } = {}
const hive_combo_order: { string } = {}
const signal_to_combos: { [string]: { TrackedHiveCombo } } = {}
local last_hive_combo_sync = 0

-- Passive / PlayerAbility combo tracking state
type TrackedPassive = {
	Name: string,
	Triggers: number,
	Progress: number,
	MaxProgress: number,
	CooldownUntil: number,
	LastTriggered: number?,
}

const tracked_passives: { [string]: TrackedPassive } = {}
const passive_order: { string } = {}
local star_saw_active_until = 0
local star_saw_progress_known = false

-- Cached hive bee counts (refreshed periodically)
const bee_counts: { [string]: number } = {}
const gifted_counts: { [string]: number } = {}
local last_hive_scan = 0

-- Last known collectible totals for computing exact token deltas
const last_collectible_totals: { [string]: number } = {}
local collectibles_initialized = false

-- Exact Pentamarks detector state (live marks + local Triangulate + Star Shower guard)
type TrackedMark = {
	Pos: Vector3,
	Radius: number,
}
type TrackedTriangulate = {
	Start: number,
	End: number,
	RootPos: Vector3,
	Part1: BasePart,
	EntityID: number?,
	MarksCaught: number,
	Credited: boolean,
}

const tracked_marks: { [number]: TrackedMark } = {}
const recent_triangulates: { TrackedTriangulate } = {}
local star_shower_until = 0

-- Exact Petals Caught tracking (PluckedPetal ID -> Color + PetalCollected server event)
type LivePetalInfo = {
	Color: string,
	Expires: number,
}

const PETAL_FALLBACK_COLORS: { [string]: Color3 } = {
	Red = Color3.fromRGB(249, 34, 34),
	Blue = Color3.fromRGB(33, 66, 249),
	White = Color3.fromRGB(249, 249, 249),
	Green = Color3.fromRGB(35, 232, 5),
	Black = Color3.fromRGB(58, 60, 68),
	Yellow = Color3.fromRGB(238, 204, 79),
	Scarlet = Color3.fromRGB(171, 19, 19),
	Cyan = Color3.fromRGB(29, 196, 222),
	Grey = Color3.fromRGB(127, 127, 127),
	Violet = Color3.fromRGB(124, 68, 207),
	Pink = Color3.fromRGB(255, 130, 201),
	Merigold = Color3.fromRGB(218, 168, 28),
	Periwinkle = Color3.fromRGB(150, 156, 236),
}

const live_petals: { [number]: LivePetalInfo } = {}
const petals_by_color: { [string]: number } = {}
local total_petals_caught = 0
local live_petal_count = 0

const function resolve_petal_color3(color_name: string): Color3
	const ptypes = Remotes.PetalTypes
	if type(ptypes) == "table" then
		const entry = ptypes[color_name]
		if type(entry) == "table" and typeof(entry.Color) == "Color3" then
			-- Slightly brighten pure-black petal swatch so it stays visible on dark UI cards
			if color_name == "Black" then
				return Color3.fromRGB(58, 60, 68)
			end
			return entry.Color
		end
	end
	return PETAL_FALLBACK_COLORS[color_name] or Color3.fromRGB(255, 150, 210)
end

const function get_elapsed(): number
	const now = os.clock()
	const extra_pause = if pause_started then now - pause_started else 0
	return math.max(1, now - start_clock - paused_accum - extra_pause)
end

const function scan_hive_bees()
	const now = os.clock()
	if now - last_hive_scan < 5 then
		return
	end
	last_hive_scan = now

	table.clear(bee_counts)
	table.clear(gifted_counts)

	const data = Remotes.Cache()
	const hc = data and data.Honeycomb
	if type(hc) ~= "table" then
		return
	end

	for _, col in hc do
		if type(col) == "table" then
			for _, cell in col do
				if type(cell) == "table" and type(cell.Type) == "string" then
					const bt = cell.Type
					bee_counts[bt] = (bee_counts[bt] or 0) + 1
					if type(cell.Traits) == "table" then
						for _, trait in cell.Traits do
							if trait == "Gifted" then
								gifted_counts[bt] = (gifted_counts[bt] or 0) + 1
								break
							end
						end
					end
				end
			end
		end
	end
end

const function get_or_create_entry(key: string, kind: "Bee" | "Source"): HoneyEntry
	const full_id = `{kind}:{key}`
	const existing = entries[full_id]
	if existing then
		return existing
	end

	const label = if kind == "Bee" then `{key} Bee` else key
	const entry: HoneyEntry = {
		Key = key,
		Label = label,
		Kind = kind,
		RawPollen = 0,
		BagPollen = 0,
		InstantHoney = 0,
		ConvertedBagHoney = 0,
		DirectHoney = 0,
		Hits = 0,
		Crits = 0,
		SuperCrits = 0,
	}
	entries[full_id] = entry
	return entry
end

-- =============================================================================
-- HIVE COMBO CLASSIFICATION & EXACT TRIGGER DETECTORS
-- =============================================================================
-- Only combos with an actual distinct trigger mechanic (e.g. Pentamarks: 5+ Marks
-- in Triangulate -> Shooting Star) are counted as triggered combos. Static /
-- buff-scaling combos (Mythic Trio, Red Faction, Walk On The Wild Side, etc.)
-- remain "Always Active" instead of fake-counting token/buff events.

const function describe_hive_combo(def: any): string
	const parts: { string } = {}
	if type(def.Display) == "string" and def.Display ~= "" then
		table.insert(parts, def.Display)
	end

	const ok, lines = pcall(function()
		const HiveComboText = require(game:GetService("ReplicatedStorage").HiveComboText :: any) :: any
		return HiveComboText.GetLines(def, false)
	end)
	if ok and type(lines) == "table" then
		for _, line in lines do
			if type(line) == "table" and type(line.Text) == "string" then
				table.insert(parts, line.Text)
			end
		end
	end

	return table.concat(parts, "\n")
end

const function classify_hive_combo(name: string, def: any): (boolean, string, { [string]: boolean }, string)
	const desc = describe_hive_combo(def)
	const low_name = string.lower(name)
	const low = string.lower(`{name}\n{desc}`)

	const signals: { [string]: boolean } = {
		[`alert:{low_name}`] = true,
	}

	-- Exact mechanic detector: Pentamarks (5+ Marks inside Triangulate -> Shooting Star)
	if
		string.find(low_name, "pentamark", 1, true)
		or (string.find(low, "shooting star", 1, true) and string.find(low, "triangulate", 1, true))
	then
		signals["combo:Pentamarks"] = true
		return true, "5+ Marks -> Shooting Star", signals, desc
	end

	return false, "Always Active", signals, desc
end

const function rebuild_signal_index()
	table.clear(signal_to_combos)
	for _, cname in hive_combo_order do
		const row = active_hive_combos[cname]
		if row then
			for sig in row.Signals do
				local bucket = signal_to_combos[sig]
				if not bucket then
					bucket = {}
					signal_to_combos[sig] = bucket
				end
				table.insert(bucket, row)
			end
		end
	end
end

const function SyncHiveCombos(force: boolean?)
	const now = os.clock()
	if not force and now - last_hive_combo_sync < 5 then
		return
	end
	last_hive_combo_sync = now

	const data = Remotes.Cache()
	const hc_data = data and (data :: any).HiveCombos
	const active_list = if type(hc_data) == "table" and type(hc_data.Active) == "table" then hc_data.Active else nil

	const seen: { [string]: boolean } = {}
	table.clear(hive_combo_order)

	if active_list then
		for _, saved in active_list do
			const raw_name = if type(saved) == "table" then (saved :: any).Name else nil
			if type(raw_name) == "string" and not seen[raw_name] then
				const name: string = raw_name
				seen[name] = true
				table.insert(hive_combo_order, name)

				const ok_def, def = pcall(Remotes.HiveCombos.Get, name)
				const resolved: any = if ok_def and type(def) == "table" then def else nil
				const display_name: string = if resolved and type(resolved.PlainName) == "string"
					then resolved.PlainName
					elseif resolved and type(resolved.DisplayName) == "string" then (string.gsub(
						resolved.DisplayName,
						'"',
						""
					))
					else name
				const color: Color3 = if resolved and typeof(resolved.Color) == "Color3"
					then resolved.Color
					else Color3.fromRGB(255, 221, 51)

				local is_cond = false
				local cond_label = "Always Active"
				local signals: { [string]: boolean } = { [`alert:{string.lower(name)}`] = true }
				local desc = ""
				if resolved then
					is_cond, cond_label, signals, desc = classify_hive_combo(name, resolved)
				elseif string.find(string.lower(name), "pentamark", 1, true) then
					-- Recognise Pentamarks immediately even before HiveComboKnown finishes syncing defs
					is_cond = true
					cond_label = "5+ Marks -> Shooting Star"
					signals["combo:Pentamarks"] = true
				end

				const existing = active_hive_combos[name]
				if existing then
					existing.DisplayName = display_name
					existing.Color = color
					existing.IsConditional = is_cond
					existing.ConditionLabel = cond_label
					existing.Signals = signals
					existing.Description = desc
				else
					active_hive_combos[name] = {
						Name = name,
						DisplayName = display_name,
						Color = color,
						IsConditional = is_cond,
						ConditionLabel = cond_label,
						Signals = signals,
						Description = desc,
						Triggers = 0,
						LastTriggered = nil,
						LastSignalClock = 0,
					}
				end
			end
		end
	end

	-- Remove combos no longer active on hive
	for cname in active_hive_combos do
		if not seen[cname] then
			active_hive_combos[cname] = nil
		end
	end

	rebuild_signal_index()
end

const function FireSignal(sig: string, count: number?)
	if paused then
		return
	end
	const bucket = signal_to_combos[sig]
	if not bucket then
		return
	end
	const now = os.clock()
	const delta = math.max(1, count or 1)
	for _, combo in bucket do
		-- Tiny 0.08s dedupe window so a single proc that emits both buff + token doesn't double-count
		if now - combo.LastSignalClock >= 0.08 or delta > 1 then
			combo.Triggers += delta
			combo.LastTriggered = now
			combo.LastSignalClock = now
		end
	end
end

-- =============================================================================
-- PASSIVES / PLAYER ABILITIES SYNC & RECORDING
-- =============================================================================

const function get_passive_max(name: string): number
	const ok, def = pcall(Remotes.PlayerAbilities.Get, name)
	if ok and type(def) == "table" and type(def.Trigger) == "table" and type(def.Trigger[1]) == "table" then
		const amt = def.Trigger[1].Amount
		if type(amt) == "number" and amt > 0 and amt < 1e9 then
			return amt
		end
	end
	return 0
end

const function get_or_create_passive(name: string): TrackedPassive
	const existing = tracked_passives[name]
	if existing then
		return existing
	end
	const p: TrackedPassive = {
		Name = name,
		Triggers = 0,
		Progress = 0,
		MaxProgress = get_passive_max(name),
		CooldownUntil = 0,
		LastTriggered = nil,
	}
	tracked_passives[name] = p
	table.insert(passive_order, name)
	return p
end

const function SyncExistingPassives()
	pcall(function()
		const TileDisplay = require(game:GetService("ReplicatedStorage").Gui.TileDisplay :: any) :: any
		const grids = debug.getupvalue(TileDisplay.Show, 1)
		if type(grids) ~= "table" or #grids == 0 then
			return
		end
		const passive_grid = grids[#grids]
		const by_tag = passive_grid and passive_grid.TilesByTag
		if type(by_tag) ~= "table" then
			return
		end
		for name, tile in by_tag do
			if type(name) == "string" then
				const p = get_or_create_passive(name)
				if type(tile) == "table" and type(tile.Progress) == "table" and type(tile.Progress[1]) == "number" then
					p.Progress = tile.Progress[1]
					if name == "Star Saw" then
						star_saw_progress_known = true
					end
				end
			end
		end
	end)
end

const function OnPassiveEvent(passives: { [string]: any })
	if type(passives) ~= "table" then
		return
	end
	const now = os.clock()
	for name, data in passives do
		if type(name) == "string" and type(data) == "table" then
			const action = data.Action
			if action == "Remove" then
				-- Keep record if it already triggered this session; otherwise remove stale entry
				const cur = tracked_passives[name]
				if cur and cur.Triggers == 0 then
					tracked_passives[name] = nil
					const idx = table.find(passive_order, name)
					if idx then
						table.remove(passive_order, idx)
					end
				end
			else
				const p = get_or_create_passive(name)
				if type(data.CooldownUntil) == "number" then
					p.CooldownUntil = data.CooldownUntil
				end
				if action == "Update" then
					if type(data.Values) == "table" and type(data.Values[1]) == "number" then
						p.Progress = data.Values[1]
						if name == "Star Saw" then
							star_saw_progress_known = true
						end
					end
				elseif action == "Use" then
					p.Progress = 0
					if name == "Star Saw" then
						star_saw_progress_known = true
						star_saw_active_until = now + 30
					end
					if not paused then
						p.Triggers += 1
						p.LastTriggered = now
					end
					if name == "Star Shower" then
						star_shower_until = now + 18
					end
					FireSignal(`passive:{name}`, 1)
				end
			end
		end
	end
end

-- =============================================================================
-- POLLEN & HONEY PACKET HANDLER (ServerItemPackEvent)
-- =============================================================================

const CATEGORY_TAG_EXCLUDE: { [string]: boolean } = {
	["Bee Gather"] = true,
	Tool = true,
	["Movement Collection"] = true,
	Planter = true,
	Planters = true,
	["Mark Ability"] = true,
}

const function classify_pollen_breakdown(pack: { [any]: any }): (string, string?)
	const tags_raw = pack.t or pack.Tags
	const tag_raw = pack.g or pack.Tag
	const source_raw = pack.S or pack.Source

	local has_planter = false
	local has_tool = false
	local has_walk = false
	local has_bee_gather = false
	local has_bee_ability = false
	local specific_ability: string? = nil

	const function scan_tag(t: unknown)
		if type(t) ~= "string" or t == "" then
			return
		end
		if t == "Planter" or t == "Planters" then
			has_planter = true
		elseif t == "Tool" then
			has_tool = true
		elseif t == "Movement Collection" then
			has_walk = true
		elseif t == "Bee Gather" then
			has_bee_gather = true
		elseif
			t == "Bee Ability"
			or t == "Red Bee Ability"
			or t == "Blue Bee Ability"
			or t == "Colorless Bee Ability"
			or t == "Event Bee Ability"
			or t == "Mark Ability"
			or t == "Ability"
			or t == "Flame"
			or t == "Bubble"
			or t == "Bomb"
		then
			has_bee_ability = true
		end

		if not specific_ability and not VALID_BEE_TAG[t] and not GENERIC_TAGS[t] and not CATEGORY_TAG_EXCLUDE[t] then
			specific_ability = t
		end
	end

	if type(tags_raw) == "table" then
		for _, t in tags_raw do
			scan_tag(t)
		end
	elseif type(tags_raw) == "string" then
		scan_tag(tags_raw)
	end

	if type(tag_raw) == "table" then
		for _, t in tag_raw do
			scan_tag(t)
		end
	elseif type(tag_raw) == "string" then
		scan_tag(tag_raw)
	end

	if not specific_ability and type(source_raw) == "string" and source_raw ~= "" then
		if not VALID_BEE_TAG[source_raw] and not GENERIC_TAGS[source_raw] and not CATEGORY_TAG_EXCLUDE[source_raw] then
			specific_ability = source_raw
		end
	end

	if has_planter then
		return "Planters", specific_ability
	elseif has_tool then
		local tool_name = specific_ability
		if not tool_name then
			const data: any = Remotes.Cache()
			if type(data) == "table" and type(data.EquippedCollector) == "string" and data.EquippedCollector ~= "" then
				tool_name = data.EquippedCollector
			end
		end
		return "Tool", tool_name
	elseif has_walk then
		return "Walking", specific_ability
	elseif has_bee_gather then
		return "Bees gathering", nil
	elseif has_bee_ability or specific_ability then
		return "Bee abilities", specific_ability
	end

	return "Other", specific_ability
end

const function identify_pollen_owner(pack: { [any]: any }): (string, "Bee" | "Source", boolean, boolean)
	const tags_raw = pack.t or pack.Tags
	const tag_raw = pack.g or pack.Tag
	const source_raw = pack.S or pack.Source

	local bee_found: string? = nil
	local fallback_tag: string? = nil
	local has_duped = false
	local has_lob = false
	local has_summoned = false

	const function inspect_tag(t: unknown)
		if type(t) ~= "string" or t == "" then
			return
		end
		if t == "Duped Ability" then
			has_duped = true
		elseif t == "Lob" then
			has_lob = true
		elseif SUMMONED_TAGS[t] then
			has_summoned = true
			return
		end

		const bee = VALID_BEE_TAG[t]
		if bee then
			bee_found = bee
			return
		end

		if not fallback_tag and not GENERIC_TAGS[t] then
			fallback_tag = t
		end
	end

	if type(tags_raw) == "table" then
		for _, t in tags_raw do
			inspect_tag(t)
		end
	elseif type(tags_raw) == "string" then
		inspect_tag(tags_raw)
	end

	if type(tag_raw) == "table" then
		for _, t in tag_raw do
			inspect_tag(t)
		end
	elseif type(tag_raw) == "string" then
		inspect_tag(tag_raw)
	end

	if bee_found then
		if has_summoned then
			scan_hive_bees()
			-- Spicy Bee's Inferno summons 2 temporary Fire Bees tagged ["Fire Bee", "Summoned Epic Bee"].
			-- Attribute those back to Spicy Bee instead of inflating Fire Bee (x1)!
			if bee_found == "Fire" and (bee_counts.Spicy or 0) > 0 then
				return "Spicy", "Bee", has_duped, has_lob
			end
			return `Summoned {bee_found} Bee`, "Source", has_duped, has_lob
		end
		return bee_found, "Bee", has_duped, has_lob
	end

	if fallback_tag then
		return fallback_tag, "Source", has_duped, has_lob
	end

	if type(source_raw) == "string" and source_raw ~= "" then
		const bee = VALID_BEE_TAG[source_raw] or DIRECT_SOURCE_TO_BEE[source_raw]
		if bee then
			return bee, "Bee", has_duped, has_lob
		end
		return source_raw, "Source", has_duped, has_lob
	end

	return "Collector / Other", "Source", has_duped, has_lob
end

const function snapshot_and_decay_bag(taken_amount: number)
	if bag_pool_total <= 0 or taken_amount <= 0 then
		return
	end

	const shares: { [string]: number } = {}
	const inv_total = 1 / bag_pool_total
	for full_id, amt in bag_pool do
		if amt > 0 then
			shares[full_id] = amt * inv_total
		end
	end
	pending_convert_shares = shares
	pending_convert_ts = os.clock()

	const keep = math.clamp(1 - taken_amount * inv_total, 0, 1)
	if keep <= 0.001 then
		table.clear(bag_pool)
		bag_pool_total = 0
	else
		local new_total = 0
		for full_id, amt in bag_pool do
			const next_amt = amt * keep
			if next_amt > 1 then
				bag_pool[full_id] = next_amt
				new_total += next_amt
			else
				bag_pool[full_id] = nil
			end
		end
		bag_pool_total = new_total
	end
end

const function distribute_converted_honey(h_amount: number, source_label: string?)
	const now = os.clock()

	-- 1. Prefer exact shares from the immediately preceding Pollen Take event
	if pending_convert_shares and now - pending_convert_ts <= 2.5 then
		for full_id, share in pending_convert_shares do
			const entry = entries[full_id]
			if entry then
				entry.ConvertedBagHoney += h_amount * share
			end
		end
		total_converted_bag_honey += h_amount
		return
	end

	-- 2. Otherwise use live bag_pool shares
	if bag_pool_total > 0 then
		const inv_total = 1 / bag_pool_total
		for full_id, amt in bag_pool do
			const entry = entries[full_id]
			if entry and amt > 0 then
				entry.ConvertedBagHoney += h_amount * (amt * inv_total)
			end
		end
		total_converted_bag_honey += h_amount

		-- Keep bag_pool aligned with actual remaining backpack pollen
		const cur_pol = pollen_val.Value
		if cur_pol < bag_pool_total then
			const ratio = math.clamp(cur_pol / math.max(1, bag_pool_total), 0, 1)
			if ratio <= 0.001 then
				table.clear(bag_pool)
				bag_pool_total = 0
			else
				local nt = 0
				for full_id, amt in bag_pool do
					const v = amt * ratio
					bag_pool[full_id] = v
					nt += v
				end
				bag_pool_total = nt
			end
		end
		return
	end

	-- 3. Fallback (e.g. Hive Balloon convert): distribute by cumulative session BagPollen
	if total_bag_pollen > 0 then
		const inv_bag = 1 / total_bag_pollen
		for _, entry in entries do
			if entry.BagPollen > 0 then
				entry.ConvertedBagHoney += h_amount * (entry.BagPollen * inv_bag)
			end
		end
		total_converted_bag_honey += h_amount
		return
	end

	-- 4. No pollen history yet -> record directly under source
	const entry = get_or_create_entry(source_label or "Hive Convert", "Source")
	entry.DirectHoney += h_amount
	total_direct_honey += h_amount
end

const function OnItemPackEvent(action: unknown, pack: unknown)
	if paused or type(pack) ~= "table" then
		return
	end

	const p = pack :: { [any]: any }
	const cat = p.C or p.Category

	if cat == "Pollen" then
		const amount = tonumber(p.A or p.Amount) or 0
		if action == "Give" then
			const raw = tonumber(p.R or p.RawAmount) or amount
			const converted = tonumber(p.c or p.Converted) or 0
			if raw <= 0 and amount <= 0 and converted <= 0 then
				return
			end

			-- Clear stale bag pool if backpack was emptied by death/reset
			const cur_pol = pollen_val.Value
			if bag_pool_total > 10000 and cur_pol < 100 then
				table.clear(bag_pool)
				bag_pool_total = 0
			end

			const key, kind, has_duped, has_lob = identify_pollen_owner(p)
			const entry = get_or_create_entry(key, kind)
			const is_crit = (p.I or p.Crit) == true
			const is_super = (p["!"] or p.SuperCrit) == true
			const goo = tonumber(p.G or p.Goo) or 0

			const raw_pos = math.max(0, raw)
			const bag_pos = math.max(0, amount)
			const conv_pos = math.max(0, converted)

			entry.RawPollen += raw_pos
			entry.BagPollen += bag_pos
			entry.InstantHoney += conv_pos
			entry.Hits += 1
			if is_crit then
				entry.Crits += 1
				FireSignal("pollen:Crit", 1)
			end
			if is_super then
				entry.SuperCrits += 1
				FireSignal("pollen:SuperCrit", 1)
			end
			if goo > 0 then
				FireSignal("pollen:Goo", 1)
			end
			if has_duped then
				FireSignal("pollen:Duped Ability", 1)
			end
			if has_lob then
				FireSignal("pollen:Lob", 1)
			end

			total_raw_pollen += raw_pos
			total_bag_pollen += bag_pos
			total_instant_honey += conv_pos

			const p_cat, p_ability = classify_pollen_breakdown(p)
			pollen_categories[p_cat] = (pollen_categories[p_cat] or 0) + raw_pos
			if p_ability then
				ability_pollen[p_ability] = (ability_pollen[p_ability] or 0) + raw_pos
			end

			if bag_pos > 0 then
				const full_id = `{kind}:{key}`
				bag_pool[full_id] = (bag_pool[full_id] or 0) + bag_pos
				bag_pool_total += bag_pos
			end
		elseif action == "Take" and amount > 0 then
			snapshot_and_decay_bag(amount)
		end
	elseif cat == "Honey" and action == "Give" then
		const h_amount = tonumber(p.A or p.Amount) or 0
		const unfarmed = (p.f or p.Unfarmed) == true
		if h_amount <= 0 or unfarmed then
			return
		end

		const is_conv = (p.N or p.Conversion) == true
		const src_raw = p.S or p.Source or p.V or p.VisibleSource
		const src = if type(src_raw) == "string" and src_raw ~= "" then src_raw else nil

		if is_conv then
			FireSignal("honey:Conversion", 1)
			distribute_converted_honey(h_amount, src)
		else
			local bee: string? = nil
			if src then
				bee = VALID_BEE_TAG[src] or DIRECT_SOURCE_TO_BEE[src]
				if not bee and KNOWN_BEE_NAMES[src] then
					bee = src
				end
			end

			if bee then
				const entry = get_or_create_entry(bee, "Bee")
				entry.DirectHoney += h_amount
			else
				const entry = get_or_create_entry(src or "Honey Token", "Source")
				entry.DirectHoney += h_amount
			end
			total_direct_honey += h_amount
		end
	end
end

const function OnBuffEvent(action: unknown, buff_name: unknown)
	if paused or type(buff_name) ~= "string" then
		return
	end
	if action == "Apply" or action == "Continue" or action == "ChangeCombo" then
		FireSignal(`buff:{buff_name}`, 1)
	end
end

const function OnAbilityTokenEvent(totals_map: unknown)
	if type(totals_map) ~= "table" then
		return
	end
	if not collectibles_initialized then
		collectibles_initialized = true
		for tag, val in totals_map :: { [string]: any } do
			if type(tag) == "string" and type(val) == "number" then
				last_collectible_totals[tag] = val
			end
		end
		return
	end

	for tag, val in totals_map :: { [string]: any } do
		if type(tag) == "string" and type(val) == "number" then
			const prev = last_collectible_totals[tag]
			last_collectible_totals[tag] = val
			if prev ~= nil and val > prev then
				FireSignal(`token:{tag}`, val - prev)
			end
		end
	end
end

const function point_dist_seg_sq(px: number, pz: number, ax: number, az: number, bx: number, bz: number): number
	const abx, abz = bx - ax, bz - az
	const apx, apz = px - ax, pz - az
	const len_sq = abx * abx + abz * abz
	if len_sq <= 1e-6 then
		return apx * apx + apz * apz
	end
	const t = math.clamp((apx * abx + apz * abz) / len_sq, 0, 1)
	const cx, cz = ax + abx * t, az + abz * t
	const dx, dz = px - cx, pz - cz
	return dx * dx + dz * dz
end

const function point_in_triangle_2d(
	px: number,
	pz: number,
	ax: number,
	az: number,
	bx: number,
	bz: number,
	cx: number,
	cz: number
): boolean
	const d1 = (px - bx) * (az - bz) - (ax - bx) * (pz - bz)
	const d2 = (px - cx) * (bz - cz) - (bx - cx) * (pz - cz)
	const d3 = (px - ax) * (cz - az) - (cx - ax) * (pz - az)
	const has_neg = d1 < 0 or d2 < 0 or d3 < 0
	const has_pos = d1 > 0 or d2 > 0 or d3 > 0
	return not (has_neg and has_pos)
end

const function circle_hits_triangle_2d(
	px: number,
	pz: number,
	radius: number,
	ax: number,
	az: number,
	bx: number,
	bz: number,
	cx: number,
	cz: number
): boolean
	if point_in_triangle_2d(px, pz, ax, az, bx, bz, cx, cz) then
		return true
	end
	const r_sq = radius * radius
	return point_dist_seg_sq(px, pz, ax, az, bx, bz) <= r_sq
		or point_dist_seg_sq(px, pz, bx, bz, cx, cz) <= r_sq
		or point_dist_seg_sq(px, pz, cx, cz, ax, az) <= r_sq
end

const function count_marks_for_tri(tri: TrackedTriangulate): number
	const a = tri.RootPos
	const p1 = tri.Part1
	if not p1 or not p1.Parent then
		return 0
	end
	const b = p1.Position

	local c: Vector3? = nil
	const eid = tri.EntityID
	if eid ~= nil and type(Remotes.FlyingEntitiesByID) == "table" then
		const ent = (Remotes.FlyingEntitiesByID :: any)[eid]
		if type(ent) == "table" and typeof(ent.Pos) == "Vector3" then
			c = ent.Pos
		end
	end
	if not c then
		return 0
	end

	local hits = 0
	for _, m in tracked_marks do
		if math.abs(m.Pos.Y - a.Y) <= 18 then
			if circle_hits_triangle_2d(m.Pos.X, m.Pos.Z, m.Radius, a.X, a.Z, b.X, b.Z, c.X, c.Z) then
				hits += 1
			end
		end
	end
	return hits
end

const function OnStationEvent(payload: unknown, action: unknown)
	if type(payload) ~= "table" or type(action) ~= "string" then
		return
	end
	const data = payload :: any
	const id = data.Id
	if type(id) ~= "number" then
		return
	end

	if action == "Spawn" then
		if type(data.Targets) == "table" then
			local mine = false
			for _, target in data.Targets do
				if target == Player then
					mine = true
					break
				end
			end
			if not mine then
				return
			end
		end

		const model_raw = data.Model
		const radius = if type(data.Radius) == "number" then data.Radius else 10
		if typeof(model_raw) == "Instance" then
			const model: Instance = model_raw
			task.spawn(function()
				const base = model:FindFirstChild("Base") or model:WaitForChild("Base", 1)
				if base and base:IsA("BasePart") and model.Parent then
					tracked_marks[id] = {
						Pos = base.Position,
						Radius = radius,
					}
				end
			end)
		end
	elseif action == "AnimDestroy" then
		tracked_marks[id] = nil
	end
end

const function OnLocalFX(fx_name: unknown, payload: unknown)
	if type(fx_name) ~= "string" then
		return
	end

	const now = os.clock()

	-- Track local Star Saw active timer even while tracker is paused (used by zero-waste Auto Star Saw)
	if fx_name == "StarSaw" and type(payload) == "table" then
		const p = payload :: any
		const root_raw = p.Root
		const char = Player.Character
		if typeof(root_raw) == "Instance" and char and (root_raw :: Instance):IsDescendantOf(char) then
			local rem = 30
			const start_t = p.Start
			const st_val = workspace:FindFirstChild("ServerTick")
			if type(start_t) == "number" and st_val and st_val:IsA("NumberValue") then
				rem = math.clamp(30 - math.max(0, st_val.Value - start_t), 0, 30)
			end
			star_saw_active_until = math.max(star_saw_active_until, now + rem)
		end
	end

	-- Track spawned petal ID -> Color even while paused so unpausing mid-fall still maps exact colors
	if fx_name == "PluckedPetal" and type(payload) == "table" then
		const p = payload :: any
		const id = p.ID
		if type(id) == "number" then
			const col = if type(p.Color) == "string" and p.Color ~= "" then p.Color else "Unknown"
			const dur = if type(p.Duration) == "number" and p.Duration > 0 then p.Duration else 2
			if live_petals[id] == nil then
				live_petal_count += 1
			end
			live_petals[id] = {
				Color = col,
				Expires = now + dur + 6,
			}
			if live_petal_count > 64 then
				live_petal_count = 0
				for pid, info in live_petals do
					if now > info.Expires then
						live_petals[pid] = nil
					else
						live_petal_count += 1
					end
				end
			end
		end
	end

	if paused then
		return
	end

	if fx_name == "StarShowerGuide" then
		star_shower_until = math.max(star_shower_until, now + 18)
	elseif fx_name == "Triangulate" and type(payload) == "table" then
		const p = payload :: any
		const part1_raw = p.Part1
		const root_pos_raw = p.RootPos
		const char = Player.Character
		if typeof(part1_raw) == "Instance" and typeof(root_pos_raw) == "Vector3" and char then
			const part1_inst: Instance = part1_raw
			const root_pos: Vector3 = root_pos_raw
			if part1_inst:IsA("BasePart") and part1_inst:IsDescendantOf(char) then
				const dur = if type(p.Dur) == "number" and p.Dur > 0 then p.Dur else 3
				const tri: TrackedTriangulate = {
					Start = now,
					End = now + dur,
					RootPos = root_pos,
					Part1 = part1_inst,
					EntityID = if type(p.FlyingEntityID) == "number" then p.FlyingEntityID else nil,
					MarksCaught = 0,
					Credited = false,
				}
				table.insert(recent_triangulates, tri)

				-- Sample marks inside the triangle right as Triangulate resolves
				task.delay(math.max(0.1, dur - 0.05), function()
					const m = count_marks_for_tri(tri)
					if m > tri.MarksCaught then
						tri.MarksCaught = m
					end
				end)

				-- Prune expired triangulate records
				for i = #recent_triangulates, 1, -1 do
					if now - recent_triangulates[i].End > 6 then
						table.remove(recent_triangulates, i)
					end
				end
			end
		end
	elseif fx_name == "FallingStar" and type(payload) == "table" then
		const p = payload :: any
		local is_mine = p.Target == Player
		if not is_mine and p.Target == nil and typeof(p.Pos) == "Vector3" then
			const char = Player.Character
			const hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
			if hrp and hrp:IsA("BasePart") and (hrp.Position - p.Pos).Magnitude <= 120 then
				is_mine = true
			end
		end

		if is_mine and signal_to_combos["combo:Pentamarks"] then
			const in_star_shower = now <= star_shower_until
			for i = #recent_triangulates, 1, -1 do
				const tri = recent_triangulates[i]
				if not tri.Credited and now >= tri.Start - 0.2 and now <= tri.End + 3.0 then
					if not in_star_shower then
						-- No Star Shower SSA active -> Shooting Star during our Triangulate is a Pentamarks proc!
						tri.Credited = true
						FireSignal("combo:Pentamarks", 1)
						break
					else
						-- Star Shower SSA active simultaneously -> verify >= 5 Marks inside our Triangulate
						const marks = math.max(tri.MarksCaught, count_marks_for_tri(tri))
						if marks >= 5 then
							tri.Credited = true
							FireSignal("combo:Pentamarks", 1)
							break
						end
					end
				end
			end
		end
	end

	FireSignal(`fx:{fx_name}`, 1)
end

const function OnPetalCollected(petal_id: unknown)
	local col = "Unknown"
	if type(petal_id) == "number" then
		const info = live_petals[petal_id]
		if info then
			col = info.Color
			live_petals[petal_id] = nil
			live_petal_count = math.max(0, live_petal_count - 1)
		end
	end

	if paused then
		return
	end

	total_petals_caught += 1
	petals_by_color[col] = (petals_by_color[col] or 0) + 1
end

const function OnAlert(text: unknown)
	if paused or type(text) ~= "string" then
		return
	end
	const low = string.lower(text)
	for _, cname in hive_combo_order do
		if string.find(low, string.lower(cname), 1, true) then
			FireSignal(`alert:{string.lower(cname)}`, 1)
		end
	end
end

-- =============================================================================
-- SNAPSHOT, RESET, PAUSE, COPY REPORT
-- =============================================================================

const function GetSnapshot(): TrackerSnapshot
	scan_hive_bees()
	SyncHiveCombos(false)

	const elapsed = get_elapsed()
	const elapsed_min = math.max(1 / 60, elapsed / 60)
	const elapsed_hr = math.max(1 / 3600, elapsed / 3600)
	const session_honey = math.max(0, honey_val.Value - start_honey)

	local total_est = 0
	for _, e in entries do
		total_est += e.InstantHoney + e.ConvertedBagHoney + e.DirectHoney
	end

	const bees_rows: { HoneyRow } = {}
	const src_rows: { HoneyRow } = {}
	const all_rows: { HoneyRow } = {}

	for _, e in entries do
		const est = e.InstantHoney + e.ConvertedBagHoney + e.DirectHoney
		const bcount = if e.Kind == "Bee" then (bee_counts[e.Key] or 1) else 0
		const gcount = if e.Kind == "Bee" then (gifted_counts[e.Key] or 0) else 0
		const row: HoneyRow = {
			Key = e.Key,
			Label = e.Label,
			Kind = e.Kind,
			BeeCount = bcount,
			GiftedCount = gcount,
			EstimatedHoney = est,
			AvgPerBee = if bcount > 0 then est / bcount else est,
			SharePct = if total_est > 0 then (est / total_est) * 100 else 0,
			RawPollen = e.RawPollen,
			InstantHoney = e.InstantHoney,
			ConvertedBagHoney = e.ConvertedBagHoney,
			DirectHoney = e.DirectHoney,
			Hits = e.Hits,
			Crits = e.Crits,
			SuperCrits = e.SuperCrits,
		}
		table.insert(all_rows, row)
		if e.Kind == "Bee" then
			table.insert(bees_rows, row)
		else
			table.insert(src_rows, row)
		end
	end

	const function sort_honey(a: HoneyRow, b: HoneyRow): boolean
		if a.EstimatedHoney ~= b.EstimatedHoney then
			return a.EstimatedHoney > b.EstimatedHoney
		end
		return a.RawPollen > b.RawPollen
	end
	table.sort(bees_rows, sort_honey)
	table.sort(src_rows, sort_honey)
	table.sort(all_rows, sort_honey)

	const hc_rows: { HiveComboRow } = {}
	local total_hc_triggers = 0
	for _, cname in hive_combo_order do
		const c = active_hive_combos[cname]
		if c then
			total_hc_triggers += c.Triggers
			table.insert(hc_rows, {
				Name = c.Name,
				DisplayName = c.DisplayName,
				Color = c.Color,
				IsConditional = c.IsConditional,
				ConditionLabel = c.ConditionLabel,
				Triggers = c.Triggers,
				RatePerMin = c.Triggers / elapsed_min,
				LastTriggered = c.LastTriggered,
				Description = c.Description,
			})
		end
	end
	table.sort(hc_rows, function(a: HiveComboRow, b: HiveComboRow): boolean
		if a.IsConditional ~= b.IsConditional then
			return a.IsConditional
		end
		if a.Triggers ~= b.Triggers then
			return a.Triggers > b.Triggers
		end
		return a.DisplayName < b.DisplayName
	end)

	const now_unix = workspace:GetServerTimeNow()
	const p_rows: { PassiveComboRow } = {}
	local total_p_triggers = 0
	for _, pname in passive_order do
		const p = tracked_passives[pname]
		if p then
			total_p_triggers += p.Triggers
			table.insert(p_rows, {
				Name = p.Name,
				Triggers = p.Triggers,
				Progress = p.Progress,
				MaxProgress = p.MaxProgress,
				CooldownRem = math.max(0, p.CooldownUntil - now_unix),
				RatePerHr = p.Triggers / elapsed_hr,
				LastTriggered = p.LastTriggered,
			})
		end
	end
	table.sort(p_rows, function(a: PassiveComboRow, b: PassiveComboRow): boolean
		if a.Triggers ~= b.Triggers then
			return a.Triggers > b.Triggers
		end
		return a.Name < b.Name
	end)

	const petal_rows: { PetalTrackRow } = {}
	for col, cnt in petals_by_color do
		if cnt > 0 then
			table.insert(petal_rows, {
				Color = col,
				Color3 = resolve_petal_color3(col),
				Count = cnt,
				RatePerHr = cnt / elapsed_hr,
				SharePct = if total_petals_caught > 0 then (cnt / total_petals_caught) * 100 else 0,
			})
		end
	end
	table.sort(petal_rows, function(a: PetalTrackRow, b: PetalTrackRow): boolean
		if a.Count ~= b.Count then
			return a.Count > b.Count
		end
		return a.Color < b.Color
	end)

	const cat_rows: { PollenCategoryRow } = {}
	local cat_total = 0
	for _, amt in pollen_categories do
		cat_total += amt
	end
	for cname, amt in pollen_categories do
		if amt > 0 then
			table.insert(cat_rows, {
				Name = cname,
				Pollen = amt,
				SharePct = if cat_total > 0 then (amt / cat_total) * 100 else 0,
			})
		end
	end
	table.sort(cat_rows, function(a: PollenCategoryRow, b: PollenCategoryRow): boolean
		return a.Pollen > b.Pollen
	end)

	const abil_rows: { AbilityPollenRow } = {}
	local abil_total = 0
	for _, amt in ability_pollen do
		abil_total += amt
	end
	for aname, amt in ability_pollen do
		if amt > 0 then
			table.insert(abil_rows, {
				Name = aname,
				Pollen = amt,
				SharePct = if abil_total > 0 then (amt / abil_total) * 100 else 0,
			})
		end
	end
	table.sort(abil_rows, function(a: AbilityPollenRow, b: AbilityPollenRow): boolean
		return a.Pollen > b.Pollen
	end)

	return {
		Paused = paused,
		Elapsed = elapsed,
		SessionHoney = session_honey,
		TotalEstimatedHoney = total_est,
		TotalRawPollen = total_raw_pollen,
		TotalInstantHoney = total_instant_honey,
		TotalConvertedBagHoney = total_converted_bag_honey,
		TotalDirectHoney = total_direct_honey,
		Bees = bees_rows,
		Sources = src_rows,
		All = all_rows,
		PollenCategories = cat_rows,
		TopAbilities = abil_rows,
		HiveCombos = hc_rows,
		Passives = p_rows,
		TotalHiveComboTriggers = total_hc_triggers,
		TotalPassiveTriggers = total_p_triggers,
		TotalPetalsCaught = total_petals_caught,
		PetalsPerHour = total_petals_caught / elapsed_hr,
		PetalsByColor = petal_rows,
	}
end

const function Reset()
	start_clock = os.clock()
	paused_accum = 0
	pause_started = if paused then start_clock else nil
	start_honey = honey_val.Value

	table.clear(entries)
	table.clear(bag_pool)
	table.clear(recent_triangulates)
	bag_pool_total = 0
	pending_convert_shares = nil
	pending_convert_ts = 0

	total_raw_pollen = 0
	total_bag_pollen = 0
	total_instant_honey = 0
	total_converted_bag_honey = 0
	total_direct_honey = 0
	total_petals_caught = 0
	table.clear(petals_by_color)
	table.clear(pollen_categories)
	table.clear(ability_pollen)

	for _, c in active_hive_combos do
		c.Triggers = 0
		c.LastTriggered = nil
		c.LastSignalClock = 0
	end
	for _, p in tracked_passives do
		p.Triggers = 0
		p.LastTriggered = nil
	end
end

const function SetPaused(state: boolean)
	if paused == state then
		return
	end
	paused = state
	const now = os.clock()
	if paused then
		pause_started = now
	elseif pause_started then
		paused_accum += now - pause_started
		pause_started = nil
	end
end

const function TogglePause(): boolean
	SetPaused(not paused)
	return paused
end

const function IsPaused(): boolean
	return paused
end

const function BuildTextReport(): string
	const snap = GetSnapshot()
	const lines: { string } = {
		`=== Atlas Honey & Combo Tracker ({FormatTime(snap.Elapsed)}) ===`,
		`Session Honey: {FormatNum(snap.SessionHoney)} | Est. Tracked: {FormatNum(snap.TotalEstimatedHoney)}`,
		"",
		"-- Top Bees (Est. Honey) --",
	}

	if #snap.Bees == 0 then
		table.insert(lines, "(No bee honey recorded yet)")
	else
		for i = 1, math.min(12, #snap.Bees) do
			const b = snap.Bees[i]
			table.insert(
				lines,
				string.format(
					"%d. %s (x%d): %s (%.1f%%) | %s/bee [IC:%s Bag:%s Dir:%s]",
					i,
					b.Label,
					b.BeeCount,
					FormatNum(b.EstimatedHoney),
					b.SharePct,
					FormatNum(b.AvgPerBee),
					FormatNum(b.InstantHoney),
					FormatNum(b.ConvertedBagHoney),
					FormatNum(b.DirectHoney)
				)
			)
		end
	end

	if #snap.Sources > 0 then
		table.insert(lines, "")
		table.insert(lines, "-- Other Sources / Effects --")
		for i = 1, math.min(8, #snap.Sources) do
			const s = snap.Sources[i]
			table.insert(
				lines,
				string.format("%d. %s: %s (%.1f%%)", i, s.Label, FormatNum(s.EstimatedHoney), s.SharePct)
			)
		end
	end

	table.insert(lines, "")
	table.insert(lines, `-- Active Hive Combos (Total Triggers: {snap.TotalHiveComboTriggers}) --`)
	if #snap.HiveCombos == 0 then
		table.insert(lines, "(No active Hive Combos detected)")
	else
		for _, c in snap.HiveCombos do
			if c.IsConditional then
				table.insert(
					lines,
					string.format("- %s [%s]: %dx (%.1f/m)", c.DisplayName, c.ConditionLabel, c.Triggers, c.RatePerMin)
				)
			else
				table.insert(lines, `- {c.DisplayName} [Always Active]`)
			end
		end
	end

	table.insert(lines, "")
	table.insert(lines, `-- Passives & Ability Combos (Total Triggers: {snap.TotalPassiveTriggers}) --`)
	if #snap.Passives == 0 then
		table.insert(lines, "(No active Passives detected)")
	else
		for _, p in snap.Passives do
			const prog = if p.MaxProgress > 0 then ` ({p.Progress}/{p.MaxProgress})` else ""
			table.insert(lines, string.format("- %s: %dx (%.1f/hr)%s", p.Name, p.Triggers, p.RatePerHr, prog))
		end
	end

	table.insert(lines, "")
	table.insert(
		lines,
		string.format("-- Petals Caught (Total: %d | Avg: %.1f/hr) --", snap.TotalPetalsCaught, snap.PetalsPerHour)
	)
	if #snap.PetalsByColor == 0 then
		table.insert(lines, "(No petals caught yet)")
	else
		for _, pt in snap.PetalsByColor do
			table.insert(
				lines,
				string.format("- %s: %d (%.1f/hr | %.1f%%)", pt.Color, pt.Count, pt.RatePerHr, pt.SharePct)
			)
		end
	end

	return table.concat(lines, "\n")
end

const function GetStarSawState(): (number?, number)
	const p = tracked_passives["Star Saw"]
	const prog = if star_saw_progress_known and p then math.clamp(p.Progress, 0, 2) else nil
	const rem = math.max(0, star_saw_active_until - os.clock())
	return prog, rem
end

return {
	OnItemPackEvent = OnItemPackEvent,
	OnPassiveEvent = OnPassiveEvent,
	OnBuffEvent = OnBuffEvent,
	OnAbilityTokenEvent = OnAbilityTokenEvent,
	OnStationEvent = OnStationEvent,
	OnLocalFX = OnLocalFX,
	OnPetalCollected = OnPetalCollected,
	OnAlert = OnAlert,
	SyncHiveCombos = SyncHiveCombos,
	SyncExistingPassives = SyncExistingPassives,
	GetStarSawState = GetStarSawState,
	GetSnapshot = GetSnapshot,
	Reset = Reset,
	SetPaused = SetPaused,
	TogglePause = TogglePause,
	IsPaused = IsPaused,
	BuildTextReport = BuildTextReport,
}
