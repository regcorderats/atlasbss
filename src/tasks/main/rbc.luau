const Types = require("@s/types")
const Manager = require("@s/core/manager")
const State = require("@s/state")

const Config = require("@s/core/config")
const StateConfig = Config.State

const Field = require("@s/movement/field")
const FieldNames = Field.FieldNames
const FieldAvailable = require("@s/features/field_available")
const Movement = require("@s/movement")
const Items = require("@s/listeners/state").Items

const Combat = require("@s/features/combat")
const RBC = require("@s/features/rbc")
const Remotes = require("@s/remotes")
const Services = require("@s/services")
const WaitWhile = Services.WaitWhile

const RBC_MOB_BUCKETS: { [string]: string } = {
	Cogmower = "Cog",
	Cogturret = "CogTurret",
	Mechsquito = "Mech",
	["Mega Mechsquito"] = "MegaMech",
	["Golden Cogmower"] = "GoldCog",
}

const function get_quest_progress(tasks: { any }, data: Types.ClientStatCache): { { number } }?
	const ok, res = pcall(function()
		return Remotes.SecureCall(
			Remotes.QuestsModule.GetProgression,
			Services.ReplicatedStorage.Quests,
			Remotes.QuestsModule,
			tasks,
			data
		)
	end)
	return if ok and type(res) == "table" then res else nil
end

const function find_nearest_entity(bucket: { [number]: any }): (any?, Vector3?)
	const root_pos = State.Root.Position
	local best_ent: any
	local best_pos: Vector3?
	local best_dist = math.huge

	for _, ent in bucket do
		const pos = Combat.GetFlyingEntityPos(ent)
		if pos then
			const dist = (root_pos - pos).Magnitude
			if dist < best_dist then
				best_ent = ent
				best_pos = pos
				best_dist = dist
			end
		end
	end

	return best_ent, best_pos
end

const function fight_rbc_mob(context: Types.Context, bucket_key: string, label: string): boolean
	const bucket = (Items :: any)[bucket_key]
	if type(bucket) ~= "table" or not next(bucket) then
		return false
	end

	const _, pos = find_nearest_entity(bucket)
	if not pos then
		return false
	end

	const field = Field.Find(pos)
	const console = assert(State.Console)
	console.Status(true, `RBC: Defeating {label}`)

	if field and FieldAvailable(field) then
		if field ~= State.FieldName then
			Field.Set(field, true, true)
		end
		context.Origin = pos
		context.Range = 28
		return true
	end

	Movement.Move(pos, label, nil, true)
	return true
end

const function run_convert(context: Types.Context): boolean
	for _, entry in Manager.Fallback do
		if entry.Name == "convert" then
			return entry.FN(context, true) == true
		end
	end
	return true
end

const function get_field_color(field_name: string?): string
	if field_name and Field.FieldColors[field_name] then
		return Field.FieldColors[field_name] :: string
	end
	return StateConfig.rbc_preset
end

Manager.Add("rbc", function(context)
	const data = Remotes.Cache()
	const challenge = RBC.GetActiveChallenge(data)

	if not StateConfig.rbc_enabled or not RBC.IsRoundRunning(data) or not challenge then
		Manager.EnabledTasks.rbc = nil
		return true
	end

	const round = challenge.Round or 1

	if StateConfig.rbc_disable_at_round and round >= StateConfig.rbc_disable_at_round_min then
		const notify = State.Notify
		if notify then
			notify("Auto RBC", `Reached round {round}. Auto RBC has been disabled.`)
		end
		Config.Set("rbc_enabled", false)
		return false
	end

	if StateConfig.rbc_quit_at_round and round >= StateConfig.rbc_disable_at_round_min then
		const console = assert(State.Console)
		console.Status(true, `RBC: Quitting at round {round}`)
		Remotes.Event.RoboBearRoundEnd(true)
		WaitWhile(function()
			return not context.Cancelled and RBC.IsRoundRunning()
		end, 4)
		return false
	end

	const quest = challenge.ActiveQuest
	const tasks = if quest then quest.Tasks else nil
	if type(tasks) ~= "table" or #tasks == 0 then
		return true
	end

	const progress = get_quest_progress(tasks, data)
	if not progress then
		return true
	end

	const incomplete: { any } = {}
	for i, task_info in tasks do
		const p = progress[i]
		if not p or (p[1] or 0) < 1 then
			table.insert(incomplete, task_info)
		end
	end

	if #incomplete == 0 then
		const console = assert(State.Console)
		console.Status(true, `RBC: Finishing round {round}`)
		Remotes.Event.RoboBearRoundEnd(false)
		WaitWhile(function()
			return not context.Cancelled and RBC.IsRoundRunning()
		end, 4)
		return false
	end

	RBC.RunMaterials(data, round)

	if StateConfig.rbc_gold_cog and round <= StateConfig.rbc_gold_cog_max and next(Items.GoldCog) then
		if fight_rbc_mob(context, "GoldCog", "Golden Cogmower") then
			return "farm"
		end
	end

	-- 1. Prioritize RBC monster tasks if matching mobs are spawned
	for _, t in incomplete do
		if t.Type == "Defeat Monsters" and t.MonsterType then
			const b_key = RBC_MOB_BUCKETS[t.MonsterType]
			if b_key and fight_rbc_mob(context, b_key, t.MonsterType) then
				return "farm"
			end
		end
	end

	-- 2. Handle Convert Pollen tasks
	for _, t in incomplete do
		if t.Type == "Convert Pollen" then
			const bag = Services.LocalPlayer.CoreStats.Pollen.Value
			if bag > 0 then
				run_convert(context)
				return false
			end
		end
	end

	-- 3. Farm highest-priority pollen / goo / token task
	local target_task = incomplete[1]
	for _, t in incomplete do
		if t.Type == "Collect Goo" or t.Type == "Collect Pollen" then
			target_task = t
			break
		end
	end

	local field: string?
	if target_task.Zone and FieldNames[target_task.Zone] and FieldAvailable(target_task.Zone) then
		field = target_task.Zone
	elseif target_task.Color then
		field = RBC.GetBestField(target_task.Color)
	else
		field = RBC.GetBestField(StateConfig.rbc_preset)
	end

	if not field then
		field = StateConfig.field
	end

	const color = target_task.Color or get_field_color(field)
	if not RBC.EquipGear(round, color) then
		return false
	end

	if field ~= State.FieldName then
		Field.Set(field, true, true)
	end

	if target_task.Type == "Collect Goo" and StateConfig.rbc_goo_method == "Gumdrops" then
		context.Gumdrops = true
		Manager.EnabledTasks.materials = true
	end

	if StateConfig.rbc_precise and round >= StateConfig.rbc_precise_min then
		Manager.EnabledTasks.precise_maintain = true
	end

	const console = assert(State.Console)
	console.Status(true, `RBC Round {round}: Farming {field}`)
	return "farm"
end)

return nil
