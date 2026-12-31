const Types = require("@s/types")
const State = require("@s/state")
const StateConfig = require("@s/core/config").State
const StateQuests = require("@s/features/quests").State

const Field = require("@s/movement/field")
const FindField = Field.Find
const FieldAvailable = require("@s/features/field_available")
const GetBuffInfo = require("@s/remotes").GetBuffInfo

const RARITIES: { [string]: number? } = {
	Common = 1,
	Rare = 2,
	Epic = 3,
	Legendary = 4,
	Mythic = 5,
}

--2 hours + 5 minutes
const BLESSING_REFRESH = 2 * 3600 + 5 * 60

const function is_quest_field(field: string): boolean
	if not (StateConfig.quest_enabled and StateConfig.quest_puffs) then
		return false
	end

	for _, quest in StateQuests.Puffshrooms do
		if not quest.Field or quest.Field == field then
			return true
		end
	end

	return false
end

const function already_maintained(): boolean
	if not StateConfig.puffs_maintain then
		return false
	end

	const start, combo = GetBuffInfo("Puffshroom Blessing")
	return start ~= nil and combo == 100 and workspace:GetServerTimeNow() - start < BLESSING_REFRESH
end

const function ParseLevel(text: string): number?
	const matched = string.match(text, "[Ll]vl%.?%s*(%d+)")
		or string.match(text, "[Ll]evel%s*(%d+)")
		or string.match(text, "[Ll]v%.?%s*(%d+)")
	return if matched then tonumber(matched) else nil
end

const function GetLevel(data: Types.Puffshroom): number
	const label = data.NameLabel
	if label and label.Parent then
		const parsed = ParseLevel(label.Text)
		if parsed then
			data.Level = parsed
		end
	end
	return data.Level
end

--- "4:32", "Time: 4:32", "32s", or uninitialized template text
const function GetTimeLeft(text: string): number
	const mins, secs = string.match(text, "(%d+):(%d+)")
	if mins and secs then
		return (tonumber(mins) or 0) * 60 + (tonumber(secs) or 0)
	end

	const only_secs = string.match(text, "(%d+)%s*[sS]") or string.match(text, "^%s*(%d+)%s*$")
	if only_secs then
		return tonumber(only_secs) or 0
	end

	-- No digits yet (freshly spawned before first server text update) -> allow instead of falsely rejecting as 0s
	if not string.find(text, "%d") then
		return math.huge
	end

	return 0
end

const function RefreshData(data: Types.Puffshroom)
	GetLevel(data)

	const stem = data.Stem
	if stem and stem.Parent then
		const pos = stem.Position
		const field = FindField(pos)
		if field then
			data.Pos = pos
			data.Field = field
		end
	end
end

const function IsPriorityField(field: string): boolean
	if StateConfig.puffs_priority_fields[field] then
		return true
	end

	if StateConfig.quest_enabled and StateConfig.quest_puffs then
		for _, quest in StateQuests.Puffshrooms do
			if quest.Field == field then
				return true
			end
		end
	end

	return false
end

const function IsFieldAllowed(field: string): boolean
	if StateConfig.puffs_fields_bl[field] or not FieldAvailable(field) then
		return false
	end

	return StateConfig.puffs_enabled and not already_maintained() or is_quest_field(field)
end

const function IsAllowed(data: Types.Puffshroom): boolean
	RefreshData(data)

	const level = data.Level
	const time_label = data.TimeLabel
	const time_left = if time_label and time_label.Parent then GetTimeLeft(time_label.Text) else math.huge

	return level >= StateConfig.puffs_min_lvl
		and level <= StateConfig.puffs_max_lvl
		and data.Rarity >= (RARITIES[StateConfig.puffs_min_rarity] or 1)
		and time_left >= StateConfig.puffs_min_time
		and IsFieldAllowed(data.Field)
end

const function dist_sq(pos: Vector3, origin: Vector3): number
	const dx = pos.X - origin.X
	const dz = pos.Z - origin.Z
	return dx * dx + dz * dz
end

--- Strict, transitive total ordering so Bucket iteration order never flips the chosen Puffshroom
const function IsBetter(a: Types.Puffshroom, b: Types.Puffshroom, cur_field: string?, origin: Vector3): boolean
	if a.Rarity ~= b.Rarity then
		return a.Rarity > b.Rarity
	end

	const prio_a = IsPriorityField(a.Field)
	const prio_b = IsPriorityField(b.Field)
	if prio_a ~= prio_b then
		return prio_a
	end

	const same_a = cur_field ~= nil and a.Field == cur_field
	const same_b = cur_field ~= nil and b.Field == cur_field

	if StateConfig.puffs_high_lvl_priority then
		const lvl_a = GetLevel(a)
		const lvl_b = GetLevel(b)
		-- Same-field bonus (+1.5): stay in current field for equal or +1 level; hop only for >= +2 levels higher
		const eff_a = lvl_a + (if same_a then 1.5 else 0)
		const eff_b = lvl_b + (if same_b then 1.5 else 0)

		if eff_a ~= eff_b then
			return eff_a > eff_b
		end

		if lvl_a ~= lvl_b then
			return lvl_a > lvl_b
		end
	end

	if same_a ~= same_b then
		return same_a
	end

	return dist_sq(a.Pos, origin) < dist_sq(b.Pos, origin)
end

--- Decide whether a newly spawned Puffshroom should interrupt the currently targeted one
const function ShouldInterrupt(candidate: Types.Puffshroom, current: Types.Puffshroom): boolean
	RefreshData(candidate)
	RefreshData(current)

	if candidate.Rarity ~= current.Rarity then
		return candidate.Rarity > current.Rarity
	end

	const prio_cand = IsPriorityField(candidate.Field)
	const prio_cur = IsPriorityField(current.Field)
	if prio_cand ~= prio_cur then
		return prio_cand
	end

	const origin = State.Root.Position
	const cur_field = FindField(origin)

	-- If we haven't even arrived in current's field yet, freely switch to any strictly better puffshroom
	if cur_field ~= current.Field then
		return IsBetter(candidate, current, cur_field, origin)
	end

	-- Already in current's field: only interrupt mid-pop if High Level Priority is ON and candidate is >= +2 levels higher
	if StateConfig.puffs_high_lvl_priority then
		return GetLevel(candidate) >= GetLevel(current) + 2
	end

	return false
end

return {
	Rarities = RARITIES,
	ParseLevel = ParseLevel,
	GetLevel = GetLevel,
	GetTimeLeft = GetTimeLeft,
	RefreshData = RefreshData,
	IsPriorityField = IsPriorityField,
	IsFieldAllowed = IsFieldAllowed,
	IsAllowed = IsAllowed,
	IsBetter = IsBetter,
	ShouldInterrupt = ShouldInterrupt,
}
