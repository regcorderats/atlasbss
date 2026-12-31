const UI = require("@s/ui_schema/builder")
const Defaults = require("@s/utils/constants/puff_loot").Defaults

return UI.Tab("Puffshroom Loot", "", {
	UI.Folder("Puffshroom Loot", {
		UI.Dropdown("Puffshroom Loot Items", "puffs_loot_items", {}, Defaults, { Multiple = true }),
	}),
})
