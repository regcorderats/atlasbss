const Types = require("@s/types")
const Manager = require("@s/core/manager")
const State = require("@s/state")
const Config = require("@s/core/config")
const StateConfig = Config.State

const FarmParticle = require("@s/movement").FarmParticle
const GroundY = require("@s/movement/walk").GroundY
const CheckRange = require("@s/tasks/farm/utils/check_range")
const Hit = require("@s/tasks/farm/utils/hit")
const GetBuffTile = require("@s/remotes").GetBuffTile

const Items = require("@s/listeners/state").Items
const FieldBuckets = Items.Field
const TokensIdMap = Items.TokensIdMap

const CoreStats = require("@s/services").LocalPlayer.CoreStats
const Capacity = CoreStats.Capacity
const Pollen = CoreStats.Pollen

const URGENT_CONVERT_BAG_PCT = 90

const function is_top_priority(): boolean
	const tile = GetBuffTile("Precision")
	const now = workspace:GetServerTimeNow()
	const combo = if tile then (tile.Combo or 0) else 0
	const time_left = if tile then math.max(0, tile.TimerDur - (now - tile.TimerStart)) else 0

	-- 1. Building to 10x Precision or refreshing before it drops
	if StateConfig.precise and (combo < 10 or time_left <= StateConfig.precise_refresh_sec) then
		return true
	end

	-- 2. Bag > 90% urgent convert priority (separate from Stand In Precise Crosshair At)
	if StateConfig.convert_precise_stand then
		const bag_pct = Pollen.Value / math.max(1, Capacity.Value) * 100
		if bag_pct > URGENT_CONVERT_BAG_PCT and bag_pct >= StateConfig.convert_precise_stand_at then
			return true
		end
	end

	return false
end

const function find_precise_token(context: Types.Context): (Types.TokenBucket?, number?, Vector3?)
	const field_name = State.FieldName
	const field = if field_name then FieldBuckets[field_name] else nil
	if not field then
		return nil, nil, nil
	end

	const root = State.Root
	const start_pos = root.Position
	const ref_y = GroundY(start_pos)
	const speed = math.max(1, State.Humanoid.WalkSpeed)
	const now = os.clock()

	local best_bucket: Types.TokenBucket?
	local best_id: number?
	local best_pos: Vector3?
	local best_dist: number?

	const function consider(bucket: Types.TokenBucket, i: number, pos: Vector3)
		if not context.IgnoreHeight and math.abs(pos.Y - ref_y) > 6 then
			return
		end

		const dx = pos.X - start_pos.X
		const dz = pos.Z - start_pos.Z
		const distance = dx * dx + dz * dz

		const range = if context.CogAggro and context.Range then math.max(context.Range, 40) else context.Range
		if
			best_dist and distance >= best_dist
			or not CheckRange(pos, context.Origin, range)
			or context.Avoid and Hit(context.Avoid, start_pos, pos)
		then
			return
		end

		const token = TokensIdMap[i]
		if token and token.End - now - 0.5 < math.sqrt(distance) / speed then
			return
		end

		best_bucket = bucket
		best_id = i
		best_pos = pos
		best_dist = distance
	end

	const bucket_buff = field.BuffToken
	for i, data in bucket_buff do
		if data.Name == "Precision" then
			consider(bucket_buff, i, data.Pos)
		end
	end

	const bucket_prio = field.PriorityToken
	for i, pos in bucket_prio do
		const token = TokensIdMap[i]
		if token and token.BuffName == "Precision" then
			consider(bucket_prio, i, pos)
		end
	end

	return best_bucket, best_id, best_pos
end

Manager.Add("precise_maintain", function(context)
	if not StateConfig.precise and not StateConfig.convert_precise_stand then
		Manager.EnabledTasks.precise_maintain = nil
		return true
	end

	if not is_top_priority() then
		return true
	end

	const top_prio = Manager.Priorities.precise_maintain

	-- 1. Active Precise targets on field -> execute at top priority without downgrading State.Task2
	if context.Precise then
		for _, entry in Manager.Fallback do
			if entry.Name == "precise" then
				context.Priority = top_prio
				return entry.FN(context)
			end
		end
		return true
	end

	-- 2. Target Practice token on field -> grab at top priority so Showers/Blooms cannot preempt it
	if not context.IgnorePrio and not context.IgnorePrioBuff and not context.LootOnly then
		const bucket, id, pos = find_precise_token(context)
		if bucket and id and pos then
			context.Priority = top_prio
			if FarmParticle(pos, 2.4, bucket, id, true) then
				return false
			end
		end
	end

	return true
end, { "NoFarm", "QuestFocus" })

const function refresh()
	Manager.EnabledTasks.precise_maintain = StateConfig.precise or StateConfig.convert_precise_stand or nil
end

refresh()
Config.Subscribe("precise", refresh)
Config.Subscribe("convert_precise_stand", refresh)

return nil
