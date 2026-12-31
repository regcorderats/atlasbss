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
const Move = require("@s/movement").Move
const DistanceSq = require("@s/movement/walk").HorizontalDistanceSquared
const Farm = require("@s/tasks").Farm

type MobConfigKey = "ladybug" | "beetle" | "spider" | "mantis" | "scorpion" | "werewolf"
type MobSpawner = {
	read Spawner: string,
	read Field: string,
	read Config: MobConfigKey,
	read Match: string,
}

const MOB_SPAWNERS: { MobSpawner } = {
	{ Spawner = "MushroomBush", Field = "Mushroom Field", Config = "ladybug", Match = "Ladybug" },
	{ Spawner = "Ladybug Bush", Field = "Clover Field", Config = "ladybug", Match = "Ladybug" },
	{ Spawner = "Ladybug Bush 2", Field = "Strawberry Field", Config = "ladybug", Match = "Ladybug" },
	{ Spawner = "Ladybug Bush 3", Field = "Strawberry Field", Config = "ladybug", Match = "Ladybug" },

	{ Spawner = "Rhino Cave 1", Field = "Blue Flower Field", Config = "beetle", Match = "Rhino" },
	{ Spawner = "Rhino Bush", Field = "Clover Field", Config = "beetle", Match = "Rhino" },
	{ Spawner = "Rhino Cave 2", Field = "Bamboo Field", Config = "beetle", Match = "Rhino" },
	{ Spawner = "Rhino Cave 3", Field = "Bamboo Field", Config = "beetle", Match = "Rhino" },
	{ Spawner = "PineappleBeetle", Field = "Pineapple Patch", Config = "beetle", Match = "Rhino" },

	{ Spawner = "Spider Cave", Field = "Spider Field", Config = "spider", Match = "Spider" },

	{ Spawner = "PineappleMantis1", Field = "Pineapple Patch", Config = "mantis", Match = "Mantis" },
	{ Spawner = "ForestMantis1", Field = "Pine Tree Forest", Config = "mantis", Match = "Mantis" },
	{ Spawner = "ForestMantis2", Field = "Pine Tree Forest", Config = "mantis", Match = "Mantis" },

	{ Spawner = "RoseBush", Field = "Rose Field", Config = "scorpion", Match = "Scorpion" },
	{ Spawner = "RoseBush2", Field = "Rose Field", Config = "scorpion", Match = "Scorpion" },

	{ Spawner = "WerewolfCave", Field = "Cactus Field", Config = "werewolf", Match = "Werewolf" },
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

const function kill_aphid(): boolean
	if not StateConfig.aphid or not next(Items.Aphid) then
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
		and StateConfig.aphid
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

const function get_best_field(): (string?, { MobSpawner }?)
	const now = os.clock()
	const by_field: { [string]: { MobSpawner } } = {}

	for _, entry in MOB_SPAWNERS do
		if
			not is_mob_enabled(entry.Config)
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
	end

	const player_pos = State.Root.Position
	local best_field: string?
	local best_entries: { MobSpawner }?
	local best_dist = math.huge

	for field, entries in by_field do
		const zone = workspace.FlowerZones:FindFirstChild(field)
		if not zone or not zone:IsA("BasePart") then
			continue
		end

		const d = DistanceSq(player_pos, zone.Position)
		if d < best_dist then
			best_field = field
			best_entries = entries
			best_dist = d
		end
	end

	return best_field, best_entries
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
	if kill_aphid() then
		return false
	end

	if os.clock() < next_check then
		return true
	end

	const field, entries = get_best_field()
	if not field or not entries then
		next_check = os.clock() + CHECK_INTERVAL
		return true
	end

	const console = assert(State.Console)
	console.Status(true, "Killing mobs in", field)
	SetField(field)

	const field_pos = State.FieldPosition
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
	const start_time = os.clock()
	const end_time = start_time + FIGHT_TIMEOUT
	local last_mob_pos: Vector3?
	local saw_mob = false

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
		if StateConfig.aphid and next(Items.Aphid) then
			kill_aphid()
			SetField(field)
		end

		const alive_pos = find_alive_mob(entries, field)
		if alive_pos then
			saw_mob = true
			last_mob_pos = alive_pos
			if StateConfig.avoid_mobs then
				Manager.EnabledTasks.avoid_mobs = true
			end
		end

		const remaining_ready = count_ready(entries)
		if remaining_ready == 0 and not alive_pos then
			break
		end

		if not saw_mob and remaining_ready == initial_ready and os.clock() - start_time >= SPAWN_TIMEOUT then
			break
		end

		Farm(options)
		Heartbeat:Wait()
	end

	const after_ready = count_ready(entries)
	if after_ready < initial_ready and State.Humanoid.Health > 0 and not Context.Cancelled then
		Combat.CollectLoot(last_mob_pos or field_pos, field, 35, 3.5)
	end

	if after_ready > 0 and State.Humanoid.Health > 0 and not Context.Cancelled then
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

	local enabled = false
	for _, key in CONFIG_KEYS do
		if (StateConfig :: any)[key] then
			enabled = true
			break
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
return nil
