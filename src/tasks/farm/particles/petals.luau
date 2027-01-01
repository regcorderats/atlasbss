const Types = require("@s/types")
const Manager = require("@s/core/manager")
const StateConfig = require("@s/core/config").Values
const State = require("@s/state")
const RunService = require("@s/services").RunService

const QuestTasks = require("@s/features/quests").State.Tasks
const Bucket = require("@s/listeners/state").Items.Field

const CheckRange = require("@s/tasks/farm/utils/check_range")
const Hit = require("@s/tasks/farm/utils/hit")

-- Catch geometry & timing derived from PluckedPetal/init.luau:
-- 0..15% rises to GoalPos + 25 studs; 15..100% descends linearly from +25 to -2 studs.
-- Player hitbox (~5-6 studs tall) only contacts the petal during the final ~22-28% of its fall.
const CATCH_RADIUS = 3.5
const CATCH_RADIUS_SQ = CATCH_RADIUS * CATCH_RADIUS
const TRANSIT_RADIUS = 5
const LEAD_TIME = 0.25
const MAX_HOLD_WAIT = 0.45
const ARRIVE_MARGIN = 0.08
const NEAR_PETAL_DIST = 20
const BLOOM_CLUSTER_MIN = 3

-- Rare sparkling petals from BSS PetalTypes.luau (Sparkles = true)
const RARE_SPARKLE_COLORS: { read [string]: boolean? } = {
	scarlet = true,
	violet = true,
	merigold = true,
	periwinkle = true,
}

type PetalTarget = {
	Key: Types.PetalKey,
	Pos: Vector3,
	CatchStart: number,
	End: number,
	Weight: number,
	IsRare: boolean,
	DistFromStart: number,
}

const function horiz_dist(a: Vector3, b: Vector3): number
	const dx = b.X - a.X
	const dz = b.Z - a.Z
	return math.sqrt(dx * dx + dz * dz)
end

const function has_any_petals(): boolean
	for _, field in Bucket do
		if next(field.Petal) ~= nil then
			return true
		end
	end
	return false
end

const function better_chain(
	score_a: number,
	count_a: number,
	finish_a: number,
	score_b: number,
	count_b: number,
	finish_b: number
): boolean
	if score_a ~= score_b then
		return score_a > score_b
	end
	if count_a ~= count_b then
		return count_a > count_b
	end
	return finish_a < finish_b
end

const function catch_petal(
	context: Types.Context,
	bucket: { [Types.PetalKey]: Types.PetalData? },
	target: PetalTarget
): boolean
	const root, humanoid = State.Root, State.Humanoid
	const key = target.Key
	const goal = target.Pos

	local last = root.Position
	const start = os.clock()
	local stuck = 0

	while true do
		const current = bucket[key]
		if context.Cancelled or context.Cancelled2 or not current or os.clock() >= current.End then
			return not context.Cancelled and not context.Cancelled2
		end

		const pos = root.Position
		const dx = goal.X - pos.X
		const dz = goal.Z - pos.Z
		const dist_sq = dx * dx + dz * dz

		if dist_sq <= CATCH_RADIUS_SQ then
			break
		end

		humanoid:Move(Vector3.new(dx, 0, dz).Unit, false)
		const dt = RunService.PreRender:Wait()

		const cur_pos = root.Position
		const step = cur_pos - last
		if os.clock() - start > 0.25 and step:Dot(step) < 0.01 then
			stuck += dt
			if stuck > 0.2 then
				return true
			end
		else
			last = cur_pos
			stuck = 0
		end
	end

	-- Brief hold on GoalPos only when the petal is already descending into head height
	while not context.Cancelled and not context.Cancelled2 do
		const current = bucket[key]
		const now = os.clock()
		if not current or now >= current.End or target.CatchStart - now > MAX_HOLD_WAIT then
			break
		end

		const pos = root.Position
		const dx = goal.X - pos.X
		const dz = goal.Z - pos.Z
		if dx * dx + dz * dz > CATCH_RADIUS_SQ then
			humanoid:Move(Vector3.new(dx, 0, dz).Unit, false)
		else
			humanoid:Move(Vector3.zero, false)
		end

		RunService.PreRender:Wait()
	end

	return not context.Cancelled and not context.Cancelled2
end

Manager.Add("petals", function(context)
	if context.QuestFocus and QuestTasks.BloomsOnly then
		return true
	end

	const quest = QuestTasks.Petals
	const quest_color = QuestTasks.PetalColor
	if not StateConfig.petals and not quest then
		return true
	end

	-- Skip distracting 8s petals during timed RBC rounds (unless doing a Petal quest)
	if not quest and State.Task1 and State.Task1.Name == "rbc" then
		return true
	end

	const field_name = State.FieldName
	const field = if field_name then Bucket[field_name] else nil
	const bucket = if field then field.Petal else nil

	if not bucket then
		return false
	end

	if not next(bucket) then
		if not has_any_petals() then
			Manager.EnabledTasks.petals = nil
		end
		return true
	end

	while not context.Cancelled and not context.Cancelled2 do
		if not next(bucket) then
			break
		end

		const now = os.clock()
		const start_pos = State.Root.Position
		const speed = math.max(1, State.Humanoid.WalkSpeed)
		const avoid = context.Avoid

		const targets: { PetalTarget } = {}

		for key, data in bucket do
			if data.End <= now + ARRIVE_MARGIN then
				continue
			end

			const color = if data.Color then string.lower(data.Color) else nil
			if context.QuestFocus and quest_color and color and color ~= quest_color then
				continue
			end

			const enabled = not color or StateConfig[`petals_{color}`] == true
			if not enabled and not quest then
				continue
			end

			const pos = data.Pos
			if not CheckRange(pos, context.Origin, context.Range) then
				continue
			end

			const raw_prio = if color then StateConfig[`petals_{color}_prio`] else nil
			const weight = if quest_color and color == quest_color
				then 100
				elseif enabled and type(raw_prio) == "number" then math.max(1, raw_prio)
				else 1
			const catch_window = math.clamp(data.Duration * 0.22, 0.3, 0.55)

			targets[#targets + 1] = {
				Key = key,
				Pos = pos,
				CatchStart = math.max(data.Start + data.Duration * 0.72, data.End - catch_window),
				End = data.End,
				Weight = weight,
				IsRare = color ~= nil and RARE_SPARKLE_COLORS[color] == true,
				DistFromStart = horiz_dist(start_pos, pos),
			}
		end

		const total = #targets
		if total == 0 then
			break
		end

		-- Sort by landing time bucket (0.1s quantization is strictly transitive for table.sort),
		-- naturally aligning sequential clockwise/CCW bloom circles while favoring closer simultaneous petals.
		table.sort(targets, function(a: PetalTarget, b: PetalTarget): boolean
			const qa = math.floor(a.End * 10)
			const qb = math.floor(b.End * 10)
			if qa ~= qb then
				return qa < qb
			end
			if a.DistFromStart ~= b.DistFromStart then
				return a.DistFromStart < b.DistFromStart
			end
			return a.End < b.End
		end)

		-- Priority-weighted DP chain solver:
		-- Automatically follows full circular Bloom waves in order OR picks the best multi-catch chain for random spawns.
		const score_from = table.create(total, 0)
		const count_from = table.create(total, 1)
		const finish_from = table.create(total, 0)

		local best_target: PetalTarget? = nil
		local best_score = -1
		local best_count = 0
		local best_finish = math.huge
		local best_dist = math.huge

		for i = total, 1, -1 do
			const t = targets[i]
			const pos = t.Pos
			const est_leave = math.min(t.End, math.max(now, t.CatchStart) + 0.14)

			local chain_score = t.Weight
			local chain_count = 1
			local chain_finish = t.End

			for j = i + 1, total do
				const nxt = targets[j]
				const travel = math.max(0, horiz_dist(pos, nxt.Pos) - TRANSIT_RADIUS) / speed
				const arrive_nxt = est_leave + travel

				if arrive_nxt > nxt.End - ARRIVE_MARGIN then
					continue
				end

				if avoid and Hit(avoid, pos, nxt.Pos) then
					continue
				end

				const cand_score = t.Weight + score_from[j]
				const cand_count = 1 + count_from[j]
				const cand_finish = finish_from[j]

				if better_chain(cand_score, cand_count, cand_finish, chain_score, chain_count, chain_finish) then
					chain_score = cand_score
					chain_count = cand_count
					chain_finish = cand_finish
				end
			end

			score_from[i] = chain_score
			count_from[i] = chain_count
			finish_from[i] = chain_finish

			-- Check if player can reach petal i from current position before it expires
			const travel_from_start = math.max(0, t.DistFromStart - TRANSIT_RADIUS) / speed
			const arrive_start = now + travel_from_start

			if arrive_start > t.End - ARRIVE_MARGIN then
				continue
			end

			if avoid and Hit(avoid, start_pos, pos) then
				continue
			end

			if
				better_chain(chain_score, chain_count, chain_finish, best_score, best_count, best_finish)
				or (
					chain_score == best_score
					and chain_count == best_count
					and chain_finish == best_finish
					and t.DistFromStart < best_dist
				)
			then
				best_target = t
				best_score = chain_score
				best_count = chain_count
				best_finish = chain_finish
				best_dist = t.DistFromStart
			end
		end

		if not best_target then
			break
		end

		-- Don't run far across the field for 1 lone low-priority common 8s petal;
		-- commit when it's a Bloom cluster (>= 3 petals or 2+ chain), nearby (<= 20 studs),
		-- high-priority/rare sparkling petal, or an active Petal quest.
		if not quest then
			const is_bloom_wave = total >= BLOOM_CLUSTER_MIN or best_count >= 2
			const is_nearby = best_target.DistFromStart <= NEAR_PETAL_DIST
			const is_high_value = best_target.Weight > 1 or best_target.IsRare
			if not (is_bloom_wave or is_nearby or is_high_value) then
				return true
			end
		end

		-- Pass-through timing: only walk over once we'll arrive right as the petal reaches
		-- head height (<= 0.25s hold), otherwise yield immediately to collect nearby tokens.
		const travel_to_best = math.max(0, best_target.DistFromStart - CATCH_RADIUS) / speed
		if now + travel_to_best < best_target.CatchStart - LEAD_TIME then
			return true
		end

		if not catch_petal(context, bucket, best_target) then
			return false
		end
	end

	return true
end, { "NoFarm" })
return nil
