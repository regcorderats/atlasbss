const State = require("@s/state")
const Tasks = require("@s/core/tasks")

const Config = require("@s/core/config")
const StateConfig = Config.State

const Services = require("@s/services")
const Player = Services.LocalPlayer
const HttpService = Services.HttpService

const Integrations = require("@s/integrations")
const HttpRequest = Integrations.Req
const GetUrl = Integrations.GetUrl
const Websocket = require("@s/integrations/websocket")

const Remotes = require("@s/remotes")
const DigitalBeeConstants = Remotes.DigitalBeeConstants
const CyclingShopTools = Remotes.CyclingShopTools
const StickerTypes = Remotes.StickerTypes
const StickerFile = Remotes.StickerFile
const BeequipFile = Remotes.BeequipFile
const BeequipTypes = Remotes.BeequipTypes
const GetBuffTile = Remotes.GetBuffTile
const GetPlanters = Remotes.GetPlanters
const PlanterTypes = Remotes.PlanterTypes

const FindField = require("@s/movement/field").Find
const Format = require("@s/utils/format")
const FormatNum = Format.FormatNum
const FormatTime = Format.FormatTime

const NECTAR_NAMES = { "Comforting", "Motivating", "Satisfying", "Refreshing", "Invigorating" }
const NECTAR_MAX_DURATION = 86400
const SPARK_BLOCKS = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }

const TRACKED_ITEMS: { { Key: string, Label: string } } = {
	{ Key = "Ticket", Label = "Tickets" },
	{ Key = "Gumdrops", Label = "Gumdrops" },
	{ Key = "Stinger", Label = "Stingers" },
	{ Key = "Glue", Label = "Glue" },
	{ Key = "Enzymes", Label = "Enzymes" },
	{ Key = "Oil", Label = "Oil" },
	{ Key = "Glitter", Label = "Glitter" },
	{ Key = "FieldDice", Label = "Field Dice" },
	{ Key = "SmoothDice", Label = "Smooth Dice" },
	{ Key = "LoadedDice", Label = "Loaded Dice" },
	{ Key = "RedExtract", Label = "Red Extract" },
	{ Key = "BlueExtract", Label = "Blue Extract" },
	{ Key = "TropicalDrink", Label = "Tropical Drink" },
	{ Key = "PurplePotion", Label = "Purple Potion" },
	{ Key = "SuperSmoothie", Label = "Super Smoothie" },
	{ Key = "Turpentine", Label = "Turpentine" },
	{ Key = "RoboPass", Label = "Robo Pass" },
	{ Key = "GingerbreadBear", Label = "Gingerbread" },
	{ Key = "Snowflake", Label = "Snowflakes" },
	{ Key = "CloudVial", Label = "Cloud Vials" },
	{ Key = "SoftWax", Label = "Soft Wax" },
	{ Key = "HardWax", Label = "Hard Wax" },
	{ Key = "CausticWax", Label = "Caustic Wax" },
	{ Key = "SwirledWax", Label = "Swirled Wax" },
	{ Key = "RedDrive", Label = "Red Drive" },
	{ Key = "BlueDrive", Label = "Blue Drive" },
	{ Key = "WhiteDrive", Label = "White Drive" },
	{ Key = "GlitchedDrive", Label = "Glitched Drive" },
}

const BUG_MOBS: { [string]: boolean? } = {
	Ladybug = true,
	["Rhino Beetle"] = true,
	Scorpion = true,
	Mantis = true,
	Spider = true,
	Werewolf = true,
	Aphid = true,
	["Armored Aphid"] = true,
	["Rage Aphid"] = true,
	["Diamond Aphid"] = true,
}

const BOSS_MOBS: { [string]: boolean? } = {
	["King Beetle"] = true,
	["Tunnel Bear"] = true,
	["Coconut Crab"] = true,
	["Stump Snail"] = true,
	["Mondo Chick"] = true,
	["Commando Chick"] = true,
	Snowbear = true,
}

const sticker_id_to_name: { [number]: string } = {}
for name, def in StickerTypes do
	if type(def.ID) == "number" then
		sticker_id_to_name[def.ID] = name
	end
end

const Stats = {
	Planters = 0,
	Bugs = 0,
	Bosses = 0,
	Windy = 0,
	Vicious = 0,
}

const honey_val = Player.CoreStats.Honey
const pollen_val = Player.CoreStats.Pollen
const capacity_val = Player.CoreStats.Capacity

local session_start = os.clock()
local session_start_honey = honey_val.Value

-- Watcher baselines
local watcher_ready = false
local seen_quests: { [string]: boolean } = {}
local seen_stickers: { [number]: number } = {}
local seen_beequips: { [string]: boolean } = {}
local last_dapper_update: number? = nil
local last_item_counts: { [string]: number } = {}

-- Graph state (1 = Farming, 2 = Converting, 3 = Other)
local hour_start = os.time()
local hour_start_honey = honey_val.Value
local last_minute_honey = honey_val.Value
local last_status = 3
local last_status_ts = os.clock()
local last_farm_tick = 0
local last_convert_tick = 0
local status_changes: { [string]: number } = { ["0"] = 3 }
local status_durations = { [1] = 0, [2] = 0, [3] = 0 }
local minute_gains: { number } = {}

const function get_player_label(): string
	return if StateConfig.anonymous then "Anonymous" else Player.Name
end

const function is_valid_url(url: string?): boolean
	if type(url) ~= "string" or url == "" then
		return false
	end
	return string.match(url, "^https?://[%w%-%.]+") ~= nil
end

const function executor_name(): string
	const ok, name = pcall(identifyexecutor)
	return if ok and type(name) == "string" then name else "Unknown"
end

const function truncate(text: string, max_len: number): string
	if #text <= max_len then
		return text
	end
	return string.sub(text, 1, max_len - 3) .. "..."
end

const function send_embeds(url: string, embeds: { { [string]: any } }, err_msg: string): boolean
	if not is_valid_url(url) then
		return false
	end

	const body = HttpService:JSONEncode({
		username = "Atlas BSS",
		avatar_url = GetUrl("icon.png"),
		embeds = embeds,
	})

	const _, status = HttpRequest({
		Method = "POST",
		Url = url,
		Headers = { ["Content-Type"] = "application/json" },
		Body = body,
	}, err_msg)

	return status == 200 or status == 204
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

const function format_dapper_shop(): (string, number?)
	const now = workspace:GetServerTimeNow()
	const lines: { string } = {}
	local next_update: number? = nil

	for slot = 1, 5 do
		const bundle = `Dapper Bundle {slot}`
		const info = CyclingShopTools.GetBundleInfo(bundle)
		if info then
			if type(info.NextUpdate) == "number" then
				next_update = info.NextUpdate
			end
			const bq = get_bundle_beequip(info) or "Unknown"
			const bought = (info.CycleCount or 0) >= (info.CycleLimit or 1)
			const state_tag = if bought then "Bought" else "Available"
			table.insert(lines, `{slot}. {bq} ({state_tag})`)
		end
	end

	if #lines == 0 then
		return "Shop data not loaded yet", next_update
	end

	if next_update and next_update > now then
		table.insert(lines, `Restock in: {FormatTime(next_update - now)}`)
	end

	return table.concat(lines, "\n"), next_update
end

const function build_status_embed(): { [string]: any }
	const data = Remotes.Cache()
	const elapsed = math.max(1, os.clock() - session_start)
	const cur_honey = honey_val.Value
	const gained = math.max(0, cur_honey - session_start_honey)
	const per_hour = gained / elapsed * 3600

	const cap = math.max(1, capacity_val.Value)
	const pol = pollen_val.Value
	const bag_pct = math.floor(pol / cap * 1000) / 10

	const task_name = if State.Task1 then State.Task1.Name else "Idle"
	const field_name = State.FieldName or "None"

	const summary_lines = {
		`Player: **{get_player_label()}**`,
		`Uptime: **{FormatTime(elapsed)}**`,
		`Honey: **{FormatNum(cur_honey)}** (+{FormatNum(gained)})`,
		`Honey/hr: **{FormatNum(per_hour)}**`,
		`Pollen: **{FormatNum(pol)} / {FormatNum(cap)}** ({bag_pct}%)`,
		`Field / Task: **{field_name}** ({task_name})`,
	}

	const activity: { string } = {}
	if Stats.Planters > 0 then
		table.insert(activity, `Planters: {Stats.Planters}`)
	end
	if Stats.Bugs > 0 then
		table.insert(activity, `Bugs: {Stats.Bugs}`)
	end
	if Stats.Bosses > 0 then
		table.insert(activity, `Bosses: {Stats.Bosses}`)
	end
	if Stats.Vicious > 0 then
		table.insert(activity, `Vicious: {Stats.Vicious}`)
	end
	if Stats.Windy > 0 then
		table.insert(activity, `Windy: {Stats.Windy}`)
	end
	if #activity > 0 then
		table.insert(summary_lines, `Session: {table.concat(activity, " | ")}`)
	end

	const fields: { { name: string, value: string, inline: boolean } } = {
		{
			name = "Overview",
			value = table.concat(summary_lines, "\n"),
			inline = false,
		},
	}

	if StateConfig.webhook_balloon then
		const balloon = data.HiveBalloon
		const balloon_pol = if balloon then balloon.Pollen or 0 else 0
		const blessing = GetBuffTile("Balloon Blessing")
		local bless_str = "None"
		if blessing then
			const rem = math.max(0, blessing.TimerStart + blessing.TimerDur - workspace:GetServerTimeNow())
			bless_str = `x{blessing.Combo or 1} ({FormatTime(rem)})`
		end

		table.insert(fields, {
			name = "Hive Balloon",
			value = `Pollen: **{FormatNum(balloon_pol)}**\nBlessing: **{bless_str}**`,
			inline = true,
		})
	end

	if StateConfig.webhook_nectars then
		const now = workspace:GetServerTimeNow()
		const n_lines: { string } = {}
		for _, nectar in NECTAR_NAMES do
			const tile = GetBuffTile(`{nectar} Nectar`)
			const rem = if tile then math.max(0, tile.TimerStart + tile.TimerDur - now) else 0
			const pct = math.min(100, math.floor(rem / NECTAR_MAX_DURATION * 100 + 0.5))
			table.insert(n_lines, `{nectar}: **{pct}%** ({FormatTime(rem)})`)
		end

		table.insert(fields, {
			name = "Nectars",
			value = table.concat(n_lines, "\n"),
			inline = true,
		})
	end

	if StateConfig.webhook_planters then
		const planters = GetPlanters()
		const p_lines: { string } = {}
		for i = 1, 3 do
			const planter = planters[i]
			if planter then
				const ptype = PlanterTypes[planter.Type]
				const pname = if ptype and ptype.DisplayName then ptype.DisplayName else planter.Type
				const field = FindField(planter.Pos) or "Unknown Field"
				const pct = math.floor((planter.GrowthPercent or 0) * 1000) / 10
				table.insert(p_lines, `{pname}: {string.format("%.1f", pct)}% ({field})`)
			end
		end

		table.insert(fields, {
			name = "Planters",
			value = if #p_lines > 0 then table.concat(p_lines, "\n") else "No active planters",
			inline = false,
		})
	end

	if StateConfig.webhook_drives then
		const red = DigitalBeeConstants.GetDriveEnhancementCount(data, "RedDrive")
		const white = DigitalBeeConstants.GetDriveEnhancementCount(data, "WhiteDrive")
		const blue = DigitalBeeConstants.GetDriveEnhancementCount(data, "BlueDrive")
		const glitched = DigitalBeeConstants.GetDriveEnhancementCount(data, "GlitchedDrive")
		const total = red + white + blue + glitched
		const max_total = DigitalBeeConstants.MAX_DRIVE_ENHANCEMENTS or 500
		const max_each = DigitalBeeConstants.MAX_DRIVES_PER_TYPE or 500

		const inv_r = data.Eggs.RedDrive or 0
		const inv_w = data.Eggs.WhiteDrive or 0
		const inv_b = data.Eggs.BlueDrive or 0
		const inv_g = data.Eggs.GlitchedDrive or 0

		table.insert(fields, {
			name = `Digital Bee Drives ({total}/{max_total})`,
			value = table.concat({
				`Red: **{red}/{max_each}** (Inv: {inv_r})`,
				`Blue: **{blue}/{max_each}** (Inv: {inv_b})`,
				`White: **{white}/{max_each}** (Inv: {inv_w})`,
				`Glitched: **{glitched}/{max_each}** (Inv: {inv_g})`,
			}, "\n"),
			inline = true,
		})
	end

	if StateConfig.webhook_dappershop then
		const shop_text = format_dapper_shop()
		table.insert(fields, {
			name = "Dapper Bear Shop",
			value = truncate(shop_text, 1000),
			inline = true,
		})
	end

	if StateConfig.webhook_items then
		const eggs = data.Eggs
		const i_lines: { string } = {}
		for _, item in TRACKED_ITEMS do
			const cur = eggs[item.Key] or 0
			const prev = last_item_counts[item.Key]
			last_item_counts[item.Key] = cur

			if cur > 0 or (prev and prev ~= cur) then
				if prev and cur ~= prev then
					const diff = cur - prev
					const sign = if diff > 0 then "+" else ""
					table.insert(i_lines, `{item.Label}: **{FormatNum(cur)}** ({sign}{FormatNum(diff)})`)
				else
					table.insert(i_lines, `{item.Label}: **{FormatNum(cur)}**`)
				end
			end
		end

		if #i_lines > 0 then
			table.insert(fields, {
				name = "Items",
				value = truncate(table.concat(i_lines, " | "), 1000),
				inline = false,
			})
		end
	end

	if StateConfig.webhook_console and State.Console then
		const lines = State.Console.GetLines(10)
		if #lines > 0 then
			const joined = truncate(table.concat(lines, "\n"), 980)
			table.insert(fields, {
				name = "Console",
				value = "```\n" .. joined .. "\n```",
				inline = false,
			})
		end
	end

	return {
		author = {
			name = `Atlas BSS Status - {executor_name()}`,
			icon_url = GetUrl("icon.png"),
		},
		color = 0x3B82F6,
		fields = fields,
		timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
	}
end

const function collect_sticker_counts(data: any): { [number]: number }
	const counts: { [number]: number } = {}
	const stickers = data.Stickers
	if not stickers then
		return counts
	end

	for _, list in { stickers.Book, stickers.Inbox } do
		if type(list) ~= "table" then
			continue
		end

		for _, entry in list do
			const sf = if entry.GetTypeDef then entry else StickerFile.FromData(entry)
			const tid = sf and sf.TypeID
			if type(tid) == "number" then
				counts[tid] = (counts[tid] or 0) + 1
			end
		end
	end

	return counts
end

const function collect_beequip_map(data: any): { [string]: any }
	const map: { [string]: any } = {}
	const bq = data.Beequips
	if not bq then
		return map
	end

	const function add_raw(raw: any)
		if type(raw) ~= "table" then
			return
		end
		const ok, file = pcall(BeequipFile.FromData, raw)
		if not ok or not file then
			return
		end
		const ok_tag, tag = pcall(file.ToUniqueTag, file)
		if ok_tag and type(tag) == "string" then
			map[tag] = file
		end
	end

	for _, key in { "Inbox", "Storage", "Permanents" } do
		const list = bq[key]
		if type(list) == "table" then
			for _, raw in list do
				add_raw(raw)
			end
		end
	end

	if type(bq.Case) == "table" then
		for _, entry_raw in bq.Case do
			const ok_e, entry = pcall(Remotes.BeequipCaseEntry.FromData, entry_raw)
			if ok_e and entry then
				const ok_f, file = pcall(entry.FetchBeequip, entry, data, false)
				if ok_f and file then
					const ok_tag, tag = pcall(file.ToUniqueTag, file)
					if ok_tag and type(tag) == "string" then
						map[tag] = file
					end
				end
			end
		end
	end

	return map
end

const function init_watchers()
	const data = Remotes.Cache()
	table.clear(seen_quests)
	table.clear(seen_stickers)
	table.clear(seen_beequips)

	if data.Quests and type(data.Quests.Completed) == "table" then
		for _, qname in data.Quests.Completed do
			seen_quests[qname] = true
		end
	end

	seen_stickers = collect_sticker_counts(data)

	for tag in collect_beequip_map(data) do
		seen_beequips[tag] = true
	end

	const info = CyclingShopTools.GetBundleInfo("Dapper Bundle 1")
	if info and type(info.NextUpdate) == "number" then
		last_dapper_update = info.NextUpdate
	end

	const eggs = data.Eggs
	for _, item in TRACKED_ITEMS do
		last_item_counts[item.Key] = eggs[item.Key] or 0
	end

	watcher_ready = true
end

const function poll_watchers()
	if not StateConfig.webhook or not is_valid_url(StateConfig.webhook_url) then
		return
	end

	if not watcher_ready then
		init_watchers()
		return
	end

	const data = Remotes.Cache()
	const url = StateConfig.webhook_url

	if StateConfig.webhook_quest_done and data.Quests and type(data.Quests.Completed) == "table" then
		const newly_done: { string } = {}
		for _, qname in data.Quests.Completed do
			if not seen_quests[qname] then
				seen_quests[qname] = true
				table.insert(newly_done, qname)
			end
		end

		if #newly_done > 0 then
			send_embeds(url, {
				{
					author = { name = `Quest Completed - {get_player_label()}`, icon_url = GetUrl("icon.png") },
					description = table.concat(newly_done, "\n"),
					color = 0x22C55E,
					timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
				},
			}, "Failed to send quest webhook:")
		end
	end

	if StateConfig.webhook_stickers then
		const cur = collect_sticker_counts(data)
		const gained: { string } = {}
		for tid, count in cur do
			const prev = seen_stickers[tid] or 0
			if count > prev then
				const name = sticker_id_to_name[tid] or `Sticker #{tid}`
				const delta = count - prev
				table.insert(gained, if delta > 1 then `{name} x{delta}` else name)
			end
		end
		seen_stickers = cur

		if #gained > 0 then
			send_embeds(url, {
				{
					author = { name = `New Sticker - {get_player_label()}`, icon_url = GetUrl("icon.png") },
					description = table.concat(gained, "\n"),
					color = 0xF59E0B,
					timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
				},
			}, "Failed to send sticker webhook:")
		end
	end

	if StateConfig.webhook_beequips then
		const cur_map = collect_beequip_map(data)
		const gained_lines: { string } = {}
		for tag, file in cur_map do
			if not seen_beequips[tag] then
				seen_beequips[tag] = true
				const bq_type = file.T or "Unknown"
				const def = BeequipTypes[bq_type]
				const display = if def and def.DisplayName then def.DisplayName else bq_type
				const quality = file:GetQuality() or 0.5
				const stars = math.floor(quality / 0.2 + 0.5)
				const star_str = string.rep("★", stars) .. string.rep("☆", math.max(0, 5 - stars))
				const waxes = file:GetWaxUseCount() or 0
				table.insert(
					gained_lines,
					string.format("**%s** %s (%.2f/5 | %d waxes)", display, star_str, quality * 5, waxes)
				)
			end
		end

		if #gained_lines > 0 then
			send_embeds(url, {
				{
					author = { name = `New Beequip - {get_player_label()}`, icon_url = GetUrl("icon.png") },
					description = truncate(table.concat(gained_lines, "\n"), 1800),
					color = 0xA855F7,
					timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
				},
			}, "Failed to send beequip webhook:")
		end
	end

	if StateConfig.webhook_dappershop then
		const shop_text, next_update = format_dapper_shop()
		if next_update and last_dapper_update and next_update > last_dapper_update + 10 then
			last_dapper_update = next_update
			send_embeds(url, {
				{
					author = { name = `Dapper Bear Shop Restocked`, icon_url = GetUrl("icon.png") },
					description = truncate(shop_text, 1800),
					color = 0x14B8A6,
					timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
				},
			}, "Failed to send Dapper Shop webhook:")
		elseif next_update and not last_dapper_update then
			last_dapper_update = next_update
		end
	end
end

const function flush_status_time()
	const now = os.clock()
	const dt = math.max(0, now - last_status_ts)
	status_durations[last_status] = (status_durations[last_status] or 0) + dt
	last_status_ts = now
end

const function set_status(code: number)
	if last_status == code then
		return
	end

	flush_status_time()
	last_status = code
	if StateConfig.webhook_graph or StateConfig.dashboard then
		status_changes[tostring(math.max(0, os.time() - hour_start))] = code
	end
end

const function MarkFarming()
	last_farm_tick = os.clock()
	set_status(1)
end

const function MarkConverting()
	last_convert_tick = os.clock()
	set_status(2)
end

const function MarkMain()
	const now = os.clock()
	if now - last_farm_tick > 1.5 and now - last_convert_tick > 1.5 then
		set_status(3)
	end
end

const function build_sparkline(samples: { number }): string
	if #samples == 0 then
		return "No samples collected yet"
	end

	const buckets: { number } = {}
	const bucket_size = math.max(1, math.ceil(#samples / 12))
	local max_val = 0

	for i = 1, #samples, bucket_size do
		local sum = 0
		for j = i, math.min(#samples, i + bucket_size - 1) do
			sum += samples[j]
		end
		table.insert(buckets, sum)
		if sum > max_val then
			max_val = sum
		end
	end

	if max_val <= 0 then
		return string.rep(SPARK_BLOCKS[1], #buckets)
	end

	const chars = table.create(#buckets)
	for i, val in buckets do
		const idx = math.clamp(math.floor(val / max_val * (#SPARK_BLOCKS - 1) + 1.5), 1, #SPARK_BLOCKS)
		chars[i] = SPARK_BLOCKS[idx]
	end
	return table.concat(chars)
end

const function build_graph_embed(is_test: boolean): { [string]: any }
	flush_status_time()
	const elapsed = math.max(1, os.time() - hour_start)
	const gained = math.max(0, honey_val.Value - hour_start_honey)
	const rate_hr = gained / elapsed * 3600

	const total_t = math.max(1, status_durations[1] + status_durations[2] + status_durations[3])
	const farm_pct = math.floor(status_durations[1] / total_t * 1000) / 10
	const conv_pct = math.floor(status_durations[2] / total_t * 1000) / 10
	const other_pct = math.max(0, math.floor((100 - farm_pct - conv_pct) * 10) / 10)

	local peak_min = 0
	for _, g in minute_gains do
		if g > peak_min then
			peak_min = g
		end
	end

	const avg_min = if #minute_gains > 0 then gained / #minute_gains else 0
	const spark = build_sparkline(minute_gains)

	return {
		author = {
			name = `{if is_test then "Graph Test" else "Hourly Honey Graph"} - {get_player_label()}`,
			icon_url = GetUrl("icon.png"),
		},
		color = 0x6366F1,
		fields = {
			{
				name = "Hourly Honey",
				value = table.concat({
					`Gained: **{FormatNum(gained)}** ({FormatTime(elapsed)})`,
					`Projected/hr: **{FormatNum(rate_hr)}**`,
					`Avg/min: **{FormatNum(avg_min)}** | Peak/min: **{FormatNum(peak_min)}**`,
				}, "\n"),
				inline = false,
			},
			{
				name = "Activity Breakdown",
				value = `Farming: **{farm_pct}%** | Converting: **{conv_pct}%** | Other: **{other_pct}%**`,
				inline = false,
			},
			{
				name = `Honey Trend ({#minute_gains} min)`,
				value = "`" .. spark .. "`",
				inline = false,
			},
		},
		timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
	}
end

const function reset_graph_hour()
	hour_start = os.time()
	hour_start_honey = honey_val.Value
	last_minute_honey = honey_val.Value
	last_status_ts = os.clock()
	status_changes = { ["0"] = last_status }
	status_durations = { [1] = 0, [2] = 0, [3] = 0 }
	table.clear(minute_gains)
end

const function send_hourly_graph()
	const url = StateConfig.webhook_graph_url
	if not StateConfig.webhook_graph or not is_valid_url(url) then
		return
	end

	if StateConfig.enable_websocket then
		Websocket.Send({
			type = "graph",
			data = {
				honey = minute_gains,
				status_changes = status_changes,
				hour_start = hour_start,
				total = math.max(0, honey_val.Value - hour_start_honey),
			},
		})
	end

	send_embeds(url, { build_graph_embed(false) }, "Failed to send hourly graph:")
	reset_graph_hour()
end

const function RecordKill(mob_type: string, amount: number?)
	const count = amount or 1
	if BUG_MOBS[mob_type] then
		Stats.Bugs += count
	elseif BOSS_MOBS[mob_type] then
		Stats.Bosses += count
	elseif mob_type == "Windy Bee" then
		Stats.Windy += count
	elseif string.find(mob_type, "Vicious Bee", 1, true) then
		Stats.Vicious += count
	end
end

const function RecordPlanter()
	Stats.Planters += 1
end

const function SendTest()
	const notify = assert(State.Notify)
	const url = StateConfig.webhook_url

	if not is_valid_url(url) then
		notify("Webhook", "Please enter a valid Discord Webhook URL first", { Type = "error" })
		return
	end

	task.spawn(function()
		const ok = send_embeds(url, { build_status_embed() }, "Failed to send test webhook:")
		if ok then
			notify("Webhook", "Test webhook sent successfully", { Type = "success" })
		else
			notify("Webhook", "Failed to send test webhook (check Console)", { Type = "error" })
		end
	end)
end

const function SendGraphTest()
	const notify = assert(State.Notify)
	const url = StateConfig.webhook_graph_url

	if not is_valid_url(url) then
		notify("Graph Webhook", "Please enter a valid Graph Webhook URL first", { Type = "error" })
		return
	end

	task.spawn(function()
		const ok = send_embeds(url, { build_graph_embed(true) }, "Failed to send test graph:")
		if ok then
			notify("Graph Webhook", "Test graph sent successfully", { Type = "success" })
		else
			notify("Graph Webhook", "Failed to send test graph (check Console)", { Type = "error" })
		end
	end)
end

const function Refresh()
	Tasks.Cancel("webhook")
	Tasks.Cancel("webhook_watch")
	Tasks.Cancel("webhook_graph")

	if StateConfig.webhook and is_valid_url(StateConfig.webhook_url) then
		init_watchers()

		Tasks.Add("webhook", function()
			while State.Active and StateConfig.webhook do
				const interval_sec = math.clamp(StateConfig.webhook_interval or 5, 1, 60) * 60
				task.wait(interval_sec)

				if not State.Active or not StateConfig.webhook then
					break
				end

				if is_valid_url(StateConfig.webhook_url) then
					send_embeds(StateConfig.webhook_url, { build_status_embed() }, "Failed to send webhook:")
				end
			end
		end)

		Tasks.Add("webhook_watch", function()
			while State.Active and StateConfig.webhook do
				task.wait(5)
				if State.Active and StateConfig.webhook then
					pcall(poll_watchers)
				end
			end
		end)
	end

	if StateConfig.webhook_graph and is_valid_url(StateConfig.webhook_graph_url) then
		reset_graph_hour()

		Tasks.Add("webhook_graph", function()
			while State.Active and StateConfig.webhook_graph do
				task.wait(60)
				if not State.Active or not StateConfig.webhook_graph then
					break
				end

				const cur = honey_val.Value
				const delta = math.max(0, cur - last_minute_honey)
				last_minute_honey = cur
				table.insert(minute_gains, delta)
				flush_status_time()

				if os.time() - hour_start >= 3600 then
					pcall(send_hourly_graph)
				end
			end
		end)
	end
end

Config.Subscribe("reset_stats", function()
	session_start = os.clock()
	session_start_honey = honey_val.Value
	Stats.Planters = 0
	Stats.Bugs = 0
	Stats.Bosses = 0
	Stats.Windy = 0
	Stats.Vicious = 0
	reset_graph_hour()
end)

return {
	Stats = Stats,
	RecordKill = RecordKill,
	RecordPlanter = RecordPlanter,
	MarkFarming = MarkFarming,
	MarkConverting = MarkConverting,
	MarkMain = MarkMain,
	SendTest = SendTest,
	SendGraphTest = SendGraphTest,
	Refresh = Refresh,
}
