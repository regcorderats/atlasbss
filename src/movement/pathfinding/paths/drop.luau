const State = require("@s/state")
const PreRender = require("@s/services").RunService.PreRender

const Walk = require("@s/movement/walk")
const Stopped = Walk.Stopped
const InAir = Walk.InAir
const MoveTowardFor = Walk.MoveTowardFor
const Jump = Walk.Jump
const WaitUntilLanded = Walk.WaitUntilLanded
const BrakeMomentum = Walk.BrakeMomentum
const DistanceSq = Walk.HorizontalDistanceSquared

const DROP_PROBES = {
	Vector3.zero,
	Vector3.new(0, 0, 2),
	Vector3.new(0, 0, 3.5),
	Vector3.new(0, 0, -1.5),
}

const function has_dropped_into_shaft(pos: Vector3, hole: Vector3): boolean
	if pos.Y < hole.Y - 24 then
		return true
	end
	return pos.Y < hole.Y - 10 and DistanceSq(pos, hole) <= 36
end

const function creep_to_drop(
	humanoid: Humanoid,
	root: BasePart,
	point: Vector3,
	hole: Vector3,
	deadline: number,
	hold_time: number
): boolean
	local reached_at: number? = nil
	local last_pos = root.Position
	local stuck_time = 0

	while not Stopped(humanoid) and os.clock() < deadline do
		const pos = root.Position
		if has_dropped_into_shaft(pos, hole) then
			humanoid:Move(Vector3.zero, false)
			return true
		end

		const dx, dz = point.X - pos.X, point.Z - pos.Z
		const dist_sq = dx * dx + dz * dz

		if dist_sq <= 2.25 then
			humanoid:Move(Vector3.zero, false)
			const now = os.clock()
			const since = reached_at or now
			reached_at = since
			if now - since >= hold_time then
				return false
			end
		else
			reached_at = nil
			const vel = root.AssemblyLinearVelocity
			const horiz_speed = math.sqrt(vel.X * vel.X + vel.Z * vel.Z)
			-- At high WalkSpeed (Haste/Oil/Bear Morph), damp velocity near the hole so
			-- the character does not skim straight across the narrow drop opening.
			if dist_sq <= 36 and horiz_speed > 24 then
				humanoid:Move(Vector3.zero, false)
			else
				humanoid:Move(Vector3.new(dx, 0, dz).Unit, false)
			end
		end

		const dt = PreRender:Wait()
		const next_pos = root.Position
		if not reached_at and (next_pos - last_pos).Magnitude < 0.08 then
			stuck_time += dt
			if stuck_time >= 0.35 then
				if next_pos.Y < hole.Y - 2 and DistanceSq(next_pos, hole) > 20 then
					-- Still slightly below the top of the White Tunnel ramp/stairs
					Jump()
				else
					break
				end
				stuck_time = 0
			end
		else
			last_pos = next_pos
			stuck_time = 0
		end
	end

	humanoid:Move(Vector3.zero, false)
	return has_dropped_into_shaft(root.Position, hole)
end

const function step_off_ledge(humanoid: Humanoid, root: BasePart, hole: Vector3, timeout: number): boolean
	const deadline = os.clock() + timeout
	for _, offset in DROP_PROBES do
		if Stopped(humanoid) or os.clock() >= deadline then
			break
		end
		if creep_to_drop(humanoid, root, hole + offset, hole, deadline, 0.25) then
			return true
		end
	end

	humanoid:Move(Vector3.zero, false)
	return has_dropped_into_shaft(root.Position, hole)
end

const function DropWait(target: Vector3): boolean
	const character, humanoid, root = State.Character, State.Humanoid, State.Root

	if InAir(character, humanoid) then
		task.wait(0.5)
		if not WaitUntilLanded(character, humanoid) then
			return false
		end
	end

	-- If still standing high above the landing (e.g. missed the hole or started path at the drop node),
	-- carefully step over the drop opening and wait until landed at target height.
	if root.Position.Y > target.Y + 12 then
		const hole = Vector3.new(target.X, root.Position.Y, target.Z)
		if not step_off_ledge(humanoid, root, hole, 3.5) then
			return false
		end
		if not WaitUntilLanded(character, humanoid) then
			return false
		end
	end

	humanoid:Move(Vector3.zero, false)
	return math.abs(root.Position.Y - target.Y) <= 12
end

const function TunnelBearDrop(target: Vector3): boolean
	const humanoid, root = State.Humanoid, State.Root
	if has_dropped_into_shaft(root.Position, target) then
		humanoid:Move(Vector3.zero, false)
		return true
	end

	-- Kill forward momentum from climbing the White Tunnel ramp before aligning to the hole
	humanoid:Move(Vector3.zero, false)
	BrakeMomentum(humanoid, root, nil, 0.18)
	if Stopped(humanoid) then
		return false
	end

	return step_off_ledge(humanoid, root, target, 4)
end

const function Night(target: Vector3): boolean
	const character, humanoid, root = State.Character, State.Humanoid, State.Root
	task.wait(0.25)

	if Stopped(humanoid) then
		return false
	end

	Jump()
	return MoveTowardFor(humanoid, root, target, 1) and WaitUntilLanded(character, humanoid)
end

return {
	DropWait = DropWait,
	TunnelBearDrop = TunnelBearDrop,
	Night = Night,
}
