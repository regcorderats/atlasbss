const Manager = require("@s/core/manager")
const Config = require("@s/core/config")
const StateConfig = Config.State

const State = require("@s/state")
const Context = State.Context
const Items = require("@s/listeners/state").Items

const SetField = require("@s/movement/field").Set
const Combat = require("@s/features/combat")

const SPAWNER = "StumpSnail"
const FIELD = "Stump Field"
local was_fighting = false

Manager.Add("stump_snail", function(_context)
	if State.Bees < 10 or not StateConfig.snail then
		was_fighting = false
		return true
	end

	const alive = Items.StumpSnail ~= nil and Items.StumpSnail.Parent ~= nil
	const ready = alive or Combat.IsReady(SPAWNER)

	if not ready then
		if was_fighting and State.Humanoid.Health > 0 and not Context.Cancelled then
			was_fighting = false
			const console = assert(State.Console)
			console.Status(true, "Collecting", "Stump Snail loot")

			SetField(FIELD)
			const pos = State.FieldPosition or State.Root.Position
			Combat.CollectLoot(pos, FIELD, nil, 8)
			return false
		end

		was_fighting = false
		return true
	end

	was_fighting = true
	SetField(FIELD, true)
	return "farm"
end)

const function refresh()
	was_fighting = false
	Manager.Cancel("stump_snail", StateConfig.snail, State.Task1, "Cancelled", true)
end

refresh()
Config.OnChange("snail", refresh)
return nil
