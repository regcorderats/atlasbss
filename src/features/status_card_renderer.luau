-- Pure-Luau Discord "Honey Update" Status Card PNG Renderer
-- Draws a crisp dark-theme status dashboard using REAL original BSS game icons
-- (Nectars, Planters, Fields, Drives, Dapper Shop Beequips, Top Honey Bees, Hive Combos & Passives).

const Types = require("@s/types")
const PngCanvas = require("@s/utils/png_canvas")
const C = PngCanvas.Colors
const BssIcons = require("@s/features/bss_icons")

export type StatusNectar = {
	Name: string,
	Remaining: number,
}

export type StatusPlanter = {
	Type: string,
	Field: string,
	Pct: number,
}

export type StatusDapperItem = {
	RawType: string,
	Name: string,
	Potential: number?,
	Bought: boolean,
}

export type StatusCardPayload = {
	Title: string,
	HoneyPerHour: number,
	SessionHoney: number,
	Uptime: number,
	BalloonPollen: number,
	BalloonBlessing: number,
	ShowNectars: boolean,
	Nectars: { StatusNectar },
	ShowPlanters: boolean,
	Planters: { StatusPlanter },
	ShowDrives: boolean,
	Drives: { Red: number, White: number, Blue: number, Glitched: number },
	ShowDapper: boolean,
	DapperItems: { StatusDapperItem },
	DapperResetIn: number?,
	ShowBees: boolean,
	TopBees: { Types.HoneyRow },
	ShowCombos: boolean,
	HiveCombos: { Types.HiveComboRow },
	Passives: { Types.PassiveComboRow },
	TotalPetalsCaught: number?,
	PetalsPerHour: number?,
}

const W = 820

const function format_short(n: number): string
	const abs_n = math.abs(n)
	const sign = if n < 0 then "-" else ""
	if abs_n >= 1e15 then
		return string.format("%s%.2fQ", sign, abs_n / 1e15)
	elseif abs_n >= 1e12 then
		return string.format("%s%.2fT", sign, abs_n / 1e12)
	elseif abs_n >= 1e9 then
		return string.format("%s%.2fB", sign, abs_n / 1e9)
	elseif abs_n >= 1e6 then
		return string.format("%s%.2fM", sign, abs_n / 1e6)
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

const function trunc(str: string, max_chars: number): string
	if #str <= max_chars then
		return str
	end
	return string.sub(str, 1, max_chars - 2) .. ".."
end

const function CollectNeededAssetIds(payload: StatusCardPayload): { string }
	const ids: { string } = {}
	const function add_id(id: string?)
		if id and id ~= "" then
			table.insert(ids, id)
		end
	end

	add_id(BssIcons.KNOWN_BUFF_IDS.Honey)
	add_id(BssIcons.GetBuffIcon("Balloon Blessing").AssetId)

	if payload.ShowNectars then
		for _, n in payload.Nectars do
			add_id(BssIcons.GetNectarIcon(n.Name).AssetId)
		end
	end
	if payload.ShowPlanters then
		for _, pl in payload.Planters do
			add_id(BssIcons.GetFieldIcon(pl.Field).AssetId)
			add_id(BssIcons.GetPlanterIcon(pl.Type).AssetId)
		end
	end
	if payload.ShowDrives then
		add_id(BssIcons.DRIVE_IDS.Red)
		add_id(BssIcons.DRIVE_IDS.White)
		add_id(BssIcons.DRIVE_IDS.Blue)
		add_id(BssIcons.DRIVE_IDS.Glitched)
	end
	if payload.ShowDapper then
		for _, d in payload.DapperItems do
			add_id(BssIcons.GetBeequipIcon(d.RawType).AssetId)
		end
	end
	if payload.ShowBees then
		for i = 1, math.min(8, #payload.TopBees) do
			const b = payload.TopBees[i]
			if b.Kind == "Bee" then
				const vis = BssIcons.GetBeeVisual(b.Key, b.GiftedCount > 0)
				add_id(vis.ThumbId or vis.FaceId)
			else
				add_id(BssIcons.GetSourceIcon(b.Key).AssetId)
			end
		end
	end
	if payload.ShowCombos then
		for i = 1, math.min(6, #payload.Passives) do
			add_id(BssIcons.GetPassiveIcon(payload.Passives[i].Name).AssetId)
		end
	end

	return ids
end

const function Render(payload: StatusCardPayload): string
	-- Calculate dynamic height cleanly based on enabled sections
	const has_row1 = payload.ShowNectars or payload.ShowPlanters or payload.ShowDrives
	const has_row2 = payload.ShowBees or payload.ShowCombos
	const has_row3 = payload.ShowDapper and #payload.DapperItems > 0

	const header_h = 72
	const row1_h = if has_row1 then 128 else 0
	const row2_h = if has_row2 then 236 else 0
	const row3_h = if has_row3 then 108 else 0

	local total_h = 12 + header_h
	if row1_h > 0 then
		total_h += 10 + row1_h
	end
	if row2_h > 0 then
		total_h += 10 + row2_h
	end
	if row3_h > 0 then
		total_h += 10 + row3_h
	end
	total_h += 12

	const c = PngCanvas.Create(W, total_h)
	local cur_y = 12

	-- =========================================================================
	-- HEADER CARD (Honey icon + Honey/hr, Session Honey, Uptime, Balloon)
	-- =========================================================================
	PngCanvas.DrawCard(c, 12, cur_y, W - 24, header_h)
	BssIcons.DrawSpecIcon(c, BssIcons.GetItemIcon("Honey"), 24, cur_y + 12, 26, C.YELLOW)
	PngCanvas.DrawText(c, 58, cur_y + 14, trunc(payload.Title, 44), C.TEXT, 2)

	-- 4 KPI tiles across bottom of header
	const kpi_y = cur_y + 42
	const kpis = {
		{ Label = "HONEY/HR", Value = format_short(payload.HoneyPerHour), Col = C.GATHER },
		{ Label = "SESSION", Value = format_short(payload.SessionHoney), Col = C.YELLOW },
		{ Label = "UPTIME", Value = format_hms(payload.Uptime), Col = C.SESS_BLUE },
		{
			Label = "BALLOON",
			Value = if payload.BalloonPollen > 0 or payload.BalloonBlessing > 0
				then `{format_short(payload.BalloonPollen)} X{payload.BalloonBlessing}`
				else "NONE",
			Col = C.CYAN,
		},
	}
	const kpi_w = math.floor((W - 48) / 4)
	for i, k in kpis do
		const kx = 24 + (i - 1) * kpi_w
		PngCanvas.DrawText(c, kx, kpi_y, k.Label, C.MUTED, 1)
		PngCanvas.DrawText(c, kx, kpi_y + 11, k.Value, k.Col, 1)
	end
	cur_y += header_h + 10

	-- =========================================================================
	-- ROW 1: NECTARS | PLANTERS | DRIVES (3 equal cards with real BSS icons)
	-- =========================================================================
	if has_row1 then
		const col_w = math.floor((W - 44) / 3)
		const x1 = 12
		const x2 = x1 + col_w + 10
		const x3 = x2 + col_w + 10

		-- Card 1: Nectars
		PngCanvas.DrawCard(c, x1, cur_y, col_w, row1_h)
		PngCanvas.DrawText(c, x1 + 12, cur_y + 10, "NECTARS", C.TEXT, 1)
		if #payload.Nectars == 0 then
			PngCanvas.DrawText(c, x1 + 12, cur_y + 34, "NONE ACTIVE", C.DIM, 1)
		else
			for i = 1, math.min(5, #payload.Nectars) do
				const n = payload.Nectars[i]
				const ny = cur_y + 24 + (i - 1) * 19
				const spec = BssIcons.GetNectarIcon(n.Name)
				BssIcons.DrawSpecIcon(c, spec, x1 + 12, ny, 16, C.PURPLE)
				PngCanvas.DrawText(c, x1 + 34, ny + 4, string.sub(string.upper(n.Name), 1, 14), C.MUTED, 1)
				PngCanvas.DrawTextRight(c, x1 + col_w - 12, ny + 4, format_hms(n.Remaining), C.TEXT, 1)
			end
		end

		-- Card 2: Planters
		PngCanvas.DrawCard(c, x2, cur_y, col_w, row1_h)
		PngCanvas.DrawText(c, x2 + 12, cur_y + 10, "PLANTERS", C.TEXT, 1)
		if #payload.Planters == 0 then
			PngCanvas.DrawText(c, x2 + 12, cur_y + 34, "NONE PLANTED", C.DIM, 1)
		else
			for i = 1, math.min(3, #payload.Planters) do
				const pl = payload.Planters[i]
				const py = cur_y + 26 + (i - 1) * 32
				BssIcons.DrawSpecIcon(c, BssIcons.GetFieldIcon(pl.Field), x2 + 10, py, 22, C.GATHER)
				BssIcons.DrawSpecIcon(c, BssIcons.GetPlanterIcon(pl.Type), x2 + 36, py, 22, C.ORANGE)
				const fname = trunc(string.gsub(string.gsub(pl.Field, " Field$", ""), " Patch$", ""), 13)
				PngCanvas.DrawText(c, x2 + 64, py + 2, fname, C.TEXT, 1)
				const pct_col = if pl.Pct >= 100 then C.GATHER else C.YELLOW
				PngCanvas.DrawTextRight(c, x2 + col_w - 10, py + 2, `{math.floor(pl.Pct + 0.5)}%`, pct_col, 1)

				-- Mini growth bar
				const bw = col_w - 74
				PngCanvas.FillRect(c, x2 + 64, py + 13, bw, 5, C.CARD_DARK)
				const fw = math.floor(math.clamp(pl.Pct / 100, 0, 1) * bw)
				if fw > 0 then
					PngCanvas.FillRect(c, x2 + 64, py + 13, fw, 5, pct_col)
				end
			end
		end

		-- Card 3: Digital Bee Drives
		PngCanvas.DrawCard(c, x3, cur_y, col_w, row1_h)
		PngCanvas.DrawText(c, x3 + 12, cur_y + 10, "DIGITAL DRIVES", C.TEXT, 1)
		const drive_rows = {
			{ Key = "Red", Name = "RED DRIVE", Count = payload.Drives.Red, Col = C.RED },
			{ Key = "White", Name = "WHITE DRIVE", Count = payload.Drives.White, Col = C.WHITE },
			{ Key = "Blue", Name = "BLUE DRIVE", Count = payload.Drives.Blue, Col = C.BLUE },
			{ Key = "Glitched", Name = "GLITCHED", Count = payload.Drives.Glitched, Col = C.PURPLE },
		}
		for i, dr in drive_rows do
			const dy = cur_y + 26 + (i - 1) * 24
			BssIcons.DrawSpecIcon(c, BssIcons.GetDriveIcon(dr.Key), x3 + 12, dy, 18, dr.Col)
			PngCanvas.DrawText(c, x3 + 36, dy + 5, dr.Name, C.MUTED, 1)
			PngCanvas.DrawTextRight(c, x3 + col_w - 12, dy + 5, `X{dr.Count}`, dr.Col, 1)
		end

		cur_y += row1_h + 10
	end

	-- =========================================================================
	-- ROW 2: TOP BEES (EST. HONEY) | ALL COMBO TRIGGERS
	-- =========================================================================
	if has_row2 then
		const half_w = math.floor((W - 34) / 2)
		const lx = 12
		const rx = lx + half_w + 10

		-- Left Card: Top Bees (Estimated Honey)
		PngCanvas.DrawCard(c, lx, cur_y, half_w, row2_h)
		PngCanvas.DrawText(c, lx + 12, cur_y + 10, "TOP BEES (EST. HONEY)", C.TEXT, 1)
		if #payload.TopBees == 0 then
			PngCanvas.DrawText(c, lx + 12, cur_y + 36, "COLLECTING DATA...", C.DIM, 1)
		else
			const max_est = math.max(1, payload.TopBees[1].EstimatedHoney)
			for i = 1, math.min(8, #payload.TopBees) do
				const b = payload.TopBees[i]
				const by = cur_y + 26 + (i - 1) * 25
				if b.Kind == "Bee" then
					BssIcons.DrawBeeIcon(c, b.Key, lx + 12, by, 20, b.GiftedCount > 0)
				else
					BssIcons.DrawSpecIcon(c, BssIcons.GetSourceIcon(b.Key), lx + 12, by, 20, C.SESS_BLUE)
				end

				const count_s = if b.Kind == "Bee" then ` X{b.BeeCount}` else ""
				const name_s = trunc(`{b.Key}{count_s}`, 16)
				PngCanvas.DrawText(c, lx + 38, by + 1, name_s, C.TEXT, 1)
				PngCanvas.DrawTextRight(
					c,
					lx + half_w - 12,
					by + 1,
					string.format("%s (%.0f%%)", format_short(b.EstimatedHoney), b.SharePct),
					C.YELLOW,
					1
				)

				const bar_w = half_w - 50
				PngCanvas.FillRect(c, lx + 38, by + 12, bar_w, 5, C.CARD_DARK)
				const fill_w = math.floor(math.clamp(b.EstimatedHoney / max_est, 0, 1) * bar_w)
				if fill_w > 0 then
					PngCanvas.FillRect(
						c,
						lx + 38,
						by + 12,
						fill_w,
						5,
						if b.Kind == "Bee" then C.CONVERT else C.SESS_BLUE
					)
				end
			end
		end

		-- Right Card: Active Hive Combos & Passives
		PngCanvas.DrawCard(c, rx, cur_y, half_w, row2_h)
		local total_hc_trig = 0
		for _, hc in payload.HiveCombos do
			total_hc_trig += hc.Triggers
		end
		local total_p_trig = 0
		for _, p in payload.Passives do
			total_p_trig += p.Triggers
		end
		PngCanvas.DrawText(c, rx + 12, cur_y + 10, `COMBOS (H:{total_hc_trig}X P:{total_p_trig}X)`, C.TEXT, 1)
		const petal_cnt = payload.TotalPetalsCaught or 0
		const petal_hr = payload.PetalsPerHour or 0
		PngCanvas.DrawTextRight(
			c,
			rx + half_w - 12,
			cur_y + 10,
			string.format("PETALS: %d (%.0f/H)", petal_cnt, petal_hr),
			if petal_cnt > 0 then C.PINK else C.MUTED,
			1
		)

		local cy = cur_y + 26
		-- Hive Combos sub-list (up to 5, triggered combos sorted first)
		const max_hc = math.min(5, #payload.HiveCombos)
		if max_hc > 0 then
			for i = 1, max_hc do
				const hc = payload.HiveCombos[i]
				const col = PngCanvas.RgbToPalette(hc.Color.R * 255, hc.Color.G * 255, hc.Color.B * 255)
				PngCanvas.FillRect(c, rx + 12, cy + 1, 5, 16, col)
				PngCanvas.DrawText(c, rx + 22, cy + 1, trunc(hc.DisplayName, 20), C.TEXT, 1)
				PngCanvas.DrawText(c, rx + 22, cy + 11, trunc(hc.ConditionLabel, 24), C.MUTED, 1)
				const trig_s = if hc.IsConditional then `{hc.Triggers}X` else "ON"
				const trig_c = if hc.IsConditional and hc.Triggers > 0 then C.GATHER else C.DIM
				PngCanvas.DrawTextRight(c, rx + half_w - 12, cy + 5, trig_s, trig_c, 1)
				cy += 23
			end
		else
			PngCanvas.DrawText(c, rx + 12, cy + 2, "NO ACTIVE HIVE COMBOS", C.DIM, 1)
			cy += 18
		end

		-- Divider
		PngCanvas.FillRect(c, rx + 12, cy + 2, half_w - 24, 1, C.BORDER)
		cy += 8

		-- Passives sub-list (fills remaining space)
		const remaining_slots = math.max(0, math.floor((cur_y + row2_h - 8 - cy) / 22))
		const max_p = math.min(remaining_slots, #payload.Passives)
		if max_p == 0 then
			PngCanvas.DrawText(c, rx + 12, cy + 2, "NO PASSIVES TRIGGERED YET", C.DIM, 1)
		else
			for i = 1, max_p do
				const p = payload.Passives[i]
				BssIcons.DrawSpecIcon(c, BssIcons.GetPassiveIcon(p.Name), rx + 12, cy, 18, C.YELLOW)
				PngCanvas.DrawText(c, rx + 36, cy + 5, trunc(p.Name, 20), C.TEXT, 1)
				const stat_s = if p.MaxProgress > 0
					then `{p.Triggers}X ({p.Progress}/{p.MaxProgress})`
					else `{p.Triggers}X`
				PngCanvas.DrawTextRight(
					c,
					rx + half_w - 12,
					cy + 5,
					stat_s,
					if p.Triggers > 0 then C.YELLOW else C.MUTED,
					1
				)
				cy += 22
			end
		end

		cur_y += row2_h + 10
	end

	-- =========================================================================
	-- ROW 3: DAPPER SHOP (2x3 grid with real BSS Beequip icons)
	-- =========================================================================
	if has_row3 then
		PngCanvas.DrawCard(c, 12, cur_y, W - 24, row3_h)
		PngCanvas.DrawText(c, 24, cur_y + 10, "DAPPER BEAR SHOP", C.TEXT, 1)
		if payload.DapperResetIn and payload.DapperResetIn > 0 then
			PngCanvas.DrawTextRight(c, W - 24, cur_y + 10, `RESETS IN {format_hms(payload.DapperResetIn)}`, C.MUTED, 1)
		end

		const cell_w = math.floor((W - 48) / 3)
		for i = 1, math.min(6, #payload.DapperItems) do
			const item = payload.DapperItems[i]
			const col_i = (i - 1) % 3
			const row_i = math.floor((i - 1) / 3)
			const ix = 24 + col_i * cell_w
			const iy = cur_y + 28 + row_i * 36

			BssIcons.DrawSpecIcon(c, BssIcons.GetBeequipIcon(item.RawType), ix, iy, 26, C.PURPLE)
			PngCanvas.DrawText(c, ix + 32, iy + 3, trunc(item.Name, 18), if item.Bought then C.DIM else C.TEXT, 1)
			const pot_s = if item.Bought
				then "BOUGHT"
				elseif item.Potential then string.format("%.1f POT", item.Potential)
				else "AVAILABLE"
			PngCanvas.DrawText(c, ix + 32, iy + 15, pot_s, if item.Bought then C.GATHER else C.YELLOW, 1)
		end
	end

	return PngCanvas.EncodePng(c)
end

return {
	CollectNeededAssetIds = CollectNeededAssetIds,
	Render = Render,
}
