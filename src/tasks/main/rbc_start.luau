const Manager = require("@s/core/manager")
const State = require("@s/state")

const Config = require("@s/core/config")
const StateConfig = Config.State

const Movement = require("@s/movement")
const RBC = require("@s/features/rbc")
const Dialog = require("@s/features/dialog").Gui
const Remotes = require("@s/remotes")

const Services = require("@s/services")
const Player = Services.LocalPlayer
const WaitWhile = Services.WaitWhile

local next_wake = 0
local failures = 0

const function run_main_task(name: string, context: any, ...: any)
	for _, entry in Manager.Queue do
		if entry.Name == name then
			entry.FN(context, ...)
			return
		end
	end
end

const function is_prompt_open(): boolean
	const gui = Player.PlayerGui:FindFirstChild("ScreenGui")
	const prompt = if gui then gui:FindFirstChild("RoboBearPrompt") else nil
	return prompt ~= nil and prompt:IsA("GuiObject") and prompt.Visible
end

Manager.Add("rbc_start", function(context)
	if not StateConfig.rbc_enabled or RBC.IsRoundRunning() then
		return true
	end

	if os.clock() < next_wake or is_prompt_open() then
		return true
	end

	const data = Remotes.Cache()
	const is_active = RBC.IsActive(data)
	const next_round = if is_active then RBC.GetRound(data) + 1 else 1

	if is_active and StateConfig.rbc_disable_at_round and next_round >= StateConfig.rbc_disable_at_round_min then
		const notify = State.Notify
		if notify then
			notify("Auto RBC", `Reached round {next_round}. Auto RBC has been disabled.`)
		end
		Config.Set("rbc_enabled", false)
		return false
	end

	if is_active then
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
	else
		if (data.Eggs.RoboPass or 0) <= 0 then
			if not RBC.BuyRoboPass(context, data) then
				next_wake = os.clock() + 30
				return true
			end

			if context.Cancelled then
				return false
			end
		end

		if (Remotes.Cache().Eggs.RoboPass or 0) <= 0 then
			next_wake = os.clock() + 30
			return true
		end
	end

	const npc = Remotes.NPCData["Robo Bear"]
	const model = if npc then npc.Model else nil
	const platform = if model then model:FindFirstChild("Platform") else nil
	if not model or not platform or not platform:IsA("BasePart") then
		next_wake = os.clock() + 30
		return true
	end

	const console = assert(State.Console)
	console.Status(true, if is_active then `Starting RBC Round {next_round}` else "Starting Robo Bear Challenge")

	if not Movement.Move(platform.Position, "Robo Bear", nil, true) then
		if not context.Cancelled then
			failures += 1
			next_wake = os.clock() + math.min(30 * 2 ^ (failures - 1), 600)
		end
		return false
	end

	if context.Cancelled then
		return false
	end
	failures = 0

	State.TalkingToRoboBear = os.clock()
	Remotes.Button("NPCs", nil, Player, model)

	WaitWhile(function()
		return not context.Cancelled and not Dialog.Visible and not is_prompt_open()
	end, 4)

	next_wake = os.clock() + 4
	return false
end, { "Passive" })

const function reset_wake()
	failures = 0
	next_wake = 0
end

Config.Subscribe("rbc_enabled", reset_wake)
Config.Subscribe("rbc_buy_pass", reset_wake)
Config.Subscribe("rbc_pass_cooldown", reset_wake)

return nil
