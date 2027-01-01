-- Pure-Luau StatMonitor-style Hourly Graph PNG Renderer
-- Uses shared PngCanvas + BssIcons to render REAL original BSS game icons
-- on Buff Uptime rows, Buff Summary badges, Nectar rings, Planters, and Top Bees / Combos!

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
	RedBoost: number,
	BlueBoost: number,
	Precision: number,
	Haste: number,
	Focus: number,
	FlameOrBloat: number,
	Melody: boolean,
	BabyLove: boolean,
	BearMorph: boolean,
	Passive: boolean,
}

export type SessionPoint = {
	Time: number,
	Honey: number,
}

export type PlanterSummary = {
	Name: string,
	RawType: string?,
	Field: string,
	Pct: number,
}

export type GraphPayload = {
	PlayerName: string,
	WindowStart: number,
	WindowEnd: number,
	HourEarned: number,
	HourAvg: number,
	HourDurations: { number },
	CurrentHoney: number,
	SessionHoney: number,
	SessionTime: number,
	SessionDurations: { number },
	Samples: { GraphSample },
	SessionCurve: { SessionPoint },
	Nectars: { number }, -- 5 pcts: COM, MOT, SAT, REF, INV
	BuffSummary: {
		WealthClock: number,
		BalloonBlessing: number,
		BubbleBloat: number,
		Precision: number,
		PuffBlessing: number,
	},
	Planters: { PlanterSummary },
	Stats: {
		Bosses: number,
		Vicious: number,
		Bugs: number,
		Planters: number,
		Windy: number,
	},
	TopBees: { Types.HoneyRow }?,
	HiveCombos: { Types.HiveComboRow }?,
	Passives: { Types.PassiveComboRow }?,
	TotalPetalsCaught: number?,
	PetalsPerHour: number?,
}

const W = 1080
const H = 876

const function format_short(n: number): string
	const abs_n = math.abs(n)
	const sign = if n < 0 then "-" else ""
	if abs_n >= 1e15 then
		return string.format("%s%.1fQ", sign, abs_n / 1e15)
	elseif abs_n >= 1e12 then
		return string.format("%s%.1fT", sign, abs_n / 1e12)
	elseif abs_n >= 1e9 then
		return string.format("%s%.1fB", sign, abs_n / 1e9)
	elseif abs_n >= 1e6 then
		return string.format("%s%.1fM", sign, abs_n / 1e6)
	elseif abs_n >= 1e3 then
		return string.format("%s%.1fK", sign, abs_n / 1e3)
	end
	return string.format("%s%d", sign, math.floor(abs_n + 0.5))
end

const function format_hms(secs: number): string
	const s = math.max(0, math.floor(secs))
	const h = math.floor(s / 3600)
	const m = math.floor((s % 3600) / 60)
	const r = s % 60
	return string.format("%02d:%02d:%02d", h, m, r)
end

const function format_hm(unix_ts: number): string
	const t = os.date("*t", math.floor(unix_ts))
	return string.format("%02d:%02d", t.hour, t.min)
end

const function state_colors(st: number): (number, number)
	if st == 1 then
		return C.GATHER, C.GATHER_FILL
	elseif st == 2 then
		return C.CONVERT, C.CONVERT_FILL
	end
	return C.OTHER, C.OTHER_FILL
end

const function draw_time_axis(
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
		const x = px + math.floor(frac * pw)
		PngCanvas.FillRect(c, x, py, 1, 4, C.GRID_BOLD)
		const label = format_hm(t_start + frac * span)
		const lx = if i == 0
			then x
			elseif i == ticks then x - PngCanvas.TextWidth(label, 1)
			else x - math.floor(PngCanvas.TextWidth(label, 1) / 2)
		PngCanvas.DrawText(c, lx, py + 7, label, C.DIM, 1)
	end
end

const function CollectNeededAssetIds(payload: GraphPayload): { string }
	const ids: { string } = {}
	const function add_id(id: string?)
		if id and id ~= "" then
			table.insert(ids, id)
		end
	end

	-- Buff uptime & summary icons
	for _, bname in
		{
			"Red Boost",
			"Blue Boost",
			"Precision",
			"Haste",
			"Focus",
			"Flame Heat",
			"Melody",
			"Baby Love",
			"Brown Bear Morph",
			"Wealth Clock",
			"Balloon Blessing",
			"Bubble Bloat",
			"Puffshroom Blessing",
		}
	do
		add_id(BssIcons.GetBuffIcon(bname).AssetId)
	end
	add_id(BssIcons.GetPassiveIcon("Scorching Star").AssetId)

	-- Nectars
	for _, n in { "Comforting", "Motivating", "Satisfying", "Refreshing", "Invigorating" } do
		add_id(BssIcons.GetNectarIcon(n).AssetId)
	end

	-- Planters & fields
	for _, pl in payload.Planters do
		add_id(BssIcons.GetPlanterIcon(pl.RawType or pl.Name).AssetId)
		add_id(BssIcons.GetFieldIcon(pl.Field).AssetId)
	end

	-- Top Bees & Passives
	if payload.TopBees then
		for i = 1, math.min(5, #payload.TopBees) do
			const b = payload.TopBees[i]
			if b.Kind == "Bee" then
				const vis = BssIcons.GetBeeVisual(b.Key, b.GiftedCount > 0)
				add_id(vis.ThumbId or vis.FaceId)
			else
				add_id(BssIcons.GetSourceIcon(b.Key).AssetId)
			end
		end
	end
	if payload.Passives then
		for i = 1, math.min(5, #payload.Passives) do
			add_id(BssIcons.GetPassiveIcon(payload.Passives[i].Name).AssetId)
		end
	end

	return ids
end

const function Render(payload: GraphPayload): string
	const c = PngCanvas.Create(W, H)
	const samples = payload.Samples
	const n = #samples
	const t_start = payload.WindowStart
	const t_end = math.max(t_start + 60, payload.WindowEnd)
	const t_span = t_end - t_start

	-- =========================================================================
	-- CARD 1: HONEY/SEC (Top Left)
	-- =========================================================================
	PngCanvas.DrawCard(c, 12, 12, 746, 200)
	PngCanvas.DrawTextCenter(c, 385, 22, "HONEY/SEC", C.TEXT, 1)

	const h_x, h_y, h_w, h_h = 74, 38, 668, 148
	PngCanvas.FillRect(c, h_x, h_y, h_w, h_h, C.CARD_DARK)
	PngCanvas.StrokeRect(c, h_x, h_y, h_w, h_h, C.BORDER)

	local max_hps = 0
	for _, s in samples do
		if s.HoneyPerSec > max_hps then
			max_hps = s.HoneyPerSec
		end
	end
	const hps_top = if max_hps > 0 then max_hps * 1.1 else 100

	for i = 0, 4 do
		const gy = h_y + math.floor(i * h_h / 4)
		PngCanvas.FillRect(c, h_x + 1, gy, h_w - 2, 1, C.GRID)
		const val = hps_top * (1 - i / 4)
		PngCanvas.DrawTextRight(c, h_x - 6, gy - 3, format_short(val), C.MUTED, 1)
	end
	for i = 1, 5 do
		const gx = h_x + math.floor(i * h_w / 6)
		PngCanvas.FillRect(c, gx, h_y + 1, 1, h_h - 2, C.GRID)
	end

	if n >= 1 then
		local prev_x: number? = nil
		local prev_y: number? = nil
		for _, s in samples do
			const frac = if n == 1 then 1 else math.clamp((s.Time - t_start) / t_span, 0, 1)
			const px = h_x + 1 + math.floor(frac * (h_w - 3))
			const py = h_y + h_h - 2 - math.floor(math.clamp(s.HoneyPerSec / hps_top, 0, 1) * (h_h - 4))
			const line_col, fill_col = state_colors(s.State)

			if prev_x and prev_y then
				const x0, y0 = prev_x, prev_y
				const span_x = math.max(1, px - x0)
				for cx = x0, px do
					const u = (cx - x0) / span_x
					const cy = math.floor(y0 + (py - y0) * u + 0.5)
					const bottom = h_y + h_h - 2
					if bottom > cy then
						PngCanvas.FillRect(c, cx, cy, 1, bottom - cy, fill_col)
					end
				end
				PngCanvas.DrawLine(c, x0, y0, px, py, line_col, 2)
			else
				PngCanvas.FillRect(c, px, py, 2, math.max(1, h_y + h_h - 2 - py), fill_col)
				PngCanvas.FillRect(c, px, py, 2, 2, line_col)
			end
			prev_x, prev_y = px, py
		end
	end
	draw_time_axis(c, h_x, h_y + h_h, h_w, t_start, t_end, 6)

	-- =========================================================================
	-- CARD 2: BACKPACK (Middle Left)
	-- =========================================================================
	PngCanvas.DrawCard(c, 12, 222, 746, 122)
	PngCanvas.DrawTextCenter(c, 385, 232, "BACKPACK", C.TEXT, 1)

	const b_x, b_y, b_w, b_h = 74, 246, 668, 74
	PngCanvas.FillRect(c, b_x, b_y, b_w, b_h, C.CARD_DARK)
	PngCanvas.StrokeRect(c, b_x, b_y, b_w, b_h, C.BORDER)

	for i = 0, 2 do
		const gy = b_y + math.floor(i * b_h / 2)
		PngCanvas.FillRect(c, b_x + 1, gy, b_w - 2, 1, C.GRID)
		const pct = 100 - i * 50
		PngCanvas.DrawTextRight(c, b_x - 6, gy - 3, `{pct}%`, C.MUTED, 1)
	end
	for i = 1, 5 do
		const gx = b_x + math.floor(i * b_w / 6)
		PngCanvas.FillRect(c, gx, b_y + 1, 1, b_h - 2, C.GRID)
	end

	const ramp = PngCanvas.BAG_RAMP
	if n >= 1 then
		local prev_x: number? = nil
		local prev_y: number? = nil
		for _, s in samples do
			const frac = if n == 1 then 1 else math.clamp((s.Time - t_start) / t_span, 0, 1)
			const px = b_x + 1 + math.floor(frac * (b_w - 3))
			const pct = math.clamp(s.BagPct, 0, 100)
			const py = b_y + b_h - 2 - math.floor(pct / 100 * (b_h - 4))
			const ramp_idx = math.clamp(math.floor(pct / 100 * (#ramp - 1) + 1.5), 1, #ramp)
			const top_col = ramp[ramp_idx]

			if prev_x and prev_y then
				const x0, y0 = prev_x, prev_y
				const span_x = math.max(1, px - x0)
				const bottom = b_y + b_h - 2
				for cx = x0, px do
					const u = (cx - x0) / span_x
					const cy = math.floor(y0 + (py - y0) * u + 0.5)
					for fy = cy, bottom - 1 do
						const rel = 1 - (fy - b_y) / math.max(1, b_h - 2)
						const ci = math.clamp(math.floor(rel * (#ramp - 1) + 1.5), 1, #ramp)
						PngCanvas.SetPx(c, cx, fy, ramp[ci])
					end
				end
				PngCanvas.DrawLine(c, x0, y0, px, py, top_col, 1)
			else
				PngCanvas.FillRect(c, px, py, 2, math.max(1, b_y + b_h - 2 - py), top_col)
			end
			prev_x, prev_y = px, py
		end
	end
	draw_time_axis(c, b_x, b_y + b_h, b_w, t_start, t_end, 6)

	-- =========================================================================
	-- CARD 3: BUFF UPTIME (Bottom Left — with REAL BSS Buff Icons!)
	-- =========================================================================
	PngCanvas.DrawCard(c, 12, 354, 746, 394)
	PngCanvas.DrawTextCenter(c, 385, 364, "BUFF UPTIME", C.TEXT, 1)

	const u_x, u_w = 74, 668
	const track_y0 = 380

	type WaveTrack = {
		IconBuff: string,
		Label: string,
		MaxVal: number,
		Color: number,
		Fill: number,
		Color2: number?,
		Getter: (GraphSample) -> number,
		Getter2: ((GraphSample) -> number)?,
	}

	const wave_tracks: { WaveTrack } = {
		{
			IconBuff = "Red Boost",
			Label = "BOOST",
			MaxVal = 10,
			Color = C.RED,
			Fill = C.RED_FILL,
			Color2 = C.BLUE,
			Getter = function(s)
				return s.RedBoost
			end,
			Getter2 = function(s)
				return s.BlueBoost
			end,
		},
		{
			IconBuff = "Precision",
			Label = "PREC",
			MaxVal = 10,
			Color = C.RED,
			Fill = C.RED_FILL,
			Getter = function(s)
				return s.Precision
			end,
		},
		{
			IconBuff = "Haste",
			Label = "HASTE",
			MaxVal = 10,
			Color = C.WHITE,
			Fill = C.WHITE_FILL,
			Getter = function(s)
				return s.Haste
			end,
		},
		{
			IconBuff = "Focus",
			Label = "FOCUS",
			MaxVal = 10,
			Color = C.GREEN,
			Fill = C.GREEN_FILL,
			Getter = function(s)
				return s.Focus
			end,
		},
		{
			IconBuff = "Flame Heat",
			Label = "HEAT",
			MaxVal = 100,
			Color = C.ORANGE,
			Fill = C.ORANGE_FILL,
			Getter = function(s)
				return s.FlameOrBloat
			end,
		},
	}

	const wave_h = 46
	const wave_gap = 6
	local cur_y = track_y0

	for _, tr in wave_tracks do
		PngCanvas.FillRect(c, u_x, cur_y, u_w, wave_h, C.CARD_DARK)
		PngCanvas.StrokeRect(c, u_x, cur_y, u_w, wave_h, C.BORDER)
		for g = 1, 5 do
			PngCanvas.FillRect(c, u_x + math.floor(g * u_w / 6), cur_y + 1, 1, wave_h - 2, C.GRID)
		end

		local sum1, sum2 = 0, 0
		for _, s in samples do
			sum1 += tr.Getter(s)
			if tr.Getter2 then
				sum2 += tr.Getter2(s)
			end
		end
		const avg1 = if n > 0 then sum1 / n else 0
		const avg2 = if n > 0 and tr.Getter2 then sum2 / n else 0

		-- Real BSS Buff Icon + Avg readout on left
		const drew = BssIcons.DrawSpecIcon(c, BssIcons.GetBuffIcon(tr.IconBuff), 24, cur_y + 4, 22, tr.Color)
		if not drew then
			PngCanvas.DrawText(c, 24, cur_y + 6, tr.Label, tr.Color, 1)
		end
		const avg_str = if tr.MaxVal == 100
			then string.format("%d%%", math.floor(avg1 + 0.5))
			else string.format("X%.1f", avg1)
		PngCanvas.DrawText(c, 22, cur_y + 29, avg_str, C.TEXT, 1)
		if tr.Getter2 and tr.Color2 then
			PngCanvas.DrawText(c, 48, cur_y + 10, string.format("%.1f", avg2), tr.Color2, 1)
		else
			PngCanvas.DrawText(c, 22, cur_y + 38, `0-{tr.MaxVal}`, C.DIM, 1)
		end

		if n >= 1 then
			local px0: number? = nil
			local py0: number? = nil
			for _, s in samples do
				const frac = if n == 1 then 1 else math.clamp((s.Time - t_start) / t_span, 0, 1)
				const px = u_x + 1 + math.floor(frac * (u_w - 3))
				const val = math.clamp(tr.Getter(s) / tr.MaxVal, 0, 1)
				const py = cur_y + wave_h - 2 - math.floor(val * (wave_h - 5))

				if px0 and py0 then
					const span_x = math.max(1, px - px0)
					const bot = cur_y + wave_h - 2
					for cx = px0, px do
						const cy = math.floor(py0 + (py - py0) * ((cx - px0) / span_x) + 0.5)
						if bot > cy then
							PngCanvas.FillRect(c, cx, cy, 1, bot - cy, tr.Fill)
						end
					end
					PngCanvas.DrawLine(c, px0, py0, px, py, tr.Color, 1)
				end
				px0, py0 = px, py
			end

			if tr.Getter2 and tr.Color2 then
				local bx0: number? = nil
				local by0: number? = nil
				for _, s in samples do
					const frac = if n == 1 then 1 else math.clamp((s.Time - t_start) / t_span, 0, 1)
					const px = u_x + 1 + math.floor(frac * (u_w - 3))
					const val = math.clamp(tr.Getter2(s) / tr.MaxVal, 0, 1)
					const py = cur_y + wave_h - 2 - math.floor(val * (wave_h - 5))

					if bx0 and by0 then
						PngCanvas.DrawLine(c, bx0, by0, px, py, tr.Color2, 1)
					end
					bx0, by0 = px, py
				end
			end
		end

		cur_y += wave_h + wave_gap
	end

	-- 4 binary buff bar rows with REAL BSS icons
	type BarTrack = {
		Spec: BssIcons.IconSpec,
		Label: string,
		Color: number,
		Getter: (GraphSample) -> boolean,
	}

	const bar_tracks: { BarTrack } = {
		{
			Spec = BssIcons.GetBuffIcon("Melody"),
			Label = "MELODY",
			Color = C.SILVER,
			Getter = function(s)
				return s.Melody
			end,
		},
		{
			Spec = BssIcons.GetBuffIcon("Baby Love"),
			Label = "BABY",
			Color = C.PINK,
			Getter = function(s)
				return s.BabyLove
			end,
		},
		{
			Spec = BssIcons.GetBuffIcon("Brown Bear Morph"),
			Label = "BEAR",
			Color = C.BROWN,
			Getter = function(s)
				return s.BearMorph
			end,
		},
		{
			Spec = BssIcons.GetPassiveIcon("Scorching Star"),
			Label = "SSA",
			Color = C.YELLOW,
			Getter = function(s)
				return s.Passive
			end,
		},
	}

	const bar_h = 16
	const bar_gap = 4
	for _, bt in bar_tracks do
		PngCanvas.FillRect(c, u_x, cur_y, u_w, bar_h, C.CARD_DARK)
		PngCanvas.StrokeRect(c, u_x, cur_y, u_w, bar_h, C.BORDER)
		BssIcons.DrawSpecIcon(c, bt.Spec, 20, cur_y, 16, bt.Color)
		PngCanvas.DrawText(c, 39, cur_y + 4, bt.Label, bt.Color, 1)

		if n >= 1 then
			for i, s in samples do
				if bt.Getter(s) then
					const frac0 = if n == 1 then 0 else math.clamp((s.Time - t_start) / t_span, 0, 1)
					const next_t = if i < n then samples[i + 1].Time else math.min(t_end, s.Time + 15)
					const frac1 = math.clamp((next_t - t_start) / t_span, frac0, 1)
					const x0 = u_x + 1 + math.floor(frac0 * (u_w - 3))
					const x1 = math.max(x0 + 2, u_x + 1 + math.floor(frac1 * (u_w - 3)))
					PngCanvas.FillRect(c, x0, cur_y + 2, x1 - x0, bar_h - 4, bt.Color)
				end
			end
		end

		cur_y += bar_h + bar_gap
	end
	draw_time_axis(c, u_x, cur_y - bar_gap + 1, u_w, t_start, t_end, 6)

	-- =========================================================================
	-- RIGHT SIDEBAR (x = 768..1068, width = 300)
	-- =========================================================================
	const sx = 768
	const sw = 300

	-- CARD 4: LAST HOUR (y = 12..240)
	PngCanvas.DrawCard(c, sx, 12, sw, 228)
	PngCanvas.DrawTextCenter(c, sx + 150, 22, "LAST HOUR", C.TEXT, 1)

	PngCanvas.DrawText(c, sx + 16, 38, "HONEY EARNED", C.MUTED, 1)
	PngCanvas.DrawTextRight(c, sx + sw - 16, 38, format_short(payload.HourEarned), C.TEXT, 1)

	PngCanvas.DrawText(c, sx + 16, 52, "HOURLY AVG", C.MUTED, 1)
	PngCanvas.DrawTextRight(c, sx + sw - 16, 52, format_short(payload.HourAvg), C.GATHER, 1)

	PngCanvas.DrawPie(c, sx + 56, 102, 32, payload.HourDurations)

	const hd1 = payload.HourDurations[1] or 0
	const hd2 = payload.HourDurations[2] or 0
	const hd3 = payload.HourDurations[3] or 0
	const hdt = math.max(1, hd1 + hd2 + hd3)

	const h_leg = {
		{ Label = "GATHER", Dur = hd1, Pct = math.floor(hd1 / hdt * 100 + 0.5), Col = C.GATHER },
		{ Label = "CONVERT", Dur = hd2, Pct = math.floor(hd2 / hdt * 100 + 0.5), Col = C.CONVERT },
		{ Label = "OTHER", Dur = hd3, Pct = math.floor(hd3 / hdt * 100 + 0.5), Col = C.OTHER },
	}
	for i, row in h_leg do
		const ry = 78 + (i - 1) * 16
		PngCanvas.FillRect(c, sx + 102, ry, 7, 7, row.Col)
		PngCanvas.DrawText(c, sx + 113, ry, row.Label, C.MUTED, 1)
		PngCanvas.DrawText(c, sx + 165, ry, format_hms(row.Dur), C.TEXT, 1)
		PngCanvas.DrawTextRight(c, sx + sw - 14, ry, `{row.Pct}%`, C.MUTED, 1)
	end

	const mh_x, mh_y, mh_w, mh_h = sx + 52, 146, sw - 64, 68
	PngCanvas.FillRect(c, mh_x, mh_y, mh_w, mh_h, C.CARD_DARK)
	PngCanvas.StrokeRect(c, mh_x, mh_y, mh_w, mh_h, C.BORDER)

	local max_cum = math.max(1, payload.HourEarned)
	for _, s in samples do
		if s.CumHoney > max_cum then
			max_cum = s.CumHoney
		end
	end
	for i = 0, 2 do
		const gy = mh_y + math.floor(i * mh_h / 2)
		PngCanvas.FillRect(c, mh_x + 1, gy, mh_w - 2, 1, C.GRID)
		PngCanvas.DrawTextRight(c, mh_x - 4, gy - 3, format_short(max_cum * (1 - i / 2)), C.DIM, 1)
	end
	if n >= 1 then
		local px0: number? = nil
		local py0: number? = nil
		for _, s in samples do
			const frac = if n == 1 then 1 else math.clamp((s.Time - t_start) / t_span, 0, 1)
			const px = mh_x + 1 + math.floor(frac * (mh_w - 3))
			const py = mh_y + mh_h - 2 - math.floor(math.clamp(s.CumHoney / max_cum, 0, 1) * (mh_h - 4))
			const lc, fc = state_colors(s.State)
			if px0 and py0 then
				const span_x = math.max(1, px - px0)
				const bot = mh_y + mh_h - 2
				for cx = px0, px do
					const cy = math.floor(py0 + (py - py0) * ((cx - px0) / span_x) + 0.5)
					if bot > cy then
						PngCanvas.FillRect(c, cx, cy, 1, bot - cy, fc)
					end
				end
				PngCanvas.DrawLine(c, px0, py0, px, py, lc, 1)
			end
			px0, py0 = px, py
		end
	end
	draw_time_axis(c, mh_x, mh_y + mh_h, mh_w, t_start, t_end, 2)

	-- CARD 5: SESSION (y = 250..466)
	PngCanvas.DrawCard(c, sx, 250, sw, 216)
	PngCanvas.DrawTextCenter(c, sx + 150, 260, "SESSION", C.TEXT, 1)

	PngCanvas.DrawText(c, sx + 16, 275, "CURRENT HONEY", C.MUTED, 1)
	PngCanvas.DrawTextRight(c, sx + sw - 16, 275, format_short(payload.CurrentHoney), C.TEXT, 1)

	PngCanvas.DrawText(c, sx + 16, 288, "SESSION HONEY", C.MUTED, 1)
	PngCanvas.DrawTextRight(c, sx + sw - 16, 288, format_short(payload.SessionHoney), C.SESS_BLUE, 1)

	PngCanvas.DrawText(c, sx + 16, 301, "SESSION TIME", C.MUTED, 1)
	PngCanvas.DrawTextRight(c, sx + sw - 16, 301, format_hms(payload.SessionTime), C.TEXT, 1)

	PngCanvas.DrawPie(c, sx + 56, 344, 28, payload.SessionDurations)

	const sd1 = payload.SessionDurations[1] or 0
	const sd2 = payload.SessionDurations[2] or 0
	const sd3 = payload.SessionDurations[3] or 0
	const sdt = math.max(1, sd1 + sd2 + sd3)

	const s_leg = {
		{ Label = "GATHER", Dur = sd1, Pct = math.floor(sd1 / sdt * 100 + 0.5), Col = C.GATHER },
		{ Label = "CONVERT", Dur = sd2, Pct = math.floor(sd2 / sdt * 100 + 0.5), Col = C.CONVERT },
		{ Label = "OTHER", Dur = sd3, Pct = math.floor(sd3 / sdt * 100 + 0.5), Col = C.OTHER },
	}
	for i, row in s_leg do
		const ry = 322 + (i - 1) * 15
		PngCanvas.FillRect(c, sx + 102, ry, 7, 7, row.Col)
		PngCanvas.DrawText(c, sx + 113, ry, row.Label, C.MUTED, 1)
		PngCanvas.DrawText(c, sx + 165, ry, format_hms(row.Dur), C.TEXT, 1)
		PngCanvas.DrawTextRight(c, sx + sw - 14, ry, `{row.Pct}%`, C.MUTED, 1)
	end

	const ms_x, ms_y, ms_w, ms_h = sx + 52, 382, sw - 64, 62
	PngCanvas.FillRect(c, ms_x, ms_y, ms_w, ms_h, C.CARD_DARK)
	PngCanvas.StrokeRect(c, ms_x, ms_y, ms_w, ms_h, C.BORDER)

	const scurve = payload.SessionCurve
	const sn = #scurve
	local max_sess = math.max(1, payload.SessionHoney)
	for _, pt in scurve do
		if pt.Honey > max_sess then
			max_sess = pt.Honey
		end
	end
	for i = 0, 2 do
		const gy = ms_y + math.floor(i * ms_h / 2)
		PngCanvas.FillRect(c, ms_x + 1, gy, ms_w - 2, 1, C.GRID)
		PngCanvas.DrawTextRight(c, ms_x - 4, gy - 3, format_short(max_sess * (1 - i / 2)), C.DIM, 1)
	end
	if sn >= 1 then
		const st0 = scurve[1].Time
		const st_span = math.max(1, scurve[sn].Time - st0)
		local px0: number? = nil
		local py0: number? = nil
		for _, pt in scurve do
			const frac = if sn == 1 then 1 else math.clamp((pt.Time - st0) / st_span, 0, 1)
			const px = ms_x + 1 + math.floor(frac * (ms_w - 3))
			const py = ms_y + ms_h - 2 - math.floor(math.clamp(pt.Honey / max_sess, 0, 1) * (ms_h - 4))
			if px0 and py0 then
				const span_x = math.max(1, px - px0)
				const bot = ms_y + ms_h - 2
				for cx = px0, px do
					const cy = math.floor(py0 + (py - py0) * ((cx - px0) / span_x) + 0.5)
					if bot > cy then
						PngCanvas.FillRect(c, cx, cy, 1, bot - cy, C.SESS_FILL)
					end
				end
				PngCanvas.DrawLine(c, px0, py0, px, py, C.SESS_BLUE, 1)
			end
			px0, py0 = px, py
		end
		draw_time_axis(c, ms_x, ms_y + ms_h, ms_w, scurve[1].Time, math.max(scurve[1].Time + 60, scurve[sn].Time), 2)
	end

	-- CARD 6: BUFFS & NECTARS (y = 476..600) — WITH REAL BSS ICONS!
	PngCanvas.DrawCard(c, sx, 476, sw, 124)
	PngCanvas.DrawTextCenter(c, sx + 150, 484, "BUFFS & NECTARS", C.TEXT, 1)

	const bs = payload.BuffSummary
	const badges = {
		{ Buff = "Wealth Clock", Label = "WC", Val = `X{bs.WealthClock}`, Col = C.YELLOW },
		{ Buff = "Balloon Blessing", Label = "BL", Val = `X{bs.BalloonBlessing}`, Col = C.BLUE },
		{ Buff = "Bubble Bloat", Label = "BLT", Val = string.format("X%.1f", bs.BubbleBloat), Col = C.CYAN },
		{ Buff = "Precision", Label = "PRC", Val = `X{bs.Precision}`, Col = C.RED },
		{ Buff = "Puffshroom Blessing", Label = "PUF", Val = `X{bs.PuffBlessing}`, Col = C.ORANGE },
	}
	for i, b in badges do
		const bx = sx + 10 + (i - 1) * 57
		PngCanvas.FillRect(c, bx, 496, 52, 34, C.CARD_DARK)
		PngCanvas.StrokeRect(c, bx, 496, 52, 34, C.BORDER)
		const drew = BssIcons.DrawSpecIcon(c, BssIcons.GetBuffIcon(b.Buff), bx + 16, 499, 19, b.Col)
		if not drew then
			PngCanvas.DrawTextCenter(c, bx + 26, 504, b.Label, b.Col, 1)
		end
		PngCanvas.DrawTextCenter(c, bx + 26, 520, b.Val, C.TEXT, 1)
	end

	const n_meta = {
		{ Name = "Comforting", Tag = "COM", Col = C.BLUE },
		{ Name = "Motivating", Tag = "MOT", Col = C.PURPLE },
		{ Name = "Satisfying", Tag = "SAT", Col = C.PINK },
		{ Name = "Refreshing", Tag = "REF", Col = C.GREEN },
		{ Name = "Invigorating", Tag = "INV", Col = C.RED },
	}
	for i, nm in n_meta do
		const pct = math.clamp(payload.Nectars[i] or 0, 0, 100)
		const rcx = sx + 34 + (i - 1) * 58
		const rcy = 560
		PngCanvas.DrawRing(c, rcx, rcy, 20, 14, pct, nm.Col)
		const drew_n = BssIcons.DrawSpecIcon(c, BssIcons.GetNectarIcon(nm.Name), rcx - 8, rcy - 8, 16, nm.Col)
		if not drew_n then
			PngCanvas.DrawTextCenter(c, rcx, rcy - 3, `{math.floor(pct + 0.5)}%`, C.TEXT, 1)
		end
		PngCanvas.DrawTextCenter(c, rcx, rcy + 23, `{nm.Tag} {math.floor(pct + 0.5)}%`, nm.Col, 1)
	end

	-- CARD 7: PLANTERS (y = 610..676) — WITH REAL BSS PLANTER & FIELD ICONS!
	PngCanvas.DrawCard(c, sx, 610, sw, 66)
	PngCanvas.DrawTextCenter(c, sx + 150, 618, "PLANTERS", C.TEXT, 1)

	if #payload.Planters == 0 then
		PngCanvas.DrawTextCenter(c, sx + 150, 642, "NO ACTIVE PLANTERS", C.DIM, 1)
	else
		const count_p = math.min(3, #payload.Planters)
		const col_w = math.floor((sw - 20) / count_p)
		for i = 1, count_p do
			const pl = payload.Planters[i]
			const px = sx + 10 + (i - 1) * col_w
			const center = px + math.floor(col_w / 2)
			BssIcons.DrawSpecIcon(c, BssIcons.GetPlanterIcon(pl.RawType or pl.Name), center - 20, 629, 18, C.ORANGE)
			BssIcons.DrawSpecIcon(c, BssIcons.GetFieldIcon(pl.Field), center + 2, 629, 18, C.GATHER)
			const f_short = string.sub(string.gsub(string.gsub(pl.Field, " Field$", ""), " Patch$", ""), 1, 11)
			const pct_str = if pl.Pct >= 100 then "READY" else string.format("%.0f%%", pl.Pct)
			const pct_col = if pl.Pct >= 100 then C.GATHER else C.TEXT
			PngCanvas.DrawTextCenter(c, center, 650, f_short, C.MUTED, 1)
			PngCanvas.DrawTextCenter(c, center, 661, pct_str, pct_col, 1)
		end
	end

	-- CARD 8: STATS & FOOTER (y = 686..748)
	PngCanvas.DrawCard(c, sx, 686, sw, 62)
	PngCanvas.DrawTextCenter(c, sx + 150, 694, "STATS", C.TEXT, 1)

	const st = payload.Stats
	PngCanvas.DrawText(c, sx + 16, 707, "BOSSES", C.MUTED, 1)
	PngCanvas.DrawTextRight(c, sx + 142, 707, tostring(st.Bosses), C.TEXT, 1)
	PngCanvas.DrawText(c, sx + 158, 707, "VICIOUS", C.MUTED, 1)
	PngCanvas.DrawTextRight(c, sx + sw - 16, 707, tostring(st.Vicious), C.TEXT, 1)

	PngCanvas.DrawText(c, sx + 16, 720, "BUGS", C.MUTED, 1)
	PngCanvas.DrawTextRight(c, sx + 142, 720, tostring(st.Bugs), C.TEXT, 1)
	PngCanvas.DrawText(c, sx + 158, 720, "PLANTERS", C.MUTED, 1)
	PngCanvas.DrawTextRight(c, sx + sw - 16, 720, tostring(st.Planters), C.TEXT, 1)

	const footer = `ATLAS BSS | {string.sub(payload.PlayerName, 1, 16)} | {format_hm(t_start)}-{format_hm(t_end)}`
	PngCanvas.DrawTextCenter(c, sx + 150, 735, footer, C.DIM, 1)

	-- =========================================================================
	-- BOTTOM STRIP (y = 758..864): TOP BEES (EST. HONEY) & COMBO TRIGGERS
	-- =========================================================================
	const bot_y = 758
	const bot_h = 106
	const left_w = 524
	const right_x = 12 + left_w + 10
	const right_w = W - 24 - left_w - 10

	-- Top Bees Card (5 columns horizontal with real BSS Bee Icons!)
	PngCanvas.DrawCard(c, 12, bot_y, left_w, bot_h)
	PngCanvas.DrawText(c, 24, bot_y + 9, "TOP BEES (EST. HONEY)", C.TEXT, 1)
	const bees = payload.TopBees
	if not bees or #bees == 0 then
		PngCanvas.DrawText(c, 24, bot_y + 46, "NO BEE HONEY TRACKED YET", C.DIM, 1)
	else
		const b_count = math.min(5, #bees)
		const b_col_w = math.floor((left_w - 24) / b_count)
		for i = 1, b_count do
			const b = bees[i]
			const bx = 24 + (i - 1) * b_col_w
			const mid = bx + math.floor(b_col_w / 2)
			if b.Kind == "Bee" then
				BssIcons.DrawBeeIcon(c, b.Key, mid - 16, bot_y + 24, 32, b.GiftedCount > 0)
			else
				BssIcons.DrawSpecIcon(c, BssIcons.GetSourceIcon(b.Key), mid - 16, bot_y + 24, 32, C.SESS_BLUE)
			end
			const label = string.sub(string.upper(b.Key), 1, 11)
			PngCanvas.DrawTextCenter(c, mid, bot_y + 62, label, C.TEXT, 1)
			PngCanvas.DrawTextCenter(c, mid, bot_y + 74, format_short(b.EstimatedHoney), C.YELLOW, 1)
			PngCanvas.DrawTextCenter(c, mid, bot_y + 86, string.format("%.1f%%", b.SharePct), C.MUTED, 1)
		end
	end

	-- Combo Triggers Card (Hive Combos + Passives + Petals)
	PngCanvas.DrawCard(c, right_x, bot_y, right_w, bot_h)
	PngCanvas.DrawText(c, right_x + 12, bot_y + 9, "COMBO TRIGGERS", C.TEXT, 1)
	const g_petals = payload.TotalPetalsCaught or 0
	const g_petals_hr = payload.PetalsPerHour or 0
	PngCanvas.DrawTextRight(
		c,
		right_x + right_w - 12,
		bot_y + 9,
		string.format("PETALS: %d (%.0f/HR)", g_petals, g_petals_hr),
		if g_petals > 0 then C.PINK else C.MUTED,
		1
	)

	const hcs: { Types.HiveComboRow } = payload.HiveCombos or {}
	const pss: { Types.PassiveComboRow } = payload.Passives or {}
	const col_half = math.floor((right_w - 30) / 2)
	const cx1 = right_x + 12
	const cx2 = cx1 + col_half + 10

	if #hcs == 0 then
		PngCanvas.DrawText(c, cx1, bot_y + 30, "NO HIVE COMBOS", C.DIM, 1)
	else
		for i = 1, math.min(4, #hcs) do
			const hc = hcs[i]
			const ry = bot_y + 24 + (i - 1) * 19
			const col = PngCanvas.RgbToPalette(hc.Color.R * 255, hc.Color.G * 255, hc.Color.B * 255)
			PngCanvas.FillRect(c, cx1, ry + 1, 4, 13, col)
			PngCanvas.DrawText(c, cx1 + 8, ry + 3, string.sub(hc.DisplayName, 1, 17), C.TEXT, 1)
			const tstr = if hc.IsConditional then `{hc.Triggers}X` else "ON"
			PngCanvas.DrawTextRight(
				c,
				cx1 + col_half - 4,
				ry + 3,
				tstr,
				if hc.IsConditional then C.GATHER else C.DIM,
				1
			)
		end
	end

	if #pss == 0 then
		PngCanvas.DrawText(c, cx2, bot_y + 30, "NO PASSIVES", C.DIM, 1)
	else
		for i = 1, math.min(4, #pss) do
			const p = pss[i]
			const ry = bot_y + 24 + (i - 1) * 19
			BssIcons.DrawSpecIcon(c, BssIcons.GetPassiveIcon(p.Name), cx2, ry, 15, C.YELLOW)
			PngCanvas.DrawText(c, cx2 + 19, ry + 3, string.sub(p.Name, 1, 16), C.TEXT, 1)
			PngCanvas.DrawTextRight(c, cx2 + col_half - 4, ry + 3, `{p.Triggers}X`, C.YELLOW, 1)
		end
	end

	return PngCanvas.EncodePng(c)
end

return {
	CollectNeededAssetIds = CollectNeededAssetIds,
	Render = Render,
}
