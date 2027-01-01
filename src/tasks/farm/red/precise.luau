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
const GetBuffInfo = require("@s/remotes").GetBuffInfo

const Services = require("@s/services")
const RunService = Services.RunService
const WaitWhile = Services.WaitWhile

const CoreStats = Services.LocalPlayer.CoreStats
const Capacity = CoreStats.Capacity
const Pollen = CoreStats.Pollen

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
	elseif data.Action == "All3" or convert then
		-- stylua: ignore start
		const field = State.FieldName
		if not field then return false end
		-- stylua: ignore end

		const root = State.Root
		const speed = math.max(1, State.Humanoid.WalkSpeed)
		const end_time = os.clock() + 4.5

		while nearest and os.clock() < end_time do
			-- Look ahead to the next untouched target in this bee's group so FarmParticle
			-- glides smoothly out of this disk toward the next target without braking.
			local lookahead: Vector3?
			local lookahead_dist: number?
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
					const dx = instance.Position.X - nearest.X
					const dz = instance.Position.Z - nearest.Z
					const d = dx * dx + dz * dz
					if not lookahead_dist or d < lookahead_dist then
						lookahead = instance.Position
						lookahead_dist = d
					end
				end
			end

			convert = StateConfig.convert_precise_stand
				and Pollen.Value / math.max(1, Capacity.Value) * 100 >= StateConfig.convert_precise_stand_at
			const stay_in_disk = lookahead == nil and convert and group_total > 2

			if not FarmParticle(nearest, 3, Bucket, id, nil, true, nil, nil, lookahead, stay_in_disk) then
				return false
			end

			local valid, amount = 0, 0
			local id2: number?, nearest2: Vector3?, nearestd2: number?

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
					const dx = instance.Position.X - root.Position.X
					const dz = instance.Position.Z - root.Position.Z
					const distance = dx * dx + dz * dz

					if instance.End - os.clock() - 0.35 < math.sqrt(distance) / speed then
						continue
					end

					valid += 1
					if not nearestd2 or distance < nearestd2 then
						nearest2 = instance.Position
						nearestd2 = distance
						id2 = i
					end
				end
			end

			if valid == 0 then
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
				nearest = nearest2
				id = id2
			end
		end
	elseif FarmParticle(nearest, 3, Bucket, id, nil, true) then
		return false
	end

	return true
end, { "NoFarm" })
return nil
