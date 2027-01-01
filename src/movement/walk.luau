const State = require("@s/state")
const Context = State.Context
const StateConfig = require("@s/core/config").State

const Services = require("@s/services")
const UserInputService = Services.UserInputService
const Heartbeat = Services.RunService.Heartbeat
const PreRender = Services.RunService.PreRender

const function InAir(character: Model, humanoid: Humanoid): boolean
	if humanoid.Jump then
		return true
	end

	const state = humanoid:GetState()
	return state == Enum.HumanoidStateType.Jumping
		or state == Enum.HumanoidStateType.Freefall
		or state == Enum.HumanoidStateType.Landed
		or character:FindFirstChild("Glider") ~= nil
end

const function GroundY(pos: Vector3): number
	const field_pos = State.FieldPosition
	if field_pos and InAir(State.Character, State.Humanoid) then
		return math.min(pos.Y, field_pos.Y + 3.5)
	end

	return pos.Y
end

const function HorizontalDistanceSquared(from: Vector3, to: Vector3): number
	const dx, dz = to.X - from.X, to.Z - from.Z
	return dx * dx + dz * dz
end

const function Stopped(humanoid: Humanoid): boolean
	return humanoid.Health == 0 or Context.Cancelled == true
end

const function Jump()
	const disabled: { ConnectionGarbage? } = {}
	for _, v in getconnections(UserInputService.JumpRequest) do
		table.insert(disabled, v)
		v:Disable()
	end

	-- stylua: ignore start
	State.Humanoid.Jump = true
	for _, v in disabled do v:Enable() end
end

const function WaitUntilLanded(character: Model, humanoid: Humanoid): boolean
	const end_time = os.clock() + 4

	while not Stopped(humanoid) and os.clock() < end_time do
		if not InAir(character, humanoid) then
			return true
		end

		Heartbeat:Wait()
	end

	return false
end

const function MoveTowardFor(humanoid: Humanoid, root: BasePart, target: Vector3, duration: number): boolean
	const x, z = target.X, target.Z

	while not Stopped(humanoid) do
		const pos = root.Position
		const dx, dz = x - pos.X, z - pos.Z

		if dx * dx + dz * dz < 16 or duration <= 0 then
			return true
		end

		humanoid:Move(Vector3.new(dx, 0, dz).Unit, false)
		duration -= PreRender:Wait()
	end

	return false
end

-- At a low frame rate 0.1 seconds is one or two frames, too few to call the character stuck.
const STUCK_FRAMES = 6
const PROGRESS_TIMEOUT = 4
const PROGRESS_RADIUS_SQ = 36

--- Dampen sideways/overshoot momentum before a sharp corner, jump, or glider takeoff
const function BrakeMomentum(humanoid: Humanoid, root: BasePart, next_dir: Vector3?, max_time: number)
	if InAir(State.Character, humanoid) then
		return
	end

	const deadline = os.clock() + max_time
	while not Stopped(humanoid) and os.clock() < deadline do
		const v = root.AssemblyLinearVelocity
		const horiz = Vector3.new(v.X, 0, v.Z)
		const unwanted = if next_dir and next_dir.Magnitude > 0.01
			then horiz - next_dir * math.max(0, horiz:Dot(next_dir))
			else horiz

		if unwanted.Magnitude <= 14 then
			break
		end

		humanoid:Move(Vector3.zero, false)
		PreRender:Wait()
	end
end

const function WalkTo(
	humanoid: Humanoid,
	root: BasePart,
	target: Vector3,
	radius: number,
	spatial: boolean?,
	next_target: Vector3?,
	route_start_y: number?,
	farm_path: boolean?,
	force_brake: boolean?
): boolean
	const bounded = not route_start_y and not farm_path
	const x, y, z = target.X, target.Y, target.Z
	local elapsed, stuck, stuck_frames = 0, 0, 0
	local progress_elapsed = 0
	local last = root.Position
	local anchor = last
	local pos = last

	const safe_turns = not farm_path and StateConfig.movement_safe_turns
	local sharp_turn = false
	local very_sharp = false
	local next_dir: Vector3? = nil

	if safe_turns and next_target then
		const in_vec = Vector3.new(x - pos.X, 0, z - pos.Z)
		const out_vec = Vector3.new(next_target.X - x, 0, next_target.Z - z)
		if in_vec.Magnitude > 2 and out_vec.Magnitude > 2 then
			const out_unit = out_vec.Unit
			const dot = in_vec.Unit:Dot(out_unit)
			next_dir = out_unit
			sharp_turn = dot < 0.65
			very_sharp = dot < 0.35
		end
	end

	const effective_radius = if safe_turns
			and (sharp_turn or force_brake)
			and humanoid.WalkSpeed > 32
		then math.min(radius, 3)
		else radius
	const limit = effective_radius * effective_radius

	while not Stopped(humanoid) and not (farm_path and Context.Cancelled2) do
		const dx, dz = x - pos.X, z - pos.Z
		const dy = if spatial then y - pos.Y else 0
		const horizontal = dx * dx + dz * dz

		if horizontal + dy * dy < limit then
			if safe_turns and (very_sharp or force_brake) and humanoid.WalkSpeed > 36 and y < pos.Y + 3 then
				BrakeMomentum(humanoid, root, next_dir, 0.14)
			end
			return true
		end

		if not sharp_turn and not force_brake and next_target and route_start_y and route_start_y > pos.Y + 2 then
			if horizontal > HorizontalDistanceSquared(pos, next_target) then
				return true
			end
		end

		if
			(bounded and elapsed >= 6)
			or (stuck > 0.1 and stuck_frames >= STUCK_FRAMES)
			or progress_elapsed >= PROGRESS_TIMEOUT
			or horizontal == 0
		then
			break
		end

		humanoid:Move(Vector3.new(dx, 0, dz).Unit, false)
		const dt = PreRender:Wait()
		elapsed += dt

		pos = root.Position
		const drift = pos - anchor
		if drift:Dot(drift) >= PROGRESS_RADIUS_SQ then
			anchor = pos
			progress_elapsed = 0
		else
			progress_elapsed += dt
		end

		if elapsed > 0.2 and (pos - last).Magnitude < 0.1 then
			stuck += dt
			stuck_frames += 1

			if not bounded and stuck > 0.1 and stuck_frames >= STUCK_FRAMES then
				break
			end
		else
			last = pos
			stuck, stuck_frames = 0, 0
		end
	end

	return false
end

-- At low fps, walking into a ladder doesn't start a climb unless the character is in the air,
-- so a blocked step that goes up is retried with a jump.
const function WalkRoute(
	humanoid: Humanoid,
	root: BasePart,
	target: Vector3,
	next_target: Vector3?,
	route_start_y: number,
	force_brake: boolean?
): boolean
	local reached = WalkTo(humanoid, root, target, 4, false, next_target, route_start_y, nil, force_brake)
	local misses = 0

	for _ = 1, 12 do
		const y = root.Position.Y
		if reached or misses >= 3 or Stopped(humanoid) or target.Y < y + 3 then
			break
		end

		Jump()
		reached = WalkTo(humanoid, root, target, 4, false, next_target, route_start_y, nil, force_brake)
		misses = if root.Position.Y > y + 1 then 0 else misses + 1
	end

	return reached
end

return {
	InAir = InAir,
	GroundY = GroundY,
	HorizontalDistanceSquared = HorizontalDistanceSquared,
	Stopped = Stopped,
	Jump = Jump,
	WaitUntilLanded = WaitUntilLanded,
	BrakeMomentum = BrakeMomentum,

	MoveTowardFor = MoveTowardFor,
	WalkTo = WalkTo,
	WalkRoute = WalkRoute,
}
