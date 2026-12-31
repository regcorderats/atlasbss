const Types = require("@s/types")
const Config = require("@s/core/config")
const RBC = require("@s/features/rbc")
const Remotes = require("@s/remotes")
const EggTypes = require("@s/services").ReplicatedStorage.EggTypes

const Utils = require("@s/library/utils")
const CreateModal = require("@s/library/elements/modal")
const CreateSlider = require("@s/library/elements/slider")
const CreateSwitch = require("@s/library/elements/switch")
const ShowIf = require("@s/library/show_if")

const modal_instances: { [string]: Frame? } = {}

const function set_value(id: string, value: Types.ConfigValue, silent: boolean?)
	Config.Set(id, value, silent)
end

const function open_materials(library: Types.UI)
	const existing = modal_instances.materials
	if existing then
		existing:Destroy()
		modal_instances.materials = nil
		return
	end

	const modal = CreateModal(library.Screen, library.Main, "RBC Materials")
	modal_instances.materials = modal.Instance

	const box = modal.Box
	const search = box.TextBox
	const groups: { { Name: string, Frame: Frame } } = {}

	for _, mat in RBC.MaterialList do
		const prefix = "rbc_mat_" .. string.lower(mat.EggKey)
		const group = Instance.new("Frame")
		group.BackgroundTransparency = 1
		group.Size = UDim2.new(1, -20, 0, 46)
		Utils.AddListLayout(group, 4)
		group.Parent = box

		const sw = CreateSwitch(group, mat.Name, prefix, Config.Values[prefix] == true, set_value)
		sw.Size = UDim2.new(1, 0, 0, 20)

		const decal = EggTypes:FindFirstChild(mat.EggKey .. "Icon")
		if decal and decal:IsA("Decal") then
			const icon = Instance.new("ImageLabel")
			icon.BackgroundTransparency = 1
			icon.Image = decal.Texture
			icon.Position = UDim2.fromOffset(25, 0)
			icon.Size = UDim2.fromOffset(20, 20)
			icon.Parent = sw
			sw.TextButton.TextLabel.Position = UDim2.fromOffset(50, 0)
		end

		const saved_round = Config.Values[prefix .. "_round"]
		const init_round = if type(saved_round) == "number" then saved_round else mat.DefaultMinRound
		const sl = CreateSlider(group, "Minimum Round", prefix .. "_round", 1, 25, init_round, set_value, {
			Scale = true,
		})
		sl.Size = UDim2.new(1, 0, 0, 20)

		table.insert(groups, { Name = string.lower(mat.Name), Frame = group })
	end

	search:GetPropertyChangedSignal("Text"):Connect(function()
		const q = string.lower(search.Text)
		for _, g in groups do
			g.Frame.Visible = string.find(g.Name, q, 1, true) ~= nil
		end
	end)

	modal.Instance.Destroying:Once(function()
		modal_instances.materials = nil
	end)
end

type CheckItem = { Key: string, Label: string, Search: string }

const function open_checklist(
	library: Types.UI,
	mode: "upgrades" | "bees",
	title: string,
	config_id: string,
	items: { CheckItem }
)
	const existing = modal_instances[mode]
	if existing then
		existing:Destroy()
		modal_instances[mode] = nil
		return
	end

	const modal = CreateModal(library.Screen, library.Main, title)
	modal_instances[mode] = modal.Instance

	const box = modal.Box
	const search = box.TextBox
	const switches: { [GuiObject]: string } = {}
	const updates: { [string]: (Types.ConfigValue) -> () } = {}

	const saved = Config.Values[config_id]

	for _, item in items do
		const key = item.Key
		const item_id = `{config_id}_{key}`
		const checked = type(saved) == "table" and saved[key] == true

		const sw = CreateSwitch(box, item.Label, item_id, checked, function(_, val)
			const cur = Config.Values[config_id]
			const updated = if type(cur) == "table" then table.clone(cur) else {}
			updated[key] = if val then true else nil
			Config.Set(config_id, updated)
		end)
		sw.Size = UDim2.new(1, -20, 0, 20)

		switches[sw] = item.Search
		const update_ev = Config.GetUpdateEvent(item_id)
		if update_ev then
			updates[key] = update_ev
		end
	end

	search:GetPropertyChangedSignal("Text"):Connect(function()
		const q = string.lower(search.Text)
		for sw, text in switches do
			ShowIf.SetVisible(sw, string.find(text, q, 1, true) ~= nil, false)
		end
	end)

	const unsub = Config.Subscribe(config_id, function(val)
		if type(val) == "table" then
			for key, update in updates do
				update(val[key] == true)
			end
		end
	end)

	modal.Instance.Destroying:Once(function()
		modal_instances[mode] = nil
		unsub()
	end)
end

const function open_upgrades(library: Types.UI)
	const upgrades = Remotes.RBCUpgrades.GetUpgrades()
	const items: { CheckItem } = {}

	for name, def in upgrades do
		if type(def) == "table" then
			const rarity = def.Rarity or "Common"
			table.insert(items, {
				Key = name,
				Label = `[{rarity}] {name}`,
				Search = string.lower(name) .. " " .. string.lower(rarity),
			})
		end
	end

	table.sort(items, function(a: CheckItem, b: CheckItem)
		return a.Key < b.Key
	end)

	open_checklist(library, "upgrades", "RBC Custom Upgrades", "rbc_custom_upgrades", items)
end

const function open_bees(library: Types.UI)
	const ok, types_map = pcall(function()
		return Remotes.BeeTypes.GetTypes()
	end)
	const items: { CheckItem } = {}

	if ok and type(types_map) == "table" then
		for name, def in types_map do
			if type(def) == "table" then
				const rarity = def.Rarity or "Common"
				table.insert(items, {
					Key = name,
					Label = `{name} Bee ({rarity})`,
					Search = string.lower(name) .. " " .. string.lower(rarity),
				})
			end
		end
	end

	table.sort(items, function(a: CheckItem, b: CheckItem)
		return a.Key < b.Key
	end)

	open_checklist(library, "bees", "RBC Priority Bees", "rbc_bee_priority", items)
end

return {
	Materials = open_materials,
	Upgrades = open_upgrades,
	Bees = open_bees,
}
