const UI = require("@s/ui_schema/builder")
const Default = require("@s/utils/convert_priorities").Default

return UI.Tab("Convert Priorities", "", {
	UI.Folder("Convert Priorities", {
		UI.TextBox("Convert Priorities", "convert_priorities", Default),
	}),
})
