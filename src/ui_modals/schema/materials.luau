const Types = require("@s/types")
const UI = require("@s/ui_schema/builder")
const Materials = require("@s/features/materials")

const passives = {
	{ Suffix = "pop", Name = "Pop Star" },
	{ Suffix = "scorch", Name = "Scorching Star" },
	{ Suffix = "gummy", Name = "Gummy Star" },
}

const folders: { Types.SchemaFolder } = {}

for _, material in Materials.List do
	const name = material.Name
	const prefix = Materials.ConfigPrefix(name)
	const unit = if material.Seconds then "secs" else "mins"

	const controls: { Types.SchemaItem? } = {
		UI.Switch(name, prefix, false),
		UI.Slider(
			`Interval ({unit})`,
			prefix .. "_interval",
			material.Seconds or 1,
			material.MaxInterval or 60,
			material.DefaultInterval,
			{
				Scale = true,
			}
		),
		UI.Switch("Use After Interval", prefix .. "_after_interval", false, {
			Tooltip = "Uses this material automatically whenever the interval has elapsed.",
		}),
	}

	if name == "Stinger" then
		-- stylua: ignore start
		table.insert(controls, UI.Switch("Auto Star Saw", prefix .. "_star_saw", false, {
			Tooltip = "Summons Star Saw in fields by tracking its live 30s timer & 0/3..2/3 counter — never overwrites an active Saw or wastes Stingers outside fields.",
		}))
		table.insert(controls, UI.Switch("Only During SSA Passive", prefix .. "_star_saw_ssa", false, {
			Indent = true,
			Tooltip = "Only summons Star Saw while Pop, Scorching, or Gummy Star has enough time left (>=12s, or >=4s when 2/3 free refund).",
		}))
		-- stylua: ignore end
	else
		for _, passive in passives do
			table.insert(controls, UI.Switch("Use When " .. passive.Name, `{prefix}_{passive.Suffix}`, false))
		end
	end

	table.insert(folders, UI.Folder(name, controls))
end

return UI.Tab("Materials", "", folders)
