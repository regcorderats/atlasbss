const Types = require("@s/types")
const Config = require("@s/core/config")
const BeequipTypes = require("@s/remotes").BeequipTypes

const Utils = require("@s/library/utils")
const CreateModal = require("@s/library/elements/modal")
const CreateDropdown = require("@s/library/elements/dropdown")
const CreateSlider = require("@s/library/elements/slider")
const CreateSwitch = require("@s/library/elements/switch")

const Services = require("@s/services")
const TextService = Services.TextService
const TweenService = Services.TweenService
const GuiService = Services.GuiService

const CELL_GAP = 4
const ICON_SIZE = UDim2.fromScale(1, 1)
const HOVER_SIZE = UDim2.fromScale(1.3, 1.3)
local next_filter_id = 0
const modal_instances: { [string]: Frame? } = {}

type Tile = {
	Button: ImageButton,
	Icon: ImageLabel,
	Check: TextLabel,

	Name: string,
	DisplayName: string,
	SearchName: string,
	Tooltip: string,
}

const function set_value(id: string, value: Types.ConfigValue, silent: boolean?)
	Config.Set(id, value, silent)
end

return function(library: Types.UI, mode: "buy" | "del")
	const modal_instance = modal_instances[mode]
	if modal_instance then
		modal_instance:Destroy()
		modal_instances[mode] = nil
		return
	end

	const buying = mode == "buy"
	const id = if buying then "bqs_buy" else "bqs_del"

	const screen = library.Screen
	const title = if buying then "Beequips To Buy" else "Configure Beequip Delete"
	const modal = CreateModal(screen, library.Main, title)
	modal_instances[mode] = modal.Instance

	const box = modal.Box
	const search = box.TextBox

	const names: { string } = {}
	for name, def in BeequipTypes do
		if type(def) == "table" and not def.Permanent and not def.Test then
			table.insert(names, name)
		end
	end
	table.sort(names)

	const unsubscribes: { () -> () } = {}

	if not buying then
		const controls = Instance.new("Frame")
		controls.BackgroundTransparency = 1
		controls.Size = UDim2.new(1, -20, 0, 48)
		controls.LayoutOrder = 1
		Utils.AddListLayout(controls, 4)
		controls.Parent = box

		const saved_stars = Config.Values.bq_del_max_stars
		const initial_stars = if type(saved_stars) == "number" then saved_stars else 3
		const slider = CreateSlider(controls, "Max Stars To Delete", "bq_del_max_stars", 1, 5, initial_stars, set_value)
		slider.Size = UDim2.new(1, 0, 0, 20)

		const saved_unwaxed = Config.Values.bq_del_unwaxed
		const sw = CreateSwitch(controls, "Only Delete Unwaxed", "bq_del_unwaxed", saved_unwaxed ~= false, set_value)
		sw.Size = UDim2.new(1, 0, 0, 20)
	end

	const grid = Instance.new("Frame")
	grid.AutomaticSize = Enum.AutomaticSize.XY
	grid.BackgroundTransparency = 1
	grid.LayoutOrder = 3
	grid.Parent = box

	const layout = Instance.new("UIGridLayout")
	layout.CellSize = UDim2.fromOffset(52, 52)
	layout.CellPadding = UDim2.fromOffset(4, 4)
	layout.FillDirectionMaxCells = 12
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = grid

	const tooltip = Instance.new("TextLabel")
	tooltip.BackgroundColor3 = Color3.fromRGB(1, 1, 1)
	tooltip.BackgroundTransparency = 0.3
	tooltip.BorderSizePixel = 0
	tooltip.Font = Enum.Font.Highway
	tooltip.TextColor3 = Color3.new(1, 1, 1)
	tooltip.TextSize = 18
	tooltip.TextWrapped = true
	tooltip.Visible = false
	tooltip.ZIndex = 10
	Utils.AddCorner(tooltip, 4)
	Utils.AddPadding(tooltip, { Left = 5, Right = 5, Top = 3, Bottom = 3 })
	tooltip.Parent = screen

	const function hide_tooltip(tile: Tile)
		TweenService:Create(tile.Icon, Utils.Tween10, { Size = ICON_SIZE }):Play()
		tooltip.Visible = false
	end

	const function show_tooltip(tile: Tile)
		TweenService:Create(tile.Icon, Utils.Tween16, { Size = HOVER_SIZE }):Play()

		const size = TextService:GetTextSize(tile.Tooltip, tooltip.TextSize, tooltip.Font, Vector2.new(400, 200))
		tooltip.Size = UDim2.fromOffset(size.X + 10, size.Y + 6)

		const button = tile.Button
		const inset = GuiService:GetGuiInset()
		const position = button.AbsolutePosition + inset

		tooltip.Position = UDim2.fromOffset(
			position.X + button.AbsoluteSize.X / 2 - tooltip.Size.X.Offset / 2,
			position.Y - tooltip.Size.Y.Offset - CELL_GAP
		)

		tooltip.Text = tile.Tooltip
		tooltip.Visible = true
	end

	const tiles: { [string]: Tile } = {}
	local filter = "All"

	const function update()
		const enabled = Config.Values[id]
		if type(enabled) ~= "table" then
			return
		end

		const query = string.lower(search.Text)

		for _, tile in tiles do
			const checked = enabled[tile.Name] == true
			const matches = string.find(tile.SearchName, query, 1, true) ~= nil
			const visible = matches
				and (filter == "All" or filter == "Enabled" and checked or filter == "Disabled" and not checked)

			tile.Check.Visible = checked
			tile.Button.Visible = visible
		end
	end

	next_filter_id += 1
	const filter_id = `beequip_modal_filter_{next_filter_id}`

	CreateDropdown(box, "Filter", filter_id, { "All", "Enabled", "Disabled" }, filter, function(_, value)
		if type(value) == "string" then
			filter = value
			box.CanvasPosition = Vector2.zero
			update()
		end
	end, { Width = 150 })

	for index, name in names do
		const data = BeequipTypes[name]
		const display = data.DisplayName or name
		const rarity = data.Rarity or "Common"

		const button = Instance.new("ImageButton")
		button.BackgroundTransparency = 1
		button.LayoutOrder = index

		const icon = Instance.new("ImageLabel")
		icon.AnchorPoint = Vector2.new(0.5, 0.5)
		icon.BackgroundTransparency = 1
		icon.Image = data.Icon or ""
		icon.Position = UDim2.fromScale(0.5, 0.5)
		icon.Size = ICON_SIZE
		icon.Parent = button

		const check = Instance.new("TextLabel")
		check.AnchorPoint = Vector2.new(1, 1)
		check.BackgroundTransparency = 1
		check.TextScaled = true
		check.Text = "✅"
		check.Position = UDim2.fromScale(1, 1)
		check.Size = UDim2.fromScale(0.3, 0.3)
		check.ZIndex = 2
		check.Parent = button

		const tip = if data.Beesmas then `{display}\n{rarity} (Beesmas)` else `{display}\n{rarity}`
		const tile: Tile = {
			Button = button,
			Icon = icon,
			Check = check,
			Name = name,
			DisplayName = display,
			SearchName = string.lower(display) .. " " .. string.lower(name),
			Tooltip = tip,
		}

		tiles[name] = tile
		button.Parent = grid

		button.MouseEnter:Connect(function()
			show_tooltip(tile)
		end)

		button.MouseLeave:Connect(function()
			hide_tooltip(tile)
		end)

		button.Activated:Connect(function()
			const enabled = Config.Values[id]
			const value = if type(enabled) == "table" then table.clone(enabled) else {}
			value[name] = not value[name] or nil
			Config.Set(id, value)
		end)
	end

	search:GetPropertyChangedSignal("Text"):Connect(function()
		box.CanvasPosition = Vector2.zero
		update()
	end)

	table.insert(unsubscribes, Config.Subscribe(id, update))
	update()

	modal.Instance.Destroying:Once(function()
		modal_instances[mode] = nil
		for _, unsub in unsubscribes do
			unsub()
		end
		tooltip:Destroy()
	end)
end
