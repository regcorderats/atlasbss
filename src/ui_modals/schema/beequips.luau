const UI = require("@s/ui_schema/builder")

return UI.Tab("Beequips", "", {
	UI.Folder("Beequips", {
		UI.Dropdown("Beequips To Buy", "bqs_buy", {}, nil, { Multiple = true }),
		UI.Dropdown("Beequips To Delete", "bqs_del", {}, nil, { Multiple = true }),
		UI.Slider("Max Stars To Delete", "bq_del_max_stars", 1, 5, 3),
		UI.Switch("Only Delete Unwaxed", "bq_del_unwaxed", true),
	}),
})
