const Types = require("@s/types")
const State = require("@s/state")
const Config = require("@s/core/config")
const StateConfig = Config.State

const Remotes = require("@s/remotes")
const BeequipFile = Remotes.BeequipFile
const BeequipCaseEntry = Remotes.BeequipCaseEntry
const BeequipInspector = Remotes.BeequipInspector
const BeequipTypes = Remotes.BeequipTypes
const WaitWhile = require("@s/services").WaitWhile

const WAX_SAMPLES = 32
const SIM_WAXES: { { Name: string, ID: number, Chance: string } } = {
	{ Name = "Soft Wax", ID = 1, Chance = "100%" },
	{ Name = "Hard Wax", ID = 2, Chance = "60%" },
	{ Name = "Caustic Wax", ID = 3, Chance = "25%" },
}

const prediction_cache: { [string]: string } = {}
local inspector_hooked = false
local last_inspector: any = nil

const function get_stars(quality: number?): number
	return math.floor((quality or 0.5) / 0.2 + 0.5)
end

const function format_stars(stars: number): string
	return string.rep("★", stars) .. string.rep("☆", math.max(0, 5 - stars))
end

const function summarize_mods(bee_stats: { any }?, hive_bonuses: { any }?, abilities: { any }?): { [string]: number }
	const map: { [string]: number } = {}

	if bee_stats then
		for _, stat in bee_stats do
			const upg = stat.FromUpgrade or 0
			if upg > 0 then
				map[stat.Stat] = (map[stat.Stat] or 0) + upg
			end
		end
	end

	if hive_bonuses then
		for _, bonus in hive_bonuses do
			const upg = bonus.FromUpgrade or 0
			if upg > 0 then
				const key = `[Hive] {bonus.Type}`
				map[key] = (map[key] or 0) + upg
			end
		end
	end

	if abilities then
		for _, ability in abilities do
			if ability[2] then
				map[`[Ability] {ability[1]}`] = 1
			end
		end
	end

	return map
end

const function predict_wax_text(file: any): string
	const wax_count = file:GetWaxUseCount()
	const cache_key = `{file:ToUniqueTag()}_{wax_count}_{file:GetSeed()}`
	const cached = prediction_cache[cache_key]
	if cached then
		return cached
	end

	const quality = file:GetQuality() or 0.5
	const lines = {
		string.format("Real Potential: %.2f / 5 (%.1f%%)", quality * 5, quality * 100),
		`Waxes Used: {wax_count} / {BeequipFile.MAX_WAXES}`,
	}

	if wax_count >= BeequipFile.MAX_WAXES then
		table.insert(lines, "\nNo wax slots remaining.")
		const result = table.concat(lines, "\n")
		prediction_cache[cache_key] = result
		return result
	end

	const base_b, base_h, base_a = file:GenerateModifiers()
	const base_map = summarize_mods(base_b, base_h, base_a)

	for _, wax in SIM_WAXES do
		const hit_counts: { [string]: number } = {}
		local hive_hits = 0

		for offset = 1, WAX_SAMPLES do
			const clone = file:Clone()
			clone:AppendWaxHistory({ wax.ID, true, offset })
			const b, h, a = clone:GenerateModifiers()
			const next_map = summarize_mods(b, h, a)

			local gained_hive = false
			for key, val in next_map do
				const prev = base_map[key] or 0
				if val > prev + 1e-6 then
					hit_counts[key] = (hit_counts[key] or 0) + 1
					if string.sub(key, 1, 6) == "[Hive]" or string.sub(key, 1, 9) == "[Ability]" then
						gained_hive = true
					end
				end
			end

			if gained_hive then
				hive_hits += 1
			end
		end

		const sorted: { { Key: string, Count: number } } = {}
		for key, count in hit_counts do
			table.insert(sorted, { Key = key, Count = count })
		end
		table.sort(sorted, function(a: { Key: string, Count: number }, b: { Key: string, Count: number })
			return if a.Count == b.Count then a.Key < b.Key else a.Count > b.Count
		end)

		table.insert(lines, `\n{wax.Name} ({wax.Chance}):`)
		if #sorted == 0 then
			table.insert(lines, "  No upgrades available")
		else
			if hive_hits > 0 then
				const pct = math.floor(hive_hits / WAX_SAMPLES * 100 + 0.5)
				table.insert(lines, `  * Hive/Ability Hit: {pct}% ({hive_hits}/{WAX_SAMPLES})`)
			end

			for i = 1, math.min(4, #sorted) do
				const entry = sorted[i]
				const pct = math.floor(entry.Count / WAX_SAMPLES * 100 + 0.5)
				table.insert(lines, `  - {entry.Key}: {pct}%`)
			end
		end
	end

	const result = table.concat(lines, "\n")
	prediction_cache[cache_key] = result
	return result
end

const function update_predictor_panel(inspector: any)
	const menu = inspector and inspector.Menu
	const frame = if menu then menu.Frame else nil
	if not frame then
		return
	end

	const existing = frame:FindFirstChild("AtlasWaxPredictor")
	const file = inspector.BeequipFile

	if not StateConfig.bq_wax_predictor or not file then
		if existing then
			existing:Destroy()
		end
		return
	end

	local panel: Frame
	local body: TextLabel

	if existing and existing:IsA("Frame") then
		panel = existing
		body = panel:FindFirstChild("Body") :: TextLabel
	else
		panel = Instance.new("Frame")
		panel.Name = "AtlasWaxPredictor"
		panel.BackgroundColor3 = Color3.fromRGB(28, 32, 38)
		panel.BorderSizePixel = 0
		panel.Position = UDim2.new(1, 10, 0, 0)
		panel.Size = UDim2.fromOffset(245, 310)
		panel.ZIndex = 8
		panel.Parent = frame

		const corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 8)
		corner.Parent = panel

		const stroke = Instance.new("UIStroke")
		stroke.Color = Color3.fromRGB(90, 145, 125)
		stroke.Thickness = 2
		stroke.Parent = panel

		const title = Instance.new("TextLabel")
		title.Name = "Title"
		title.BackgroundColor3 = Color3.fromRGB(45, 85, 72)
		title.BorderSizePixel = 0
		title.Font = Enum.Font.Highway
		title.Text = "Wax Predictor"
		title.TextColor3 = Color3.new(1, 1, 1)
		title.TextSize = 18
		title.Size = UDim2.new(1, 0, 0, 28)
		title.ZIndex = 9
		title.Parent = panel

		const title_corner = Instance.new("UICorner")
		title_corner.CornerRadius = UDim.new(0, 8)
		title_corner.Parent = title

		body = Instance.new("TextLabel")
		body.Name = "Body"
		body.BackgroundTransparency = 1
		body.Font = Enum.Font.Code
		body.TextColor3 = Color3.fromRGB(235, 240, 245)
		body.TextSize = 13
		body.TextWrapped = true
		body.TextXAlignment = Enum.TextXAlignment.Left
		body.TextYAlignment = Enum.TextYAlignment.Top
		body.Position = UDim2.fromOffset(8, 34)
		body.Size = UDim2.new(1, -16, 1, -42)
		body.ZIndex = 9
		body.Parent = panel
	end

	const ok, text = pcall(predict_wax_text, file)
	if ok and body then
		body.Text = text
	end
end

const function apply_inspector_visuals(inspector: any)
	if not inspector or not inspector.BeequipFile then
		return
	end

	const file = inspector.BeequipFile
	const box = inspector.GeneralInfoGuiBox
	const quality_box = if box then box:FindFirstChild("BoxQuality") else nil
	const label = if quality_box then quality_box:FindFirstChild("TextLabel") else nil

	if label and label:IsA("TextLabel") then
		const quality = file:GetQuality() or 0.5
		const stars = format_stars(get_stars(quality))

		if StateConfig.bq_real_pot then
			label.TextScaled = true
			label.Text = string.format("%s\n%.2f / 5 (%.1f%%)", stars, quality * 5, quality * 100)
		else
			label.TextScaled = false
			label.Text = stars
		end
	end

	update_predictor_panel(inspector)
end

const function InitInspectorHooks()
	if inspector_hooked or not BeequipInspector then
		return
	end
	inspector_hooked = true

	const orig_set: ((...any) -> ...any)? = if type(BeequipInspector.SetBeequipFile) == "function"
		then BeequipInspector.SetBeequipFile
		else nil
	if orig_set then
		BeequipInspector.SetBeequipFile = function(self: any, file: any, ...: any)
			const res = orig_set(self, file, ...)
			last_inspector = self
			pcall(apply_inspector_visuals, self)
			return res
		end
	end

	const orig_open: ((...any) -> ...any)? = if type(BeequipInspector.Open) == "function"
		then BeequipInspector.Open
		else nil
	if orig_open then
		BeequipInspector.Open = function(self: any, ...: any)
			const res = orig_open(self, ...)
			last_inspector = self
			pcall(apply_inspector_visuals, self)
			return res
		end
	end
end

const function RefreshInspector()
	InitInspectorHooks()
	if last_inspector then
		pcall(apply_inspector_visuals, last_inspector)
	end
end

const function DeleteConfigured(context: Types.Context, data: Types.ClientStatCache): number
	const bq_data = data.Beequips
	if not bq_data then
		return 0
	end

	const delete_list = Config.Values.bqs_del
	if type(delete_list) ~= "table" or not next(delete_list) then
		return 0
	end

	const max_stars_val = Config.Values.bq_del_max_stars
	const max_stars = if type(max_stars_val) == "number" then max_stars_val else 3
	const unwaxed_only = Config.Values.bq_del_unwaxed ~= false

	const to_delete: { { IDs: { number }, Name: string, Stars: number } } = {}

	const function check_file(raw: any, ids_override: { number }?)
		if type(raw) ~= "table" then
			return
		end

		const file = BeequipFile.FromData(raw)
		const bq_type = file.T
		if not bq_type or not delete_list[bq_type] then
			return
		end

		const def = BeequipTypes[bq_type]
		if not def or def.Permanent then
			return
		end

		if unwaxed_only and file:GetWaxUseCount() > 0 then
			return
		end

		const stars = get_stars(file:GetQuality())
		if stars > max_stars then
			return
		end

		const ids = ids_override or file.IDs
		if type(ids) == "table" then
			table.insert(to_delete, { IDs = ids, Name = def.DisplayName or bq_type, Stars = stars })
		end
	end

	for _, key in { "Inbox", "Storage" } do
		const list = (bq_data :: any)[key]
		if type(list) == "table" then
			for _, raw in list do
				check_file(raw)
			end
		end
	end

	if type(bq_data.Case) == "table" then
		for _, entry_raw in bq_data.Case do
			const entry = BeequipCaseEntry.FromData(entry_raw)
			if entry:IsEquipped() then
				continue
			end

			const file = entry:FetchBeequip(data, false)
			if file then
				check_file(file, entry.IDs)
			end
		end
	end

	if #to_delete == 0 then
		return 0
	end

	const console = assert(State.Console)
	local deleted = 0

	for _, item in to_delete do
		if context.Cancelled then
			break
		end

		console.Log(`Deleting Beequip: {item.Name} ({item.Stars}★)`)
		Remotes.Event.BeequipEvent("Discard", { BeequipIDs = item.IDs })
		deleted += 1

		WaitWhile(function()
			return not context.Cancelled
		end, 0.35)
	end

	return deleted
end

return {
	InitInspectorHooks = InitInspectorHooks,
	RefreshInspector = RefreshInspector,
	DeleteConfigured = DeleteConfigured,
}
