const Types = require("@s/types")
const Manager = require("@s/core/manager")
const Config = require("@s/core/config")
const StateConfig = Config.State

const State = require("@s/state")
const Context = State.Context
const Items = require("@s/listeners/state").Items

const Services = require("@s/services")
const Player = Services.LocalPlayer
const Heartbeat = Services.RunService.Heartbeat

const Field = require("@s/movement/field")
const FieldNames = Field.FieldNames
const SetField = Field.Set
const FindField = Field.Find

const FieldAvailable = require("@s/features/field_available")
const Combat = require("@s/features/combat")
const Quests = require("@s/features/quests")
const StateQuests = Quests.State
const Movement = require("@s/movement")
const Move = Movement.Move
const FarmParticle = Movement.FarmParticle
const DistanceSq = require("@s/movement/walk").HorizontalDistanceSquared
const Farm = require("@s/tasks").Farm

type MobConfigKey = "ladybug" | "beetle" | "spider" | "mantis" | "scorpion" | "werewolf"
type MobSpawner = {
	read Spawner: string,
	read Field: string,
	read Config: MobConfigKey,
	read MonsterType: string,
	read Match: string,
}

type QuestMobNeed = {
	Any: boolean?,
	Fields: { [string]: boolean? },
}

const MOB_SPAWNERS: { MobSpawner } = {
	{
		Spawner = "MushroomBush",
		Field = "Mushroom Field",
		Config = "ladybug",
		MonsterType = "Ladybug",
		Match = "Ladybug",
	},
	{
		Spawner = "Ladybug Bush",
		Field = "Clover Field",
		Config = "ladybug",
		MonsterType = "Ladybug",
		Match = "Ladybug",
	},
	{
		Spawner = "Ladybug Bush 2",
		Field = "Strawberry Field",
		Config = "ladybug",
		MonsterType = "Ladybug",
		Match = "Ladybug",
	},
	{
		Spawner = "Ladybug Bush 3",
		Field = "Strawberry Field",
		Config = "ladybug",
		MonsterType = "Ladybug",
		Match = "Ladybug",
	},

	{
		Spawner = "Rhino Cave 1",
		Field = "Blue Flower Field",
		Config = "beetle",
		MonsterType = "Rhino Beetle",
		Match = "Rhino",
	},
	{
		Spawner = "Rhino Bush",
		Field = "Clover Field",
		Config = "beetle",
		MonsterType = "Rhino Beetle",
		Match = "Rhino",
	},
	{
		Spawner = "Rhino Cave 2",
		Field = "Bamboo Field",
		Config = "beetle",
		MonsterType = "Rhino Beetle",
		Match = "Rhino",
	},
	{
		Spawner = "Rhino Cave 3",
		Field = "Bamboo Field",
		Config = "beetle",
		MonsterType = "Rhino Beetle",
		Match = "Rhino",
	},
	{
		Spawner = "PineappleBeetle",
		Field = "Pineapple Patch",
		Config = "beetle",
		MonsterType = "Rhino Beetle",
		Match = "Rhino",
	},

	{ Spawner = "Spider Cave", Field = "Spider Field", Config = "spider", MonsterType = "Spider", Match = "Spider" },

	{
		Spawner = "PineappleMantis1",
		Field = "Pineapple Patch",
		Config = "mantis",
		MonsterType = "Mantis",
		Match = "Mantis",
	},
	{
		Spawner = "ForestMantis1",
		Field = "Pine Tree Forest",
		Config = "mantis",
		MonsterType = "Mantis",
		Match = "Mantis",
	},
	{
		Spawner = "ForestMantis2",
		Field = "Pine Tree Forest",
		Config = "mantis",
		MonsterType = "Mantis",
		Match = "Mantis",
	},

	{ Spawner = "RoseBush", Field = "Rose Field", Config = "scorpion", MonsterType = "Scorpion", Match = "Scorpion" },
	{ Spawner = "RoseBush2", Field = "Rose Field", Config = "scorpion", MonsterType = "Scorpion", Match = "Scorpion" },

	{
		Spawner = "WerewolfCave",
		Field = "Cactus Field",
		Config = "werewolf",
		MonsterType = "Werewolf",
		Match = "Werewolf",
	},
}

const CONFIG_KEYS = {
	"aphid",
	"ladybug",
	"beetle",
	"spider",
	"mantis",
	"scorpion",
	"werewolf",
}

const CHECK_INTERVAL = 1
const RETRY_COOLDOWN = 60
const FIGHT_TIMEOUT = 35
const SPAWN_TIMEOUT = 10
const APHID_TIMEOUT = 35

local next_check = 0
const retry_at: { [string]: number? } = {}

const function get_quest_mobs(): ({ [string]: QuestMobNeed }, boolean)
	const needed: { [string]: QuestMobNeed } = {}
	local need_aphid = false

	if not (StateConfig.quest_enabled and StateConfig.quest_mobs) then
		return needed, false
	end

	Quests.Refresh()
	for _, quest in StateQuests.Priority do
		if quest.Type ~= "Mob" or not quest.MonsterType then
			continue
		end

		const mtype = quest.MonsterType
		if mtype == "Aphid" then
			need_aphid = true
		end

		const existing = needed[mtype]
		const entry: QuestMobNeed = if existing then existing else { Any = nil, Fields = {} }
		needed[mtype] = entry

		if quest.Field then
			entry.Fields[quest.Field] = true
		else
			entry.Any = true
		end
	end

	return needed, need_aphid
end

const function is_quest_mob_entry(entry: MobSpawner, needed: { [string]: QuestMobNeed }): boolean
	const q = needed[entry.MonsterType]
	return q ~= nil and (q.Any == true or q.Fields[entry.Field] == true)
end

const function kill_aphid(quest_aphid: boolean?): boolean
	if not (StateConfig.aphid or quest_aphid) or not next(Items.Aphid) then
		return false
	end

	const player_pos = State.Root.Position
	local best_inst: Instance?
	local best_data: Types.AphidData?
	local best_dist = math.huge

	for inst, data in Items.Aphid do
		if not inst.Parent or not FieldNames[data.Field] or not FieldAvailable(data.Field) then
			continue
		end

		const d = DistanceSq(player_pos, data.Root.Position)
		if d < best_dist then
			best_inst = inst
			best_data = data
			best_dist = d
		end
	end

	const aphid = best_data
	if not best_inst or not aphid then
		return false
	end
	const console = assert(State.Console)
	console.Status(true, "Killing Aphid in", aphid.Field)
	SetField(aphid.Field)

	local last_pos = aphid.Root.Position
	const options: Types.Context = {
		SkipConvert = true,
		SkipSprinklers = true,
		SkipMask = true,
		SkipMats = true,
	}

	const end_time = os.clock() + APHID_TIMEOUT
	while
		State.Active
		and StateConfig.autofarm
		and (StateConfig.aphid or quest_aphid)
		and State.Humanoid.Health > 0
		and not Context.Cancelled
		and best_inst.Parent ~= nil
		and Items.Aphid[best_inst] ~= nil
		and os.clock() < end_time
	do
		if aphid.Root.Parent then
			last_pos = aphid.Root.Position
		end

		Farm(options)
		Heartbeat:Wait()
	end

	if not best_inst.Parent and State.Humanoid.Health > 0 and not Context.Cancelled then
		Combat.CollectLoot(last_pos, aphid.Field, 35, 4)
	end

	return true
end

const function is_mob_enabled(key: MobConfigKey): boolean
	return (StateConfig :: any)[key] == true
end

const function get_best_field(quest_mobs: { [string]: QuestMobNeed }): (string?, { MobSpawner }?, boolean)
	const now = os.clock()
	const by_field: { [string]: { MobSpawner } } = {}
	const field_has_quest: { [string]: boolean? } = {}

	for _, entry in MOB_SPAWNERS do
		const combat_on = is_mob_enabled(entry.Config)
		const quest_on = is_quest_mob_entry(entry, quest_mobs)
		if
			(not combat_on and not quest_on)
			or now < (retry_at[entry.Spawner] or 0)
			or not FieldNames[entry.Field]
			or not FieldAvailable(entry.Field)
			or not Combat.IsReady(entry.Spawner)
		then
			continue
		end

		local group = by_field[entry.Field]
		if not group then
			group = {}
			by_field[entry.Field] = group
		end
		table.insert(group, entry)
		if quest_on then
			field_has_quest[entry.Field] = true
		end
	end

	const player_pos = State.Root.Position
	local best_field: string?
	local best_entries: { MobSpawner }?
	local best_is_quest = false
	local best_dist = math.huge

	for field, entries in by_field do
		const zone = workspace.FlowerZones:FindFirstChild(field)
		if not zone or not zone:IsA("BasePart") then
			continue
		end

		const is_quest = field_has_quest[field] == true
		const d = DistanceSq(player_pos, zone.Position)
		if (is_quest and not best_is_quest) or (is_quest == best_is_quest and d < best_dist) then
			best_field = field
			best_entries = entries
			best_is_quest = is_quest
			best_dist = d
		end
	end

	return best_field, best_entries, best_is_quest
end

const function get_spawner_trigger_pos(spawner_name: string, field_pos: Vector3, field_size: Vector3?): Vector3?
	const spawners = workspace:FindFirstChild("MonsterSpawners")
	const spawner = if spawners then spawners:FindFirstChild(spawner_name) else nil
	if not spawner or not spawner:IsA("BasePart") then
		return nil
	end

	const spos = spawner.Position
	if not field_size then
		return Vector3.new(spos.X, field_pos.Y, spos.Z)
	end

	const half_x = math.max(4, field_size.X * 0.45)
	const half_z = math.max(4, field_size.Z * 0.45)
	return Vector3.new(
		math.clamp(spos.X, field_pos.X - half_x, field_pos.X + half_x),
		field_pos.Y,
		math.clamp(spos.Z, field_pos.Z - half_z, field_pos.Z + half_z)
	)
end

const function find_alive_mob(entries: { MobSpawner }, field: string): Vector3?
	const player_pos = State.Root.Position

	for mob in Items.Mob do
		if not mob.Parent or not mob:IsA("Model") then
			continue
		end

		const target = mob:FindFirstChild("Target")
		const mob_root = mob:FindFirstChild("HumanoidRootPart")
		if
			not target
			or not target:IsA("ObjectValue")
			or target.Value ~= Player
			or not mob_root
			or not mob_root:IsA("BasePart")
		then
			continue
		end

		const name = mob.Name
		for _, entry in entries do
			if string.find(name, entry.Match, 1, true) then
				const pos = mob_root.Position
				if FindField(pos) == field or DistanceSq(pos, player_pos) <= 4900 then
					return pos
				end
			end
		end
	end

	return nil
end

const function count_ready(entries: { MobSpawner }): number
	local count = 0
	for _, entry in entries do
		if Combat.IsReady(entry.Spawner) then
			count += 1
		end
	end
	return count
end

Manager.Add("mobs", function(_context)
	const quest_mobs, quest_aphid = get_quest_mobs()

	if kill_aphid(quest_aphid) then
		return false
	end

	if os.clock() < next_check then
		return true
	end

	const field, entries, is_quest = get_best_field(quest_mobs)
	if not field or not entries then
		next_check = os.clock() + CHECK_INTERVAL
		return true
	end

	const console = assert(State.Console)
	console.Status(true, if is_quest then "Auto Quest: Killing mobs in" else "Killing mobs in", field)
	SetField(field)

	const field_pos = State.FieldPosition
	const field_size = State.FieldSize
	if not field_pos then
		return true
	end

	if FindField(State.Root.Position) ~= field and not Move(field_pos, field) then
		if not Context.Cancelled then
			const until_time = os.clock() + RETRY_COOLDOWN
			for _, entry in entries do
				retry_at[entry.Spawner] = until_time
			end
		end
		return false
	end

	const initial_ready = count_ready(entries)
	local prev_ready = initial_ready
	const start_time = os.clock()
	local step_start = start_time
	local end_time = start_time + FIGHT_TIMEOUT
	local last_mob_pos: Vector3?
	local saw_mob = false
	local finished_for_quest = false
	const visited_spawners: { [string]: number? } = {}

	const options: Types.Context = {
		SkipConvert = true,
		SkipSprinklers = true,
		SkipMask = true,
		SkipMats = true,
	}

	while
		State.Active
		and StateConfig.autofarm
		and State.Humanoid.Health > 0
		and not Context.Cancelled
		and os.clock() < end_time
	do
		if (StateConfig.aphid or quest_aphid) and next(Items.Aphid) then
			kill_aphid(quest_aphid)
			SetField(field)
		end

		const remaining_ready = count_ready(entries)
		if remaining_ready < prev_ready then
			prev_ready = remaining_ready
			step_start = os.clock()
			end_time = math.max(end_time, step_start + FIGHT_TIMEOUT)
			saw_mob = false
			table.clear(visited_spawners)

			-- If hunting strictly for a quest, stop once the quest no longer needs any remaining mob here
			if is_quest then
				local any_still_wanted = false
				Quests.Reset()
				const updated_mobs = get_quest_mobs()
				for _, entry in entries do
					if
						Combat.IsReady(entry.Spawner)
						and (is_mob_enabled(entry.Config) or is_quest_mob_entry(entry, updated_mobs))
					then
						any_still_wanted = true
						break
					end
				end

				if not any_still_wanted then
					finished_for_quest = true
					break
				end
			end
		end

		const alive_pos = find_alive_mob(entries, field)
		if alive_pos then
			saw_mob = true
			last_mob_pos = alive_pos
			options.Origin = alive_pos
			options.Range = 32
			if StateConfig.avoid_mobs then
				Manager.EnabledTasks.avoid_mobs = true
			end
		else
			options.Origin = nil
			options.Range = nil
		end

		if remaining_ready == 0 and not alive_pos then
			break
		end

		if not saw_mob and os.clock() - step_start >= SPAWN_TIMEOUT then
			break
		end

		-- When a spawner is still ready (e.g. RoseBush2 after RoseBush dies) and no mob is active yet,
		-- step over toward that spawner inside the field so it reliably triggers and never gets skipped.
		if not alive_pos and remaining_ready > 0 then
			const now = os.clock()
			local nudged = false
			for _, entry in entries do
				if Combat.IsReady(entry.Spawner) then
					const last_visit = visited_spawners[entry.Spawner]
					if not last_visit or now - last_visit >= 4 then
						const trigger_pos = get_spawner_trigger_pos(entry.Spawner, field_pos, field_size)
						visited_spawners[entry.Spawner] = now
						if trigger_pos and DistanceSq(State.Root.Position, trigger_pos) > 36 then
							FarmParticle(trigger_pos, 6)
							nudged = true
							break
						end
					end
				end
			end

			if nudged then
				Heartbeat:Wait()
				continue
			end
		end

		Farm(options)
		Heartbeat:Wait()
	end

	const after_ready = count_ready(entries)
	if after_ready < initial_ready and State.Humanoid.Health > 0 and not Context.Cancelled then
		Combat.CollectLoot(last_mob_pos or field_pos, field, 35, 3.5)
	end

	if not finished_for_quest and after_ready > 0 and State.Humanoid.Health > 0 and not Context.Cancelled then
		const until_time = os.clock() + RETRY_COOLDOWN
		for _, entry in entries do
			if Combat.IsReady(entry.Spawner) then
				retry_at[entry.Spawner] = until_time
			end
		end
	end

	return false
end, { "Passive" })

const function refresh()
	table.clear(retry_at)
	next_check = 0

	local enabled = StateConfig.quest_enabled and StateConfig.quest_mobs
	if not enabled then
		for _, key in CONFIG_KEYS do
			if (StateConfig :: any)[key] then
				enabled = true
				break
			end
		end
	end

	const aphid_active = StateConfig.aphid and next(Items.Aphid) ~= nil
	Manager.EnabledTasks.avoid_aphid = if aphid_active then true else nil
	if aphid_active then
		Manager.CancelTask2("avoid_aphid")
	end

	Manager.Cancel("mobs", enabled, State.Task1, "Cancelled", true)
end

refresh()
for _, key in CONFIG_KEYS do
	Config.OnChange(key, refresh)
end
Config.Subscribe("quest_enabled", refresh)
Config.Subscribe("quest_mobs", refresh)
return nil
