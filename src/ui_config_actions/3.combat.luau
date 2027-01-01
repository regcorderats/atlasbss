const Config = require("@s/core/config")
const State = require("@s/state")

const Manager = require("@s/core/manager")
const Items = require("@s/listeners/state").Items
const RBCMobsToggle = require("@s/listeners/hooks/rbc_mobs")
const Player = require("@s/services").LocalPlayer

Config.OnChange("avoid_mobs", function(value)
	RBCMobsToggle()
	if not value then
		Manager.Cancel("avoid_mobs", false, State.Task2, "Cancelled2", true)
		return
	end

	Manager.EnabledTasks.avoid_mobs = true

	for mob in Items.Mob do
		if mob.Parent and mob:IsA("Model") then
			const target = mob:FindFirstChild("Target")
			if target and target:IsA("ObjectValue") and target.Value == Player then
				Manager.Cancel("avoid_mobs", true, State.Task2, "Cancelled2", true)
				break
			end
		end
	end
end)

return nil
