const Types = require("@s/types")
const State = require("@s/state")
const StateConfig = require("@s/core/config").Values
const FindField = require("@s/movement/field").Find

const Remotes = require("@s/remotes")
const GetBuffInfo = Remotes.GetBuffInfo

export type Material =
	"Gumdrops"
	| "Stinger"
	| "Enzymes"
	| "Glue"
	| "Oil"
	| "Snowflake"
	| "Blue Extract"
	| "Red Extract"
	| "Jelly Beans"
	| "Cloud Vial"
	| "Glitter"
	| "Tropical Drink"
	| "Purple Potion"
	| "Super Smoothie"

type MaterialData = {
	Name: Material,
	DefaultInterval: number, -- minutes (or seconds when Seconds is set)
	Seconds: number?, -- minimum slider value in seconds
	MaxInterval: number?, -- maximum slider value (defaults to 60)
	MinCooldown: number, -- real BSS server cooldown in seconds
	RequiresField: boolean?,
}

const List: { MaterialData } = {
	{ Name = "Gumdrops", DefaultInterval = 2, Seconds = 2, MinCooldown = 2, RequiresField = true },
	{ Name = "Stinger", DefaultInterval = 30, Seconds = 10, MinCooldown = 10 },
	{ Name = "Enzymes", DefaultInterval = 10, MinCooldown = 1 },
	{ Name = "Glue", DefaultInterval = 10, MinCooldown = 1 },
	{ Name = "Oil", DefaultInterval = 10, MinCooldown = 1 },
	{ Name = "Snowflake", DefaultInterval = 3, Seconds = 3, MinCooldown = 3 },
	{ Name = "Blue Extract", DefaultInterval = 10, MinCooldown = 1 },
	{ Name = "Red Extract", DefaultInterval = 10, MinCooldown = 1 },
	{
		Name = "Jelly Beans",
		DefaultInterval = 30,
		Seconds = 30,
		MaxInterval = 300,
		MinCooldown = 30,
		RequiresField = true,
	},
	{ Name = "Cloud Vial", DefaultInterval = 3, MinCooldown = 1, RequiresField = true },
	{ Name = "Glitter", DefaultInterval = 15, MinCooldown = 905, RequiresField = true },
	{ Name = "Tropical Drink", DefaultInterval = 10, MinCooldown = 1 },
	{ Name = "Purple Potion", DefaultInterval = 15, MinCooldown = 1 },
	{ Name = "Super Smoothie", DefaultInterval = 20, MinCooldown = 1 },
}

const OVERRIDDEN_BY: { read [Material]: { string }? } = {
	["Red Extract"] = { "Purple Potion", "Super Smoothie" },
	["Blue Extract"] = { "Purple Potion", "Super Smoothie" },
	Glue = { "Purple Potion", "Super Smoothie" },
	Enzymes = { "Super Smoothie" },
	Oil = { "Super Smoothie" },
	["Tropical Drink"] = { "Super Smoothie" },
	["Purple Potion"] = { "Super Smoothie" },
}

const NON_FARM_TASK1: { read [string]: boolean? } = {
	menus = true,
	hive = true,
	amulet = true,
	toys = true,
	dapper_shop = true,
	nectar_condenser = true,
	stacker = true,
	boosters = true,
	claim_quests = true,
	hidden_stickers = true,
	planters = true,
	progression = true,
	king_beetle = true,
	tunnel_bear = true,
	ant_challenge = true,
}

const NON_FARM_TASK2: { read [string]: boolean? } = {
	convert = true,
	mask = true,
	move_to_field = true,
}

const function EggType(name: Material): string
	return (string.gsub(name, " ", ""))
end

const function ConfigPrefix(name: Material): string
	return "materials_" .. string.lower(EggType(name))
end

const materials = {}
for i, material in List do
	const prefix = ConfigPrefix(material.Name)

	materials[i] = {
		Name = material.Name,
		EggType = EggType(material.Name),
		Seconds = if material.Seconds then 1 else 60,
		DefaultInterval = material.DefaultInterval,
		MinCooldown = material.MinCooldown,
		RequiresField = material.RequiresField == true,

		Enabled = prefix,
		Interval = prefix .. "_interval",
		UseAfterInterval = prefix .. "_after_interval",

		StarSaw = prefix .. "_star_saw",
		StarSawSSA = prefix .. "_star_saw_ssa",
		Pop = prefix .. "_pop",
		Scorch = prefix .. "_scorch",
		Gummy = prefix .. "_gummy",
	}
end

const last_attempt: { [string]: number? } = {}

const function is_overridden(name: Material): boolean
	const overrides = OVERRIDDEN_BY[name]
	if overrides then
		for _, stronger in overrides do
			if GetBuffInfo(stronger) ~= nil then
				return true
			end
		end
	end

	return false
end

const function has_item_buff(name: Material): boolean
	if is_overridden(name) then
		return true
	end

	if name == "Cloud Vial" then
		return GetBuffInfo("Cloud Boost") ~= nil or GetBuffInfo("Cloud Boost+") ~= nil
	elseif name == "Snowflake" then
		return GetBuffInfo("Cool Breeze") ~= nil
	elseif name == "Glitter" then
		return false
	end

	return GetBuffInfo(name) ~= nil
end

const function is_smart_farm_ready(physical_field: string?): boolean
	const target_field = StateConfig.field
	if type(target_field) ~= "string" or target_field == "" then
		return false
	end

	if physical_field ~= target_field or State.FieldName ~= target_field then
		return false
	end

	const t2 = State.Task2
	if t2 and NON_FARM_TASK2[t2.Name] then
		return false
	end

	const t1 = State.Task1
	if t1 and NON_FARM_TASK1[t1.Name] then
		return false
	end

	return true
end

const function attempt_throttle(name: Material): number
	if name == "Gumdrops" then
		return 2.5
	elseif name == "Snowflake" then
		return 3
	end

	return 4
end

type Options = {
	Skip: boolean?,
	Gumdrops: boolean?,
	Stingers: boolean?,
	Enzymes: boolean?,
	Oil: boolean?,
	StarSaw: boolean?,
	MaxPerPass: number?,
}

const function Run(
	_context: Types.Context?,
	options: Options?,
	cache: Types.ClientStatCache?,
	_digital: boolean?
): boolean
	if not State.Active or State.Humanoid.Health <= 0 then
		return true
	end

	const data = cache or Remotes.Cache()
	const times = data.PlayerActiveTimes

	const physical_field = FindField(State.Root.Position)
	const smart_ok = if StateConfig.materials_smart == true then is_smart_farm_ready(physical_field) else true
	const use_config = StateConfig.materials == true and not (options and options.Skip) and smart_ok
	const has_star_saw = data.Abilities and data.Abilities["Star Saw"] ~= nil

	const now = workspace:GetServerTimeNow()
	const clock_now = os.clock()
	const max_per_pass = if options then options.MaxPerPass else nil
	local used_count = 0
	local pop: boolean?, scorch: boolean?, gummy: boolean?

	for _, material in materials do
		if (data.Eggs[material.EggType] or 0) <= 0 then
			continue
		end

		const name = material.Name
		const prev_try = last_attempt[name]
		if prev_try and clock_now - prev_try < attempt_throttle(name) then
			continue
		end

		const last = times[name]
		const elapsed = if last then now - last else math.huge
		local use = false

		if name == "Gumdrops" and elapsed > 2.5 then
			use = ((options and options.Gumdrops) or GetBuffInfo("Unlimited Gumdrops") ~= nil) and physical_field ~= nil
		elseif name == "Stinger" and options then
			use = (options.Stingers and elapsed > 29) or (options.StarSaw and has_star_saw and elapsed > 10)
		elseif name == "Enzymes" and options then
			use = options.Enzymes and elapsed > 600 and not is_overridden(name)
		elseif name == "Oil" and options then
			use = options.Oil and elapsed > 600 and not is_overridden(name)
		end

		if not use and use_config and StateConfig[material.Enabled] == true then
			if material.RequiresField and physical_field == nil then
				continue
			end

			if is_overridden(name) then
				continue
			end

			const saved = StateConfig[material.Interval]
			const interval = if type(saved) == "number" then saved else material.DefaultInterval
			const min_cd = if name == "Stinger" and not has_star_saw then 30 else material.MinCooldown
			const interval_seconds = math.max(interval * material.Seconds, min_cd)

			if StateConfig[material.UseAfterInterval] == true and elapsed >= interval_seconds then
				use = true
			end

			-- stylua: ignore start
			const star_saw = name == "Stinger" and has_star_saw
				and StateConfig[material.StarSaw] == true
			const star_saw_ssa = star_saw and StateConfig[material.StarSawSSA] == true
			-- stylua: ignore end

			if not use and star_saw and not star_saw_ssa and elapsed >= 10 then
				use = true
			end

			const when_pop = StateConfig[material.Pop] == true
			const when_scorch = StateConfig[material.Scorch] == true
			const when_gummy = StateConfig[material.Gummy] == true

			if
				not use
				and elapsed >= (if star_saw_ssa then 10 else interval_seconds)
				and (star_saw_ssa or when_pop or when_scorch or when_gummy)
			then
				if pop == nil then
					pop = GetBuffInfo("Pop Star Aura") ~= nil
					scorch = GetBuffInfo("Scorching Star Aura") ~= nil
					gummy = GetBuffInfo("Gummy Star Aura") ~= nil
				end

				if star_saw_ssa then
					use = pop or scorch or gummy
				elseif (when_pop and pop) or (when_scorch and scorch) or (when_gummy and gummy) then
					use = not has_item_buff(name)
				end
			end
		end

		if use then
			const console = assert(State.Console)
			console.Log("Using material:", name)

			last_attempt[name] = clock_now
			Remotes.Event.PlayerActivesCommand({ Name = name })
			used_count += 1

			if max_per_pass and used_count >= max_per_pass then
				break
			end
		end
	end

	return true
end

return {
	List = List,
	EggType = EggType,
	ConfigPrefix = ConfigPrefix,
	Run = Run,
}
