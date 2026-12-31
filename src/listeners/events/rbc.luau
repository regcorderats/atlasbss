const StateConfig = require("@s/core/config").State
const Context = require("@s/state").Context
const EnabledTasks = require("@s/core/manager").EnabledTasks
const Listeners = require("@s/core/listeners")

const Events = require("@s/remotes").Events
const event_start = Events.RoboBearRoundStart.OnClientEvent
const event_end = Events.RoboBearRoundEnd.OnClientEvent
const event_challenge_end = Events.RoboBearChallengeEnd.OnClientEvent

const function on_start()
	EnabledTasks.rbc = true
	Context.Cancelled = true
end

const function on_round_end()
	-- Keep rbc task active between rounds so nothing interrupts the run
	if StateConfig.rbc_enabled then
		EnabledTasks.rbc = true
	else
		EnabledTasks.rbc = nil
	end
	Context.Cancelled = true
end

const function on_challenge_end()
	if not StateConfig.rbc_enabled then
		EnabledTasks.rbc = nil
	end
	Context.Cancelled = true
end

return function(enabled: boolean)
	if enabled and not Listeners.Get("rbc1") then
		Listeners.Add("rbc1", event_start:Connect(on_start))
		Listeners.Add("rbc2", event_end:Connect(on_round_end))
		Listeners.Add("rbc3", event_challenge_end:Connect(on_challenge_end))
	else
		Listeners.Disconnect("rbc1")
		Listeners.Disconnect("rbc2")
		Listeners.Disconnect("rbc3")
	end
end
