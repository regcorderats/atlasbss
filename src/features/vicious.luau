const Types = require("@s/types")
const StateConfig = require("@s/core/config").State
const Field = require("@s/movement/field")
const FieldNames = Field.FieldNames
const FindField = Field.Find
const FieldAvailable = require("@s/features/field_available")
const Combat = require("@s/features/combat")

export type LevelRange = {
	read Min: number,
	read Max: number,
}

-- Exact Bee Swarm Simulator Rogue Vicious Bee level ranges per spawn field.
const FIELD_LEVEL_RANGE: { read [string]: LevelRange } = {
	["Clover Field"] = { Min = 1, Max = 3 },
	["Spider Field"] = { Min = 2, Max = 4 },
	["Cactus Field"] = { Min = 4, Max = 7 },
	["Rose Field"] = { Min = 5, Max = 7 },
	["Mountain Top Field"] = { Min = 6, Max = 8 },
	["Pepper Patch"] = { Min = 9, Max = 12 },
}

const function ResolveField(pos: Vector3, max_dist: number?): string?
	const direct = FindField(pos)
	if direct then
		return direct
	end

	const limit = max_dist or 40
	const limit_sq = limit * limit
	local best_field: string? = nil
	local best_dist_sq = limit_sq

	for _, zone in workspace.FlowerZones:GetChildren() do
		if not zone:IsA("BasePart") or not FieldNames[zone.Name] then
			continue
		end

		const zp = zone.Position
		if math.abs(pos.Y - zp.Y) > 45 then
			continue
		end

		const half_x = zone.Size.X * 0.5
		const half_z = zone.Size.Z * 0.5
		const clamped_x = math.clamp(pos.X, zp.X - half_x, zp.X + half_x)
		const clamped_z = math.clamp(pos.Z, zp.Z - half_z, zp.Z + half_z)
		const dx = pos.X - clamped_x
		const dz = pos.Z - clamped_z
		const d_sq = dx * dx + dz * dz

		if d_sq < best_dist_sq then
			best_dist_sq = d_sq
			best_field = zone.Name
		end
	end

	return best_field
end

const function CanSearch(): boolean
	if StateConfig.vicious_daily and Combat.HasViciousDaily() and not StateConfig.vicious_ignore then
		return false
	end

	return true
end

const function CanFieldMatch(field: string): boolean
	if not FieldNames[field] or not FieldAvailable(field) then
		return false
	end

	if not CanSearch() then
		return false
	end

	const range = FIELD_LEVEL_RANGE[field]
	if range and (range.Max < StateConfig.vicious_min or range.Min > StateConfig.vicious_max) then
		return false
	end

	return true
end

const function ShouldKill(vicious: Types.ViciousData): boolean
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

return {
	FIELD_LEVEL_RANGE = FIELD_LEVEL_RANGE,
	ResolveField = ResolveField,
	CanSearch = CanSearch,
	CanFieldMatch = CanFieldMatch,
	ShouldKill = ShouldKill,
}
