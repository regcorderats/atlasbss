const Types = require("@s/types")
const State = require("@s/state")
const StateConfig = require("@s/core/config").Values
const FindField = require("@s/movement/field").Find

const Remotes = require("@s/remotes")
const GetBuffInfo = Remotes.GetBuffInfo
const GetBuffTile = Remotes.GetBuffTile
const Tracker = require("@s/features/tracker")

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

-- Explicit allowlist of normal autofarming main tasks for Smart Use Material.
-- Blocks RBC, quests, bosses, mobs, sprouts, puffshrooms, badges, planters, toys, etc.
-- even when the player happens to stand on their selected Autofarm field.
const ALLOWED_SMART_FARM_TASK1: { read [string]: boolean? } = {
	set_field = true,
	field_boost = true,
	field_winds = true,
	guiding = true,
	gummy_beacon = true,
	planter_field = true,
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
local last_stinger_send = 0
local last_stinger_seen_ts: number? = nil
local last_saw_trigger_send = 0

const STAR_SAW_DURATION = 30
const STAR_SAW_STEP_CD = 1.35
const STAR_SAW_FINAL_LEAD = 1.2
const STAR_SAW_STEP_LEAD = 1.4
const STAR_SAW_SSA_MIN_REM = 12
const STAR_SAW_SSA_FREE_MIN_REM = 4

const function get_buff_remaining(name: string, server_now: number): number
	const tile = GetBuffTile(name)
	if not tile or type(tile.TimerStart) ~= "number" or type(tile.TimerDur) ~= "number" then
		return 0
	end
	return math.max(0, tile.TimerStart + tile.TimerDur - server_now)
end

const function get_star_saw_state(data: Types.ClientStatCache, server_now: number): (number, number)
	const live_prog, live_rem = Tracker.GetStarSawState()
	const ab = data.Abilities and data.Abilities["Star Saw"]

	local prog = 0
	if live_prog ~= nil then
		prog = live_prog
	elseif ab and type(ab.TriggerValues) == "table" and type(ab.TriggerValues[1]) == "number" then
		prog = math.clamp(ab.TriggerValues[1], 0, 2)
	end

	local cache_rem = 0
	if ab and type(ab.UseTime) == "number" and ab.UseTime > 0 then
		cache_rem = math.clamp(STAR_SAW_DURATION - math.max(0, server_now - ab.UseTime), 0, STAR_SAW_DURATION)
	end

	return prog, math.max(live_rem, cache_rem)
end

const function should_use_star_saw(
	data: Types.ClientStatCache,
	stinger_count: number,
	server_now: number,
	clock_now: number,
	elapsed: number,
	last_server_ts: number?,
	only_during_ssa: boolean
): (boolean, number)
	const prog, saw_rem = get_star_saw_state(data, server_now)
	const needed = 3 - prog

	-- Never burn the last 1-2 Stingers if there aren't enough left to actually reach 3/3 and summon Star Saw
	if stinger_count < needed then
		return false, prog
	end

	-- Post-summon guard while server replicates UseTime / LocalFX.StarSaw
	if clock_now - last_saw_trigger_send < 3.5 then
		return false, prog
	end

	-- Respect BSS 1s Stinger cooldown and guard against lag double-sends before PlayerActiveTimes updates
	if elapsed < 1.25 then
		return false, prog
	end
	if last_stinger_send > 0 and last_server_ts == last_stinger_seen_ts and clock_now - last_stinger_send < 2.8 then
		return false, prog
	end

	-- Exact lead-time window before current Star Saw expires:
	-- 2/3 -> wait until <= 1.2s left (never overwrite active Saw!); 1/3 -> <= 2.6s; 0/3 -> <= 4.0s
	const trigger_window = STAR_SAW_FINAL_LEAD + (needed - 1) * STAR_SAW_STEP_LEAD
	if saw_rem > trigger_window then
		return false, prog
	end

	if only_during_ssa then
		const ssa_rem = math.max(
			get_buff_remaining("Pop Star Aura", server_now),
			get_buff_remaining("Scorching Star Aura", server_now),
			get_buff_remaining("Gummy Star Aura", server_now)
		)
		const min_ssa = if prog == 2 then STAR_SAW_SSA_FREE_MIN_REM else STAR_SAW_SSA_MIN_REM
		if ssa_rem < min_ssa then
			return false, prog
		end
	end

	return true, prog
end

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

const function is_in_rbc(data: Types.ClientStatCache): boolean
	const rc = data.RoboChallenges
	if rc and rc.ActiveChallenge ~= nil then
		return true
	end

	if Remotes.StatTools.CheckIfRoboBearChallengeIsActive(data) then
		return true
	end

	const t1 = State.Task1
	if t1 and (t1.Name == "rbc" or t1.Name == "rbc_start") then
		return true
	end

	const pending = State.RoboBearPendingUntil
	if pending and os.clock() < pending then
		return true
	end

	return false
end

const function is_rbc_round_running(data: Types.ClientStatCache): boolean
	const rc = data.RoboChallenges
	const ch = if rc then rc.ActiveChallenge else nil
	if not ch then
		return false
	end
	const state = ch.RoundState
	return state ~= nil and state ~= "Complete" and state ~= "Lost"
end

const function is_smart_farm_ready(physical_field: string?, data: Types.ClientStatCache, in_rbc: boolean): boolean
	const t2 = State.Task2
	if t2 and NON_FARM_TASK2[t2.Name] then
		return false
	end

	const t1 = State.Task1
	if in_rbc then
		-- Only reached when materials_in_rbc is explicitly enabled
		if not is_rbc_round_running(data) then
			return false
		end
		if not t1 or t1.Name ~= "rbc" then
			return false
		end
		return physical_field ~= nil and physical_field == State.FieldName
	end

	const target_field = StateConfig.field
	if type(target_field) ~= "string" or target_field == "" then
		return false
	end

	if physical_field ~= target_field or State.FieldName ~= target_field then
		return false
	end

	if not t1 or not ALLOWED_SMART_FARM_TASK1[t1.Name] then
		return false
	end

	return true
end

const function attempt_throttle(name: Material): number
	if name == "Stinger" then
		return STAR_SAW_STEP_CD
	elseif name == "Gumdrops" then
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
	const in_rbc = is_in_rbc(data)
	const rbc_ok = not in_rbc or StateConfig.materials_in_rbc == true
	const smart_ok = if StateConfig.materials_smart == true
		then is_smart_farm_ready(physical_field, data, in_rbc)
		else true
	const use_config = StateConfig.materials == true and not (options and options.Skip) and rbc_ok and smart_ok
	const has_star_saw = data.Abilities and data.Abilities["Star Saw"] ~= nil

	const now = workspace:GetServerTimeNow()
	const clock_now = os.clock()
	const max_per_pass = if options then options.MaxPerPass else nil
	local used_count = 0
	local pop: boolean?, scorch: boolean?, gummy: boolean?

	for _, material in materials do
		const item_count = data.Eggs[material.EggType] or 0
		if item_count <= 0 then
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
		local saw_prog_used: number? = nil

		if name == "Gumdrops" and elapsed > 2.5 then
			use = ((options and options.Gumdrops) or GetBuffInfo("Unlimited Gumdrops") ~= nil) and physical_field ~= nil
		elseif name == "Stinger" and options then
			if options.StarSaw and has_star_saw then
				const saw_ok, prog = should_use_star_saw(data, item_count, now, clock_now, elapsed, last, false)
				if saw_ok then
					use = true
					saw_prog_used = prog
				end
			end
			if not use and options.Stingers and elapsed > 29 then
				use = true
			end
		elseif name == "Enzymes" and options then
			use = options.Enzymes and elapsed > 600 and not is_overridden(name)
		elseif name == "Oil" and options then
			use = options.Oil and elapsed > 600 and not is_overridden(name)
		end

		if not use and use_config and StateConfig[material.Enabled] == true then
			-- When Smart Booster is active outside RBC, let Smart Booster own Glitter timing
			if name == "Glitter" and not in_rbc and StateConfig.boosters_smart == true then
				continue
			end

			if material.RequiresField and physical_field == nil then
				continue
			end

			if is_overridden(name) then
				continue
			end

			-- stylua: ignore start
			const star_saw = name == "Stinger" and has_star_saw
				and StateConfig[material.StarSaw] == true
			const star_saw_ssa = star_saw and StateConfig[material.StarSawSSA] == true
			-- stylua: ignore end

			const saved = StateConfig[material.Interval]
			const interval = if type(saved) == "number" then saved else material.DefaultInterval
			const min_cd = if name == "Stinger" and not has_star_saw then 30 else material.MinCooldown
			const interval_seconds = math.max(interval * material.Seconds, min_cd)

			-- When Auto Star Saw is enabled, let smart Star Saw timing own Stinger usage (prevents interval overlap/waste)
			if StateConfig[material.UseAfterInterval] == true and not star_saw and elapsed >= interval_seconds then
				if name ~= "Stinger" or physical_field ~= nil then
					use = true
				end
			end

			if not use and star_saw and physical_field ~= nil then
				const saw_ok, prog = should_use_star_saw(data, item_count, now, clock_now, elapsed, last, star_saw_ssa)
				if saw_ok then
					use = true
					saw_prog_used = prog
				end
			end

			const when_pop = StateConfig[material.Pop] == true
			const when_scorch = StateConfig[material.Scorch] == true
			const when_gummy = StateConfig[material.Gummy] == true

			if not use and elapsed >= interval_seconds and (when_pop or when_scorch or when_gummy) then
				if pop == nil then
					pop = GetBuffInfo("Pop Star Aura") ~= nil
					scorch = GetBuffInfo("Scorching Star Aura") ~= nil
					gummy = GetBuffInfo("Gummy Star Aura") ~= nil
				end

				if (when_pop and pop) or (when_scorch and scorch) or (when_gummy and gummy) then
					use = not has_item_buff(name)
				end
			end
		end

		if use then
			const console = assert(State.Console)
			console.Log("Using material:", name)

			last_attempt[name] = clock_now
			if name == "Stinger" then
				last_stinger_send = clock_now
				last_stinger_seen_ts = last
				if has_star_saw then
					const cur_prog = if saw_prog_used ~= nil
						then saw_prog_used
						else select(1, get_star_saw_state(data, now))
					if cur_prog >= 2 then
						last_saw_trigger_send = clock_now
					end
				end
			end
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
