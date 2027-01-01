-- Floating live Atlas Tracker Window (Bee Honey Estimator & All-Combo Triggers)
-- Uses original BSS Roblox game icons natively (Bee Thumbnails/Faces, Passive icons, Hive Combo colors).

const SetupWindow = require("@s/library/elements/window")
const CreateBarButton = require("@s/library/elements/button_bar")
const Utils = require("@s/library/utils")
const State = require("@s/state")
const Tasks = require("@s/core/tasks")
const Tracker = require("@s/features/tracker")
const BssIcons = require("@s/features/bss_icons")
const Format = require("@s/utils/format")
const FormatNum = Format.FormatNum
const FormatTime = Format.FormatTime

const Services = require("@s/services")
const GuiService = Services.GuiService
const GAP = 8

export type TrackerWindow = {
	read Toggle: (InputObject?, number?) -> (),
	read RefreshNow: () -> (),
}

type TabMode = "Bees" | "All" | "Combos"

const function make_btn(parent: GuiObject, text: string, x: number, w: number): TextButton
	const btn = CreateBarButton(parent, text, UDim2.fromOffset(x, 2))
	btn.BackgroundTransparency = 0
	btn.Size = UDim2.fromOffset(w, 20)
	return btn
end

const function add_section_header(parent: GuiObject, title: string, order: number)
	const lbl = Instance.new("TextLabel")
	lbl.BackgroundColor3 = Utils.ObjectColor
	lbl.BackgroundTransparency = 0.25
	lbl.BorderSizePixel = 0
	lbl.Font = Enum.Font.GothamBold
	lbl.Text = `  {title}`
	lbl.TextColor3 = Color3.fromRGB(235, 240, 250)
	lbl.TextSize = 12
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.Size = UDim2.new(1, -6, 0, 20)
	lbl.LayoutOrder = order
	Utils.AddCorner(lbl, 4)
	lbl.Parent = parent
end

const function add_empty_label(parent: GuiObject, text: string, order: number)
	const lbl = Instance.new("TextLabel")
	lbl.BackgroundTransparency = 1
	lbl.Font = Enum.Font.Gotham
	lbl.Text = text
	lbl.TextColor3 = Color3.fromRGB(150, 158, 172)
	lbl.TextSize = 12
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.Size = UDim2.new(1, -6, 0, 22)
	lbl.LayoutOrder = order
	lbl.Parent = parent
end

const function create_bee_icon_frame(parent: GuiObject, bee_type: string, gifted: boolean): Frame
	const holder = Instance.new("Frame")
	holder.BackgroundColor3 = Utils.ObjectColor
	holder.BorderSizePixel = 0
	holder.Position = UDim2.fromOffset(6, 5)
	holder.Size = UDim2.fromOffset(28, 28)
	Utils.AddCorner(holder, 5)
	holder.Parent = parent

	const vis = BssIcons.GetBeeVisual(bee_type, gifted)
	if vis.Thumbnail then
		holder.BackgroundTransparency = 1
		const img = Instance.new("ImageLabel")
		img.BackgroundTransparency = 1
		img.Image = vis.Thumbnail
		img.ScaleType = Enum.ScaleType.Fit
		img.Size = UDim2.fromScale(1, 1)
		img.Parent = holder
	else
		holder.BackgroundColor3 = vis.BodyColor
		if vis.FaceOutline then
			const img = Instance.new("ImageLabel")
			img.BackgroundTransparency = 1
			img.Image = vis.FaceOutline
			img.ImageColor3 = vis.FaceColor
			img.ScaleType = Enum.ScaleType.Fit
			img.Position = UDim2.fromOffset(2, 2)
			img.Size = UDim2.new(1, -4, 1, -4)
			img.Parent = holder
		end
	end

	return holder
end

const function create_spec_icon_frame(parent: GuiObject, spec: BssIcons.IconSpec): Frame
	const holder = Instance.new("Frame")
	holder.BackgroundColor3 = spec.BgColor or Utils.ObjectColor
	holder.BackgroundTransparency = if spec.Texture then 0.7 else 0.15
	holder.BorderSizePixel = 0
	holder.Position = UDim2.fromOffset(6, 5)
	holder.Size = UDim2.fromOffset(28, 28)
	Utils.AddCorner(holder, 5)
	holder.Parent = parent

	if spec.Texture then
		const img = Instance.new("ImageLabel")
		img.BackgroundTransparency = 1
		img.Image = spec.Texture
		if spec.Tint then
			img.ImageColor3 = spec.Tint
		end
		img.ScaleType = Enum.ScaleType.Fit
		img.Position = UDim2.fromOffset(2, 2)
		img.Size = UDim2.new(1, -4, 1, -4)
		img.Parent = holder
	end

	return holder
end

const function add_honey_row(parent: GuiObject, rank: number, row: Tracker.HoneyRow, max_val: number, order: number)
	const card = Instance.new("Frame")
	card.BackgroundColor3 = Utils.ObjectColor
	card.BackgroundTransparency = 0.35
	card.BorderSizePixel = 0
	card.Size = UDim2.new(1, -6, 0, 38)
	card.LayoutOrder = order
	Utils.AddCorner(card, 5)
	card.Parent = parent

	if row.Kind == "Bee" then
		create_bee_icon_frame(card, row.Key, row.GiftedCount > 0)
	else
		create_spec_icon_frame(card, BssIcons.GetSourceIcon(row.Key))
	end

	const count_str = if row.Kind == "Bee" then ` (x{row.BeeCount})` else ""
	const title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.Text = `#{rank} {row.Label}{count_str}`
	title.TextColor3 = Color3.fromRGB(240, 244, 250)
	title.TextSize = 12
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.Position = UDim2.fromOffset(40, 3)
	title.Size = UDim2.new(0.54, -40, 0, 15)
	title.Parent = card

	const val_lbl = Instance.new("TextLabel")
	val_lbl.BackgroundTransparency = 1
	val_lbl.Font = Enum.Font.GothamBold
	val_lbl.Text = string.format("%s (%.1f%%)", FormatNum(row.EstimatedHoney), row.SharePct)
	val_lbl.TextColor3 = Color3.fromRGB(250, 212, 72)
	val_lbl.TextSize = 12
	val_lbl.TextXAlignment = Enum.TextXAlignment.Right
	val_lbl.Position = UDim2.new(0.54, 0, 0, 3)
	val_lbl.Size = UDim2.new(0.46, -8, 0, 15)
	val_lbl.Parent = card

	-- Progress bar proportional to top earner
	const bar_bg = Instance.new("Frame")
	bar_bg.BackgroundColor3 = Color3.fromRGB(20, 22, 27)
	bar_bg.BorderSizePixel = 0
	bar_bg.Position = UDim2.fromOffset(40, 19)
	bar_bg.Size = UDim2.new(1, -48, 0, 4)
	Utils.AddCorner(bar_bg, 2)
	bar_bg.Parent = card

	const fill_frac = if max_val > 0 then math.clamp(row.EstimatedHoney / max_val, 0, 1) else 0
	const bar_fill = Instance.new("Frame")
	bar_fill.BackgroundColor3 = if row.Kind == "Bee" then Color3.fromRGB(242, 186, 52) else Color3.fromRGB(84, 168, 245)
	bar_fill.BorderSizePixel = 0
	bar_fill.Size = UDim2.fromScale(fill_frac, 1)
	Utils.AddCorner(bar_fill, 2)
	bar_fill.Parent = bar_bg

	const sub_text = if row.Kind == "Bee"
		then `{FormatNum(row.AvgPerBee)}/bee  |  IC: {FormatNum(row.InstantHoney)}  Bag: {FormatNum(
			row.ConvertedBagHoney
		)}  Dir: {FormatNum(row.DirectHoney)}`
		else `Pollen: {FormatNum(row.RawPollen)}  |  IC: {FormatNum(row.InstantHoney)}  Bag: {FormatNum(
			row.ConvertedBagHoney
		)}  Dir: {FormatNum(row.DirectHoney)}`

	const sub = Instance.new("TextLabel")
	sub.BackgroundTransparency = 1
	sub.Font = Enum.Font.Gotham
	sub.Text = sub_text
	sub.TextColor3 = Color3.fromRGB(165, 172, 186)
	sub.TextSize = 10
	sub.TextXAlignment = Enum.TextXAlignment.Left
	sub.TextTruncate = Enum.TextTruncate.AtEnd
	sub.Position = UDim2.fromOffset(40, 24)
	sub.Size = UDim2.new(1, -48, 0, 13)
	sub.Parent = card
end

const function add_hive_combo_row(parent: GuiObject, row: Tracker.HiveComboRow, order: number)
	const card = Instance.new("Frame")
	card.BackgroundColor3 = Utils.ObjectColor
	card.BackgroundTransparency = 0.35
	card.BorderSizePixel = 0
	card.Size = UDim2.new(1, -6, 0, 32)
	card.LayoutOrder = order
	Utils.AddCorner(card, 5)
	card.Parent = parent

	const swatch = Instance.new("Frame")
	swatch.BackgroundColor3 = row.Color
	swatch.BorderSizePixel = 0
	swatch.Position = UDim2.fromOffset(6, 5)
	swatch.Size = UDim2.fromOffset(6, 22)
	Utils.AddCorner(swatch, 3)
	swatch.Parent = card

	const title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.Text = row.DisplayName
	title.TextColor3 = Color3.fromRGB(240, 244, 250)
	title.TextSize = 12
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.Position = UDim2.fromOffset(18, 2)
	title.Size = UDim2.new(0.62, -18, 0, 15)
	title.Parent = card

	const cond = Instance.new("TextLabel")
	cond.BackgroundTransparency = 1
	cond.Font = Enum.Font.Gotham
	cond.Text = row.ConditionLabel
	cond.TextColor3 = if row.IsConditional then Color3.fromRGB(130, 212, 255) else Color3.fromRGB(145, 155, 168)
	cond.TextSize = 10
	cond.TextXAlignment = Enum.TextXAlignment.Left
	cond.TextTruncate = Enum.TextTruncate.AtEnd
	cond.Position = UDim2.fromOffset(18, 17)
	cond.Size = UDim2.new(0.62, -18, 0, 13)
	cond.Parent = card

	const stat = Instance.new("TextLabel")
	stat.BackgroundTransparency = 1
	stat.Font = Enum.Font.GothamBold
	stat.Text = if row.IsConditional then string.format("%dx (%.1f/m)", row.Triggers, row.RatePerMin) else "ACTIVE"
	stat.TextColor3 = if row.IsConditional
		then (if row.Triggers > 0 then Color3.fromRGB(110, 232, 136) else Color3.fromRGB(170, 178, 192))
		else Color3.fromRGB(145, 155, 168)
	stat.TextSize = 12
	stat.TextXAlignment = Enum.TextXAlignment.Right
	stat.Position = UDim2.new(0.62, 0, 0, 8)
	stat.Size = UDim2.new(0.38, -8, 0, 16)
	stat.Parent = card
end

const function add_passive_row(parent: GuiObject, row: Tracker.PassiveComboRow, order: number)
	const card = Instance.new("Frame")
	card.BackgroundColor3 = Utils.ObjectColor
	card.BackgroundTransparency = 0.35
	card.BorderSizePixel = 0
	card.Size = UDim2.new(1, -6, 0, 34)
	card.LayoutOrder = order
	Utils.AddCorner(card, 5)
	card.Parent = parent

	const icon_holder = create_spec_icon_frame(card, BssIcons.GetPassiveIcon(row.Name))
	icon_holder.Position = UDim2.fromOffset(6, 4)
	icon_holder.Size = UDim2.fromOffset(26, 26)

	const title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.Text = row.Name
	title.TextColor3 = Color3.fromRGB(240, 244, 250)
	title.TextSize = 12
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.Position = UDim2.fromOffset(38, 3)
	title.Size = UDim2.new(0.55, -38, 0, 15)
	title.Parent = card

	const prog_text = if row.CooldownRem > 0
		then string.format("Cooldown: %ds", math.ceil(row.CooldownRem))
		elseif row.MaxProgress > 0 then string.format("Progress: %d / %d", row.Progress, row.MaxProgress)
		else "Ready"

	const sub = Instance.new("TextLabel")
	sub.BackgroundTransparency = 1
	sub.Font = Enum.Font.Gotham
	sub.Text = prog_text
	sub.TextColor3 = if row.CooldownRem > 0 then Color3.fromRGB(235, 126, 110) else Color3.fromRGB(160, 170, 185)
	sub.TextSize = 10
	sub.TextXAlignment = Enum.TextXAlignment.Left
	sub.Position = UDim2.fromOffset(38, 18)
	sub.Size = UDim2.new(0.55, -38, 0, 13)
	sub.Parent = card

	const stat = Instance.new("TextLabel")
	stat.BackgroundTransparency = 1
	stat.Font = Enum.Font.GothamBold
	stat.Text = string.format("%dx (%.1f/hr)", row.Triggers, row.RatePerHr)
	stat.TextColor3 = if row.Triggers > 0 then Color3.fromRGB(250, 212, 72) else Color3.fromRGB(170, 178, 192)
	stat.TextSize = 12
	stat.TextXAlignment = Enum.TextXAlignment.Right
	stat.Position = UDim2.new(0.55, 0, 0, 9)
	stat.Size = UDim2.new(0.45, -8, 0, 16)
	stat.Parent = card
end

const function add_petal_summary_row(parent: GuiObject, total: number, per_hr: number, order: number)
	const card = Instance.new("Frame")
	card.BackgroundColor3 = Utils.ObjectColor
	card.BackgroundTransparency = 0.25
	card.BorderSizePixel = 0
	card.Size = UDim2.new(1, -6, 0, 34)
	card.LayoutOrder = order
	Utils.AddCorner(card, 5)
	card.Parent = parent

	const swatch = Instance.new("Frame")
	swatch.BackgroundColor3 = Color3.fromRGB(255, 130, 201)
	swatch.BorderSizePixel = 0
	swatch.Position = UDim2.fromOffset(6, 5)
	swatch.Size = UDim2.fromOffset(6, 24)
	Utils.AddCorner(swatch, 3)
	swatch.Parent = card

	const title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.Text = "Total Petals Caught"
	title.TextColor3 = Color3.fromRGB(240, 244, 250)
	title.TextSize = 12
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Position = UDim2.fromOffset(18, 3)
	title.Size = UDim2.new(0.56, -18, 0, 15)
	title.Parent = card

	const sub = Instance.new("TextLabel")
	sub.BackgroundTransparency = 1
	sub.Font = Enum.Font.Gotham
	sub.Text = string.format("Avg: %.1f/hr  |  %.2f/min", per_hr, per_hr / 60)
	sub.TextColor3 = Color3.fromRGB(165, 174, 190)
	sub.TextSize = 10
	sub.TextXAlignment = Enum.TextXAlignment.Left
	sub.Position = UDim2.fromOffset(18, 18)
	sub.Size = UDim2.new(0.56, -18, 0, 13)
	sub.Parent = card

	const stat = Instance.new("TextLabel")
	stat.BackgroundTransparency = 1
	stat.Font = Enum.Font.GothamBold
	stat.Text = string.format("%d (%.1f/hr)", total, per_hr)
	stat.TextColor3 = if total > 0 then Color3.fromRGB(255, 155, 215) else Color3.fromRGB(170, 178, 192)
	stat.TextSize = 12
	stat.TextXAlignment = Enum.TextXAlignment.Right
	stat.Position = UDim2.new(0.56, 0, 0, 9)
	stat.Size = UDim2.new(0.44, -8, 0, 16)
	stat.Parent = card
end

const function add_petal_color_row(parent: GuiObject, row: Tracker.PetalTrackRow, order: number)
	const card = Instance.new("Frame")
	card.BackgroundColor3 = Utils.ObjectColor
	card.BackgroundTransparency = 0.4
	card.BorderSizePixel = 0
	card.Size = UDim2.new(1, -6, 0, 30)
	card.LayoutOrder = order
	Utils.AddCorner(card, 5)
	card.Parent = parent

	const swatch = Instance.new("Frame")
	swatch.BackgroundColor3 = row.Color3
	swatch.BorderSizePixel = 0
	swatch.Position = UDim2.fromOffset(6, 5)
	swatch.Size = UDim2.fromOffset(6, 20)
	Utils.AddCorner(swatch, 3)
	swatch.Parent = card

	const title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.Text = `{row.Color} Petal`
	title.TextColor3 = Color3.fromRGB(235, 240, 248)
	title.TextSize = 11
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.Position = UDim2.fromOffset(18, 2)
	title.Size = UDim2.new(0.56, -18, 0, 14)
	title.Parent = card

	const sub = Instance.new("TextLabel")
	sub.BackgroundTransparency = 1
	sub.Font = Enum.Font.Gotham
	sub.Text = string.format("Share: %.1f%%", row.SharePct)
	sub.TextColor3 = Color3.fromRGB(155, 164, 180)
	sub.TextSize = 10
	sub.TextXAlignment = Enum.TextXAlignment.Left
	sub.Position = UDim2.fromOffset(18, 16)
	sub.Size = UDim2.new(0.56, -18, 0, 12)
	sub.Parent = card

	const stat = Instance.new("TextLabel")
	stat.BackgroundTransparency = 1
	stat.Font = Enum.Font.GothamBold
	stat.Text = string.format("%d (%.1f/hr)", row.Count, row.RatePerHr)
	stat.TextColor3 = Color3.fromRGB(220, 228, 242)
	stat.TextSize = 11
	stat.TextXAlignment = Enum.TextXAlignment.Right
	stat.Position = UDim2.new(0.56, 0, 0, 7)
	stat.Size = UDim2.new(0.44, -8, 0, 15)
	stat.Parent = card
end

return function(parent: ScreenGui, main_window: GuiObject): TrackerWindow
	const main = Instance.new("Frame")
	main.Active = true
	main.BackgroundColor3 = Utils.BackgroundColor
	main.BackgroundTransparency = 0.04
	main.BorderSizePixel = 0
	main.ClipsDescendants = true
	main.Visible = false
	Utils.AddCorner(main, 5)

	const init_size = Vector2.new(470, math.max(360, main_window.AbsoluteSize.Y))
	const window = SetupWindow(main, "Atlas Honey & Combo Tracker", parent, init_size, Vector2.new(360, 240))

	const controls = Instance.new("Frame")
	controls.Name = "Controls"
	controls.BackgroundTransparency = 1
	controls.Position = UDim2.fromOffset(6, 29)
	controls.Size = UDim2.new(1, -12, 0, 24)
	controls.Parent = main

	const tab_bees_btn = make_btn(controls, "Bees", 0, 56)
	const tab_all_btn = make_btn(controls, "All Src", 60, 62)
	const tab_combos_btn = make_btn(controls, "Combos", 126, 68)

	const pause_btn = make_btn(controls, "Pause", 0, 58)
	pause_btn.AnchorPoint = Vector2.new(1, 0)
	pause_btn.Position = UDim2.new(1, -118, 0, 2)

	const reset_btn = make_btn(controls, "Reset", 0, 54)
	reset_btn.AnchorPoint = Vector2.new(1, 0)
	reset_btn.Position = UDim2.new(1, -60, 0, 2)

	const copy_btn = make_btn(controls, "Copy", 0, 54)
	copy_btn.AnchorPoint = Vector2.new(1, 0)
	copy_btn.Position = UDim2.new(1, -2, 0, 2)

	const summary = Instance.new("TextLabel")
	summary.BackgroundColor3 = Utils.ObjectColor
	summary.BackgroundTransparency = 0.45
	summary.BorderSizePixel = 0
	summary.Font = Enum.Font.GothamMedium
	summary.Text = "Session: 0 | Est: 0 | Uptime: 00:00:00"
	summary.TextColor3 = Color3.fromRGB(215, 222, 235)
	summary.TextSize = 11
	summary.TextXAlignment = Enum.TextXAlignment.Left
	summary.TextTruncate = Enum.TextTruncate.AtEnd
	summary.Position = UDim2.fromOffset(6, 56)
	summary.Size = UDim2.new(1, -12, 0, 20)
	Utils.AddCorner(summary, 4)
	Utils.AddPadding(summary, { Left = 8, Right = 8 })
	summary.Parent = main

	const list_box = Instance.new("ScrollingFrame")
	list_box.AutomaticCanvasSize = Enum.AutomaticSize.Y
	list_box.BackgroundTransparency = 1
	list_box.BorderSizePixel = 0
	list_box.CanvasSize = UDim2.new()
	list_box.ElasticBehavior = Enum.ElasticBehavior.Never
	list_box.ScrollBarThickness = 6
	list_box.ScrollingDirection = Enum.ScrollingDirection.Y
	list_box.Position = UDim2.fromOffset(6, 80)
	list_box.Size = UDim2.new(1, -12, 1, -86)
	Utils.AddListLayout(list_box, 4)
	Utils.AddPadding(list_box, { Bottom = 6 })
	list_box.Parent = main

	local active_mode: TabMode = "Bees"

	const function style_tabs()
		const active_col = Color3.fromRGB(58, 118, 214)
		const idle_col = Utils.ObjectColor
		tab_bees_btn.BackgroundColor3 = if active_mode == "Bees" then active_col else idle_col
		tab_all_btn.BackgroundColor3 = if active_mode == "All" then active_col else idle_col
		tab_combos_btn.BackgroundColor3 = if active_mode == "Combos" then active_col else idle_col
	end

	const function clear_rows()
		for _, child in list_box:GetChildren() do
			if child:IsA("GuiObject") then
				child:Destroy()
			end
		end
	end

	const function render()
		const snap = Tracker.GetSnapshot()
		pause_btn.Text = if snap.Paused then "Resume" else "Pause"

		const rate = snap.SessionHoney / math.max(1, snap.Elapsed) * 3600
		const status_tag = if snap.Paused then " [PAUSED]" else ""
		summary.Text =
			`{FormatTime(snap.Elapsed)}{status_tag}  |  Est: {FormatNum(snap.TotalEstimatedHoney)}  |  {FormatNum(rate)}/hr  |  Petals: {snap.TotalPetalsCaught}`

		clear_rows()

		local order = 1
		if active_mode == "Bees" or active_mode == "All" then
			const rows = if active_mode == "Bees" then snap.Bees else snap.All
			if #rows == 0 then
				add_empty_label(list_box, "  Waiting for Pollen / Honey events from server...", order)
			else
				const max_v = math.max(1, rows[1].EstimatedHoney)
				for i, row in rows do
					add_honey_row(list_box, i, row, max_v, order)
					order += 1
				end
			end
		else
			add_section_header(
				list_box,
				`Active Hive Combos ({#snap.HiveCombos}) - Total Triggers: {snap.TotalHiveComboTriggers}`,
				order
			)
			order += 1
			if #snap.HiveCombos == 0 then
				add_empty_label(list_box, "  No active Hive Combos detected on hive.", order)
				order += 1
			else
				for _, hc in snap.HiveCombos do
					add_hive_combo_row(list_box, hc, order)
					order += 1
				end
			end

			add_section_header(
				list_box,
				`Passives & Ability Combos ({#snap.Passives}) - Total Triggers: {snap.TotalPassiveTriggers}`,
				order
			)
			order += 1
			if #snap.Passives == 0 then
				add_empty_label(list_box, "  No Passives / Ability Combos detected yet.", order)
				order += 1
			else
				for _, p in snap.Passives do
					add_passive_row(list_box, p, order)
					order += 1
				end
			end

			add_section_header(
				list_box,
				string.format("Petals Caught - Total: %d (%.1f/hr)", snap.TotalPetalsCaught, snap.PetalsPerHour),
				order
			)
			order += 1
			add_petal_summary_row(list_box, snap.TotalPetalsCaught, snap.PetalsPerHour, order)
			order += 1
			for _, pt in snap.PetalsByColor do
				add_petal_color_row(list_box, pt, order)
				order += 1
			end
		end
	end

	style_tabs()

	tab_bees_btn.Activated:Connect(function()
		active_mode = "Bees"
		style_tabs()
		render()
	end)

	tab_all_btn.Activated:Connect(function()
		active_mode = "All"
		style_tabs()
		render()
	end)

	tab_combos_btn.Activated:Connect(function()
		active_mode = "Combos"
		style_tabs()
		render()
	end)

	pause_btn.Activated:Connect(function()
		Tracker.TogglePause()
		render()
	end)

	reset_btn.Activated:Connect(function()
		Tracker.Reset()
		render()
	end)

	copy_btn.Activated:Connect(function()
		const report = Tracker.BuildTextReport()
		const ok, err = pcall(setclipboard, report)
		const notify = State.Notify
		if notify then
			if ok then
				notify("Tracker", "Copied Honey & Combo report to clipboard", { Type = "success" })
			else
				notify("Tracker", `Copy failed: {err}`, { Type = "error" })
			end
		end
	end)

	Tasks.Add("tracker_ui", function()
		while State.Active do
			if main.Visible then
				pcall(render)
			end
			task.wait(1)
		end
	end)

	const function Toggle()
		if main.Visible then
			main.Visible = false
		else
			const sz = window.SetSize(window.GetExpandedSize().X, math.max(360, main_window.AbsoluteSize.Y))
			const viewport = parent.AbsoluteSize
			const right = main_window.AbsolutePosition.X + main_window.AbsoluteSize.X + GAP
			const x = math.clamp(right, GAP, math.max(GAP, viewport.X - sz.X - GAP))
			main.Position = UDim2.fromOffset(x, main_window.AbsolutePosition.Y + GuiService:GetGuiInset().Y)
			main.Visible = true
			pcall(render)
		end
	end

	main.Parent = parent

	return {
		Toggle = Toggle,
		RefreshNow = render,
	}
end
