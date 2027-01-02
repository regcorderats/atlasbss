-- Pollen & Honey packet attribution (ServerItemPackEvent) and Hive Bee scanning
const Types = require("@s/types")
const Services = require("@s/services")
const Player = Services.LocalPlayer
const Remotes = require("@s/remotes")

type HoneyEntry = Types.HoneyEntry
type HoneyRow = Types.HoneyRow
type PollenCategoryRow = Types.PollenCategoryRow
type AbilityPollenRow = Types.AbilityPollenRow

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

const CATEGORY_TAG_EXCLUDE: { [string]: boolean } = {
	["Bee Gather"] = true,
	Tool = true,
	["Movement Collection"] = true,
	Planter = true,
	Planters = true,
	["Mark Ability"] = true,
}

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

-- Cached hive bee counts (refreshed periodically)
const bee_counts: { [string]: number } = {}
const gifted_counts: { [string]: number } = {}
local last_hive_scan = 0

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

const function OnItemPackEvent(action: unknown, pack: unknown, is_paused: boolean, fire_signal: (string, number?) -> ())
	if is_paused or type(pack) ~= "table" then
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
				fire_signal("pollen:Crit", 1)
			end
			if is_super then
				entry.SuperCrits += 1
				fire_signal("pollen:SuperCrit", 1)
			end
			if goo > 0 then
				fire_signal("pollen:Goo", 1)
			end
			if has_duped then
				fire_signal("pollen:Duped Ability", 1)
			end
			if has_lob then
				fire_signal("pollen:Lob", 1)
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
			fire_signal("honey:Conversion", 1)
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

const function BuildSnapshotData()
	scan_hive_bees()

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
	}
end

const function Reset()
	table.clear(entries)
	table.clear(bag_pool)
	bag_pool_total = 0
	pending_convert_shares = nil
	pending_convert_ts = 0

	total_raw_pollen = 0
	total_bag_pollen = 0
	total_instant_honey = 0
	total_converted_bag_honey = 0
	total_direct_honey = 0
	table.clear(pollen_categories)
	table.clear(ability_pollen)
end

return {
	OnItemPackEvent = OnItemPackEvent,
	BuildSnapshotData = BuildSnapshotData,
	Reset = Reset,
}
