const Manager = require("@s/core/manager")
const StateConfig = require("@s/core/config").State
const State = require("@s/state")

const Field = require("@s/movement/field")
const FieldNames = Field.FieldNames

const FieldAvailable = require("@s/features/field_available")
const GetBuffTile = require("@s/remotes").GetBuffTile

const MIN_TIME_LEFT = 30

Manager.Add("field_boost", function()
	if StateConfig.boosters_smart then
		return true
	end

	const now = workspace:GetServerTimeNow()
	const blacklist = StateConfig.boosters_fields_bl
	const min_boost = StateConfig.boosters_min
	const selected = StateConfig.field

	local best_stacks, best_time = 0, 0
	local best_field: string?

	for field in FieldNames do
		if blacklist[field] then
			continue
		end

		const tile = GetBuffTile(`{field} Boost`)
		if not tile then
			continue
		end

		const stacks = tile.Combo
		const time_left = tile.TimerDur - (now - tile.TimerStart)

		if time_left <= 0 or stacks < min_boost then
			continue
		end

		if
			stacks < best_stacks
			or stacks == best_stacks and time_left <= best_time
			or time_left < MIN_TIME_LEFT and field ~= State.FieldName
			or not FieldAvailable(field)
		then
			continue
		end

		best_field = field
		best_stacks = stacks
		best_time = if field == selected then math.huge else time_left
	end

	if not best_field then
		return true
	end

	if best_field ~= State.FieldName then
		Field.Set(best_field, true, true)
	end

	const console = assert(State.Console)
	console.Status(true, `Farming {best_field} (boost x{best_stacks})`)
	return "farm"
end)

return nil
