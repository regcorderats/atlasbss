const Types = require("@s/types")
const Config = require("@s/core/config")

const ShowIf = require("@s/library/show_if")
const Utils = require("@s/library/utils")
const EggTypes = require("@s/services").ReplicatedStorage.EggTypes

const CreateButton = require("@s/library/elements/button")
const CreateModal = require("@s/library/elements/modal")
const CreateFolder = require("@s/library/elements/folder")
const CreateSwitch = require("@s/library/elements/switch")

const PuffLoot = require("@s/utils/constants/puff_loot")

local modal_instance: Frame?

const function create_buttons(parent: Instance, items: { PuffLoot.PuffLootItem })
	const row = Instance.new("Frame")
	row.BackgroundTransparency = 1
	row.Size = UDim2.new(1, 0, 0, 20)
	Utils.AddListLayout(row, 4).FillDirection = Enum.FillDirection.Horizontal
	row.Parent = parent

	const function add(title: string, get_value: (default: boolean?) -> boolean?)
		CreateButton(row, title).Activated:Connect(function()
			const updated = table.clone(Config.State.puffs_loot_items)

			for _, item in items do
				updated[item.Key] = get_value(item.Default)
			end

			Config.Set("puffs_loot_items", updated)
		end)
	end

	-- stylua: ignore start
	add("Enable All", function() return true end)
	add("Disable All", function() return nil end)
	add("Reset", function(default) return default end)
	-- stylua: ignore end
end

return function(library: Types.UI)
	if modal_instance then
		modal_instance:Destroy()
		modal_instance = nil
		return
	end

	const saved = Config.State.puffs_loot_items
	const modal = CreateModal(library.Screen, library.Main, "Puffshroom Loot", Vector2.new(270, 200))
	modal_instance = modal.Instance

	const box = modal.Box
	const search = box.TextBox

	const switches: { [GuiObject]: string } = {}
	const updates: { [string]: (Types.ConfigValue) -> () } = {}

	for _, group in PuffLoot.Groups do
		const folder = CreateFolder(nil, group.Title, box, nil, { Enabled = true })
		folder.Instance.BackgroundColor3 = Utils.ModalTabsBackColor
		create_buttons(folder.Box, group.Items)

		for _, item in group.Items do
			const key = item.Key
			const id = `puffs_loot_items_{key}`
			const enabled = type(saved) == "table" and saved[key] == true

			const switch = CreateSwitch(folder.Box, item.Name, id, enabled, function(_id, value)
				const updated = table.clone(Config.State.puffs_loot_items)
				updated[key] = if value then true else nil
				Config.Set("puffs_loot_items", updated)
			end)

			const decal = EggTypes:FindFirstChild(key .. "Icon")
			if decal and decal:IsA("Decal") then
				const icon = Instance.new("ImageLabel")
				icon.BackgroundTransparency = 1
				icon.Image = decal.Texture
				icon.Position = UDim2.fromOffset(25, 0)
				icon.Size = UDim2.fromOffset(20, 20)
				icon.Parent = switch

				const label = switch.TextButton.TextLabel
				label.Position = UDim2.fromOffset(50, 0)
			end

			const update_ev = Config.GetUpdateEvent(id)
			if update_ev then
				updates[key] = update_ev
			end
			switches[switch] = string.lower(item.Name)
		end
	end

	search:GetPropertyChangedSignal("Text"):Connect(function()
		const text = string.lower(search.Text)

		for switch, name in switches do
			ShowIf.SetVisible(switch, string.find(name, text, 1, true) ~= nil, false)
		end
	end)

	const unsubscribe = Config.Subscribe("puffs_loot_items", function(value)
		if type(value) == "table" then
			for key, update in updates do
				update(value[key] == true)
			end
		end
	end)

	modal.Instance.Destroying:Once(function()
		modal_instance = nil
		unsubscribe()
	end)
end
