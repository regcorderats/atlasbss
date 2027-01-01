const Manager = require("@s/core/manager")
const State = require("@s/state")

const StateConfig = require("@s/core/config").State
const GetBuffInfo = require("@s/remotes").GetBuffInfo
const GetBuffTile = require("@s/remotes").GetBuffTile

const Items = require("@s/listeners/state").Items
const Collected = Items.PreciseCollected
const Group = Items.PreciseGroup
const Bucket = Items.Precise
const FieldBuckets = Items.Field

const CheckRange = require("@s/tasks/farm/utils/check_range")
const Hit = require("@s/tasks/farm/utils/hit")
const FieldColors = require("@s/movement/field").FieldColors
const Glide = require("@s/movement/pathfinding/glide")

const Services = require("@s/services")
const CoreStats = Services.LocalPlayer.CoreStats
const Capacity = CoreStats.Capacity
const Pollen = CoreStats.Pollen

const LINK_TOKEN_THRESHOLD = 12
const AVOID_TARGET_RADIUS = 8

type CandidateTarget = {
	ID: number,
	Pos: Vector3,
	End: number,
	Mark: boolean,
	DistSq: number,
}

type PreciseBeeGroup = {
	GroupID: number,
	AllCount: number,
	TouchedCount: number,
	AnyNonMarkTouched: boolean,
	MarkTarget: CandidateTarget?,
	Untouched: { CandidateTarget },
	AllUntouchedPos: { { ID: number, Pos: Vector3, Mark: boolean } },
}

const function get_buff_state(name: string, now: number): (number, number)
	const tile = GetBuffTile(name)
	if not tile then
		return 0, 0
	end

	const rem = math.max(0, tile.TimerDur - (now - tile.TimerStart))
	return tile.Combo or 0, rem
end

const function count_field_tokens(field_name: string): number
	const fb = FieldBuckets[field_name]
	if not fb then
		return 0
	end

	local count = 0
	for _ in fb.Token do
		count += 1
	end
	for _ in fb.PriorityToken do
		count += 1
	end
	for _ in fb.BuffToken do
		count += 1
	end
	for _ in fb.TokenLink do
		count += 1
	end
	return count
end

const function horiz_dist(a: Vector3, b: Vector3): number
	const dx = a.X - b.X
	const dz = a.Z - b.Z
	return math.sqrt(dx * dx + dz * dz)
end

-- Pick the starting target of the shortest tour through all untouched targets (up to 3 -> max 6 orders)
-- so we run endpoint-to-endpoint (A -> B -> C) instead of starting in the middle and zigzagging.
const function pick_optimal_tour_first(start_pos: Vector3, list: { CandidateTarget }, avoid: any?): CandidateTarget?
	const n = #list
	if n == 0 then
		return nil
	elseif n == 1 then
		return list[1]
	elseif n == 2 then
		const a, b = list[1], list[2]
		const d_ab = horiz_dist(a.Pos, b.Pos)
		const p_ab = if avoid and Hit(avoid, a.Pos, b.Pos) then 200 else 0
		const c1 = horiz_dist(start_pos, a.Pos) + d_ab + p_ab
		const c2 = horiz_dist(start_pos, b.Pos) + d_ab + p_ab
		return if c1 <= c2 then a else b
	end

	const a, b, c = list[1], list[2], list[3]
	const orders = {
		{ a, b, c },
		{ a, c, b },
		{ b, a, c },
		{ b, c, a },
		{ c, a, b },
		{ c, b, a },
	}

	local best: CandidateTarget = a
	local best_cost = math.huge

	for _, ord in orders do
		const p1, p2, p3 = ord[1], ord[2], ord[3]
		local cost = horiz_dist(start_pos, p1.Pos) + horiz_dist(p1.Pos, p2.Pos) + horiz_dist(p2.Pos, p3.Pos)
		if avoid then
			if Hit(avoid, p1.Pos, p2.Pos) then
				cost += 200
			end
			if Hit(avoid, p2.Pos, p3.Pos) then
				cost += 200
			end
		end

		if cost < best_cost then
			best_cost = cost
			best = p1
		end
	end

	return best
end

Manager.Add("precise_avoid", function(context)
	if not next(Bucket) then
		Manager.EnabledTasks.precise_avoid = nil
		Manager.EnabledTasks.precise = nil
		return false
	end

	-- stylua: ignore start
	const field = State.FieldName
	if not field then return false end
	-- stylua: ignore end

	const convert = StateConfig.convert_precise_stand
		and Pollen.Value / math.max(1, Capacity.Value) * 100 >= StateConfig.convert_precise_stand_at

	if not StateConfig.precise and not convert then
		return true
	end

	const server_now = workspace:GetServerTimeNow()
	const now = os.clock()
	const speed = math.max(1, State.Humanoid.WalkSpeed)
	const start_pos = State.Root.Position

	const prec_combo, prec_rem = get_buff_state("Precision", server_now)
	const red_combo, red_rem = get_buff_state("Red Boost", server_now)
	const focus_combo, focus_rem = get_buff_state("Focus", server_now)

	local mark_count = 0
	for _ in Items.PreciseMark do
		mark_count += 1
	end

	const scorching_active = StateConfig.scorching and GetBuffInfo("Scorching Star Aura") ~= nil
	const need_precision = prec_combo < 10 or prec_rem <= StateConfig.precise_refresh_sec
	const field_color = FieldColors[field]
	const red_useful = field_color == nil or field_color == "Red"

	-- Red Boost lasts 15s max, Focus lasts 20s max: refresh proactively before stacks drop
	const need_red_boost = red_useful and (red_combo < 10 or red_rem <= 9)
	const need_focus = focus_combo < 10 or focus_rem <= 11

	const smart_10x = StateConfig.precise_smart_10x and not need_precision
	const many_tokens = if smart_10x then count_field_tokens(field) >= LINK_TOKEN_THRESHOLD else false

	const want_mark = not need_precision
		and StateConfig.precise_mark
		and (not scorching_active or mark_count < 3)
		and mark_count < 3

	-- Group all targets on this field by their Precise Bee FEID so we never mix targets across bees
	const groups: { [number]: PreciseBeeGroup } = {}

	for i, instance in Bucket do
		if instance.Field ~= field then
			continue
		end

		const gid = Group[i] or i
		local g: PreciseBeeGroup? = groups[gid]
		if not g then
			const created: PreciseBeeGroup = {
				GroupID = gid,
				AllCount = 0,
				TouchedCount = 0,
				AnyNonMarkTouched = false,
				MarkTarget = nil,
				Untouched = {},
				AllUntouchedPos = {},
			}
			groups[gid] = created
			g = created
		end

		const group_entry = g :: PreciseBeeGroup
		group_entry.AllCount += 1
		const is_done = instance.Touched == true or Collected[i] == true
		const is_mark = instance.Mark == true

		if is_done then
			group_entry.TouchedCount += 1
			if not is_mark then
				group_entry.AnyNonMarkTouched = true
			end
			continue
		end

		const pos = instance.Position
		table.insert(group_entry.AllUntouchedPos, { ID = i, Pos = pos, Mark = is_mark })

		const dx = pos.X - start_pos.X
		const dz = pos.Z - start_pos.Z
		const dist_sq = dx * dx + dz * dz
		const dist = math.sqrt(dist_sq)
		const edge_dist = math.max(0, dist - 3.5)
		const walk_t = edge_dist / speed
		const glide_t = Glide.EstimatePreciseTime(dist)
		const est_t = if glide_t then math.min(walk_t, glide_t) else walk_t

		if instance.End - now - 0.15 < est_t then
			continue
		end

		if
			context.XFlame and not CheckRange(pos, context.Origin, context.Range)
			or context.Avoid and Hit(context.Avoid, start_pos, pos)
		then
			continue
		end

		const cand: CandidateTarget = {
			ID = i,
			Pos = pos,
			End = instance.End,
			Mark = is_mark,
			DistSq = dist_sq,
		}

		table.insert(group_entry.Untouched, cand)
		if is_mark then
			group_entry.MarkTarget = cand
		end
	end

	-- Pick the best Precise Bee group (FEID) and target within that single group
	local chosen_id: number?
	local chosen_gid: number?
	local chosen_action: string?
	local chosen_pos: Vector3?
	local chosen_rank = -1
	local chosen_dist = math.huge

	for gid, g in groups do
		if #g.Untouched == 0 then
			continue
		end

		local target: CandidateTarget?
		local action: string?
		local rank = 0

		-- Decide mode for this bee's 3-target group.
		-- BSS Target Practice:
		--   3/3 -> Precision + Token Link (0 Focus, 0 Red Boost)
		--   2/3 -> 2 Focus + 1 Red Boost (and converts + links tokens if standing on target when shot)
		--   1/3 -> 1 Focus + 2 Red Boost (+ Precise Mark if farthest target on Gifted; converts if standing)
		--   0/3 -> 3 Red Boosts
		local mode = "All3"
		if need_precision then
			mode = "All3"
		elseif want_mark and g.AllCount == 3 and g.MarkTarget and not g.AnyNonMarkTouched then
			-- Gifted Precise Mark (1/3): grants Precise Mark + 1 Focus + 2 Red Boosts (+ converts if bag >= threshold)
			mode = "Purple"
		elseif smart_10x then
			if need_red_boost then
				if not convert and not need_focus and red_combo < 7 then
					mode = "MissAll"
				else
					mode = "Single"
				end
			elseif need_focus then
				mode = "TwoOf3"
			elseif many_tokens then
				-- Both Focus & Red Boost are healthy (10x) and field is flooded with 12+ tokens:
				-- use 3/3 as a Token Link vacuum + top off Precision.
				mode = "All3"
			else
				-- Proactively refresh 1 Focus + 2 Red Boosts (and convert if bag >= threshold)
				-- instead of running unnecessary 3/3 when Precision still has plenty of time left.
				mode = "Single"
			end
		end

		if mode == "Purple" then
			const mt = g.MarkTarget
			if mt then
				target = mt
				action = "Purple"
				rank = 3

				const avoid = context.Avoid or {}
				context.Avoid = avoid
				for _, u in g.AllUntouchedPos do
					if u.ID ~= mt.ID then
						avoid[u.Pos] = AVOID_TARGET_RADIUS
					end
				end
			end
		elseif mode == "MissAll" then
			-- Avoid all 3 targets so all 3 spawn Red Boost tokens
			const avoid = context.Avoid or {}
			context.Avoid = avoid
			for _, u in g.AllUntouchedPos do
				avoid[u.Pos] = AVOID_TARGET_RADIUS
			end
		elseif mode == "Single" then
			if g.TouchedCount == 0 then
				-- Touch only 1 nearest target (1 Focus + 2 Red Boosts; stands to convert if bag >= threshold)
				local nearest_c: CandidateTarget?
				for _, c in g.Untouched do
					if not nearest_c or c.DistSq < nearest_c.DistSq then
						nearest_c = c
					end
				end
				if nearest_c then
					target = nearest_c
					action = "Single"
					rank = if convert then 4 else 2

					const avoid = context.Avoid or {}
					context.Avoid = avoid
					for _, u in g.AllUntouchedPos do
						if u.ID ~= nearest_c.ID then
							avoid[u.Pos] = AVOID_TARGET_RADIUS
						end
					end
				end
			else
				-- Already touched 1 target: avoid remaining targets so they drop Red Boost
				const avoid = context.Avoid or {}
				context.Avoid = avoid
				for _, u in g.AllUntouchedPos do
					avoid[u.Pos] = AVOID_TARGET_RADIUS
				end
			end
		elseif mode == "TwoOf3" then
			-- Touch up to 2 targets (2 Focus + 1 Red Boost), strictly leaving at least 1 untouched
			const remaining_untouched = g.AllCount - g.TouchedCount
			if g.TouchedCount < 2 and remaining_untouched > 1 then
				-- Leave the farthest target untouched and pick the nearest among the other(s)
				local farthest_id: number?
				local farthest_dist = -1
				for _, c in g.Untouched do
					if c.DistSq > farthest_dist then
						farthest_dist = c.DistSq
						farthest_id = c.ID
					end
				end

				local nearest_c: CandidateTarget?
				for _, c in g.Untouched do
					if c.ID ~= farthest_id and (not nearest_c or c.DistSq < nearest_c.DistSq) then
						nearest_c = c
					end
				end
				if not nearest_c then
					nearest_c = g.Untouched[1]
				end

				if nearest_c then
					target = nearest_c
					action = "TwoOf3"
					rank = if g.TouchedCount > 0 then 4 else (if convert then 3 else 2)

					if farthest_id and farthest_id ~= nearest_c.ID then
						const avoid = context.Avoid or {}
						context.Avoid = avoid
						for _, u in g.AllUntouchedPos do
							if u.ID == farthest_id then
								avoid[u.Pos] = AVOID_TARGET_RADIUS
							end
						end
					end
				end
			else
				-- Already touched 2 targets: avoid the last target so it drops Red Boost instead of 3/3
				const avoid = context.Avoid or {}
				context.Avoid = avoid
				for _, u in g.AllUntouchedPos do
					avoid[u.Pos] = AVOID_TARGET_RADIUS
				end
			end
		else
			-- Mode == "All3": follow the shortest tour through this single bee's FEID targets (3/3)
			const first_c = pick_optimal_tour_first(start_pos, g.Untouched, context.Avoid)

			if first_c then
				target = first_c
				action = "All3"
				-- Strongly prioritize finishing a group we already started touching (1/3 or 2/3 -> 3/3)
				rank = if g.TouchedCount > 0 then 5 else (if need_precision then 4 else 2)
			end
		end

		if target and action then
			if rank > chosen_rank or (rank == chosen_rank and target.DistSq < chosen_dist) then
				chosen_rank = rank
				chosen_dist = target.DistSq
				chosen_id = target.ID
				chosen_gid = gid
				chosen_action = action
				chosen_pos = target.Pos
			end
		end
	end

	if chosen_id and chosen_action and chosen_pos then
		context.Precise = {
			ID = chosen_id,
			Group = chosen_gid,
			Action = chosen_action,
			Pos = chosen_pos,
		}
	end

	return true
end, { "NoFarm", "QuestFocus" })
return nil
