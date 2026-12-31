const Types = require("@s/types")
const UI = require("@s/ui_schema/builder")
const RBC = require("@s/features/rbc")

const material_folders: { Types.SchemaFolder } = {}

for _, mat in RBC.MaterialList do
	const prefix = "rbc_mat_" .. string.lower(mat.EggKey)
	table.insert(
		material_folders,
		UI.Folder(mat.Name, {
			UI.Switch(mat.Name, prefix, false),
			UI.Slider("Minimum Round", prefix .. "_round", 1, 25, mat.DefaultMinRound, { Scale = true }),
		})
	)
end

table.insert(
	material_folders,
	UI.Folder("RBC Custom Lists", {
		UI.Dropdown("Custom Upgrades", "rbc_custom_upgrades", {}, nil, { Multiple = true }),
		UI.Dropdown("Bee Priority", "rbc_bee_priority", {}, nil, { Multiple = true }),
	})
)

return UI.Tab("RBC Config", "", material_folders)
