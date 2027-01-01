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

const function is_prompt_open(): boolean
	const gui = Player.PlayerGui:FindFirstChild("ScreenGui")
	const prompt = if gui then gui:FindFirstChild("RoboBearPrompt") else nil
	return prompt ~= nil and prompt:IsA("GuiObject") and prompt.Visible
end

Manager.Add("rbc_start", function(context)
	if not StateConfig.rbc_enabled then
		return true
	end

	const data = Remotes.Cache()
	if RBC.IsActive(data) then
		Manager.EnabledTasks.rbc = true
		return false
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

	const pending_until = State.RoboBearPendingUntil
	if pending_until ~= nil and os.clock() < pending_until then
		task.wait(0.15)
		return false
	end

	if os.clock() < next_wake then
		return true
	end

	if not RBC.BuyDrives(context, data) then
		return false
	end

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

	const npc = Remotes.NPCData["Robo Bear"]
	const model = if npc then npc.Model else nil
	const platform = if model then model:FindFirstChild("Platform") else nil
	if not model or not platform or not platform:IsA("BasePart") then
		next_wake = os.clock() + 30
		return true
	end

	const console = assert(State.Console)
	console.Status(true, "Starting Robo Bear Challenge")

	if not Movement.Move(platform.Position, "Robo Bear", nil, true) then
		if not context.Cancelled then
			failures += 1
			next_wake = os.clock() + math.min(30 * 2 ^ (failures - 1), 600)
		end
		return false
	end

	if context.Cancelled or Dialog.Visible or is_prompt_open() or RBC.IsActive() then
		return false
	end
	failures = 0

	State.TalkingToRoboBear = os.clock()
	next_wake = os.clock() + 5
	Remotes.Button("NPCs", nil, Player, model)

	WaitWhile(function()
		return not context.Cancelled and not Dialog.Visible and not is_prompt_open() and not RBC.IsActive()
	end, 4)

	-- Hand control to priority #3 rbc task while dialog/prompts open for Round 1
	Manager.EnabledTasks.rbc = true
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
