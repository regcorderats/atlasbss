const Config = require("@s/core/config")
const StateConfig = Config.State
const State = require("@s/state")
const Manager = require("@s/core/manager")

const RBC = require("@s/features/rbc")
const RBCListener = require("@s/listeners/events/rbc")
const RBCMobsToggle = require("@s/listeners/hooks/rbc_mobs")

const function refresh()
	const enabled = StateConfig.rbc_enabled

	RBCListener(enabled)
	RBCMobsToggle()
	RBC.SetPromptListeners(enabled)

	Manager.Cancel("rbc_start", enabled, State.Task1, "Cancelled", true)
	Manager.Cancel("rbc", enabled and RBC.IsRoundRunning(), State.Task1, "Cancelled", true)
end

refresh()
Config.OnChange("rbc_enabled", refresh)

return nil
