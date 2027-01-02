-- Pure-Luau Smooth Anti-Aliased Hourly Report PNG Renderer (gumtune.net layout)
-- Renders 24-bit Truecolor RGB PNG with proportional anti-aliased Segoe UI typography,
-- monotone-smoothed gradient area charts, AA pies/bars, and original BSS game icons.

const Types = require("@s/types")
const PngCanvas = require("@s/utils/png_canvas")
const C = PngCanvas.Colors
const BssIcons = require("@s/features/bss_icons")

export type GraphSample = {
	Time: number,
	HoneyPerSec: number,
	CumHoney: number,
	BagPct: number,
	State: number, -- 1 = Gather, 2 = Convert, 3 = Other
	Field: string?,
	FieldBoost: number, -- 0..4
	BalloonPollen: number,
	RedBoost: number, -- 0..10
	BlueBoost: number, -- 0..10
	Haste: number, -- 0..10
	Focus: number, -- 0..10
	Precision: number, -- 0..10
	Inspire: number, -- 0..50
	BombCombo: number, -- 0..10
	BalloonAura: number, -- 0..10
	FlameHeat: number, -- 0 or 1.20..2.00 (exact BSS ScaleModsWithDur multiplier)
	BubbleBloat: number, -- 0 or 1.00..6.00 (exact BSS ScaleModsWithDur multiplier)
	HoneyMark: number, -- 0..3
	PollenMark: number, -- 0..3
	Melody: boolean,
	BearMorph: boolean,
	BabyLove: boolean,
	Passive: boolean,
}

export type SessionPoint = {
	Time: number,
	Honey: number,
}

export type ConversionRecord = {
	Time: number,
	GatherDur: number,
	ConvertDur: number,
	Honey: number,
}

export type FieldGatherRow = {
	Field: string,
	Duration: number,
}

export type PlanterSummary = {
	Name: string,
	RawType: string?,
	Field: string,
	Nectar: string?,
	Pct: number,
	RemainingSec: number?,
}

export type StatsBlock = {
	Quests: number,
	Bosses: number,
	Bugs: number,
	Vicious: number,
	Windy: number,
	Planters: number,
	Tickets: number,
	Petals: number,
}

export type GraphPayload = {
	PlayerName: string,
	WindowStart: number,
	WindowEnd: number,
	HourEarned: number,
	HourAvg: number,
	PrevHourAvg: number?,
	HourDurations: { number },
	CurrentHoney: number,
	HourStartHoney: number?,
	SessionHoney: number,
	SessionTime: number,
	SessionDurations: { number },
	Samples: { GraphSample },
	SessionCurve: { SessionPoint },
	Conversions: { ConversionRecord }?,
	FieldGather: { FieldGatherRow }?,
	Nectars: { number }, -- 5 pcts: Comforting, Motivating, Satisfying, Refreshing, Invigorating
	BuffSummary: {
		WealthClock: number,
		BalloonBlessing: number,
		BubbleBloat: number,
		TideBlessing: number?,
		Precision: number,
		PuffBlessing: number,
	},
	Planters: { PlanterSummary },
	Stats: StatsBlock,
	HourStats: StatsBlock?,
	PollenCategories: { Types.PollenCategoryRow }?,
	TopAbilities: { Types.AbilityPollenRow }?,
	TopBees: { Types.HoneyRow }?,
	HiveCombos: { Types.HiveComboRow }?,
	Passives: { Types.PassiveComboRow }?,
	TotalPetalsCaught: number?,
	PetalsPerHour: number?,
}

const W = 1480
const H = 1444

-- Field accent colors for Field timeline & Gathering by field
const FIELD_COLORS: { [string]: number } = {
	["Strawberry Field"] = 0xEF4444,
	["Rose Field"] = 0xF43F5E,
	["Pepper Patch"] = 0xDC2626,
	["Mushroom Field"] = 0xFB7185,
	["Pine Tree Forest"] = 0x3B82F6,
	["Blue Flower Field"] = 0x60A5FA,
	["Bamboo Field"] = 0x2563EB,
	["Stump Field"] = 0x1D4ED8,
	["Sunflower Field"] = 0xFACC15,
	["Dandelion Field"] = 0xE2E8F0,
	["Spider Field"] = 0xCBD5E1,
	["Pineapple Patch"] = 0xFBBF24,
	["Pumpkin Patch"] = 0xF97316,
	["Cactus Field"] = 0x22C55E,
	["Clover Field"] = 0x4ADE80,
	["Coconut Field"] = 0xE5E7EB,
	["Mountain Top Field"] = 0xA855F7,
}

const ABILITY_COLORS: { number } = {
	0xEF4444,
	0xA855F7,
	0x38BDF8,
	0xFACC15,
	0xF97316,
}

const SOURCE_COLORS: { [string]: number } = {
	["Bee abilities"] = 0x3B82F6,
	["Bees gathering"] = 0x22C55E,
	Tool = 0xF59E0B,
	Planters = 0x14B8A6,
	Walking = 0xA855F7,
	Other = 0x64748B,
}

const BEE_COLORS: { [string]: number } = {
	Precise = 0xA855F7,
	Spicy = 0xEF4444,
	Fire = 0xF97316,
	Vector = 0xE2E8F0,
	Tabby = 0xF59E0B,
	Crimson = 0xDC2626,
	Cobalt = 0x3B82F6,
	Buoyant = 0x38BDF8,
	Tadpole = 0x2563EB,
	Fuzzy = 0xCBD5E1,
	Gummy = 0xEC4899,
	Vicious = 0x60A5FA,
	Digital = 0x22D3EE,
	Festive = 0xFB7185,
	Windy = 0xE5E7EB,
	Bear = 0xC88A53,
	Photon = 0xFACC15,
}

const function format_num_lower(n: number, decimals: number?): string
	const abs_n = math.abs(n)
	const sign = if n < 0 then "-" else ""
	const d = decimals or 1
	const fmt = `%.{d}f`
	if abs_n >= 1e15 then
		return sign .. string.format(fmt, abs_n / 1e15) .. "q"
	elseif abs_n >= 1e12 then
		const t = abs_n / 1e12
		const td = if decimals then d elseif t >= 100 then 1 elseif t >= 10 then 2 else 3
		return sign .. string.format(`%.{td}f`, t) .. "t"
	elseif abs_n >= 1e9 then
		const b = abs_n / 1e9
		const bd = if decimals then d elseif b >= 100 then 1 else 2
		return sign .. string.format(`%.{bd}f`, b) .. "b"
	elseif abs_n >= 1e6 then
		const m = abs_n / 1e6
		const md = if decimals then d elseif m >= 100 then 1 else 2
		return sign .. string.format(`%.{md}f`, m) .. "m"
	elseif abs_n >= 1e3 then
		return sign .. string.format("%.1fk", abs_n / 1e3)
	end
	return string.format("%s%d", sign, math.floor(abs_n + 0.5))
end

const function format_dur_short(secs: number): string
	const s = math.max(0, math.floor(secs + 0.5))
	const h = math.floor(s / 3600)
	const m = math.floor((s % 3600) / 60)
	const r = s % 60
	if h > 0 then
		return `{h}h {m}m`
	elseif m > 0 then
		return `{m}m {r}s`
	end
	return `{r}s`
end

const function format_mmss(secs: number): string
	const s = math.max(0, math.floor(secs + 0.5))
	const m = math.floor(s / 60)
	const r = s % 60
	return string.format("%02d:%02d", m, r)
end

const function format_hm(unix_ts: number): string
	const t = os.date("*t", math.floor(unix_ts))
	return string.format("%02d:%02d", t.hour, t.min)
end

const function format_header_date(t_start: number, t_end: number): string
	const weekdays = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" }
	const months = {
		"January",
		"February",
		"March",
		"April",
		"May",
		"June",
		"July",
		"August",
		"September",
		"October",
		"November",
		"December",
	}
	const dt = os.date("*t", math.floor(t_end))
	const wd = weekdays[dt.wday] or ""
	const mo = months[dt.month] or ""
	return `{wd} {dt.day} {mo} {dt.year}, {format_hm(t_start)} - {format_hm(t_end)}`
end

const function format_pct_uptime(pct: number): string
	if pct > 0 and pct < 1 then
		return "<1%"
	end
	return `{math.floor(pct + 0.5)}%`
end

const function truncate_px(str: string, max_w: number, face: string): string
	if PngCanvas.MeasureFontText(str, face) <= max_w then
		return str
	end
	local s = str
	while #s > 1 and PngCanvas.MeasureFontText(s .. "..", face) > max_w do
		s = string.sub(s, 1, #s - 1)
	end
	return s .. ".."
end

const function state_color(st: number): number
	if st == 1 then
		return C.GATHER
	elseif st == 2 then
		return C.CONVERT
	end
	return C.OTHER
end

const function CollectNeededAssetIds(payload: GraphPayload): { string }
	const ids: { string } = {}
	const function add_id(id: string?)
		if id and id ~= "" then
			table.insert(ids, id)
		end
	end

	for _, bname in
		{
			"Red Boost",
			"Blue Boost",
			"Haste",
			"Focus",
			"Precision",
			"Inspire",
			"Bomb Combo",
			"Balloon Aura",
			"Flame Heat",
			"Bubble Bloat",
			"Honey Mark",
			"Pollen Mark",
			"Melody",
			"Brown Bear Morph",
			"Baby Love",
			"Wealth Clock",
			"Balloon Blessing",
			"Tide Blessing",
			"Puffshroom Blessing",
		}
	do
		add_id(BssIcons.GetBuffIcon(bname).AssetId)
	end
	add_id(BssIcons.GetPassiveIcon("Scorching Star").AssetId)

	for _, n in { "Comforting", "Motivating", "Satisfying", "Refreshing", "Invigorating" } do
		add_id(BssIcons.GetNectarIcon(n).AssetId)
	end

	for _, pl in payload.Planters do
		add_id(BssIcons.GetPlanterIcon(pl.RawType or pl.Name).AssetId)
		add_id(BssIcons.GetFieldIcon(pl.Field).AssetId)
	end

	if payload.FieldGather then
		for i = 1, math.min(4, #payload.FieldGather) do
			add_id(BssIcons.GetFieldIcon(payload.FieldGather[i].Field).AssetId)
		end
	end

	if payload.TopBees then
		for i = 1, math.min(6, #payload.TopBees) do
			const b = payload.TopBees[i]
			if b.Kind == "Bee" then
				const vis = BssIcons.GetBeeVisual(b.Key, b.GiftedCount > 0)
				add_id(vis.ThumbId or vis.FaceId)
			else
				add_id(BssIcons.GetSourceIcon(b.Key).AssetId)
			end
		end
	end

	return ids
end

const function draw_time_grid_labels(
	c: PngCanvas.Canvas,
	px: number,
	py: number,
	pw: number,
	t_start: number,
	t_end: number,
	ticks: number
)
	const span = math.max(1, t_end - t_start)
	for i = 0, ticks do
		const frac = i / ticks
		const x = px + frac * pw
		const lbl = format_hm(t_start + frac * span)
		if i == 0 then
			PngCanvas.DrawFontText(c, x, py, lbl, C.DIM, "xs")
		elseif i == ticks then
			PngCanvas.DrawFontTextRight(c, x, py, lbl, C.DIM, "xs")
		else
			PngCanvas.DrawFontTextCenter(c, x, py, lbl, C.DIM, "xs")
		end
	end
end

const function draw_plot_bg(c: PngCanvas.Canvas, px: number, py: number, pw: number, ph: number, ticks: number)
	PngCanvas.DrawRoundedRectAA(c, px, py, pw, ph, 4, C.CARD_DARK, C.BORDER)
	for i = 1, ticks - 1 do
		const gx = math.floor(px + i * pw / ticks + 0.5)
		PngCanvas.FillRect(c, gx, py + 1, 1, ph - 2, C.GRID)
	end
end

const function draw_buff_label_cell(
	c: PngCanvas.Canvas,
	x: number,
	cy: number,
	icon_spec: BssIcons.IconSpec,
	label: string,
	fallback_col: number
)
	const icon_sz = 18
	BssIcons.DrawSpecIcon(c, icon_spec, x, cy - icon_sz * 0.5, icon_sz, fallback_col)
	PngCanvas.DrawFontText(c, x + icon_sz + 8, cy - 7, label, C.TEXT_SOFT, "sm")
end

-- Compute sliding-window highlights & longest stretches directly from samples
const function compute_highlights(samples: { GraphSample }, hour_earned: number, hour_durs: { number })
	const n = #samples
	const gather_sec = math.max(0, hour_durs[1] or 0)
	const gather_hph = if gather_sec >= 10 then hour_earned / (gather_sec / 3600) else 0

	-- Best 10 minutes (600s sliding window)
	local best10_honey = 0
	local best10_ts: number? = nil
	if n >= 2 then
		local j = 1
		for i = 1, n do
			while j < i and samples[i].Time - samples[j].Time > 600 do
				j += 1
			end
			const gain = math.max(0, samples[i].CumHoney - samples[j].CumHoney)
			if gain > best10_honey then
				best10_honey = gain
				best10_ts = samples[i].Time
			end
		end
	elseif n == 1 then
		best10_honey = samples[1].CumHoney
		best10_ts = samples[1].Time
	end

	-- Longest Gather (state 1) & Other (state 3) continuous stretch
	local long_gather = 0
	local long_gather_ts: number? = nil
	local long_other = 0
	local long_other_ts: number? = nil

	if n >= 1 then
		local run_state = samples[1].State
		local run_start = samples[1].Time
		for i = 2, n + 1 do
			const cur_st = if i <= n then samples[i].State else -1
			if cur_st ~= run_state then
				const end_t = if i <= n then samples[i].Time else samples[n].Time + 10
				const dur = math.max(0, end_t - run_start)
				if run_state == 1 and dur > long_gather then
					long_gather = dur
					long_gather_ts = run_start
				elseif run_state == 3 and dur > long_other then
					long_other = dur
					long_other_ts = run_start
				end
				if i <= n then
					run_state = cur_st
					run_start = samples[i].Time
				end
			end
		end
	end

	return gather_hph, best10_honey, best10_ts, long_gather, long_gather_ts, long_other, long_other_ts
end

const function Render(payload: GraphPayload): string
	const c = PngCanvas.Create(W, H, C.BG)
	const samples = payload.Samples
	const n = #samples
	const t_start = payload.WindowStart
	const t_end = math.max(t_start + 60, payload.WindowEnd)
	const t_span = math.max(1, t_end - t_start)

	-- Precompute normalized X coordinates across the synchronized plot area
	const lx = 16
	const lw = 1044
	const px = 178
	const pw = 708
	const rx = px + pw + 14
	const r_end = lx + lw - 12
	const ticks = 6

	const sample_xs = table.create(n, 0)
	for i = 1, n do
		const frac = if n == 1 then 1 else math.clamp((samples[i].Time - t_start) / t_span, 0, 1)
		sample_xs[i] = px + 2 + frac * (pw - 4)
	end

	-- =========================================================================
	-- TOP HEADER BAR
	-- =========================================================================
	PngCanvas.DrawFontText(c, 18, 12, "Hourly report", C.TEXT, "lg")
	const title_w = PngCanvas.MeasureFontText("Hourly report", "lg")
	PngCanvas.DrawFontText(c, 18 + title_w + 14, 21, format_header_date(t_start, t_end), C.MUTED, "sm")
	PngCanvas.DrawFontTextRight(c, W - 18, 21, payload.PlayerName, C.MUTED, "sm")

	-- =========================================================================
	-- 5 KPI SUMMARY CARDS (y = 50..134)
	-- =========================================================================
	const kpi_y = 50
	const kpi_h = 84
	const kpi_gap = 10
	const kpi_w = math.floor((W - 32 - kpi_gap * 4) / 5)

	const hour_earned = math.max(0, payload.HourEarned)
	const sess_avg = math.max(0, payload.HourAvg)
	const diff_pct = if sess_avg > 0 then ((hour_earned - sess_avg) / sess_avg) * 100 else 0
	const is_above = diff_pct >= 0

	const prev_avg = payload.PrevHourAvg
	const avg_delta_pct = if prev_avg and prev_avg > 0 then ((sess_avg - prev_avg) / prev_avg) * 100 else nil

	const start_h = payload.HourStartHoney or math.max(0, payload.CurrentHoney - hour_earned)
	const cur_gain_pct = if start_h > 0 then (hour_earned / start_h) * 100 else 0

	-- Card 1: Honey this hour
	const k1x = 16
	PngCanvas.DrawCard(c, k1x, kpi_y, kpi_w, kpi_h)
	PngCanvas.DrawFontText(c, k1x + 14, kpi_y + 10, "Honey this hour", C.MUTED, "xs")
	const k1_col = if is_above then C.KPI_GREEN else C.KPI_RED
	if is_above then
		PngCanvas.DrawTriangleAA(c, k1x + 20, kpi_y + 38, k1x + 14, kpi_y + 49, k1x + 26, kpi_y + 49, k1_col)
	else
		PngCanvas.DrawTriangleAA(c, k1x + 14, kpi_y + 38, k1x + 26, kpi_y + 38, k1x + 20, kpi_y + 49, k1_col)
	end
	PngCanvas.DrawFontText(c, k1x + 31, kpi_y + 29, format_num_lower(hour_earned), k1_col, "lg")
	if sess_avg > 0 then
		const pct_s = `{math.floor(math.abs(diff_pct) + 0.5)}% {if is_above then "above" else "below"}`
		PngCanvas.DrawFontText(c, k1x + 14, kpi_y + 62, pct_s, k1_col, "xs")
		const pw1 = PngCanvas.MeasureFontText(pct_s, "xs")
		PngCanvas.DrawFontText(c, k1x + 14 + pw1 + 4, kpi_y + 62, "the session average", C.DIM, "xs")
	else
		PngCanvas.DrawFontText(c, k1x + 14, kpi_y + 62, "first hour of session", C.DIM, "xs")
	end

	-- Card 2: Session average
	const k2x = k1x + kpi_w + kpi_gap
	PngCanvas.DrawCard(c, k2x, kpi_y, kpi_w, kpi_h)
	PngCanvas.DrawFontText(c, k2x + 14, kpi_y + 10, "Session average", C.MUTED, "xs")
	PngCanvas.DrawFontText(c, k2x + 14, kpi_y + 29, `{format_num_lower(sess_avg)}/h`, C.KPI_PURPLE, "lg")
	if avg_delta_pct ~= nil then
		const sign_s = if avg_delta_pct >= 0 then "+" else ""
		const ds = string.format("%s%.0f%%", sign_s, avg_delta_pct)
		const dcol = if avg_delta_pct >= 0 then C.KPI_GREEN else C.KPI_RED
		PngCanvas.DrawFontText(c, k2x + 14, kpi_y + 62, ds, dcol, "xs")
		const dw = PngCanvas.MeasureFontText(ds, "xs")
		PngCanvas.DrawFontText(c, k2x + 14 + dw + 4, kpi_y + 62, "in the last hour", C.DIM, "xs")
	else
		PngCanvas.DrawFontText(c, k2x + 14, kpi_y + 62, "average pace this session", C.DIM, "xs")
	end

	-- Card 3: Session honey
	const k3x = k2x + kpi_w + kpi_gap
	PngCanvas.DrawCard(c, k3x, kpi_y, kpi_w, kpi_h)
	PngCanvas.DrawFontText(c, k3x + 14, kpi_y + 10, "Session honey", C.MUTED, "xs")
	PngCanvas.DrawFontText(c, k3x + 14, kpi_y + 29, format_num_lower(payload.SessionHoney), C.KPI_AMBER, "lg")
	PngCanvas.DrawFontText(c, k3x + 14, kpi_y + 62, `in {format_dur_short(payload.SessionTime)}`, C.DIM, "xs")

	-- Card 4: Current honey
	const k4x = k3x + kpi_w + kpi_gap
	PngCanvas.DrawCard(c, k4x, kpi_y, kpi_w, kpi_h)
	PngCanvas.DrawFontText(c, k4x + 14, kpi_y + 10, "Current honey", C.MUTED, "xs")
	PngCanvas.DrawFontText(c, k4x + 14, kpi_y + 29, format_num_lower(payload.CurrentHoney), C.KPI_GOLD, "lg")
	PngCanvas.DrawFontText(
		c,
		k4x + 14,
		kpi_y + 62,
		string.format("+%.1f%%", math.min(999.9, cur_gain_pct)),
		C.KPI_GREEN,
		"xs"
	)

	-- Card 5: In a day at this pace
	const k5x = k4x + kpi_w + kpi_gap
	const k5w = W - 16 - k5x
	PngCanvas.DrawCard(c, k5x, kpi_y, k5w, kpi_h)
	PngCanvas.DrawFontText(c, k5x + 14, kpi_y + 10, "In a day at this pace", C.MUTED, "xs")
	PngCanvas.DrawFontText(c, k5x + 14, kpi_y + 29, format_num_lower(sess_avg * 24), C.TEXT, "lg")
	PngCanvas.DrawFontText(c, k5x + 14, kpi_y + 62, "24 hours at the session average", C.DIM, "xs")

	-- =========================================================================
	-- LEFT MAIN PANEL (x = 16..1060, y = 144..1424)
	-- =========================================================================
	PngCanvas.DrawCard(c, lx, 144, lw, 1280)

	draw_time_grid_labels(c, px, 150, pw, t_start, t_end, ticks)

	-- -------------------------------------------------------------------------
	-- 1. ACTIVITY TIMELINE BAR (y = 166..188)
	-- -------------------------------------------------------------------------
	const act_y = 166
	const act_h = 22
	PngCanvas.DrawFontText(c, 28, act_y + 4, "Activity", C.TEXT_SOFT, "sb")
	draw_plot_bg(c, px, act_y, pw, act_h, ticks)

	if n >= 1 then
		local seg_st = samples[1].State
		local seg_t0 = samples[1].Time
		for i = 2, n + 1 do
			const cur_st = if i <= n then samples[i].State else -1
			if cur_st ~= seg_st then
				const seg_t1 = if i <= n then samples[i].Time else math.min(t_end, samples[n].Time + 10)
				const f0 = math.clamp((seg_t0 - t_start) / t_span, 0, 1)
				const f1 = math.clamp((seg_t1 - t_start) / t_span, f0, 1)
				const x0 = px + 2 + f0 * (pw - 4)
				const x1 = math.max(x0 + 2, px + 2 + f1 * (pw - 4))
				const sw_bar = x1 - x0
				const col = state_color(seg_st)
				PngCanvas.DrawRoundedRectAA(c, x0, act_y + 3, sw_bar, act_h - 6, 3, col, nil, 220)
				if sw_bar >= 36 then
					const d_lbl = format_mmss(seg_t1 - seg_t0)
					const txt_col = if seg_st == 3 then C.TEXT else 0x0B0F14
					PngCanvas.DrawFontTextCenter(c, x0 + sw_bar * 0.5, act_y + 4, d_lbl, txt_col, "xs")
				end
				if i <= n then
					seg_st = cur_st
					seg_t0 = samples[i].Time
				end
			end
		end
	end
	const conv_count = if payload.Conversions then #payload.Conversions else 0
	const conv_lbl = if conv_count == 1 then "1 conversion" else `{conv_count} conversions`
	PngCanvas.DrawFontText(c, rx, act_y + 4, conv_lbl, C.TEXT_SOFT, "sb")

	-- -------------------------------------------------------------------------
	-- 2. FIELD TIMELINE BAR (y = 194..214)
	-- -------------------------------------------------------------------------
	const fld_y = 194
	const fld_h = 20
	PngCanvas.DrawFontText(c, 28, fld_y + 3, "Field", C.TEXT_SOFT, "sb")
	draw_plot_bg(c, px, fld_y, pw, fld_h, ticks)

	if n >= 1 then
		local cur_f: string? = samples[1].Field
		local f_t0 = samples[1].Time
		for i = 2, n + 1 do
			const nf: string? = if i <= n then samples[i].Field else "__END__"
			if nf ~= cur_f then
				if cur_f and cur_f ~= "" then
					const f_t1 = if i <= n then samples[i].Time else math.min(t_end, samples[n].Time + 10)
					const u0 = math.clamp((f_t0 - t_start) / t_span, 0, 1)
					const u1 = math.clamp((f_t1 - t_start) / t_span, u0, 1)
					const x0 = px + 2 + u0 * (pw - 4)
					const x1 = math.max(x0 + 2, px + 2 + u1 * (pw - 4))
					const fcol = FIELD_COLORS[cur_f] or C.GATHER
					PngCanvas.DrawRoundedRectAA(c, x0, fld_y + 3, x1 - x0, fld_h - 6, 3, fcol, nil, 155)
					if x1 - x0 >= 90 then
						BssIcons.DrawSpecIcon(c, BssIcons.GetFieldIcon(cur_f), x0 + 4, fld_y + 3, 14, fcol)
						PngCanvas.DrawFontText(
							c,
							x0 + 22,
							fld_y + 3,
							truncate_px(cur_f, x1 - x0 - 26, "xs"),
							C.TEXT,
							"xs"
						)
					end
				end
				if i <= n then
					cur_f = nf
					f_t0 = samples[i].Time
				end
			end
		end
	end
	if payload.FieldGather and #payload.FieldGather > 0 then
		const top_f = payload.FieldGather[1]
		PngCanvas.DrawFontText(c, rx, fld_y + 3, truncate_px(top_f.Field, r_end - rx, "xs"), C.MUTED, "xs")
	end

	-- -------------------------------------------------------------------------
	-- 3. FIELD BOOST TRACK (y = 220..250)
	-- -------------------------------------------------------------------------
	const fb_y = 220
	const fb_h = 30
	PngCanvas.DrawFontText(c, 28, fb_y + 7, "Field Boost", C.TEXT_SOFT, "sb")
	draw_plot_bg(c, px, fb_y, pw, fb_h, ticks)

	local fb_up = 0
	local fb_max = 0
	local fb_max_cnt = 0
	const fb_ys = table.create(n, fb_y + fb_h - 2)
	for i = 1, n do
		const v = math.clamp(samples[i].FieldBoost or 0, 0, 4)
		if v > 0 then
			fb_up += 1
		end
		if v > fb_max then
			fb_max = v
		end
		fb_ys[i] = fb_y + fb_h - 2 - (v / 4) * (fb_h - 6)
	end
	if fb_max > 0 then
		for i = 1, n do
			if math.floor((samples[i].FieldBoost or 0) + 0.5) == math.floor(fb_max + 0.5) then
				fb_max_cnt += 1
			end
		end
		PngCanvas.DrawSmoothArea(c, sample_xs, fb_ys, n, fb_y + 2, fb_y + fb_h - 2, C.CYAN, C.CYAN, 115, 28, 1.4, false)
	end
	const fb_up_pct = if n > 0 then fb_up / n * 100 else 0
	PngCanvas.DrawFontText(c, rx, fb_y + 2, `{format_pct_uptime(fb_up_pct)} uptime`, C.TEXT, "sb")
	if fb_max > 0 and n > 0 then
		const mpct = fb_max_cnt / n * 100
		PngCanvas.DrawFontText(c, rx, fb_y + 16, `x{math.floor(fb_max)} for {format_pct_uptime(mpct)}`, C.MUTED, "xs")
	else
		PngCanvas.DrawFontText(c, rx, fb_y + 16, "no boost active", C.DIM, "xs")
	end

	-- -------------------------------------------------------------------------
	-- 4. HONEY PER SECOND (y = 260..388, height = 128)
	-- -------------------------------------------------------------------------
	const hps_y = 260
	const hps_h = 128
	PngCanvas.DrawFontText(c, 28, hps_y + 28, "Honey per second", C.TEXT_SOFT, "sb")
	-- Mini Gather / Convert / Other legend in left gutter
	const leg_items = {
		{ Label = "Gather", Col = C.GATHER },
		{ Label = "Convert", Col = C.CONVERT },
		{ Label = "Other", Col = C.OTHER },
	}
	for i, lg in leg_items do
		const ly = hps_y + 52 + (i - 1) * 15
		PngCanvas.DrawCircleAA(c, 33, ly + 6, 3.2, lg.Col)
		PngCanvas.DrawFontText(c, 42, ly, lg.Label, C.MUTED, "xs")
	end

	draw_plot_bg(c, px, hps_y, pw, hps_h, ticks)

	local max_hps = 0
	local peak_hps_ts: number? = nil
	local sum_hps = 0
	for _, s in samples do
		sum_hps += s.HoneyPerSec
		if s.HoneyPerSec > max_hps then
			max_hps = s.HoneyPerSec
			peak_hps_ts = s.Time
		end
	end
	const avg_hps = if n > 0 then sum_hps / n else 0
	const hps_top = if max_hps > 0 then max_hps * 1.12 else 100

	for i = 0, 3 do
		const gy = math.floor(hps_y + 6 + i * (hps_h - 10) / 3 + 0.5)
		PngCanvas.FillRect(c, px + 1, gy, pw - 2, 1, C.GRID)
		const val = hps_top * (1 - i / 3)
		if i < 3 then
			PngCanvas.DrawFontTextRight(c, px - 6, gy - 6, format_num_lower(val, 0), C.DIM, "xs")
		end
	end

	if n >= 1 then
		const hps_ys = table.create(n, 0)
		const hps_cols = table.create(n, C.GATHER)
		for i = 1, n do
			const s = samples[i]
			const u = math.clamp(s.HoneyPerSec / hps_top, 0, 1)
			hps_ys[i] = hps_y + hps_h - 2 - u * (hps_h - 10)
			hps_cols[i] = state_color(s.State)
		end
		PngCanvas.DrawSmoothArea(
			c,
			sample_xs,
			hps_ys,
			n,
			hps_y + 4,
			hps_y + hps_h - 2,
			C.GATHER,
			C.GATHER,
			120,
			18,
			1.55,
			true,
			hps_cols
		)
	end
	PngCanvas.DrawFontText(c, rx, hps_y + 46, `{format_num_lower(avg_hps)} average`, C.TEXT, "sb")
	if peak_hps_ts and max_hps > 0 then
		PngCanvas.DrawFontText(
			c,
			rx,
			hps_y + 62,
			`{format_num_lower(max_hps)} peak at {format_hm(peak_hps_ts)}`,
			C.MUTED,
			"xs"
		)
	end

	-- -------------------------------------------------------------------------
	-- 5. TOTAL HONEY (y = 396..466, height = 70)
	-- -------------------------------------------------------------------------
	const th_y = 396
	const th_h = 70
	PngCanvas.DrawFontText(c, 28, th_y + 27, "Total honey", C.TEXT_SOFT, "sb")
	draw_plot_bg(c, px, th_y, pw, th_h, ticks)

	local max_cum = math.max(1, hour_earned)
	for _, s in samples do
		if s.CumHoney > max_cum then
			max_cum = s.CumHoney
		end
	end
	const cum_top = max_cum * 1.08

	for i = 0, 2 do
		const gy = math.floor(th_y + 6 + i * (th_h - 10) / 2 + 0.5)
		PngCanvas.FillRect(c, px + 1, gy, pw - 2, 1, C.GRID)
		if i == 0 then
			PngCanvas.DrawFontTextRight(c, px - 6, gy - 6, format_num_lower(start_h + cum_top), C.DIM, "xs")
		elseif i == 2 then
			PngCanvas.DrawFontTextRight(c, px - 6, gy - 6, format_num_lower(start_h), C.DIM, "xs")
		end
	end

	if n >= 1 then
		const cum_ys = table.create(n, 0)
		for i = 1, n do
			const u = math.clamp(samples[i].CumHoney / cum_top, 0, 1)
			cum_ys[i] = th_y + th_h - 2 - u * (th_h - 10)
		end
		PngCanvas.DrawSmoothArea(
			c,
			sample_xs,
			cum_ys,
			n,
			th_y + 4,
			th_y + th_h - 2,
			C.GATHER,
			C.GATHER,
			88,
			12,
			1.6,
			true
		)
	end
	PngCanvas.DrawFontText(c, rx, th_y + 24, `+{format_num_lower(hour_earned)}`, C.KPI_GREEN, "sb")
	PngCanvas.DrawFontText(c, rx, th_y + 40, "this hour", C.MUTED, "xs")

	-- -------------------------------------------------------------------------
	-- 6. BACKPACK (y = 474..576, height = 102)
	-- -------------------------------------------------------------------------
	const bag_y = 474
	const bag_h = 102
	PngCanvas.DrawFontText(c, 28, bag_y + 43, "Backpack", C.TEXT_SOFT, "sb")
	draw_plot_bg(c, px, bag_y, pw, bag_h, ticks)

	for i = 0, 2 do
		const gy = math.floor(bag_y + 4 + i * (bag_h - 8) / 2 + 0.5)
		PngCanvas.FillRect(c, px + 1, gy, pw - 2, 1, C.GRID)
		PngCanvas.DrawFontTextRight(c, px - 6, gy - 6, `{100 - i * 50}%`, C.DIM, "xs")
	end

	local full_secs = 0
	local full_gather_secs = 0
	if n >= 1 then
		const bag_ys = table.create(n, 0)
		for i = 1, n do
			const s = samples[i]
			const pct = math.clamp(s.BagPct, 0, 100)
			bag_ys[i] = bag_y + bag_h - 2 - (pct / 100) * (bag_h - 6)
			if pct >= 95 then
				const dt = if i < n then math.clamp(samples[i + 1].Time - s.Time, 1, 30) else 10
				full_secs += dt
				if s.State == 1 then
					full_gather_secs += dt
				end
			end
		end
		PngCanvas.DrawBackpackArea(c, sample_xs, bag_ys, n, bag_y + 4, bag_y + bag_h - 2)
	end
	PngCanvas.DrawFontText(c, rx, bag_y + 36, `{format_dur_short(full_secs)} full`, C.TEXT, "sb")
	PngCanvas.DrawFontText(c, rx, bag_y + 52, `{format_dur_short(full_gather_secs)} while gathering`, C.MUTED, "xs")

	draw_time_grid_labels(c, px, 581, pw, t_start, t_end, ticks)
	PngCanvas.FillRect(c, lx + 12, 598, lw - 24, 1, C.BORDER)

	-- -------------------------------------------------------------------------
	-- 7. BOOSTS (Red Boost + Blue Boost overlaid, y = 605..677, height = 72)
	-- -------------------------------------------------------------------------
	const bst_y = 605
	const bst_h = 72
	draw_buff_label_cell(c, 28, bst_y + bst_h * 0.5, BssIcons.GetBuffIcon("Red Boost"), "Boosts", C.RED)
	draw_plot_bg(c, px, bst_y, pw, bst_h, ticks)

	local rb_up, rb_max, bb_up, bb_max = 0, 0, 0, 0
	if n >= 1 then
		const red_ys = table.create(n, 0)
		const blue_ys = table.create(n, 0)
		for i = 1, n do
			const s = samples[i]
			const rb = math.clamp(s.RedBoost, 0, 10)
			const bb = math.clamp(s.BlueBoost, 0, 10)
			if rb > 0 then
				rb_up += 1
			end
			if rb >= 10 then
				rb_max += 1
			end
			if bb > 0 then
				bb_up += 1
			end
			if bb >= 10 then
				bb_max += 1
			end
			red_ys[i] = bst_y + bst_h - 2 - (rb / 10) * (bst_h - 8)
			blue_ys[i] = bst_y + bst_h - 2 - (bb / 10) * (bst_h - 8)
		end
		PngCanvas.DrawSmoothArea(
			c,
			sample_xs,
			blue_ys,
			n,
			bst_y + 4,
			bst_y + bst_h - 2,
			C.BLUE,
			C.BLUE,
			76,
			12,
			1.35,
			true
		)
		PngCanvas.DrawSmoothArea(
			c,
			sample_xs,
			red_ys,
			n,
			bst_y + 4,
			bst_y + bst_h - 2,
			C.RED,
			C.RED,
			86,
			14,
			1.45,
			true
		)
	end
	PngCanvas.DrawFontText(c, rx + 58, bst_y + 10, "uptime", C.DIM, "xs")
	PngCanvas.DrawFontTextRight(c, r_end, bst_y + 10, "x10", C.DIM, "xs")
	PngCanvas.DrawCircleAA(c, rx + 5, bst_y + 32, 3.2, C.BLUE)
	PngCanvas.DrawFontText(c, rx + 13, bst_y + 26, "Blue", C.TEXT_SOFT, "xs")
	PngCanvas.DrawFontText(
		c,
		rx + 58,
		bst_y + 26,
		format_pct_uptime(if n > 0 then bb_up / n * 100 else 0),
		C.TEXT,
		"sb"
	)
	PngCanvas.DrawFontTextRight(
		c,
		r_end,
		bst_y + 26,
		format_pct_uptime(if n > 0 then bb_max / n * 100 else 0),
		C.MUTED,
		"xs"
	)
	PngCanvas.DrawCircleAA(c, rx + 5, bst_y + 50, 3.2, C.RED)
	PngCanvas.DrawFontText(c, rx + 13, bst_y + 44, "Red", C.TEXT_SOFT, "xs")
	PngCanvas.DrawFontText(
		c,
		rx + 58,
		bst_y + 44,
		format_pct_uptime(if n > 0 then rb_up / n * 100 else 0),
		C.TEXT,
		"sb"
	)
	PngCanvas.DrawFontTextRight(
		c,
		r_end,
		bst_y + 44,
		format_pct_uptime(if n > 0 then rb_max / n * 100 else 0),
		C.MUTED,
		"xs"
	)

	-- -------------------------------------------------------------------------
	-- 8. BALLOON POLLEN (y = 685..731, height = 46)
	-- -------------------------------------------------------------------------
	const bp_y = 685
	const bp_h = 46
	draw_buff_label_cell(c, 28, bp_y + bp_h * 0.5, BssIcons.GetBuffIcon("Balloon Blessing"), "Balloon Pollen", C.BLUE)
	draw_plot_bg(c, px, bp_y, pw, bp_h, ticks)

	local max_bp, sum_bp = 0, 0
	for _, s in samples do
		const v = math.max(0, s.BalloonPollen or 0)
		sum_bp += v
		if v > max_bp then
			max_bp = v
		end
	end
	const avg_bp = if n > 0 then sum_bp / n else 0
	if n >= 1 and max_bp > 0 then
		const bp_top = max_bp * 1.08
		const bp_ys = table.create(n, 0)
		for i = 1, n do
			bp_ys[i] = bp_y + bp_h - 2 - math.clamp((samples[i].BalloonPollen or 0) / bp_top, 0, 1) * (bp_h - 6)
		end
		PngCanvas.DrawSmoothArea(
			c,
			sample_xs,
			bp_ys,
			n,
			bp_y + 3,
			bp_y + bp_h - 2,
			C.SESS_BLUE,
			C.SESS_BLUE,
			88,
			12,
			1.4,
			true
		)
	end
	PngCanvas.DrawFontText(c, rx, bp_y + 8, `{format_num_lower(avg_bp)} average`, C.TEXT, "sb")
	PngCanvas.DrawFontText(c, rx, bp_y + 24, `{format_num_lower(max_bp)} peak`, C.MUTED, "xs")

	-- -------------------------------------------------------------------------
	-- 9..15. WAVEFORM BUFF TRACKS (Haste, Focus, Precision, Inspire, Bomb Combo, Balloon Aura, Flame Heat)
	-- -------------------------------------------------------------------------
	-- Determine whether Flame Heat or Bubble Bloat should be shown on the Heat/Bloat slot
	local has_any_flame = false
	local has_any_bloat = false
	for _, s in samples do
		if (s.FlameHeat or 0) > 0 then
			has_any_flame = true
		end
		if (s.BubbleBloat or 0) > 0 then
			has_any_bloat = true
		end
	end
	const show_bloat_track = (not has_any_flame) and has_any_bloat

	type WaveSpec = {
		IconBuff: string,
		Label: string,
		Color: number,
		MaxVal: number,
		DynamicMax: boolean?,
		Height: number,
		ShowAtMax: boolean?,
		IsMult: boolean?,
		MinBase: number?,
		AddTicksAfter: boolean?,
		Getter: (GraphSample) -> number,
	}

	const wave_specs: { WaveSpec } = {
		{
			IconBuff = "Haste",
			Label = "Haste",
			Color = C.WHITE,
			MaxVal = 10,
			Height = 46,
			ShowAtMax = true,
			Getter = function(s)
				return s.Haste
			end,
		},
		{
			IconBuff = "Focus",
			Label = "Focus",
			Color = C.GREEN,
			MaxVal = 10,
			Height = 46,
			ShowAtMax = true,
			AddTicksAfter = true,
			Getter = function(s)
				return s.Focus
			end,
		},
		{
			IconBuff = "Precision",
			Label = "Precision",
			Color = C.PURPLE,
			MaxVal = 10,
			Height = 46,
			ShowAtMax = true,
			Getter = function(s)
				return s.Precision
			end,
		},
		{
			IconBuff = "Inspire",
			Label = "Inspire",
			Color = C.YELLOW,
			MaxVal = 10,
			DynamicMax = true,
			Height = 44,
			Getter = function(s)
				return s.Inspire or 0
			end,
		},
		{
			IconBuff = "Bomb Combo",
			Label = "Bomb Combo",
			Color = C.SILVER,
			MaxVal = 10,
			Height = 44,
			ShowAtMax = true,
			Getter = function(s)
				return s.BombCombo or 0
			end,
		},
		{
			IconBuff = "Balloon Aura",
			Label = "Balloon Aura",
			Color = C.CYAN,
			MaxVal = 10,
			Height = 42,
			Getter = function(s)
				return s.BalloonAura or 0
			end,
		},
		if show_bloat_track
			then {
				IconBuff = "Bubble Bloat",
				Label = "Bubble Bloat",
				Color = C.BLUE,
				MaxVal = 6.0,
				MinBase = 1.0,
				Height = 50,
				IsMult = true,
				AddTicksAfter = true,
				Getter = function(s)
					return s.BubbleBloat or 0
				end,
			}
			else {
				IconBuff = "Flame Heat",
				Label = "Flame Heat",
				Color = C.RED,
				MaxVal = 2.0,
				MinBase = 1.0,
				Height = 50,
				IsMult = true,
				AddTicksAfter = true,
				Getter = function(s)
					return s.FlameHeat or 0
				end,
			},
	}

	local cur_y = 739
	for _, ws in wave_specs do
		const wh = ws.Height
		draw_buff_label_cell(c, 28, cur_y + wh * 0.5, BssIcons.GetBuffIcon(ws.IconBuff), ws.Label, ws.Color)
		draw_plot_bg(c, px, cur_y, pw, wh, ticks)

		local active_n = 0
		local active_sum = 0
		local peak_v = 0
		local max_cnt = 0
		for i = 1, n do
			const v = math.max(0, ws.Getter(samples[i]))
			if v > 0 then
				active_n += 1
				active_sum += v
			end
			if v > peak_v then
				peak_v = v
			end
			if ws.ShowAtMax and v >= ws.MaxVal - 0.01 then
				max_cnt += 1
			end
		end

		const eff_max = if ws.DynamicMax then math.max(ws.MaxVal, peak_v) else ws.MaxVal
		const base_v = ws.MinBase or 0

		if n >= 1 and active_n > 0 then
			const ys = table.create(n, 0)
			for i = 1, n do
				const raw_v = math.max(0, ws.Getter(samples[i]))
				local norm: number
				if ws.IsMult then
					-- Inactive (0) sits on baseline; active (e.g. 1.2..2.0) maps cleanly across 15%..100% height!
					if raw_v <= 0 then
						norm = 0
					else
						norm = math.clamp((raw_v - base_v) / math.max(0.01, eff_max - base_v), 0.12, 1)
					end
				else
					norm = math.clamp(raw_v / math.max(1, eff_max), 0, 1)
				end
				ys[i] = cur_y + wh - 2 - norm * (wh - 7)
			end
			PngCanvas.DrawSmoothArea(
				c,
				sample_xs,
				ys,
				n,
				cur_y + 3,
				cur_y + wh - 2,
				ws.Color,
				ws.Color,
				96,
				14,
				1.35,
				true
			)
		end

		const up_pct = if n > 0 then active_n / n * 100 else 0
		const avg_active = if active_n > 0 then active_sum / active_n else 0
		PngCanvas.DrawFontText(c, rx, cur_y + 7, `{format_pct_uptime(up_pct)} uptime`, C.TEXT, "sb")

		local sub_str: string
		if active_n == 0 then
			sub_str = "not active"
		elseif ws.IsMult then
			sub_str = string.format("x%.2f avg, x%.1f peak", avg_active, peak_v)
		elseif ws.ShowAtMax then
			const at_max_pct = if n > 0 then max_cnt / n * 100 else 0
			sub_str = string.format("x%.1f avg, x%d for %s", avg_active, ws.MaxVal, format_pct_uptime(at_max_pct))
		else
			sub_str = string.format("x%.2f avg, x%d peak", avg_active, math.floor(peak_v + 0.5))
		end
		PngCanvas.DrawFontText(c, rx, cur_y + 23, sub_str, C.MUTED, "xs")

		cur_y += wh + 6
		if ws.AddTicksAfter then
			draw_time_grid_labels(c, px, cur_y - 2, pw, t_start, t_end, ticks)
			cur_y += 16
		end
	end

	PngCanvas.FillRect(c, lx + 12, cur_y, lw - 24, 1, C.BORDER)
	cur_y += 8

	-- -------------------------------------------------------------------------
	-- 16..21. MARK & BINARY BUFF STRIPS (Honey Mark, Pollen Mark, Melody, Bear Morph, Baby Love, SSA)
	-- -------------------------------------------------------------------------
	type StripSpec = {
		Spec: BssIcons.IconSpec,
		Label: string,
		Color: number,
		MaxStacks: number,
		Getter: (GraphSample) -> number,
	}

	const strips: { StripSpec } = {
		{
			Spec = BssIcons.GetBuffIcon("Honey Mark"),
			Label = "Honey Mark",
			Color = C.YELLOW,
			MaxStacks = 3,
			Getter = function(s)
				return s.HoneyMark or 0
			end,
		},
		{
			Spec = BssIcons.GetBuffIcon("Pollen Mark"),
			Label = "Pollen Mark",
			Color = C.LIME,
			MaxStacks = 3,
			Getter = function(s)
				return s.PollenMark or 0
			end,
		},
		{
			Spec = BssIcons.GetBuffIcon("Melody"),
			Label = "Melody",
			Color = C.SILVER,
			MaxStacks = 1,
			Getter = function(s)
				return if s.Melody then 1 else 0
			end,
		},
		{
			Spec = BssIcons.GetBuffIcon("Brown Bear Morph"),
			Label = "Bear Morph",
			Color = C.BROWN,
			MaxStacks = 1,
			Getter = function(s)
				return if s.BearMorph then 1 else 0
			end,
		},
		{
			Spec = BssIcons.GetBuffIcon("Baby Love"),
			Label = "Baby Love",
			Color = C.PINK,
			MaxStacks = 1,
			Getter = function(s)
				return if s.BabyLove then 1 else 0
			end,
		},
		{
			Spec = BssIcons.GetPassiveIcon("Scorching Star"),
			Label = "SSA Passive",
			Color = C.ORANGE,
			MaxStacks = 1,
			Getter = function(s)
				return if s.Passive then 1 else 0
			end,
		},
	}

	const strip_h = 25
	for _, st in strips do
		draw_buff_label_cell(c, 28, cur_y + strip_h * 0.5, st.Spec, st.Label, st.Color)
		draw_plot_bg(c, px, cur_y, pw, strip_h, ticks)

		local up_cnt = 0
		if n >= 1 then
			for i = 1, n do
				const v = st.Getter(samples[i])
				if v > 0 then
					up_cnt += 1
					const f0 = if n == 1 then 0 else math.clamp((samples[i].Time - t_start) / t_span, 0, 1)
					const nt = if i < n then samples[i + 1].Time else math.min(t_end, samples[i].Time + 10)
					const f1 = math.clamp((nt - t_start) / t_span, f0, 1)
					const x0 = px + 2 + f0 * (pw - 4)
					const x1 = math.max(x0 + 2, px + 2 + f1 * (pw - 4))
					const h_frac = math.clamp(v / st.MaxStacks, 0.35, 1)
					const bh = math.max(4, math.floor((strip_h - 6) * h_frac))
					const by = cur_y + strip_h - 3 - bh
					PngCanvas.DrawRoundedRectAA(c, x0, by, x1 - x0, bh, 2, st.Color, nil, 215)
				end
			end
		end
		const up_pct = if n > 0 then up_cnt / n * 100 else 0
		PngCanvas.DrawFontText(c, rx, cur_y + 5, `{format_pct_uptime(up_pct)} uptime`, C.TEXT, "sb")
		cur_y += strip_h + 6
	end

	draw_time_grid_labels(c, px, cur_y - 1, pw, t_start, t_end, ticks)

	-- Compact Atlas Combos & Passives footer line at very bottom of Left Panel
	const foot_y = 1396
	const foot_parts: { string } = {}
	if payload.Passives and #payload.Passives > 0 then
		for i = 1, math.min(4, #payload.Passives) do
			const p = payload.Passives[i]
			if p.Triggers > 0 then
				table.insert(foot_parts, `{p.Name} {p.Triggers}x`)
			end
		end
	end
	if payload.HiveCombos and #payload.HiveCombos > 0 then
		for i = 1, math.min(4, #payload.HiveCombos) do
			const hc = payload.HiveCombos[i]
			if hc.IsConditional and hc.Triggers > 0 then
				table.insert(foot_parts, `{hc.DisplayName} {hc.Triggers}x`)
			elseif not hc.IsConditional then
				table.insert(foot_parts, hc.DisplayName)
			end
		end
	end
	const foot_text = if #foot_parts > 0
		then "Active passives & combos: " .. table.concat(foot_parts, ", ")
		else `Atlas BSS | {payload.PlayerName} | Smooth Hourly Report`
	PngCanvas.DrawFontText(c, 28, foot_y, truncate_px(foot_text, lw - 40, "xs"), C.DIM, "xs")

	-- =========================================================================
	-- RIGHT SIDEBAR (sx = 1072, sw = 392, x = 1072..1464)
	-- =========================================================================
	const sx = 1072
	const sw = W - 16 - sx
	const s_pad = 14
	const s_left = sx + s_pad
	const s_right = sx + sw - s_pad

	-- -------------------------------------------------------------------------
	-- SIDEBAR 1: TIME (y = 144..256, height = 112)
	-- -------------------------------------------------------------------------
	const sb1_y, sb1_h = 144, 112
	PngCanvas.DrawCard(c, sx, sb1_y, sw, sb1_h)
	PngCanvas.DrawFontText(c, s_left, sb1_y + 10, "Time", C.TEXT, "md")
	PngCanvas.DrawFontTextRight(c, s_right - 54, sb1_y + 12, "Hour", C.DIM, "xs")
	PngCanvas.DrawFontTextRight(c, s_right, sb1_y + 12, "Session", C.DIM, "xs")

	PngCanvas.DrawPie(c, sx + 54, sb1_y + 68, 34, payload.HourDurations)

	const hd1 = payload.HourDurations[1] or 0
	const hd2 = payload.HourDurations[2] or 0
	const hd3 = payload.HourDurations[3] or 0
	const hdt = math.max(1, hd1 + hd2 + hd3)
	const sd1 = payload.SessionDurations[1] or 0
	const sd2 = payload.SessionDurations[2] or 0
	const sd3 = payload.SessionDurations[3] or 0
	const sdt = math.max(1, sd1 + sd2 + sd3)

	const time_rows = {
		{
			Label = "Gather",
			HP = math.floor(hd1 / hdt * 100 + 0.5),
			SP = math.floor(sd1 / sdt * 100 + 0.5),
			Col = C.GATHER,
		},
		{
			Label = "Convert",
			HP = math.floor(hd2 / hdt * 100 + 0.5),
			SP = math.floor(sd2 / sdt * 100 + 0.5),
			Col = C.CONVERT,
		},
		{
			Label = "Other",
			HP = math.floor(hd3 / hdt * 100 + 0.5),
			SP = math.floor(sd3 / sdt * 100 + 0.5),
			Col = C.OTHER,
		},
	}
	for i, tr in time_rows do
		const ry = sb1_y + 34 + (i - 1) * 24
		PngCanvas.DrawCircleAA(c, sx + 114, ry + 7, 3.8, tr.Col)
		PngCanvas.DrawFontText(c, sx + 124, ry, tr.Label, C.TEXT_SOFT, "sm")
		PngCanvas.DrawFontTextRight(c, s_right - 54, ry, `{tr.HP}%`, C.TEXT, "sb")
		PngCanvas.DrawFontTextRight(c, s_right, ry, `{tr.SP}%`, C.MUTED, "sm")
	end

	-- -------------------------------------------------------------------------
	-- SIDEBAR 2: HIGHLIGHTS (y = 264..376, height = 112)
	-- -------------------------------------------------------------------------
	const sb2_y, sb2_h = 264, 112
	PngCanvas.DrawCard(c, sx, sb2_y, sw, sb2_h)
	PngCanvas.DrawFontText(c, s_left, sb2_y + 10, "Highlights", C.TEXT, "md")

	const gather_hph, best10_h, best10_ts, long_g, long_g_ts, long_o, long_o_ts =
		compute_highlights(samples, hour_earned, payload.HourDurations)

	const hl_rows = {
		{ Label = "Honey per hour of gathering", Val = `{format_num_lower(gather_hph)}/h`, Sub = nil },
		{
			Label = "Best 10 minutes",
			Val = format_num_lower(best10_h),
			Sub = if best10_ts then `at {format_hm(best10_ts)}` else nil,
		},
		{
			Label = "Longest gathering stretch",
			Val = format_dur_short(long_g),
			Sub = if long_g_ts then `at {format_hm(long_g_ts)}` else nil,
		},
		{
			Label = "Longest other activity",
			Val = format_dur_short(long_o),
			Sub = if long_o_ts then `at {format_hm(long_o_ts)}` else nil,
		},
	}
	for i, hr in hl_rows do
		const ry = sb2_y + 34 + (i - 1) * 19
		PngCanvas.DrawFontText(c, s_left, ry, hr.Label, C.MUTED, "xs")
		const v_str = if hr.Sub then `{hr.Val} ` else hr.Val
		if hr.Sub then
			const sub_w = PngCanvas.MeasureFontText(hr.Sub, "xs")
			PngCanvas.DrawFontTextRight(c, s_right, ry, hr.Sub, C.DIM, "xs")
			PngCanvas.DrawFontTextRight(c, s_right - sub_w - 4, ry, hr.Val, C.TEXT, "sb")
		else
			PngCanvas.DrawFontTextRight(c, s_right, ry, v_str, C.TEXT, "sb")
		end
	end

	-- -------------------------------------------------------------------------
	-- SIDEBAR 3: CONVERSIONS (y = 384..488, height = 104)
	-- -------------------------------------------------------------------------
	const sb3_y, sb3_h = 384, 104
	PngCanvas.DrawCard(c, sx, sb3_y, sw, sb3_h)
	PngCanvas.DrawFontText(c, s_left, sb3_y + 10, "Conversions", C.TEXT, "md")
	PngCanvas.DrawFontTextRight(c, s_right - 140, sb3_y + 12, "Gather", C.DIM, "xs")
	PngCanvas.DrawFontTextRight(c, s_right - 74, sb3_y + 12, "Convert", C.DIM, "xs")
	PngCanvas.DrawFontTextRight(c, s_right, sb3_y + 12, "Honey", C.DIM, "xs")

	const convs = payload.Conversions
	if not convs or #convs == 0 then
		PngCanvas.DrawFontText(c, s_left, sb3_y + 44, "No hive conversions this hour", C.DIM, "xs")
	else
		const start_idx = math.max(1, #convs - 3)
		local row_i = 0
		for i = start_idx, #convs do
			const cv = convs[i]
			const ry = sb3_y + 32 + row_i * 17
			PngCanvas.DrawFontText(c, s_left, ry, format_hm(cv.Time), C.MUTED, "xs")
			PngCanvas.DrawFontTextRight(c, s_right - 140, ry, format_dur_short(cv.GatherDur), C.TEXT_SOFT, "xs")
			PngCanvas.DrawFontTextRight(c, s_right - 74, ry, format_dur_short(cv.ConvertDur), C.CONVERT, "xs")
			PngCanvas.DrawFontTextRight(c, s_right, ry, format_num_lower(cv.Honey), C.KPI_GREEN, "sb")
			row_i += 1
		end
	end

	-- -------------------------------------------------------------------------
	-- SIDEBAR 4: BUFFS & NECTARS (y = 496..648, height = 152)
	-- -------------------------------------------------------------------------
	const sb4_y, sb4_h = 496, 152
	PngCanvas.DrawCard(c, sx, sb4_y, sw, sb4_h)
	PngCanvas.DrawFontText(c, s_left, sb4_y + 10, "Buffs", C.TEXT, "md")

	const bs = payload.BuffSummary
	const bloat_str = if bs.BubbleBloat > 0 then string.format("x%.1f", bs.BubbleBloat) else "x0"
	const tide_v = bs.TideBlessing or 0
	const tide_str = if tide_v > 0 then string.format("x%.2f", tide_v) else "x0"

	const top_badges = {
		{
			Buff = "Wealth Clock",
			Name = "Wealth Clock",
			Val = `x{bs.WealthClock}`,
			Col = C.YELLOW,
			Active = bs.WealthClock > 0,
		},
		{
			Buff = "Balloon Blessing",
			Name = "Balloon Blessing",
			Val = `x{bs.BalloonBlessing}`,
			Col = C.BLUE,
			Active = bs.BalloonBlessing > 0,
		},
		{ Buff = "Bubble Bloat", Name = "Bubble Bloat", Val = bloat_str, Col = C.CYAN, Active = bs.BubbleBloat > 0 },
		{ Buff = "Tide Blessing", Name = "Tide Blessing", Val = tide_str, Col = C.SESS_BLUE, Active = tide_v > 0 },
	}
	const bw4 = math.floor((sw - s_pad * 2 - 18) / 4)
	for i, b in top_badges do
		const bx = s_left + (i - 1) * (bw4 + 6)
		const by = sb4_y + 33
		PngCanvas.DrawRoundedRectAA(c, bx, by, bw4, 42, 5, C.CARD_DARK, if b.Active then b.Col else C.BORDER)
		BssIcons.DrawSpecIcon(c, BssIcons.GetBuffIcon(b.Buff), bx + 6, by + 7, 26, b.Col)
		PngCanvas.DrawFontTextRight(c, bx + bw4 - 6, by + 13, b.Val, if b.Active then C.TEXT else C.DIM, "sb")
		PngCanvas.DrawFontTextCenter(c, bx + bw4 * 0.5, by + 44, truncate_px(b.Name, bw4 + 8, "xs"), C.DIM, "xs")
	end

	-- Bottom row: 5 Nectars with colored bottom fill bars
	const n_meta = {
		{ Name = "Comforting", Col = 0x60A5FA },
		{ Name = "Motivating", Col = 0xC084FC },
		{ Name = "Satisfying", Col = 0xF472B6 },
		{ Name = "Refreshing", Col = 0x4ADE80 },
		{ Name = "Invigorating", Col = 0xFB7185 },
	}
	const nw5 = math.floor((sw - s_pad * 2 - 20) / 5)
	for i, nm in n_meta do
		const pct = math.clamp(payload.Nectars[i] or 0, 0, 100)
		const nx = s_left + (i - 1) * (nw5 + 5)
		const ny = sb4_y + 92
		const nh = 40
		PngCanvas.DrawRoundedRectAA(c, nx, ny, nw5, nh, 5, C.CARD_DARK, C.BORDER)
		if pct > 0 then
			const fh = math.max(3, math.floor((nh - 2) * (pct / 100)))
			PngCanvas.FillRectAlpha(c, nx + 1, ny + nh - 1 - fh, nw5 - 2, fh, nm.Col, 68)
		end
		BssIcons.DrawSpecIcon(c, BssIcons.GetNectarIcon(nm.Name), nx + 6, ny + 8, 22, nm.Col)
		PngCanvas.DrawFontTextRight(
			c,
			nx + nw5 - 5,
			ny + 13,
			`{math.floor(pct + 0.5)}%`,
			if pct > 0 then C.TEXT else C.DIM,
			"xs"
		)
		PngCanvas.DrawFontTextCenter(c, nx + nw5 * 0.5, ny + nh + 2, nm.Name, C.DIM, "xs")
	end

	-- -------------------------------------------------------------------------
	-- SIDEBAR 5: STATS (y = 656..822, height = 166)
	-- -------------------------------------------------------------------------
	const sb5_y, sb5_h = 656, 166
	PngCanvas.DrawCard(c, sx, sb5_y, sw, sb5_h)
	PngCanvas.DrawFontText(c, s_left, sb5_y + 10, "Stats", C.TEXT, "md")
	PngCanvas.DrawFontTextRight(c, s_right - 64, sb5_y + 12, "Session", C.DIM, "xs")
	PngCanvas.DrawFontTextRight(c, s_right, sb5_y + 12, "This hour", C.DIM, "xs")

	const st_s = payload.Stats
	const st_h = payload.HourStats
	const stat_rows = {
		{ Label = "Quests done", S = st_s.Quests, H = if st_h then st_h.Quests else 0 },
		{ Label = "Boss kills", S = st_s.Bosses, H = if st_h then st_h.Bosses else 0 },
		{ Label = "Bug kills", S = st_s.Bugs, H = if st_h then st_h.Bugs else 0 },
		{ Label = "Vicious Bee kills", S = st_s.Vicious, H = if st_h then st_h.Vicious else 0 },
		{ Label = "Windy Bee kills", S = st_s.Windy, H = if st_h then st_h.Windy else 0 },
		{ Label = "Planters", S = st_s.Planters, H = if st_h then st_h.Planters else 0 },
		{ Label = "Tickets", S = st_s.Tickets, H = if st_h then st_h.Tickets else 0 },
		{ Label = "Petals caught", S = st_s.Petals, H = if st_h then st_h.Petals else 0 },
	}
	for i, sr in stat_rows do
		const ry = sb5_y + 32 + (i - 1) * 16
		PngCanvas.DrawFontText(c, s_left, ry, sr.Label, C.MUTED, "xs")
		PngCanvas.DrawFontTextRight(c, s_right - 64, ry, tostring(sr.S), C.TEXT, "sb")
		if sr.H > 0 then
			PngCanvas.DrawFontTextRight(c, s_right, ry, `+{sr.H}`, C.KPI_GREEN, "xs")
		else
			PngCanvas.DrawFontTextRight(c, s_right, ry, "0", C.DIM, "xs")
		end
	end

	-- -------------------------------------------------------------------------
	-- SIDEBAR 6: PLANTERS (y = 830..944, height = 114)
	-- -------------------------------------------------------------------------
	const sb6_y, sb6_h = 830, 114
	PngCanvas.DrawCard(c, sx, sb6_y, sw, sb6_h)
	PngCanvas.DrawFontText(c, s_left, sb6_y + 10, "Planters", C.TEXT, "md")
	PngCanvas.DrawFontTextRight(c, s_right, sb6_y + 12, "Ready", C.DIM, "xs")

	if #payload.Planters == 0 then
		PngCanvas.DrawFontText(c, s_left, sb6_y + 46, "No active planters", C.DIM, "xs")
	else
		for i = 1, math.min(3, #payload.Planters) do
			const pl = payload.Planters[i]
			const py = sb6_y + 32 + (i - 1) * 26
			BssIcons.DrawSpecIcon(c, BssIcons.GetPlanterIcon(pl.RawType or pl.Name), s_left, py, 22, C.ORANGE)
			PngCanvas.DrawFontText(c, s_left + 28, py - 1, truncate_px(pl.Name, 190, "sb"), C.TEXT, "sb")
			const sub_f = if pl.Nectar then `{pl.Field}, {pl.Nectar}` else pl.Field
			PngCanvas.DrawFontText(c, s_left + 28, py + 12, truncate_px(sub_f, 200, "xs"), C.DIM, "xs")

			if pl.Pct >= 100 then
				PngCanvas.DrawFontTextRight(c, s_right, py + 4, "Ready", C.KPI_GREEN, "sb")
			elseif pl.RemainingSec and pl.RemainingSec > 0 then
				const ready_ts = t_end + pl.RemainingSec
				PngCanvas.DrawFontTextRight(c, s_right, py - 1, format_hm(ready_ts), C.TEXT, "sb")
				PngCanvas.DrawFontTextRight(c, s_right, py + 12, `in {format_dur_short(pl.RemainingSec)}`, C.DIM, "xs")
			else
				PngCanvas.DrawFontTextRight(c, s_right, py + 4, string.format("%.0f%%", pl.Pct), C.YELLOW, "sb")
			end
		end
	end

	-- -------------------------------------------------------------------------
	-- SIDEBAR 7: GATHERING BY FIELD (y = 952..1042, height = 90)
	-- -------------------------------------------------------------------------
	const sb7_y, sb7_h = 952, 90
	PngCanvas.DrawCard(c, sx, sb7_y, sw, sb7_h)
	PngCanvas.DrawFontText(c, s_left, sb7_y + 10, "Gathering by field", C.TEXT, "md")

	const fg = payload.FieldGather
	if not fg or #fg == 0 then
		PngCanvas.DrawFontText(c, s_left, sb7_y + 42, "No gathering recorded this hour", C.DIM, "xs")
	else
		const max_fd = math.max(1, fg[1].Duration)
		for i = 1, math.min(2, #fg) do
			const row = fg[i]
			const fy = sb7_y + 34 + (i - 1) * 26
			const fcol = FIELD_COLORS[row.Field] or C.GATHER
			BssIcons.DrawSpecIcon(c, BssIcons.GetFieldIcon(row.Field), s_left, fy, 16, fcol)
			PngCanvas.DrawFontText(c, s_left + 22, fy + 1, truncate_px(row.Field, 220, "sm"), C.TEXT_SOFT, "sm")
			PngCanvas.DrawFontTextRight(c, s_right, fy + 1, format_dur_short(row.Duration), C.TEXT, "sb")
			PngCanvas.DrawProgressBarAA(c, s_left, fy + 18, sw - s_pad * 2, 4, row.Duration / max_fd, fcol)
		end
	end

	-- -------------------------------------------------------------------------
	-- SIDEBAR 8: POLLEN BY SOURCE (y = 1050..1166, height = 116)
	-- -------------------------------------------------------------------------
	const sb8_y, sb8_h = 1050, 116
	PngCanvas.DrawCard(c, sx, sb8_y, sw, sb8_h)
	PngCanvas.DrawFontText(c, s_left, sb8_y + 10, "Pollen by source", C.TEXT, "md")

	const cats = payload.PollenCategories
	if not cats or #cats == 0 then
		PngCanvas.DrawFontText(c, s_left, sb8_y + 46, "Collecting pollen data...", C.DIM, "xs")
	else
		local total_p = 0
		for _, cat in cats do
			total_p += cat.Pollen
		end
		PngCanvas.DrawFontTextRight(c, s_right, sb8_y + 12, format_num_lower(total_p), C.MUTED, "xs")

		const max_cat = math.max(1, cats[1].Pollen)
		for i = 1, math.min(4, #cats) do
			const cat = cats[i]
			const ry = sb8_y + 31 + (i - 1) * 21
			const col = SOURCE_COLORS[cat.Name] or C.BLUE
			PngCanvas.DrawCircleAA(c, s_left + 4, ry + 6, 3.2, col)
			PngCanvas.DrawFontText(c, s_left + 13, ry, cat.Name, C.TEXT_SOFT, "xs")
			const pct_s = `{math.floor(cat.SharePct + 0.5)}%`
			PngCanvas.DrawFontTextRight(c, s_right, ry, pct_s, C.MUTED, "xs")
			PngCanvas.DrawFontTextRight(c, s_right - 36, ry, format_num_lower(cat.Pollen), C.TEXT, "sb")
			PngCanvas.DrawProgressBarAA(c, s_left, ry + 15, sw - s_pad * 2, 3, cat.Pollen / max_cat, col)
		end
	end

	-- -------------------------------------------------------------------------
	-- SIDEBAR 9: TOP ABILITIES (y = 1174..1292, height = 118)
	-- -------------------------------------------------------------------------
	const sb9_y, sb9_h = 1174, 118
	PngCanvas.DrawCard(c, sx, sb9_y, sw, sb9_h)
	PngCanvas.DrawFontText(c, s_left, sb9_y + 10, "Top abilities", C.TEXT, "md")

	const abils = payload.TopAbilities
	if not abils or #abils == 0 then
		PngCanvas.DrawFontText(c, s_left, sb9_y + 46, "Collecting ability data...", C.DIM, "xs")
	else
		const max_ab = math.max(1, abils[1].Pollen)
		for i = 1, math.min(4, #abils) do
			const ab = abils[i]
			const ry = sb9_y + 31 + (i - 1) * 21
			const col = ABILITY_COLORS[i] or C.ORANGE
			PngCanvas.DrawFontText(c, s_left, ry, truncate_px(ab.Name, 240, "xs"), C.TEXT_SOFT, "xs")
			PngCanvas.DrawFontTextRight(c, s_right, ry, format_num_lower(ab.Pollen), C.TEXT, "sb")
			PngCanvas.DrawProgressBarAA(c, s_left, ry + 15, sw - s_pad * 2, 3.5, ab.Pollen / max_ab, col)
		end
	end

	-- -------------------------------------------------------------------------
	-- SIDEBAR 10: TOP BEES (y = 1300..1424, height = 124)
	-- -------------------------------------------------------------------------
	const sb10_y, sb10_h = 1300, 124
	PngCanvas.DrawCard(c, sx, sb10_y, sw, sb10_h)
	PngCanvas.DrawFontText(c, s_left, sb10_y + 10, "Top bees", C.TEXT, "md")

	const bees = payload.TopBees
	if not bees or #bees == 0 then
		PngCanvas.DrawFontText(c, s_left, sb10_y + 48, "Collecting bee honey data...", C.DIM, "xs")
	else
		const max_bee = math.max(1, bees[1].EstimatedHoney)
		for i = 1, math.min(4, #bees) do
			const b = bees[i]
			const ry = sb10_y + 32 + (i - 1) * 22
			const col = BEE_COLORS[b.Key] or C.KPI_AMBER
			if b.Kind == "Bee" then
				BssIcons.DrawBeeIcon(c, b.Key, s_left, ry, 14, b.GiftedCount > 0)
			else
				BssIcons.DrawSpecIcon(c, BssIcons.GetSourceIcon(b.Key), s_left, ry, 14, col)
			end
			PngCanvas.DrawFontText(c, s_left + 20, ry + 1, truncate_px(b.Label, 210, "xs"), C.TEXT_SOFT, "xs")
			PngCanvas.DrawFontTextRight(c, s_right, ry + 1, format_num_lower(b.EstimatedHoney), C.TEXT, "sb")
			PngCanvas.DrawProgressBarAA(c, s_left, ry + 16, sw - s_pad * 2, 3.5, b.EstimatedHoney / max_bee, col)
		end
	end

	return PngCanvas.EncodePng(c)
end

return {
	CollectNeededAssetIds = CollectNeededAssetIds,
	Render = Render,
}
