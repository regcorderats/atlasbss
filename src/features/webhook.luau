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
const EggTypes = Remotes.EggTypes
const GetBuffTile = Remotes.GetBuffTile
const GetPlanters = Remotes.GetPlanters
const PlanterTypes = Remotes.PlanterTypes

const FindField = require("@s/movement/field").Find
const Format = require("@s/utils/format")
const FormatNum = Format.FormatNum
const FormatTime = Format.FormatTime
const BssIcons = require("@s/features/bss_icons")
const Tracker = require("@s/features/tracker")
const GraphRenderer = require("@s/features/graph_renderer")
const StatusCardRenderer = require("@s/features/status_card_renderer")

const NECTAR_NAMES = { "Invigorating", "Refreshing", "Motivating", "Comforting", "Satisfying" }
const NECTAR_RING_ORDER = { "Comforting", "Motivating", "Satisfying", "Refreshing", "Invigorating" }
const NECTAR_MAX_DURATION = 86400

const RARE_ITEMS: { [string]: boolean? } = {
	Ticket = true,
	Gumdrops = true,
	Stinger = true,
	Glue = true,
	Enzymes = true,
	Oil = true,
	Glitter = true,
	MagicBean = true,
	FieldDice = true,
	SmoothDice = true,
	LoadedDice = true,
	RedExtract = true,
	BlueExtract = true,
	TropicalDrink = true,
	PurplePotion = true,
	SuperSmoothie = true,
	Turpentine = true,
	CloudVial = true,
	SoftWax = true,
	HardWax = true,
	CausticWax = true,
	SwirledWax = true,
	MicroConverter = true,
	HoneySuckle = true,
	Whirligig = true,
	JellyBeans = true,
	MarshmallowBee = true,
	FestiveBean = true,
	RoboPass = true,
	AntPass = true,
	RedDrive = true,
	BlueDrive = true,
	WhiteDrive = true,
	GlitchedDrive = true,
	NightBell = true,
	BoxOFrogs = true,
	GingerbreadBear = true,
	AgedGingerbreadBear = true,
	Snowflake = true,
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

const BEAR_MORPH_BUFFS = {
	"Brown Bear Morph",
	"Black Bear Morph",
	"Panda Bear Morph",
	"Polar Bear Morph",
	"Science Bear Morph",
	"Mother Bear Morph",
	"Gummy Morph",
	"Gummy Bear Morph",
}

const PASSIVE_BUFFS = {
	"Scorching Star Aura",
	"Pop Star Aura",
	"Gummy Star",
	"Star Saw",
	"Star Shower",
	"Guiding Star",
}

const sticker_id_to_name: { [number]: string } = {}
for name, def in StickerTypes do
	if type(def.ID) == "number" then
		sticker_id_to_name[def.ID] = name
	end
end

const Stats = {
	Quests = 0,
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
local session_start_unix = os.time()
local session_start_honey = honey_val.Value
local session_start_tickets: number? = nil
local session_start_quests: number? = nil

-- Watcher baselines
local watcher_ready = false
local seen_quests: { [string]: boolean } = {}
local seen_stickers: { [number]: number } = {}
local seen_beequips: { [string]: boolean } = {}
local last_dapper_update: number? = nil
local last_item_counts: { [string]: number } = {}

-- Graph telemetry (1 = Gather, 2 = Convert, 3 = Other)
const SAMPLE_INTERVAL = 10
local hour_start = os.time()
local hour_start_honey = honey_val.Value
local prev_hour_avg: number? = nil
local last_sample_honey = honey_val.Value
local last_sample_clock = os.clock()
local last_status = 3
local last_status_ts = os.clock()
local last_farm_tick = 0
local last_convert_tick = 0

local gather_stretch_sec = 0
local conv_start_clock: number? = nil
local conv_start_honey = 0
local conv_gather_dur = 0

local status_changes: { [string]: number } = { ["0"] = 3 }
local hour_durations = { [1] = 0, [2] = 0, [3] = 0 }
local session_durations = { [1] = 0, [2] = 0, [3] = 0 }
local hour_field_durations: { [string]: number } = {}
local hour_conversions: { GraphRenderer.ConversionRecord } = {}
local hour_samples: { GraphRenderer.GraphSample } = {}
local session_curve: { GraphRenderer.SessionPoint } = { { Time = session_start_unix, Honey = 0 } }
local minute_gains: { number } = {}
local last_minute_honey = honey_val.Value
local last_minute_ts = os.clock()

local hour_base_stats = {
	Quests = 0,
	Bosses = 0,
	Bugs = 0,
	Vicious = 0,
	Windy = 0,
	Planters = 0,
	Tickets = 0,
	Petals = 0,
}

const FIELD_TO_NECTAR: { [string]: string } = {
	["Blue Flower Field"] = "Refreshing",
	["Strawberry Field"] = "Refreshing",
	["Coconut Field"] = "Refreshing",
	["Clover Field"] = "Invigorating",
	["Cactus Field"] = "Invigorating",
	["Mountain Top Field"] = "Invigorating",
	["Pepper Patch"] = "Invigorating",
	["Dandelion Field"] = "Comforting",
	["Bamboo Field"] = "Comforting",
	["Pine Tree Forest"] = "Comforting",
	["Mushroom Field"] = "Motivating",
	["Spider Field"] = "Motivating",
	["Stump Field"] = "Motivating",
	["Rose Field"] = "Motivating",
	["Sunflower Field"] = "Satisfying",
	["Pineapple Patch"] = "Satisfying",
	["Pumpkin Patch"] = "Satisfying",
}

pcall(function()
	const ntypes = Remotes.NectarTypes.GetTypes()
	if type(ntypes) == "table" then
		for nname, ndef in ntypes do
			if type(ndef) == "table" and type(ndef.Fields) == "table" then
				for _, fname in ndef.Fields do
					if type(fname) == "string" then
						FIELD_TO_NECTAR[fname] = nname
					end
				end
			end
		end
	end
end)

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

-- Resolve real original BSS Honey icon URL (fallback to Atlas icon.png)
const function get_bss_avatar_url(): string
	return BssIcons.GetThumbUrl(BssIcons.KNOWN_BUFF_IDS.Honey, "150x150") or GetUrl("icon.png")
end

const function send_embeds(url: string, embeds: { { [string]: any } }, err_msg: string): boolean
	if not is_valid_url(url) then
		return false
	end

	const body = HttpService:JSONEncode({
		username = "Atlas BSS",
		avatar_url = get_bss_avatar_url(),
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

const function send_embed_with_png(
	url: string,
	embed: { [string]: any },
	png_bytes: string,
	filename: string,
	err_msg: string
): boolean
	if not is_valid_url(url) then
		return false
	end

	embed.image = { url = `attachment://{filename}` }
	const boundary = "----AtlasBSSMultipartBoundary"
	const payload_json = HttpService:JSONEncode({
		username = "Atlas BSS",
		avatar_url = get_bss_avatar_url(),
		embeds = { embed },
	})

	const form_body = `--{boundary}\r\n`
		.. `Content-Disposition: form-data; name="payload_json"\r\n`
		.. `Content-Type: application/json\r\n\r\n`
		.. payload_json
		.. `\r\n--{boundary}\r\n`
		.. `Content-Disposition: form-data; name="file[0]"; filename="{filename}"\r\n`
		.. `Content-Type: image/png\r\n\r\n`
		.. png_bytes
		.. `\r\n--{boundary}--\r\n`

	const _, status = HttpRequest({
		Method = "POST",
		Url = url,
		Headers = { ["Content-Type"] = `multipart/form-data; boundary={boundary}` },
		Body = form_body,
	}, err_msg)

	return status == 200 or status == 204
end

const function get_bundle_beequip_info(info: any): (string?, string?, number?)
	const packs = info and info.Packs
	if type(packs) ~= "table" then
		return nil, nil, nil
	end

	for _, pack in packs do
		if pack.Category == "Beequip" then
			const file = pack.File
			const raw_type = if file then file.T else pack.Type
			const def = if raw_type then BeequipTypes[raw_type] else nil
			const display = if def and def.DisplayName then def.DisplayName else raw_type
			const q = if file and type(file.Q) == "number" then file.Q else nil
			const potential = if q then math.floor(q * 50 + 0.5) / 10 else nil
			return raw_type, display, potential
		end
	end
	return nil, nil, nil
end

const function collect_dapper_shop(): ({ StatusCardRenderer.StatusDapperItem }, number?)
	const items: { StatusCardRenderer.StatusDapperItem } = {}
	local next_update: number? = nil

	for slot = 1, 6 do
		const bundle = `Dapper Bundle {slot}`
		const info = CyclingShopTools.GetBundleInfo(bundle)
		if info then
			if type(info.NextUpdate) == "number" then
				next_update = info.NextUpdate
			end
			const raw_type, display, potential = get_bundle_beequip_info(info)
			if raw_type and display then
				const bought = (info.CycleCount or 0) >= (info.CycleLimit or 1)
				table.insert(items, {
					RawType = raw_type,
					Name = display,
					Potential = potential,
					Bought = bought,
				})
			end
		end
	end

	return items, next_update
end

const function format_dapper_shop_text(items: { StatusCardRenderer.StatusDapperItem }, next_update: number?): string
	if #items == 0 then
		return "Shop data not loaded yet"
	end

	const lines: { string } = {}
	if next_update and next_update > 0 then
		table.insert(lines, `Resets in <t:{math.floor(next_update)}:R>`)
	end
	for _, it in items do
		const pot_str = if it.Potential then string.format(" - %.1f potential", it.Potential) else ""
		const tag = if it.Bought then "[Bought] " else ""
		table.insert(lines, `- {tag}**{it.Name}**{pot_str}`)
	end
	return table.concat(lines, "\n")
end

const function classify_item(key: string): (string, string)
	const def: any = (EggTypes :: any)[key]
	const label = if def and type(def.DisplayName) == "string" then def.DisplayName else key

	if def then
		if def.TrueEgg or def.Transform then
			return "Eggs", label
		end
		if def.TreatValue then
			return "Treats", label
		end
	end

	if RARE_ITEMS[key] then
		return "Rares", label
	end

	return "Others", label
end

type ItemDiff = { Name: string, Diff: number }

const function format_item_changes(eggs: { [string]: number? }, update_baseline: boolean): string?
	const groups: { [string]: { ItemDiff } } = {
		Eggs = {},
		Treats = {},
		Rares = {},
		Others = {},
	}

	const keys: { [string]: boolean } = {}
	for k in eggs do
		keys[k] = true
	end
	for k in last_item_counts do
		keys[k] = true
	end

	local any_change = false
	for key in keys do
		const cur = eggs[key] or 0
		const prev = last_item_counts[key]
		if update_baseline then
			last_item_counts[key] = cur
		end

		if prev ~= nil and cur ~= prev then
			const diff = cur - prev
			const cat, label = classify_item(key)
			table.insert(groups[cat], { Name = label, Diff = diff })
			any_change = true
		end
	end

	if not any_change then
		return nil
	end

	const sections: { string } = {}
	for _, cat in { "Eggs", "Treats", "Rares", "Others" } do
		const list = groups[cat]
		if #list > 0 then
			table.sort(list, function(a: ItemDiff, b: ItemDiff): boolean
				return a.Name < b.Name
			end)
			const lines: { string } = { `{cat}:` }
			for _, row in list do
				const sign = if row.Diff > 0 then "+" else ""
				table.insert(lines, `{row.Name}: {sign}{row.Diff}`)
			end
			table.insert(sections, table.concat(lines, "\n"))
		end
	end

	return "```\n" .. truncate(table.concat(sections, "\n\n"), 980) .. "\n```"
end

const function format_bees_block(snap: Tracker.TrackerSnapshot): string
	if #snap.Bees == 0 then
		return "```\nWaiting for bee honey data...\n```"
	end
	const lines: { string } = {}
	for i = 1, math.min(10, #snap.Bees) do
		const b = snap.Bees[i]
		table.insert(
			lines,
			string.format(
				"%d. %-14s x%-2d %8s (%4.1f%%) | %s/bee",
				i,
				b.Key,
				b.BeeCount,
				FormatNum(b.EstimatedHoney),
				b.SharePct,
				FormatNum(b.AvgPerBee)
			)
		)
	end
	return "```\n" .. truncate(table.concat(lines, "\n"), 980) .. "\n```"
end

const function format_combos_block(snap: Tracker.TrackerSnapshot): string
	const lines: { string } = {}

	if #snap.HiveCombos > 0 then
		table.insert(lines, `Hive Combos (Total: {snap.TotalHiveComboTriggers}x):`)
		for i = 1, math.min(10, #snap.HiveCombos) do
			const hc = snap.HiveCombos[i]
			if hc.IsConditional then
				table.insert(
					lines,
					string.format(
						"  %s [%s]: %dx (%.1f/m)",
						hc.DisplayName,
						hc.ConditionLabel,
						hc.Triggers,
						hc.RatePerMin
					)
				)
			else
				table.insert(lines, `  {hc.DisplayName} [Active]`)
			end
		end
	end

	if #snap.Passives > 0 then
		if #lines > 0 then
			table.insert(lines, "")
		end
		table.insert(lines, `Passives (Total: {snap.TotalPassiveTriggers}x):`)
		for i = 1, math.min(10, #snap.Passives) do
			const p = snap.Passives[i]
			const prog = if p.MaxProgress > 0 then ` ({p.Progress}/{p.MaxProgress})` else ""
			table.insert(lines, string.format("  %s: %dx (%.1f/hr)%s", p.Name, p.Triggers, p.RatePerHr, prog))
		end
	end

	if #lines > 0 then
		table.insert(lines, "")
	end
	table.insert(lines, string.format("Petals Caught: %d (%.1f/hr)", snap.TotalPetalsCaught, snap.PetalsPerHour))
	if #snap.PetalsByColor > 0 then
		const parts: { string } = {}
		for i = 1, math.min(6, #snap.PetalsByColor) do
			const pt = snap.PetalsByColor[i]
			table.insert(parts, `{pt.Color}: {pt.Count}`)
		end
		table.insert(lines, `  {table.concat(parts, " | ")}`)
	end

	if #lines == 0 then
		return "```\nNo active Hive Combos or Passives detected\n```"
	end
	return "```\n" .. truncate(table.concat(lines, "\n"), 980) .. "\n```"
end

const function resolve_status_thumbnail(snap: Tracker.TrackerSnapshot): string?
	-- Prefer Top Honey Bee's real BSS Thumbnail; fallback to current Field's real BSS icon
	if #snap.Bees > 0 then
		const top = snap.Bees[1]
		const vis = BssIcons.GetBeeVisual(top.Key, top.GiftedCount > 0)
		const id = vis.ThumbId or vis.FaceId
		if id then
			const url = BssIcons.GetThumbUrl(id, "150x150")
			if url then
				return url
			end
		end
	end

	const field_name = State.FarmingFieldName or State.FieldName
	if field_name then
		const fspec = BssIcons.GetFieldIcon(field_name)
		if fspec.AssetId then
			return BssIcons.GetThumbUrl(fspec.AssetId, "150x150")
		end
	end
	return nil
end

const function send_status_update(url: string, is_test: boolean?): boolean
	if not is_valid_url(url) then
		return false
	end

	const data = Remotes.Cache()
	const now = workspace:GetServerTimeNow()
	const elapsed = math.max(1, os.clock() - session_start)
	const cur_honey = honey_val.Value
	const gained = math.max(0, cur_honey - session_start_honey)
	const per_hour = gained / elapsed * 3600
	const snap = Tracker.GetSnapshot()

	const active_nectars: { StatusCardRenderer.StatusNectar } = {}
	for _, nname in NECTAR_NAMES do
		const tile = GetBuffTile(`{nname} Nectar`)
		const rem = if tile then math.max(0, tile.TimerStart + tile.TimerDur - now) else 0
		if rem > 0 then
			table.insert(active_nectars, { Name = nname, Remaining = rem })
		end
	end

	const active_planters: { StatusCardRenderer.StatusPlanter } = {}
	const planters = GetPlanters()
	for i = 1, 3 do
		const pl = planters[i]
		if pl then
			const field = FindField(pl.Pos) or "Unknown"
			const pct = math.floor((pl.GrowthPercent or 0) * 1000) / 10
			table.insert(active_planters, { Type = pl.Type, Field = field, Pct = pct })
		end
	end

	const red_d = DigitalBeeConstants.GetDriveEnhancementCount(data, "RedDrive")
	const white_d = DigitalBeeConstants.GetDriveEnhancementCount(data, "WhiteDrive")
	const blue_d = DigitalBeeConstants.GetDriveEnhancementCount(data, "BlueDrive")
	const glitch_d = DigitalBeeConstants.GetDriveEnhancementCount(data, "GlitchedDrive")

	const balloon = data.HiveBalloon
	const balloon_pol = if balloon then balloon.Pollen or 0 else 0
	const blessing_tile = GetBuffTile("Balloon Blessing")
	const balloon_bless = if blessing_tile then (blessing_tile.Combo or 1) else 0

	const dapper_items, dapper_next = collect_dapper_shop()
	const dapper_reset_in = if dapper_next then math.max(0, dapper_next - os.time()) else nil

	const use_card = StateConfig.webhook_status_card ~= false
	const fields: { { name: string, value: string, inline: boolean } } = {}

	-- When PNG Status Card is OFF, include full text summary fields; when ON, PNG card renders all game icons cleanly!
	if not use_card then
		table.insert(fields, { name = "Honey Per Hour:", value = FormatNum(per_hour), inline = true })
		table.insert(fields, { name = "Session Honey:", value = FormatNum(gained), inline = true })
		table.insert(fields, { name = "Uptime:", value = FormatTime(elapsed), inline = true })

		if StateConfig.webhook_nectars then
			const n_lines: { string } = {}
			for _, n in active_nectars do
				table.insert(n_lines, `**{n.Name}**: {FormatTime(n.Remaining)}`)
			end
			table.insert(fields, {
				name = "Nectars:",
				value = if #n_lines > 0 then table.concat(n_lines, "\n") else "None",
				inline = true,
			})
		end

		if StateConfig.webhook_planters then
			const p_lines: { string } = {}
			for _, pl in active_planters do
				table.insert(p_lines, `**{pl.Type}** ({pl.Field}) {math.floor(pl.Pct + 0.5)}%`)
			end
			table.insert(fields, {
				name = "Planters:",
				value = if #p_lines > 0 then table.concat(p_lines, "\n") else "None",
				inline = true,
			})
		end

		if StateConfig.webhook_drives then
			table.insert(fields, {
				name = "Drives:",
				value = table.concat({
					`Red: x{red_d}`,
					`White: x{white_d}`,
					`Blue: x{blue_d}`,
					`Glitched: x{glitch_d}`,
				}, "\n"),
				inline = true,
			})
		end

		if StateConfig.webhook_balloon and (balloon_pol > 0 or balloon_bless > 0) then
			table.insert(fields, {
				name = "Hive Balloon:",
				value = `{FormatNum(balloon_pol)} (x{balloon_bless})`,
				inline = false,
			})
		end

		if StateConfig.webhook_dappershop then
			table.insert(fields, {
				name = "Dapper Shop:",
				value = truncate(format_dapper_shop_text(dapper_items, dapper_next), 1000),
				inline = false,
			})
		end
	end

	if StateConfig.webhook_bee_tracker ~= false then
		table.insert(fields, {
			name = "Top Bees (Est. Honey):",
			value = format_bees_block(snap),
			inline = false,
		})
	end

	if StateConfig.webhook_combo_tracker ~= false then
		table.insert(fields, {
			name = "Combo Triggers (Hive Combos & Passives):",
			value = format_combos_block(snap),
			inline = false,
		})
	end

	if StateConfig.webhook_items then
		const items_block = format_item_changes(data.Eggs, not is_test)
		if items_block then
			table.insert(fields, {
				name = "Items:",
				value = items_block,
				inline = false,
			})
		elseif is_test then
			table.insert(fields, {
				name = "Items:",
				value = "```\nNo item changes since session start\n```",
				inline = false,
			})
		end
	end

	if StateConfig.webhook_console and State.Console then
		const lines = State.Console.GetLines(10)
		if #lines > 0 then
			const joined = truncate(table.concat(lines, "\n"), 980)
			table.insert(fields, {
				name = "Console:",
				value = "```\n" .. joined .. "\n```",
				inline = false,
			})
		end
	end

	const thumb_url = resolve_status_thumbnail(snap)
	const embed: { [string]: any } = {
		author = {
			name = `Honey Update - {get_player_label()} ({executor_name()})`,
			icon_url = get_bss_avatar_url(),
		},
		color = 0x2B2D31,
		fields = fields,
		timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
	}
	if thumb_url then
		embed.thumbnail = { url = thumb_url }
	end

	if use_card then
		const card_payload: StatusCardRenderer.StatusCardPayload = {
			Title = `HONEY UPDATE - {get_player_label()}`,
			HoneyPerHour = per_hour,
			SessionHoney = gained,
			Uptime = elapsed,
			BalloonPollen = balloon_pol,
			BalloonBlessing = balloon_bless,
			ShowNectars = StateConfig.webhook_nectars ~= false,
			Nectars = active_nectars,
			ShowPlanters = StateConfig.webhook_planters ~= false,
			Planters = active_planters,
			ShowDrives = StateConfig.webhook_drives ~= false,
			Drives = { Red = red_d, White = white_d, Blue = blue_d, Glitched = glitch_d },
			ShowDapper = StateConfig.webhook_dappershop ~= false,
			DapperItems = dapper_items,
			DapperResetIn = dapper_reset_in,
			ShowBees = StateConfig.webhook_bee_tracker ~= false,
			TopBees = snap.Bees,
			ShowCombos = StateConfig.webhook_combo_tracker ~= false,
			HiveCombos = snap.HiveCombos,
			Passives = snap.Passives,
			TotalPetalsCaught = snap.TotalPetalsCaught,
			PetalsPerHour = snap.PetalsPerHour,
		}

		-- Preload real original BSS 50x50 game icon PNGs (cached on disk after first fetch)
		BssIcons.PreloadSprites(StatusCardRenderer.CollectNeededAssetIds(card_payload))
		const png = StatusCardRenderer.Render(card_payload)
		return send_embed_with_png(url, embed, png, "status.png", "Failed to send status card webhook:")
	end

	return send_embeds(url, { embed }, "Failed to send webhook:")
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
	table.clear(last_item_counts)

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

	for key, count in data.Eggs do
		if type(count) == "number" then
			last_item_counts[key] = count
		end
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
			const quest_icon = BssIcons.GetThumbUrl(BssIcons.KNOWN_BUFF_IDS.Ticket, "150x150")
			const embed: { [string]: any } = {
				author = { name = `Quest Completed - {get_player_label()}`, icon_url = get_bss_avatar_url() },
				description = table.concat(newly_done, "\n"),
				color = 0x22C55E,
				timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
			}
			if quest_icon then
				embed.thumbnail = { url = quest_icon }
			end
			send_embeds(url, { embed }, "Failed to send quest webhook:")
		end
	end

	if StateConfig.webhook_stickers then
		const cur = collect_sticker_counts(data)
		const gained: { string } = {}
		local first_sticker_name: string? = nil
		for tid, count in cur do
			const prev = seen_stickers[tid] or 0
			if count > prev then
				const name = sticker_id_to_name[tid] or `Sticker #{tid}`
				if not first_sticker_name then
					first_sticker_name = name
				end
				const delta = count - prev
				table.insert(gained, if delta > 1 then `{name} x{delta}` else name)
			end
		end
		seen_stickers = cur

		if #gained > 0 then
			const st_spec = if first_sticker_name then BssIcons.GetStickerIcon(first_sticker_name) else nil
			const st_url = if st_spec and st_spec.AssetId then BssIcons.GetThumbUrl(st_spec.AssetId, "150x150") else nil
			const embed: { [string]: any } = {
				author = { name = `New Sticker - {get_player_label()}`, icon_url = get_bss_avatar_url() },
				description = table.concat(gained, "\n"),
				color = 0xF59E0B,
				timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
			}
			if st_url then
				embed.thumbnail = { url = st_url }
			end
			send_embeds(url, { embed }, "Failed to send sticker webhook:")
		end
	end

	if StateConfig.webhook_beequips then
		const cur_map = collect_beequip_map(data)
		const gained_lines: { string } = {}
		local first_bq_type: string? = nil
		for tag, file in cur_map do
			if not seen_beequips[tag] then
				seen_beequips[tag] = true
				const bq_type = file.T or "Unknown"
				if not first_bq_type then
					first_bq_type = bq_type
				end
				const def = BeequipTypes[bq_type]
				const display = if def and def.DisplayName then def.DisplayName else bq_type
				const quality = file:GetQuality() or 0.5
				const pot = math.floor(quality * 50 + 0.5) / 10
				const waxes = file:GetWaxUseCount() or 0
				table.insert(gained_lines, string.format("- **%s** - %.1f potential (%d waxes)", display, pot, waxes))
			end
		end

		if #gained_lines > 0 then
			const bq_spec = if first_bq_type then BssIcons.GetBeequipIcon(first_bq_type) else nil
			const bq_url = if bq_spec and bq_spec.AssetId then BssIcons.GetThumbUrl(bq_spec.AssetId, "150x150") else nil
			const embed: { [string]: any } = {
				author = { name = `New Beequip - {get_player_label()}`, icon_url = get_bss_avatar_url() },
				description = truncate(table.concat(gained_lines, "\n"), 1800),
				color = 0xA855F7,
				timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
			}
			if bq_url then
				embed.thumbnail = { url = bq_url }
			end
			send_embeds(url, { embed }, "Failed to send beequip webhook:")
		end
	end

	if StateConfig.webhook_dappershop then
		const items, next_update = collect_dapper_shop()
		if next_update and last_dapper_update and next_update > last_dapper_update + 10 then
			last_dapper_update = next_update
			const first_spec = if items[1] then BssIcons.GetBeequipIcon(items[1].RawType) else nil
			const first_url = if first_spec and first_spec.AssetId
				then BssIcons.GetThumbUrl(first_spec.AssetId, "150x150")
				else nil
			const embed: { [string]: any } = {
				author = { name = "Dapper Bear Shop Restocked", icon_url = get_bss_avatar_url() },
				description = truncate(format_dapper_shop_text(items, next_update), 1800),
				color = 0x14B8A6,
				timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
			}
			if first_url then
				embed.thumbnail = { url = first_url }
			end
			send_embeds(url, { embed }, "Failed to send Dapper Shop webhook:")
		elseif next_update and not last_dapper_update then
			last_dapper_update = next_update
		end
	end
end

const function get_ticket_gain(): number
	const data = Remotes.Cache()
	const cur_t = if data and data.Eggs and type(data.Eggs.Ticket) == "number" then data.Eggs.Ticket else nil
	if cur_t == nil then
		return 0
	end
	if session_start_tickets == nil then
		session_start_tickets = cur_t
		return 0
	end
	return math.max(0, cur_t - session_start_tickets)
end

const function get_quest_gain(): number
	const data = Remotes.Cache()
	const comp = if data and data.Quests and type(data.Quests.Completed) == "table" then #data.Quests.Completed else nil
	if comp == nil then
		return Stats.Quests
	end
	if session_start_quests == nil then
		session_start_quests = comp
		return Stats.Quests
	end
	return math.max(Stats.Quests, comp - session_start_quests)
end

const function flush_status_time()
	const now = os.clock()
	const dt = math.max(0, now - last_status_ts)
	hour_durations[last_status] = (hour_durations[last_status] or 0) + dt
	session_durations[last_status] = (session_durations[last_status] or 0) + dt
	if last_status == 1 then
		gather_stretch_sec += dt
		const f = State.FarmingFieldName or State.FieldName
		if type(f) == "string" and f ~= "" then
			hour_field_durations[f] = (hour_field_durations[f] or 0) + dt
		end
	end
	last_status_ts = now
end

const function set_status(code: number)
	if last_status == code then
		return
	end

	const prev_status = last_status
	flush_status_time()

	-- Track completed hive conversions (entering / leaving Convert state)
	if code == 2 then
		conv_start_clock = os.clock()
		conv_start_honey = honey_val.Value
		conv_gather_dur = gather_stretch_sec
	elseif prev_status == 2 and conv_start_clock then
		const conv_dur = os.clock() - conv_start_clock
		if conv_dur >= 2 then
			table.insert(hour_conversions, {
				Time = os.time(),
				GatherDur = conv_gather_dur,
				ConvertDur = conv_dur,
				Honey = math.max(0, honey_val.Value - conv_start_honey),
			})
			if #hour_conversions > 40 then
				table.remove(hour_conversions, 1)
			end
		end
		conv_start_clock = nil
		gather_stretch_sec = 0
	end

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

const function get_buff_combo(name: string): number
	const tile = GetBuffTile(name)
	return if tile then (tile.Combo or 1) else 0
end

-- Exact BSS ScaleModsWithDur / FillDur buff resolver (Flame Heat x1.20..x2.00, Bubble Bloat x1.0..x6.0, Tide Blessing x1.01..x1.20)
const function get_scaled_buff(name: string, default_min: number, default_max: number, default_power: number): number
	const tile: any = GetBuffTile(name)
	if not tile then
		return 0
	end

	local frac: number? = nil
	const dur = tile.TimerDur
	const start = tile.TimerStart
	if type(dur) == "number" and dur > 0 and type(start) == "number" then
		frac = math.clamp(1 - (workspace:GetServerTimeNow() - start) / dur, 0, 1)
	else
		const ok, bar_scale = pcall(function()
			return tile.Obj.BG.Bar.Size.Y.Scale
		end)
		if ok and type(bar_scale) == "number" then
			frac = math.clamp(bar_scale, 0, 1)
		end
	end

	if not frac or frac <= 0 then
		return 0
	end

	const mod = tile.ScalingMod
	const min_v = if type(mod) == "table" and type(mod.MinValue) == "number" then mod.MinValue else default_min
	const max_v = if type(mod) == "table" and type(mod.MaxValue) == "number" then mod.MaxValue else default_max
	const pwr = if type(mod) == "table" and type(mod.ScalingPower) == "number" then mod.ScalingPower else default_power
	return min_v + (max_v - min_v) * math.pow(frac, pwr)
end

const function any_buff_active(names: { string }): boolean
	for _, n in names do
		if GetBuffTile(n) then
			return true
		end
	end
	return false
end

const function capture_sample(): GraphRenderer.GraphSample
	const now_clock = os.clock()
	const dt = math.max(1, now_clock - last_sample_clock)
	const cur_honey = honey_val.Value
	const delta_honey = math.max(0, cur_honey - last_sample_honey)
	last_sample_honey = cur_honey
	last_sample_clock = now_clock

	const cap = math.max(1, capacity_val.Value)
	const bag_pct = math.clamp(pollen_val.Value / cap * 100, 0, 100)

	const active_field = if last_status == 1 then (State.FarmingFieldName or State.FieldName) else State.FieldName
	const field_boost = if type(active_field) == "string" and active_field ~= ""
		then math.clamp(get_buff_combo(`{active_field} Boost`), 0, 4)
		else 0

	const data = Remotes.Cache()
	const balloon = data and data.HiveBalloon
	const balloon_pol = if balloon then (balloon.Pollen or 0) else 0

	-- Fixed Flame Heat & Bubble Bloat using exact BSS ScaleModsWithDur math!
	const flame_heat = get_scaled_buff("Flame Heat", 1.2, 2.0, 1.5)
	const bubble_bloat = get_scaled_buff("Bubble Bloat", 1.0, 6.0, 1.0)

	return {
		Time = os.time(),
		HoneyPerSec = delta_honey / dt,
		CumHoney = math.max(0, cur_honey - hour_start_honey),
		BagPct = bag_pct,
		State = last_status,
		Field = active_field,
		FieldBoost = field_boost,
		BalloonPollen = balloon_pol,
		RedBoost = math.clamp(get_buff_combo("Red Boost"), 0, 10),
		BlueBoost = math.clamp(get_buff_combo("Blue Boost"), 0, 10),
		Haste = math.clamp(get_buff_combo("Haste"), 0, 10),
		Focus = math.clamp(get_buff_combo("Focus"), 0, 10),
		Precision = math.clamp(get_buff_combo("Precision"), 0, 10),
		Inspire = math.clamp(get_buff_combo("Inspire"), 0, 50),
		BombCombo = math.clamp(get_buff_combo("Bomb Combo"), 0, 10),
		BalloonAura = math.clamp(get_buff_combo("Balloon Aura"), 0, 10),
		FlameHeat = flame_heat,
		BubbleBloat = bubble_bloat,
		HoneyMark = math.clamp(get_buff_combo("Honey Mark"), 0, 3),
		PollenMark = math.clamp(get_buff_combo("Pollen Mark"), 0, 3),
		Melody = GetBuffTile("Melody") ~= nil,
		BearMorph = any_buff_active(BEAR_MORPH_BUFFS),
		BabyLove = GetBuffTile("Baby Love") ~= nil,
		Passive = any_buff_active(PASSIVE_BUFFS),
	}
end

const function build_graph_payload(): GraphRenderer.GraphPayload
	flush_status_time()
	const now_unix = os.time()
	const server_now = workspace:GetServerTimeNow()
	const session_elapsed = math.max(1, os.clock() - session_start)
	const cur_honey = honey_val.Value
	const session_gained = math.max(0, cur_honey - session_start_honey)
	const hour_gained = math.max(0, cur_honey - hour_start_honey)
	const hour_avg = session_gained / session_elapsed * 3600

	const samples_copy: { GraphRenderer.GraphSample } = table.clone(hour_samples)
	if #samples_copy == 0 then
		table.insert(samples_copy, capture_sample())
	end

	const nectars: { number } = {}
	for i, name in NECTAR_RING_ORDER do
		const tile = GetBuffTile(`{name} Nectar`)
		const rem = if tile then math.max(0, tile.TimerStart + tile.TimerDur - server_now) else 0
		nectars[i] = math.min(100, math.floor(rem / NECTAR_MAX_DURATION * 100 + 0.5))
	end

	const planters_list: { GraphRenderer.PlanterSummary } = {}
	const planters = GetPlanters()
	for i = 1, 3 do
		const pl = planters[i]
		if pl then
			const ptype = PlanterTypes[pl.Type]
			const pname = if ptype and ptype.DisplayName then ptype.DisplayName else pl.Type
			const field = FindField(pl.Pos) or "Unknown"
			const growth = math.clamp(pl.GrowthPercent or 0, 0, 1)
			const pct = math.floor(growth * 1000) / 10
			const max_g = if ptype and type(ptype.MaxGrowth) == "number" then ptype.MaxGrowth else nil
			const rem_sec = if max_g and growth < 1 then math.max(0, (1 - growth) * max_g) else nil
			table.insert(planters_list, {
				Name = pname,
				RawType = pl.Type,
				Field = field,
				Nectar = FIELD_TO_NECTAR[field],
				Pct = pct,
				RemainingSec = rem_sec,
			})
		end
	end

	const field_rows: { GraphRenderer.FieldGatherRow } = {}
	for fname, dur in hour_field_durations do
		if dur > 0 then
			table.insert(field_rows, { Field = fname, Duration = dur })
		end
	end
	table.sort(field_rows, function(a: GraphRenderer.FieldGatherRow, b: GraphRenderer.FieldGatherRow): boolean
		return a.Duration > b.Duration
	end)

	const bloat_val = get_scaled_buff("Bubble Bloat", 1.0, 6.0, 1.0)
	const tide_val = get_scaled_buff("Tide Blessing", 1.01, 1.20, 1.0)

	const scurve_copy: { GraphRenderer.SessionPoint } = table.clone(session_curve)
	table.insert(scurve_copy, { Time = now_unix, Honey = session_gained })

	const snap = Tracker.GetSnapshot()
	const cur_quests = get_quest_gain()
	const cur_tickets = get_ticket_gain()
	const cur_petals = snap.TotalPetalsCaught

	const sess_stats: GraphRenderer.StatsBlock = {
		Quests = cur_quests,
		Bosses = Stats.Bosses,
		Bugs = Stats.Bugs,
		Vicious = Stats.Vicious,
		Windy = Stats.Windy,
		Planters = Stats.Planters,
		Tickets = cur_tickets,
		Petals = cur_petals,
	}
	const hr_stats: GraphRenderer.StatsBlock = {
		Quests = math.max(0, cur_quests - hour_base_stats.Quests),
		Bosses = math.max(0, Stats.Bosses - hour_base_stats.Bosses),
		Bugs = math.max(0, Stats.Bugs - hour_base_stats.Bugs),
		Vicious = math.max(0, Stats.Vicious - hour_base_stats.Vicious),
		Windy = math.max(0, Stats.Windy - hour_base_stats.Windy),
		Planters = math.max(0, Stats.Planters - hour_base_stats.Planters),
		Tickets = math.max(0, cur_tickets - hour_base_stats.Tickets),
		Petals = math.max(0, cur_petals - hour_base_stats.Petals),
	}

	return {
		PlayerName = get_player_label(),
		WindowStart = hour_start,
		WindowEnd = math.max(hour_start + 60, now_unix),
		HourEarned = hour_gained,
		HourAvg = hour_avg,
		PrevHourAvg = prev_hour_avg,
		HourDurations = { hour_durations[1], hour_durations[2], hour_durations[3] },
		CurrentHoney = cur_honey,
		HourStartHoney = hour_start_honey,
		SessionHoney = session_gained,
		SessionTime = session_elapsed,
		SessionDurations = { session_durations[1], session_durations[2], session_durations[3] },
		Samples = samples_copy,
		SessionCurve = scurve_copy,
		Conversions = table.clone(hour_conversions),
		FieldGather = field_rows,
		Nectars = nectars,
		BuffSummary = {
			WealthClock = get_buff_combo("Wealth Clock"),
			BalloonBlessing = get_buff_combo("Balloon Blessing"),
			BubbleBloat = bloat_val,
			TideBlessing = tide_val,
			Precision = get_buff_combo("Precision"),
			PuffBlessing = get_buff_combo("Puffshroom Blessing"),
		},
		Planters = planters_list,
		Stats = sess_stats,
		HourStats = hr_stats,
		PollenCategories = snap.PollenCategories,
		TopAbilities = snap.TopAbilities,
		TopBees = snap.Bees,
		HiveCombos = snap.HiveCombos,
		Passives = snap.Passives,
		TotalPetalsCaught = snap.TotalPetalsCaught,
		PetalsPerHour = snap.PetalsPerHour,
	}
end

const function reset_graph_hour()
	const session_elapsed = math.max(1, os.clock() - session_start)
	const session_gained = math.max(0, honey_val.Value - session_start_honey)
	prev_hour_avg = session_gained / session_elapsed * 3600

	const snap = Tracker.GetSnapshot()
	hour_base_stats = {
		Quests = get_quest_gain(),
		Bosses = Stats.Bosses,
		Bugs = Stats.Bugs,
		Vicious = Stats.Vicious,
		Windy = Stats.Windy,
		Planters = Stats.Planters,
		Tickets = get_ticket_gain(),
		Petals = snap.TotalPetalsCaught,
	}

	hour_start = os.time()
	hour_start_honey = honey_val.Value
	last_sample_honey = honey_val.Value
	last_sample_clock = os.clock()
	last_minute_honey = honey_val.Value
	last_minute_ts = os.clock()
	last_status_ts = os.clock()
	status_changes = { ["0"] = last_status }
	hour_durations = { [1] = 0, [2] = 0, [3] = 0 }
	table.clear(hour_field_durations)
	table.clear(hour_conversions)
	table.clear(hour_samples)
	table.clear(minute_gains)
end

const function send_graph_png(url: string, author_name: string, err_msg: string): boolean
	const payload = build_graph_payload()
	BssIcons.PreloadSprites(GraphRenderer.CollectNeededAssetIds(payload))
	const png = GraphRenderer.Render(payload)
	const embed: { [string]: any } = {
		author = {
			name = author_name,
			icon_url = get_bss_avatar_url(),
		},
		color = 0x1C1E23,
		timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
	}
	return send_embed_with_png(url, embed, png, "graph.png", err_msg)
end

const function send_hourly_graph()
	const url = StateConfig.webhook_graph_url
	if not StateConfig.webhook_graph or not is_valid_url(url) then
		return
	end

	send_graph_png(url, `Hourly Report - {get_player_label()}`, "Failed to send hourly graph:")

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

	if not watcher_ready then
		init_watchers()
	end

	task.spawn(function()
		const ok = send_status_update(url, true)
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
		const ok = send_graph_png(url, `Graph Test - {get_player_label()}`, "Failed to send test graph:")
		if ok then
			notify("Graph Webhook", "Test graph PNG sent successfully", { Type = "success" })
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
		if not watcher_ready then
			init_watchers()
		end

		Tasks.Add("webhook", function()
			while State.Active and StateConfig.webhook do
				const interval_sec = math.clamp(StateConfig.webhook_interval or 5, 1, 60) * 60
				task.wait(interval_sec)

				if not State.Active or not StateConfig.webhook then
					break
				end

				if is_valid_url(StateConfig.webhook_url) then
					send_status_update(StateConfig.webhook_url, false)
				end
			end
		end)

		Tasks.Add("webhook_watch", function()
			while State.Active and StateConfig.webhook do
				task.wait(10)
				if not State.Active or not StateConfig.webhook then
					break
				end
				poll_watchers()
			end
		end)
	end

	if StateConfig.webhook_graph or StateConfig.dashboard then
		Tasks.Add("webhook_graph", function()
			while State.Active and (StateConfig.webhook_graph or StateConfig.dashboard) do
				task.wait(SAMPLE_INTERVAL)
				if not State.Active then
					break
				end

				table.insert(hour_samples, capture_sample())

				const now_c = os.clock()
				if now_c - last_minute_ts >= 60 then
					last_minute_ts = now_c
					const cur = honey_val.Value
					table.insert(minute_gains, math.max(0, cur - last_minute_honey))
					last_minute_honey = cur
					table.insert(session_curve, {
						Time = os.time(),
						Honey = math.max(0, cur - session_start_honey),
					})
					if #session_curve > 360 then
						table.remove(session_curve, 1)
					end
				end

				if os.time() - hour_start >= 3600 then
					send_hourly_graph()
				end
			end
		end)
	end
end

const function SendSsaMatch(rolls: number, doubles: number, spent: number, passives: { string }, stat_lines: { string })
	const url = StateConfig.webhook_url
	if not is_valid_url(url) then
		return
	end

	const passive_str = if #passives > 0 then table.concat(passives, " + ") else "Double Passive"
	const stats_block = if #stat_lines > 0 then "```\n" .. table.concat(stat_lines, "\n") .. "\n```" else "N/A"
	const first_passive = passives[1]
	const p_spec = if first_passive then BssIcons.GetPassiveIcon(first_passive) else nil
	const p_thumb = if p_spec and p_spec.AssetId then BssIcons.GetThumbUrl(p_spec.AssetId, "150x150") else nil

	const embed: { [string]: any } = {
		author = {
			name = `Supreme Star Amulet Found - {get_player_label()}`,
			icon_url = get_bss_avatar_url(),
		},
		title = `★ {passive_str}`,
		description = stats_block,
		color = 0xFACC15,
		fields = {
			{ name = "Total Rolls", value = tostring(rolls), inline = true },
			{ name = "Double Passives Seen", value = tostring(doubles), inline = true },
			{ name = "Honey Spent", value = FormatNum(spent), inline = true },
		},
		footer = { text = "RewardsPopUp left open in-game — inspect and click Replace!" },
		timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
	}
	if p_thumb then
		embed.thumbnail = { url = p_thumb }
	end

	send_embeds(url, { embed }, "Failed to send SSA match webhook:")
end

const function SendDisconnect(reason: string?)
	if not StateConfig.webhook_disconnect or not is_valid_url(StateConfig.webhook_url) then
		return
	end

	const ping = StateConfig.webhook_disconnect_id
	const content = if type(ping) == "string" and ping ~= "" then `<@{ping}>` else nil

	const body = HttpService:JSONEncode({
		username = "Atlas BSS",
		avatar_url = get_bss_avatar_url(),
		content = content,
		embeds = {
			{
				author = {
					name = `Disconnected - {get_player_label()}`,
					icon_url = get_bss_avatar_url(),
				},
				description = reason or "Lost connection to Roblox server",
				color = 0xEF4444,
				timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
			},
		},
	})

	HttpRequest({
		Method = "POST",
		Url = StateConfig.webhook_url,
		Headers = { ["Content-Type"] = "application/json" },
		Body = body,
	}, "Failed to send disconnect webhook:")
end

return {
	Stats = Stats,
	MarkFarming = MarkFarming,
	MarkConverting = MarkConverting,
	MarkMain = MarkMain,
	RecordKill = RecordKill,
	RecordPlanter = RecordPlanter,
	SendTest = SendTest,
	SendGraphTest = SendGraphTest,
	SendSsaMatch = SendSsaMatch,
	SendDisconnect = SendDisconnect,
	Refresh = Refresh,
}
