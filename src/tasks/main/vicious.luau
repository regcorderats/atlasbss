const Types = require("@s/types")
const Manager = require("@s/core/manager")
const Config = require("@s/core/config")
const StateConfig = Config.State

const State = require("@s/state")
const Context = State.Context
const Items = require("@s/listeners/state").Items

const Services = require("@s/services")
const Lighting = Services.Lighting
const Heartbeat = Services.RunService.Heartbeat
const WaitWhile = Services.WaitWhile

const Field = require("@s/movement/field")
const FieldNames = Field.FieldNames
const SetField = Field.Set
const FindField = Field.Find

const FieldAvailable = require("@s/features/field_available")
const Combat = require("@s/features/combat")
const Move = require("@s/movement").Move
const DistanceSq = require("@s/movement/walk").HorizontalDistanceSquared
const Farm = require("@s/tasks").Farm

const VICIOUS_FIELDS = {
	"Clover Field",
	"Spider Field",
	"Cactus Field",
	"Rose Field",
	"Mountain Top Field",
	"Pepper Patch",
}

const CHECK_INTERVAL = 1
local next_check = 0
local thorn_retry_at = 0
local night_searched = false

const function is_night(): boolean
	const clock_time = Lighting.ClockTime
	return clock_time >= 19 or clock_time <= 5
end

const function should_search(): boolean
	if StateConfig.vicious_daily and Combat.HasViciousDaily() and not StateConfig.vicious_ignore then
		return false
	end

	return true
end

const function should_kill(vicious: Types.ViciousData): boolean
	if not FieldNames[vicious.Field] or not FieldAvailable(vicious.Field) then
		return false
	end

	if vicious.Lvl < StateConfig.vicious_min or vicious.Lvl > StateConfig.vicious_max then
		return false
	end

	if StateConfig.vicious_gifted and not vicious.Gifted then
		return false
	end

	if StateConfig.vicious_daily and Combat.HasViciousDaily() then
		if not (StateConfig.vicious_ignore and vicious.Gifted) then
			return false
		end
	end

	return true
end

const function find_waiting_thorn(): (BasePart?, string?)
	const wts = workspace.Particles:FindFirstChild("WTs")
	const thorn = if wts then wts:FindFirstChild("WaitingThorn") else nil

	if thorn and thorn:IsA("BasePart") then
		const field = FindField(thorn.Position)
		if field and FieldNames[field] and FieldAvailable(field) then
			return thorn, field
		end
	end

	return nil, nil
end

const function wake_thorn(thorn: BasePart, field: string): boolean
	const console = assert(State.Console)
	console.Status(true, "Waking Vicious Bee in", field)
	SetField(field)

	if not Move(thorn.Position, "WaitingThorn") then
		if not Context.Cancelled then
			thorn_retry_at = os.clock() + 15
		end
		return false
	end

	WaitWhile(function()
		return not Context.Cancelled and State.Humanoid.Health > 0 and Items.Vicious == nil and thorn.Parent ~= nil
	end, 3)

	if Items.Vicious == nil and not Context.Cancelled then
		thorn_retry_at = os.clock() + 15
	end

	return true
end

const function search_night_fields(): boolean
	const console = assert(State.Console)
	const candidates: { { Field: string, Pos: Vector3 } } = {}

	for _, field in VICIOUS_FIELDS do
		if FieldNames[field] and FieldAvailable(field) then
			const zone = workspace.FlowerZones:FindFirstChild(field)
			if zone and zone:IsA("BasePart") then
				table.insert(candidates, { Field = field, Pos = zone.Position })
			end
		end
	end

	const start_pos = State.Root.Position
	table.sort(candidates, function(a, b)
		return DistanceSq(start_pos, a.Pos) < DistanceSq(start_pos, b.Pos)
	end)

	for _, entry in candidates do
		if Context.Cancelled or State.Humanoid.Health == 0 or not StateConfig.vicious then
			return false
		end

		if Items.Vicious then
			return true
		end

		const thorn, thorn_field = find_waiting_thorn()
		if thorn and thorn_field then
			wake_thorn(thorn, thorn_field)
			return true
		end

		console.Status(nil, "Searching for Vicious Bee in", entry.Field)
		if Move(entry.Pos, entry.Field) then
			WaitWhile(function()
				return not Context.Cancelled
					and State.Humanoid.Health > 0
					and Items.Vicious == nil
					and find_waiting_thorn() == nil
			end, 0.5)

			if Items.Vicious then
				return true
			end

			const found_thorn, found_field = find_waiting_thorn()
			if found_thorn and found_field then
				wake_thorn(found_thorn, found_field)
				return true
			end
		end
	end

	return false
end

Manager.Add("vicious", function(_context)
	if not StateConfig.vicious then
		return true
	end

	const vicious = Items.Vicious
	if vicious and vicious.Instance.Parent then
		if not should_kill(vicious) then
			return true
		end

		const console = assert(State.Console)
		const label = `{if vicious.Gifted then "Gifted " else ""}Vicious Bee (Lvl {vicious.Lvl})`
		console.Status(true, "Killing", label)
		SetField(vicious.Field, true)
		Manager.EnabledTasks.avoid_vicious = true

		local last_pos = vicious.Root.Position
		const options: Types.Context = {
			SkipConvert = true,
			SkipSprinklers = true,
			SkipMask = true,
			SkipMats = true,
		}

		while
			State.Active
			and StateConfig.autofarm
			and StateConfig.vicious
			and State.Humanoid.Health > 0
			and not Context.Cancelled
		do
			const active = Items.Vicious
			if not active or not active.Instance.Parent then
				break
			end

			last_pos = active.Root.Position
			Farm(options)
			Heartbeat:Wait()
		end

		if not Items.Vicious and State.Humanoid.Health > 0 and not Context.Cancelled then
			Combat.MarkViciousDaily()
			Combat.CollectLoot(last_pos, vicious.Field, 35, 3)
		end

		return false
	end

	if not should_search() then
		return true
	end

	if os.clock() >= thorn_retry_at then
		const thorn, thorn_field = find_waiting_thorn()
		if thorn and thorn_field then
			wake_thorn(thorn, thorn_field)
			return false
		end
	end

	if is_night() then
		if not night_searched then
			night_searched = true
			if search_night_fields() then
				return false
			end
		end
	else
		night_searched = false
	end

	if os.clock() < next_check then
		return true
	end

	next_check = os.clock() + CHECK_INTERVAL
	return true
end, { "Passive" })

const function refresh()
	next_check = 0
	thorn_retry_at = 0
	night_searched = false
	Manager.Cancel("vicious", StateConfig.vicious, State.Task1, "Cancelled", true)
end

refresh()
Config.OnChange("vicious", refresh)
return nil
