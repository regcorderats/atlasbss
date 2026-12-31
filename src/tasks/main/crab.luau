const Types = require("@s/types")
const Manager = require("@s/core/manager")
const Config = require("@s/core/config")
const StateConfig = Config.State

const State = require("@s/state")
const Context = State.Context
const Items = require("@s/listeners/state").Items

const Services = require("@s/services")
const Heartbeat = Services.RunService.Heartbeat
const WaitWhile = Services.WaitWhile

const Field = require("@s/movement/field")
const SetField = Field.Set
const FindField = Field.Find

const Combat = require("@s/features/combat")
const Materials = require("@s/features/materials").Run
const Move = require("@s/movement").Move
const Farm = require("@s/tasks").Farm

const SPAWNER = "CoconutCrab"
const FIELD = "Coconut Field"
const CRAB_RADIUS = 32
const COCONUT_RADIUS = 22
const RETRY_COOLDOWN = 60

local retry_at = 0

const function build_avoid(crab_root: BasePart?): Types.AvoidMap
	const avoid: Types.AvoidMap = {}

	if crab_root and crab_root.Parent then
		avoid[crab_root] = CRAB_RADIUS
	end

	for pos in Items.CrabCoconut do
		avoid[pos] = COCONUT_RADIUS
	end

	return avoid
end

Manager.Add("crab", function(context)
	if State.Bees < 35 or os.clock() < retry_at or not Combat.IsReady(SPAWNER) then
		return true
	end

	if not Combat.CheckBabyLove("Coconut Crab") then
		return true
	end

	const console = assert(State.Console)
	console.Status(true, "Killing", "Coconut Crab")
	SetField(FIELD, true)

	const field_pos = State.FieldPosition
	if not field_pos then
		return true
	end

	const entry_pos = field_pos + Vector3.new(0, 0, -10)
	if FindField(State.Root.Position) ~= FIELD and not Move(entry_pos, "Coconut Crab") then
		if not Context.Cancelled then
			retry_at = os.clock() + RETRY_COOLDOWN
		end
		return false
	end

	if not Items.CocoCrab then
		WaitWhile(function()
			return not Context.Cancelled and State.Humanoid.Health > 0 and Items.CocoCrab == nil
		end, 5)
	end

	if not Items.CocoCrab then
		if not Context.Cancelled and State.Humanoid.Health > 0 and Combat.IsReady(SPAWNER) then
			retry_at = os.clock() + RETRY_COOLDOWN
		end
		return false
	end

	const options: Types.Context = {
		SkipConvert = true,
		SkipSprinklers = true,
		SkipMask = true,
		SkipMats = true,
		SkipAvoidMobs = true,
		SkipStatus = true,
	}

	while
		State.Active
		and StateConfig.autofarm
		and StateConfig.crab
		and State.Humanoid.Health > 0
		and not Context.Cancelled
	do
		const crab = Items.CocoCrab
		if not crab or not crab.Parent then
			break
		end

		Combat.UseMaterials(context, "Coconut Crab")
		if StateConfig.crab_oil then
			Materials(context, { Skip = true, Oil = true })
		end

		const crab_root = crab:FindFirstChild("HumanoidRootPart")
		const root_part = if crab_root and crab_root:IsA("BasePart") then crab_root else nil
		options.Avoid = build_avoid(root_part)

		Farm(options)
		Heartbeat:Wait()
	end

	if not Items.CocoCrab and State.Humanoid.Health > 0 and not Context.Cancelled then
		console.Status(true, "Collecting", "Coconut Crab loot")
		Combat.CollectLoot(field_pos, FIELD, nil, 15)
	elseif not Context.Cancelled and State.Humanoid.Health > 0 and Combat.IsReady(SPAWNER) then
		retry_at = os.clock() + RETRY_COOLDOWN
	end

	return false
end, { "Passive" })

const function refresh()
	retry_at = 0
	Manager.Cancel("crab", StateConfig.crab, State.Task1, "Cancelled", true)
end

refresh()
Config.OnChange("crab", refresh)
return nil
