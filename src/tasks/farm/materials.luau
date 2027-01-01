const Manager = require("@s/core/manager")
const Listeners = require("@s/core/listeners")
const Materials = require("@s/features/materials").Run
const Remotes = require("@s/remotes")

const State = require("@s/state")
const Config = require("@s/core/config")
const StateConfig = Config.State
const RunService = require("@s/services").RunService

const WATCH_INTERVAL = 0.25
local next_watch = 0

-- Run Auto Materials on a dedicated low-cost Heartbeat cadence so SkipMats
-- (mob/boss avoid), combo coconuts, sprinklers, or Task2 cancels can never
-- starve or pause buff refreshes while farming in a field.
Listeners.Add(
	"materials_watcher",
	RunService.Heartbeat:Connect(function()
		if not State.Active or not StateConfig.autofarm or not StateConfig.materials then
			return
		end

		const now = os.clock()
		if now < next_watch then
			return
		end
		next_watch = now + WATCH_INTERVAL

		if State.Humanoid.Health <= 0 or Remotes.IsPlayerFrozen() then
			return
		end

		const t1 = State.Task1
		if t1 and (t1.Name == "menus" or t1.Name == "hive") then
			return
		end

		Materials(State.Context, { MaxPerPass = 1 })
	end)
)

Manager.Add("materials", function(context)
	if not StateConfig.materials and not context.Gumdrops then
		Manager.EnabledTasks.materials = nil
		return true
	end

	return Materials(context, {
		Gumdrops = context.Gumdrops,
		MaxPerPass = 1,
	})
end, { "SkipMats" })

const function refresh()
	Manager.Cancel("materials", StateConfig.materials, State.Task2, "Cancelled2", true)
end

refresh()
Config.OnChange("materials", refresh)
return nil
