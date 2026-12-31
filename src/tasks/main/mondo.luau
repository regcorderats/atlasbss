const Types = require("@s/types")
const Manager = require("@s/core/manager")
const Config = require("@s/core/config")
const StateConfig = Config.State

const State = require("@s/state")
const Context = State.Context
const Items = require("@s/listeners/state").Items

const Services = require("@s/services")
const Heartbeat = Services.RunService.Heartbeat

const SetField = require("@s/movement/field").Set
const Combat = require("@s/features/combat")
const Farm = require("@s/tasks").Farm

const FIELD = "Mountain Top Field"
local next_check = 0

Manager.Add("mondo", function(_context)
	if State.Bees < 25 then
		return true
	end

	const console = assert(State.Console)

	if not Items.Mondo then
		if not StateConfig.mondo_prep or os.clock() < next_check then
			return true
		end

		const time_left = Combat.GetMondoTimeLeft()
		if time_left > StateConfig.mondo_prep_time then
			next_check = os.clock() + math.min(1, math.max(0.25, time_left - StateConfig.mondo_prep_time))
			return true
		end

		console.Status(true, "Preparing for", "Mondo Chick")
		SetField(FIELD, true)

		const prep_end = os.clock() + StateConfig.mondo_prep_time + 15
		while
			State.Active
			and StateConfig.autofarm
			and StateConfig.mondo_prep
			and State.Humanoid.Health > 0
			and not Context.Cancelled
			and not Items.Mondo
			and os.clock() < prep_end
		do
			Farm()
			Heartbeat:Wait()
		end

		if not Items.Mondo then
			next_check = os.clock() + 5
			return true
		end
	end

	if not Items.Mondo or not (StateConfig.mondo or StateConfig.mondo_loot) then
		return true
	end

	console.Status(true, if StateConfig.mondo then "Killing" else "Waiting for", "Mondo Chick")
	SetField(FIELD, true)

	local last_pos = State.FieldPosition or State.Root.Position
	const options: Types.Context = {
		SkipConvert = true,
		SkipSprinklers = true,
		SkipMask = true,
		SkipMats = true,
	}

	while
		State.Active
		and StateConfig.autofarm
		and (StateConfig.mondo or StateConfig.mondo_loot)
		and State.Humanoid.Health > 0
		and not Context.Cancelled
	do
		const mondo = Items.Mondo
		if not mondo or not mondo.Parent then
			break
		end

		const root = mondo:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			last_pos = root.Position
		end

		Farm(options)
		Heartbeat:Wait()
	end

	if not Items.Mondo and State.Humanoid.Health > 0 and not Context.Cancelled and StateConfig.mondo_loot then
		console.Status(true, "Collecting", "Mondo Chick loot")
		Combat.CollectLoot(State.FieldPosition or last_pos, FIELD, nil, 15)
	end

	return false
end, { "Passive" })

const function refresh()
	next_check = 0
	const enabled = StateConfig.mondo or StateConfig.mondo_loot
	Manager.Cancel("mondo", enabled, State.Task1, "Cancelled", true)
end

refresh()
Config.OnChange("mondo", refresh)
Config.OnChange("mondo_loot", refresh)
Config.OnChange("mondo_prep", refresh)
return nil
