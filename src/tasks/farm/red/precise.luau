const Manager = require("@s/core/manager")
const State = require("@s/state")

const StateConfig = require("@s/core/config").State
const FarmParticle = require("@s/movement").FarmParticle
const Hit = require("@s/tasks/farm/utils/hit")

const Items = require("@s/listeners/state").Items
const Bucket = Items.Precise
const Group = Items.PreciseGroup
const Collected = Items.PreciseCollected

const GetMesh = require("@s/movement/pathfinding/mesh_cache")
const GetPath = require("@s/movement/pathfinding").GetPath
const Glide = require("@s/movement/pathfinding/glide")
const GetBuffInfo = require("@s/remotes").GetBuffInfo

const Services = require("@s/services")
const RunService = Services.RunService
const WaitWhile = Services.WaitWhile

const CoreStats = Services.LocalPlayer.CoreStats
const Capacity = CoreStats.Capacity
const Pollen = CoreStats.Pollen

type TargetChoice = {
	ID: number,
	Pos: Vector3,
}

const function horiz_dist(a: Vector3, b: Vector3): number
	const dx = a.X - b.X
	const dz = a.Z - b.Z
	return math.sqrt(dx * dx + dz * dz)
end

-- Optimal tour start & next lookahead for remaining untouched targets in the same bee group
const function pick_tour_order(from_pos: Vector3, list: { TargetChoice }, avoid: any?): (TargetChoice?, Vector3?)
	const n = #list
	if n == 0 then
		return nil, nil
	elseif n == 1 then
		return list[1], nil
	elseif n == 2 then
		const a, b = list[1], list[2]
		const d_ab = horiz_dist(a.Pos, b.Pos)
		const p_ab = if avoid and Hit(avoid, a.Pos, b.Pos) then 200 else 0
		const c1 = horiz_dist(from_pos, a.Pos) + d_ab + p_ab
		const c2 = horiz_dist(from_pos, b.Pos) + d_ab + p_ab
		if c1 <= c2 then
			return a, b.Pos
		else
			return b, a.Pos
		end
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

	local best_first: TargetChoice = a
	local best_second: Vector3? = b.Pos
	local best_cost = math.huge

	for _, ord in orders do
		const p1, p2, p3 = ord[1], ord[2], ord[3]
		local cost = horiz_dist(from_pos, p1.Pos) + horiz_dist(p1.Pos, p2.Pos) + horiz_dist(p2.Pos, p3.Pos)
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
			best_first = p1
			best_second = p2.Pos
		end
	end

	return best_first, best_second
end

Manager.Add("precise", function(context)
	const data = context.Precise
	if not data then
		return true
	end
	context.Precise = nil

	local id: number? = data.ID
	local nearest: Vector3? = data.Pos
	const target_group = data.Group or (if id then Group[id] or id else nil)
	const first_target = if id then Bucket[id] else nil
	if not id or not nearest or not first_target or first_target.Touched or Collected[id] then
		return true
	end

	local convert = StateConfig.convert_precise_stand
		and Pollen.Value / math.max(1, Capacity.Value) * 100 >= StateConfig.convert_precise_stand_at

	if data.Action == "Purple" then
		const field_pos = State.FieldPosition
		const field_size = State.FieldSize

		if not field_pos or not field_size then
			return true
		end

		const mesh = GetMesh(field_pos, field_size, context.Avoid)
		const waypoints = GetPath(State.Root.Position, nearest, nil, nil, mesh.Waypoints, mesh.Connections)

		if context.Cancelled or context.Cancelled2 then
			return false
		elseif not waypoints then
			const console = assert(State.Console)
			console.Warn("No path to precise found")

			Collected[id] = true
			return false
		else
			for _, point in waypoints do
				if not FarmParticle(point.Position, 3, Bucket, id) then
					return false
				end
			end

			convert = StateConfig.convert_precise_stand
				and Pollen.Value / math.max(1, Capacity.Value) * 100 >= StateConfig.convert_precise_stand_at

			Collected[id] = true

			if convert or StateConfig.convert_precise_stand and not GetBuffInfo("Scorching Star Aura") then
				context.Priority = Manager.Priorities.precise_avoid
				State.Humanoid:Move(Vector3.zero, false)
				const end_time = os.clock() + 4

				while not context.Cancelled and not context.Cancelled2 and Bucket[id] and os.clock() < end_time do
					RunService.Heartbeat:Wait()
				end
			end

			return true
		end
	elseif data.Action == "All3" then
		-- stylua: ignore start
		const field = State.FieldName
		if not field then return false end
		-- stylua: ignore end

		-- Lock priority to precise_maintain so another Precise Bee spawning targets or a
		-- Star Shower cannot cancel our 3/3 run right before touching the final target.
		context.Priority = Manager.Priorities.precise_maintain

		const root = State.Root
		const end_time = os.clock() + 4.5

		while nearest and id and os.clock() < end_time do
			const remaining_others: { TargetChoice } = {}
			local group_total = 0

			for i, instance in Bucket do
				const same_group = target_group == nil or (Group[i] or i) == target_group
				if not same_group then
					continue
				end

				group_total += 1

				if
					i ~= id
					and not instance.Touched
					and instance.Field == field
					and not Collected[i]
					and not (context.Avoid and Hit(context.Avoid, nearest, instance.Position))
				then
					table.insert(remaining_others, { ID = i, Pos = instance.Position })
				end
			end

			const next_choice = pick_tour_order(nearest, remaining_others, context.Avoid)
			const lookahead = if next_choice then next_choice.Pos else nil

			convert = StateConfig.convert_precise_stand
				and Pollen.Value / math.max(1, Capacity.Value) * 100 >= StateConfig.convert_precise_stand_at
			const stay_in_disk = lookahead == nil and convert and group_total > 2

			const cur_entry = Bucket[id]
			if cur_entry and not cur_entry.Touched and not Collected[id] then
				const glide_res = Glide.GlideToPrecise(nearest, Bucket, id, cur_entry.End, lookahead, stay_in_disk)
				if glide_res == "cancelled" then
					return false
				elseif glide_res ~= "touched" then
					if not FarmParticle(nearest, 3, Bucket, id, nil, true, nil, nil, lookahead, stay_in_disk) then
						return false
					end
				end
			end

			local amount = 0
			const next_candidates: { TargetChoice } = {}
			const now = os.clock()
			const live_speed = math.max(1, State.Humanoid.WalkSpeed)

			for i, instance in Bucket do
				const same_group = target_group == nil or (Group[i] or i) == target_group
				if not same_group then
					continue
				end

				amount += 1

				if
					not instance.Touched
					and instance.Field == field
					and not Collected[i]
					and not (context.Avoid and Hit(context.Avoid, root.Position, instance.Position))
				then
					const dist = horiz_dist(root.Position, instance.Position)
					const edge_dist = math.max(0, dist - 3.5)
					const walk_t = edge_dist / live_speed
					const glide_t = Glide.EstimatePreciseTime(dist)
					const est_t = if glide_t then math.min(walk_t, glide_t) else walk_t

					if instance.End - now - 0.15 < est_t then
						continue
					end

					table.insert(next_candidates, { ID = i, Pos = instance.Position })
				end
			end

			if #next_candidates == 0 then
				convert = StateConfig.convert_precise_stand
					and Pollen.Value / math.max(1, Capacity.Value) * 100 >= StateConfig.convert_precise_stand_at

				if convert and amount > 2 then
					context.Priority = Manager.Priorities.precise_avoid
					State.Humanoid:Move(Vector3.zero, false)

					WaitWhile(function()
						return not context.Cancelled and not context.Cancelled2 and id ~= nil and Bucket[id] ~= nil
					end, 4)
				end

				return true
			else
				const chosen_next = pick_tour_order(root.Position, next_candidates, context.Avoid)
				if chosen_next then
					nearest = chosen_next.Pos
					id = chosen_next.ID
				else
					return true
				end
			end
		end
	elseif data.Action == "TwoOf3" then
		-- Touch up to 2 targets in this bee's group (2 Focus + 1 Red Boost), strictly leaving >= 1 untouched
		-- stylua: ignore start
		const field = State.FieldName
		if not field then return false end
		-- stylua: ignore end

		const root = State.Root
		const end_time = os.clock() + 4.5

		while nearest and id and os.clock() < end_time do
			local group_total = 0
			local touched_count = 0
			for i, instance in Bucket do
				if (target_group == nil or (Group[i] or i) == target_group) and instance.Field == field then
					group_total += 1
					if instance.Touched or Collected[i] then
						touched_count += 1
					end
				end
			end

			const will_be_second = touched_count + 1 >= 2 or group_total - (touched_count + 1) <= 1
			convert = StateConfig.convert_precise_stand
				and Pollen.Value / math.max(1, Capacity.Value) * 100 >= StateConfig.convert_precise_stand_at
			const stay_in_disk = will_be_second and convert

			const cur_entry = Bucket[id]
			if cur_entry and not cur_entry.Touched and not Collected[id] then
				if not FarmParticle(nearest, 3, Bucket, id, nil, true, nil, nil, nil, stay_in_disk) then
					return false
				end
			end

			-- Recount after touching this target
			group_total = 0
			touched_count = 0
			const next_candidates: { TargetChoice } = {}
			const now = os.clock()
			const live_speed = math.max(1, State.Humanoid.WalkSpeed)

			for i, instance in Bucket do
				if (target_group == nil or (Group[i] or i) == target_group) and instance.Field == field then
					group_total += 1
					if instance.Touched or Collected[i] then
						touched_count += 1
					elseif not (context.Avoid and Hit(context.Avoid, root.Position, instance.Position)) then
						const dist = horiz_dist(root.Position, instance.Position)
						const edge_dist = math.max(0, dist - 3.5)
						if instance.End - now - 0.15 >= edge_dist / live_speed then
							table.insert(next_candidates, { ID = i, Pos = instance.Position })
						end
					end
				end
			end

			-- Stop once 2 targets are touched OR only 1 untouched target remains (never touch 3/3!)
			if touched_count >= 2 or group_total - touched_count <= 1 or #next_candidates == 0 then
				convert = StateConfig.convert_precise_stand
					and Pollen.Value / math.max(1, Capacity.Value) * 100 >= StateConfig.convert_precise_stand_at

				if convert then
					context.Priority = Manager.Priorities.precise_avoid
					State.Humanoid:Move(Vector3.zero, false)

					WaitWhile(function()
						return not context.Cancelled and not context.Cancelled2 and id ~= nil and Bucket[id] ~= nil
					end, 4)
				end

				return true
			end

			const chosen_next = pick_tour_order(root.Position, next_candidates, context.Avoid)
			if chosen_next then
				nearest = chosen_next.Pos
				id = chosen_next.ID
			else
				return true
			end
		end
	else
		-- Action == "Single" (1/3): touch 1 target (1 Focus + 2 Red Boosts); stand in it if converting
		const cur_entry = if id then Bucket[id] else nil
		convert = StateConfig.convert_precise_stand
			and Pollen.Value / math.max(1, Capacity.Value) * 100 >= StateConfig.convert_precise_stand_at

		if cur_entry and id and not context.Avoid then
			const glide_res = Glide.GlideToPrecise(nearest, Bucket, id, cur_entry.End, nil, convert)
			if glide_res == "cancelled" then
				return false
			elseif glide_res ~= "touched" then
				if not FarmParticle(nearest, 3, Bucket, id, nil, true, nil, nil, nil, convert) then
					return false
				end
			end
		elseif not FarmParticle(nearest, 3, Bucket, id, nil, true, nil, nil, nil, convert) then
			return false
		end

		convert = StateConfig.convert_precise_stand
			and Pollen.Value / math.max(1, Capacity.Value) * 100 >= StateConfig.convert_precise_stand_at

		if convert then
			context.Priority = Manager.Priorities.precise_avoid
			State.Humanoid:Move(Vector3.zero, false)

			WaitWhile(function()
				return not context.Cancelled and not context.Cancelled2 and id ~= nil and Bucket[id] ~= nil
			end, 4)
		end

		return true
	end

	return true
end, { "NoFarm", "QuestFocus" })
return nil
