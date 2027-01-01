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
const Dialog = require("@s/features/dialog").Gui
const RBC = require("@s/features/rbc")
const Remotes = require("@s/remotes")
const Services = require("@s/services")
const Player = Services.LocalPlayer
const WaitWhile = Services.WaitWhile

local between_failures = 0
local next_between_retry = 0
local stale_infobox_since: number? = nil
local last_desync_sync = 0

const function is_prompt_open(): boolean
	const gui = Player.PlayerGui:FindFirstChild("ScreenGui")
	const prompt = if gui then gui:FindFirstChild("RoboBearPrompt") else nil
	return prompt ~= nil and prompt:IsA("GuiObject") and prompt.Visible
end

const function is_infobox_stale(): boolean
	const gui = Player.PlayerGui:FindFirstChild("ScreenGui")
	const ch_info = if gui then gui:FindFirstChild("ChallengeInfo") else nil
	const rb_info = if ch_info then ch_info:FindFirstChild("RBChallengeInfo") else nil
	if not rb_info or not rb_info:IsA("GuiObject") then
		return false
	end

	if not rb_info.Visible then
		return true
	end

	const main_frame = rb_info:FindFirstChild("MainFrame")
	const time_lbl = if main_frame then main_frame:FindFirstChild("TimeLabel") else nil
	if time_lbl and time_lbl:IsA("TextLabel") then
		const txt = time_lbl.Text
		return txt == "TIME:" or txt == "TIME:0s" or txt == "TIME:0:00"
	end

	return false
end

const function run_main_task(name: string, context: Types.Context, ...: any)
	for _, entry in Manager.Queue do
		if entry.Name == name then
			entry.FN(context, ...)
			return
		end
	end
end

const function run_between_rounds(context: Types.Context, data: Types.ClientStatCache): boolean
	const next_round = RBC.GetRound(data) + 1

	if StateConfig.rbc_disable_at_round and next_round >= StateConfig.rbc_disable_at_round_min then
		const notify = State.Notify
		if notify then
			notify("Auto RBC", `Reached round {next_round}. Auto RBC has been disabled.`)
		end
		Config.Set("rbc_enabled", false)
		return false
	end

	if os.clock() < next_between_retry then
		task.wait(0.2)
		return false
	end

	if not RBC.BuyDrives(context, data) then
		return false
	end

	if StateConfig.rbc_boosters and next_round >= StateConfig.rbc_boosters_round then
		run_main_task("boosters", context, true)
		if context.Cancelled then
			return false
		end
	end

	if StateConfig.rbc_stacker and next_round >= StateConfig.rbc_stacker_round then
		run_main_task("stacker", context, true)
		if context.Cancelled then
			return false
		end
	end

	if not RBC.EquipGear(next_round, StateConfig.rbc_preset) then
		return false
	end

	const npc = Remotes.NPCData["Robo Bear"]
	const model = if npc then npc.Model else nil
	const platform = if model then model:FindFirstChild("Platform") else nil
	if not model or not platform or not platform:IsA("BasePart") then
		next_between_retry = os.clock() + 5
		return false
	end

	const console = assert(State.Console)
	console.Status(true, `Starting RBC Round {next_round}`)

	if not Movement.Move(platform.Position, "Robo Bear", nil, true) then
		if not context.Cancelled then
			between_failures += 1
			next_between_retry = os.clock() + math.min(5 * 2 ^ (between_failures - 1), 60)
		end
		return false
	end

	if context.Cancelled or Dialog.Visible or is_prompt_open() or RBC.IsRoundRunning() then
		return false
	end
	between_failures = 0

	State.TalkingToRoboBear = os.clock()
	next_between_retry = os.clock() + 4
	Remotes.Button("NPCs", nil, Player, model)

	WaitWhile(function()
		return not context.Cancelled and not Dialog.Visible and not is_prompt_open() and not RBC.IsRoundRunning()
	end, 4)

	return false
end

-- Only field-bound RBC mobs require travelling to their spawn field.
-- Mechsquito & Mega Mechsquito fly directly to the player on any field.
const RBC_FIELD_MOBS: { [string]: string } = {
	Cogmower = "Cog",
	Cogturret = "CogTurret",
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

		if bucket_key == "CogTurret" then
			-- Cogturret AggroDist is 28 studs: stay inside 25 studs so bees keep continuous DPS
			context.Origin = pos
			context.Range = 25
		else
			-- Keep bees inside Cogmower's 28-stud AggroDist while skipping combat tokens & dodging freely
			context.Origin = pos
			context.Range = 26
			context.CogAggro = true
			context.CogAggroPos = pos
			context.NoFarm = true
			context.HasteOnly = true
			context.IgnoreTokenLink = true
			context.SkipFlower = true
			context.SkipOverlap = true
		end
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
	if not StateConfig.rbc_enabled then
		Manager.EnabledTasks.rbc = nil
		return true
	end

	if is_prompt_open() then
		if RBC.ClaimEndScreenIfOpen() then
			task.wait(0.2)
		else
			task.wait(0.15)
		end
		return false
	end

	if Dialog.Visible then
		task.wait(0.15)
		return false
	end

	const data = Remotes.Cache()
	const challenge = RBC.GetActiveChallenge(data)
	const pending_until = State.RoboBearPendingUntil
	const is_pending = pending_until ~= nil and os.clock() < pending_until

	if not challenge then
		const talking = State.TalkingToRoboBear
		if is_pending or (talking and os.clock() - talking < 3.5) then
			task.wait(0.15)
			return false
		end

		State.RoboBearPendingUntil = nil
		Manager.EnabledTasks.rbc = nil
		return true
	end

	if not RBC.IsRoundRunning(data) then
		stale_infobox_since = nil
		if is_pending then
			task.wait(0.15)
			return false
		end
		return run_between_rounds(context, data)
	end

	State.RoboBearPendingUntil = nil
	between_failures = 0
	next_between_retry = 0

	if is_infobox_stale() then
		const now = os.clock()
		const since = stale_infobox_since or now
		stale_infobox_since = since
		if now - since >= 5 and now - last_desync_sync >= 10 then
			last_desync_sync = now
			RBC.SyncStateFromServer()
			if not RBC.IsRoundRunning() then
				stale_infobox_since = nil
				return false
			end
		end
	else
		stale_infobox_since = nil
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
		RBC.EndRound(context, true)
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
		RBC.EndRound(context, false)
		return false
	end

	RBC.RunDrives(data, challenge, round)
	RBC.RunMaterials(data, round, challenge)

	if StateConfig.rbc_gold_cog and round <= StateConfig.rbc_gold_cog_max and next(Items.GoldCog) then
		if fight_rbc_mob(context, "GoldCog", "Golden Cogmower") then
			return "farm"
		end
	end

	-- 1. Prioritize field-bound RBC monster tasks (Cogmower/Cogturret) if spawned
	for _, t in incomplete do
		if t.Type == "Defeat Monsters" and t.MonsterType then
			const b_key = RBC_FIELD_MOBS[t.MonsterType]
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
