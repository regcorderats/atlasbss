const Types = require("@s/types")
const State = require("@s/state")
const StateConfig = require("@s/core/config").State
const Remotes = require("@s/remotes")

const Services = require("@s/services")
const Heartbeat = Services.RunService.Heartbeat
const PreRender = Services.RunService.PreRender
const ShiftLock = require("@s/movement/face").ShiftLock
const FindField = require("@s/movement/field").Find
const Items = require("@s/listeners/state").Items
const FieldBuckets = Items.Field
const GetBuffInfo = Remotes.GetBuffInfo

const Walk = require("@s/movement/walk")
const DistanceSq = Walk.HorizontalDistanceSquared
const Stopped = Walk.Stopped

type PlayerStats = {
	WalkSpeed: number,
	JumpSpeed: number,
	Gravity: number,
	RootHeight: number,
}

type Flight = {
	Time: number,
	OpenTime: number,
	CoastDistance: number,
	CloseHeight: number,
}

type GroundPoint = {
	Position: Vector3,
	Usable: boolean,
	PathIndex: number?,
	WalkTime: number,
}

type Candidate = {
	Landing: number,
	TotalTime: number,
	Flight: Flight,
}

const GLIDE_SPEED = 70
const GLIDE_FALL_SPEED = 24

--game blocks opening until 0.2s after falling
const MIN_OPEN_TIME = 0.24

--game waits 0.1s before moving you
const HOVER_TIME = 0.11

--deceleration after closing the glider, measured in game
const COAST_DECELERATION = 145

--smaller drops count as slopes or steps
const LEDGE_HEIGHT = 3

-- Precise target low-Haste glider dash tuning (BSS disk radius = 4.25 studs, +20 studs height)
const PRECISE_MIN_DIST = 26
const PRECISE_MAX_DIST = 78
const PRECISE_MAX_WALKSPEED = 52
const PRECISE_DISK_RADIUS = 4.25
const PRECISE_CLOSE_LEAD = 1.0
const PRECISE_HEIGHT_MARGIN = 1.2

const VALUABLE_GROUND_BUFFS: { read [string]: boolean? } = {
	Haste = true,
	Precision = true,
	["Baby Love"] = true,
	Melody = true,
}

const params = RaycastParams.new()
params.RespectCanCollide = true

--if game lags out and cant open glider
local disabled_until = 0

const function horizontal_distance(from: Vector3, to: Vector3): number
	return math.sqrt(DistanceSq(from, to))
end

const function get_player_stats(): PlayerStats?
	if Remotes.Cache().EquippedParachute ~= "Glider" then
		return nil
	end

	const humanoid = State.Humanoid
	const gravity = workspace.Gravity

	return {
		WalkSpeed = humanoid.WalkSpeed,
		JumpSpeed = if humanoid.UseJumpPower then humanoid.JumpPower else math.sqrt(2 * gravity * humanoid.JumpHeight),
		Gravity = gravity,
		RootHeight = humanoid.HipHeight + State.Root.Size.Y / 2,
	}
end

const function update_raycast_params()
	params.ExcludeInstances = { State.Character }
	params.CollisionGroup = State.Root.CollisionGroup
end

const function coast_distance(player: PlayerStats, time: number): number
	const slowing = math.min(time, math.max(GLIDE_SPEED - player.WalkSpeed, 0) / COAST_DECELERATION)
	return GLIDE_SPEED * slowing - COAST_DECELERATION / 2 * slowing * slowing + player.WalkSpeed * (time - slowing)
end

const function fall_time(player: PlayerStats, height: number): number
	const sink, gravity = GLIDE_FALL_SPEED, player.Gravity
	return (math.sqrt(sink * sink + 2 * gravity * math.max(height, 0)) - sink) / gravity
end

const function calculate_flight(player: PlayerStats, distance: number, rise: number, margin: number): Flight?
	const walk_speed, jump_speed, gravity = player.WalkSpeed, player.JumpSpeed, player.Gravity

	const peak_time = jump_speed / gravity
	const slope = GLIDE_FALL_SPEED / GLIDE_SPEED
	const min_clearance = 0.5 + margin * 0.15
	-- Prefer landing points where the glider naturally reaches the ground without cutting off mid-air
	const max_touchdown_height = 4.5 + margin * 0.45

	local open = MIN_OPEN_TIME
	while true do
		const remaining = distance - walk_speed * open
		if remaining <= 0 then
			return nil
		end

		const height = jump_speed * open - gravity / 2 * open * open - rise
		const height_at_target = height - remaining * slope

		if height_at_target >= min_clearance then
			-- Glide all the way to natural ground touchdown (no premature mid-air fold/coast)
			const extra_drop_dist = math.max(0, height_at_target - max_touchdown_height) / slope
			const total_glide_dist = remaining + extra_drop_dist
			if height_at_target <= max_touchdown_height then
				return {
					Time = open + HOVER_TIME + remaining / GLIDE_SPEED,
					OpenTime = open,
					CoastDistance = 0,
					CloseHeight = height_at_target,
				}
			end

			-- Steep drop (e.g. GlideOnly from high ledge): fly over target then descend cleanly
			const fall = fall_time(player, height_at_target)
			return {
				Time = open + HOVER_TIME + math.min(remaining, total_glide_dist) / GLIDE_SPEED + fall,
				OpenTime = open,
				CoastDistance = 0,
				CloseHeight = height_at_target,
			}
		end

		if open >= peak_time then
			return nil
		end

		open = math.min(open + 0.04, peak_time)
	end
end

const function find_ground(position: Vector3, depth: number, root_height: number): Vector3?
	const hit = workspace:Raycast(position + Vector3.new(0, 3, 0), Vector3.new(0, -depth - root_height - 3, 0), params)
	return if hit then Vector3.new(position.X, hit.Position.Y + root_height, position.Z) else nil
end

const function is_flight_clear(from: Vector3, to: Vector3, flight: Flight, player: PlayerStats, margin: number): boolean
	const direction = Vector3.new(to.X - from.X, 0, to.Z - from.Z).Unit

	-- Forward runoff floor check (widened by safety margin)
	if not find_ground(to + direction * (6 + margin), LEDGE_HEIGHT, player.RootHeight) then
		return false
	end

	-- Side width & short-landing floor checks so glider does not aim onto narrow ramps/cliffs
	if margin > 0 then
		const right = Vector3.new(-direction.Z, 0, direction.X)
		const side_pad = math.clamp(margin * 0.75, 1.5, 5)
		if
			not find_ground(to + right * side_pad, LEDGE_HEIGHT, player.RootHeight)
			or not find_ground(to - right * side_pad, LEDGE_HEIGHT, player.RootHeight)
		then
			return false
		end

		if margin >= 2 then
			const back_pad = math.min(4, margin * 0.6)
			if not find_ground(to - direction * back_pad, LEDGE_HEIGHT, player.RootHeight) then
				return false
			end
		end
	end

	const function jump_position(time: number): Vector3
		const height = player.JumpSpeed * time - player.Gravity / 2 * time * time
		return from + direction * player.WalkSpeed * time + Vector3.new(0, height, 0)
	end

	const points = {
		jump_position(flight.OpenTime / 2),
		jump_position(flight.OpenTime),
		to - direction * flight.CoastDistance + Vector3.new(0, flight.CloseHeight, 0),
		to + Vector3.yAxis,
	}

	const rotation = CFrame.lookAlong(Vector3.zero, direction)
	const box_size = Vector3.new(3 + margin * 0.35, 4 + margin * 0.2, 3 + margin * 0.35)
	local last = from

	for _, point in points do
		const delta = point - last
		if delta.Magnitude > 0.05 and workspace:Blockcast(rotation + last, box_size, delta, params) then
			return false
		end

		last = point
	end

	return true
end

const function find_ledge(high: Vector3, low: Vector3, player: PlayerStats): Vector3
	const depth = high.Y - low.Y + LEDGE_HEIGHT
	const low_point = Vector3.new(low.X, high.Y, low.Z)
	local safe, unsafe = 0, 1

	for _ = 1, 4 do
		const middle = (safe + unsafe) / 2
		const ground = find_ground(high:Lerp(low_point, middle), depth, player.RootHeight)

		if ground and high.Y - ground.Y < LEDGE_HEIGHT then
			safe = middle
		else
			unsafe = middle
		end
	end

	return high:Lerp(low_point, safe)
end

const function add_ground_point(
	ground_points: { GroundPoint },
	position: Vector3,
	usable: boolean,
	index: number?,
	player: PlayerStats
)
	const last = ground_points[#ground_points]
	if last then
		const from = last.Position
		const falling = from.Y - position.Y > LEDGE_HEIGHT
		const distance = if falling then horizontal_distance(from, position) else (position - from).Magnitude
		last.WalkTime = distance / player.WalkSpeed
	end

	table.insert(ground_points, {
		Position = position,
		Usable = usable,
		PathIndex = index,
		WalkTime = 0,
	})
end

const function add_ground_between(ground_points: { GroundPoint }, from: Vector3, to: Vector3, player: PlayerStats)
	const highest_y = math.max(from.Y, to.Y)
	const depth = math.abs(from.Y - to.Y) + LEDGE_HEIGHT

	const step_count = math.ceil(horizontal_distance(from, to) / 5)
	local last = from

	for i = 1, step_count do
		const flat = from:Lerp(to, i / step_count)
		const above = Vector3.new(flat.X, highest_y, flat.Z)
		const ground = if i == step_count then to else find_ground(above, depth, player.RootHeight)

		if ground and last.Y - ground.Y > LEDGE_HEIGHT then
			const edge = find_ledge(last, ground, player)

			if horizontal_distance(last, edge) > 1 then
				add_ground_point(ground_points, edge, true, nil, player)
			end
		end

		if i < step_count then
			add_ground_point(ground_points, ground or flat, ground ~= nil, nil, player)
			last = ground or last
		end
	end
end

const function find_fastest_flights(
	ground_points: { GroundPoint },
	player: PlayerStats,
	margin: number
): { [number]: number? }
	const count = #ground_points
	const flights: { [number]: number? } = {}

	const best: { [number]: number } = {
		[count] = 0,
	}

	for i = count - 1, 1, -1 do
		const ground_point = ground_points[i]
		const from = ground_point.Position
		local best_time = ground_point.WalkTime + best[i + 1]

		if ground_point.Usable then
			const candidates: { Candidate } = {}
			local travelled = 0

			for j = i + 1, count do
				travelled += ground_points[j - 1].WalkTime * player.WalkSpeed
				if travelled > 400 then
					break
				end

				if not ground_points[j].Usable then
					continue
				end

				const to = ground_points[j].Position
				const distance = horizontal_distance(from, to)
				const after = best[j] + 0.15

				if distance / GLIDE_SPEED + MIN_OPEN_TIME + HOVER_TIME + after >= best_time then
					continue
				end

				const flight = calculate_flight(player, distance, to.Y - from.Y, margin)
				if flight and flight.Time + after < best_time then
					table.insert(candidates, { Landing = j, TotalTime = flight.Time + after, Flight = flight })
				end
			end

			table.sort(candidates, function(a: Candidate, b: Candidate): boolean
				return a.TotalTime < b.TotalTime
			end)

			for k = 1, math.min(#candidates, 12) do
				const candidate = candidates[k]

				if
					is_flight_clear(from, ground_points[candidate.Landing].Position, candidate.Flight, player, margin)
				then
					best_time = candidate.TotalTime
					flights[i] = candidate.Landing
					break
				end
			end
		end

		best[i] = best_time
	end

	return flights
end

const function add_route_section(
	result: Types.Path,
	path: Types.Path,
	ground_points: { GroundPoint },
	player: PlayerStats,
	margin: number
)
	const flights = find_fastest_flights(ground_points, player, margin)
	local i = 1

	while i <= #ground_points do
		const landing = flights[i]

		if landing then
			table.insert(result, { Position = ground_points[i].Position, Label = "" })
			table.insert(result, { Position = ground_points[landing].Position, Label = "Glide" })
			i = landing
		else
			i += 1
			const ground_point = ground_points[i]

			if ground_point and ground_point.PathIndex then
				table.insert(result, path[ground_point.PathIndex])
			end
		end
	end
end

const function GetRoute(start: Vector3, path: Types.Path): Types.Path
	const player = get_player_stats()
	if not player or player.WalkSpeed <= 0 or GLIDE_SPEED <= player.WalkSpeed or os.clock() < disabled_until then
		return path
	end

	update_raycast_params()
	const margin = StateConfig.glider_safety
	const result: Types.Path = {}
	local ground_points: { GroundPoint } = {}

	const function add_path_point(position: Vector3, index: number?): Vector3
		const ground = find_ground(position, LEDGE_HEIGHT, player.RootHeight)
		const point = ground or position

		add_ground_point(ground_points, point, ground ~= nil, index, player)
		return point
	end

	local last = add_path_point(start)

	for i, point in path do
		const label = point.Label

		if label == "" then
			const ground = find_ground(point.Position, LEDGE_HEIGHT, player.RootHeight)
			add_ground_between(ground_points, last, ground or point.Position, player)
			last = add_path_point(point.Position, i)
		elseif label == "Jump" or label == "Jump1" then
			last = add_path_point(point.Position, i)
		else
			add_route_section(result, path, ground_points, player, margin)
			table.insert(result, point)

			ground_points = {}
			last = add_path_point(point.Position)
		end
	end

	add_route_section(result, path, ground_points, player, margin)
	return result
end

const function wait_until_can_jump(humanoid: Humanoid, timeout: number): boolean
	const end_time = os.clock() + timeout

	while not Stopped(humanoid) and os.clock() < end_time do
		if humanoid:GetState() == Enum.HumanoidStateType.Running then
			return true
		end
		PreRender:Wait()
	end

	return false
end

const function toggle_glider(humanoid: Humanoid, root: BasePart, opened: boolean): boolean
	if (root:FindFirstChild("SteeringVelocity") ~= nil) == opened then
		humanoid.Jump = false
		return true
	end

	humanoid.Jump = not humanoid.Jump
	return false
end

const function walk_to_takeoff(
	humanoid: Humanoid,
	root: BasePart,
	target: Vector3,
	player: PlayerStats,
	margin: number
): Flight?
	const start = root.Position
	const end_time = os.clock() + 1

	while not Stopped(humanoid) and os.clock() < end_time and DistanceSq(start, root.Position) < 36 do
		const position = root.Position
		const flight = calculate_flight(player, horizontal_distance(position, target), target.Y - position.Y, margin)

		if flight and is_flight_clear(position, target, flight, player, margin) then
			return flight
		end

		const offset = Vector3.new(target.X - position.X, 0, target.Z - position.Z)
		if offset.Magnitude < 4 then
			break
		end

		humanoid:Move(offset.Unit, false)
		PreRender:Wait()
	end

	return nil
end

const function do_glide(
	humanoid: Humanoid,
	root: BasePart,
	target: Vector3,
	player: PlayerStats,
	flight: Flight,
	margin: number
): boolean
	const init_pos = root.Position
	const init_dir = Vector3.new(target.X - init_pos.X, 0, target.Z - init_pos.Z)
	const direction = if init_dir.Magnitude > 0.01 then init_dir.Unit else Vector3.zAxis

	if StateConfig.movement_safe_turns then
		Walk.BrakeMomentum(humanoid, root, direction, 0.14)
		if Stopped(humanoid) then
			return false
		end
	end

	const started = os.clock()
	const end_time = started + flight.Time + 2.5

	const open_time = flight.OpenTime
	local opening, opened, closing, closed = false, false, false, false
	Walk.Jump()

	while os.clock() < end_time do
		if Stopped(humanoid) then
			humanoid.Jump = false
			return false
		end

		const position = root.Position
		const offset = Vector3.new(target.X - position.X, 0, target.Z - position.Z)

		const remaining = offset:Dot(direction)
		const elapsed = os.clock() - started

		if elapsed > MIN_OPEN_TIME and humanoid.FloorMaterial ~= Enum.Material.Air then
			break
		end

		if offset.Magnitude > 1 then
			humanoid:Move(offset.Unit, false)
		else
			humanoid:Move(Vector3.zero, false)
		end

		if not opened then
			const facing = root.CFrame.LookVector:Dot(offset.Unit) > 0.97
			opening = opening or (elapsed >= open_time and facing)

			if opening then
				opened = toggle_glider(humanoid, root, true)
			end
		elseif not closed then
			-- Keep movement glider open all the way until natural ground touchdown!
			-- Only fold mid-air if we already passed directly over a steep drop target while still >6 studs high.
			const passed_high_target = remaining <= -1.5 and (position.Y - target.Y) > 6
			if passed_high_target then
				closing = true
			end

			if closing then
				closed = toggle_glider(humanoid, root, false)
			end
		end

		PreRender:Wait()
	end

	humanoid.Jump = false

	if not opened and os.clock() - started > open_time + 0.5 then
		disabled_until = os.clock() + 30
	end

	return wait_until_can_jump(humanoid, 2) and Walk.WalkTo(humanoid, root, target, 4, false, nil, nil, nil, true)
end

const function Glide(target: Vector3): boolean
	const humanoid, root = State.Humanoid, State.Root
	const player = get_player_stats()

	if not wait_until_can_jump(humanoid, 2) then
		return false
	end

	update_raycast_params()
	const margin = StateConfig.glider_safety
	const flight = if player then walk_to_takeoff(humanoid, root, target, player, margin) else nil

	if not player or not flight then
		return Walk.WalkTo(humanoid, root, target, 4, false)
	end

	return do_glide(humanoid, root, target, player, flight, margin)
end

const function GlideOnly(target: Vector3): boolean
	const humanoid, root = State.Humanoid, State.Root
	const player = get_player_stats()

	if not player or not ShiftLock(false) or not wait_until_can_jump(humanoid, 2) then
		return false
	end

	update_raycast_params()
	const landing = find_ground(target, LEDGE_HEIGHT, player.RootHeight)
	const flight = if landing then walk_to_takeoff(humanoid, root, landing, player, 0) else nil

	if not landing or not flight then
		return false
	end

	-- WalkTo ignores height, so check that it didn't fall
	return do_glide(humanoid, root, landing, player, flight, 0) and math.abs(root.Position.Y - landing.Y) < LEDGE_HEIGHT
end

const function calculate_precise_flight_exact(player: PlayerStats, distance: number, rise: number): Flight?
	const walk_speed, jump_speed, gravity = player.WalkSpeed, player.JumpSpeed, player.Gravity
	const peak_time = jump_speed / gravity
	const slope = GLIDE_FALL_SPEED / GLIDE_SPEED
	const slowing = math.max(GLIDE_SPEED - walk_speed, 0) / COAST_DECELERATION

	local open = MIN_OPEN_TIME
	while true do
		const remaining = distance - walk_speed * open
		if remaining <= 0 then
			return nil
		end

		const height = jump_speed * open - gravity / 2 * open * open - rise
		const height_left = height - remaining * slope - PRECISE_HEIGHT_MARGIN

		if height_left >= 0 then
			local fall = math.sqrt(height_left / (gravity / 2 + slope * COAST_DECELERATION / 2))

			if fall > slowing then
				const lost = GLIDE_FALL_SPEED - slope * walk_speed
				const slowed = coast_distance(player, slowing) - walk_speed * slowing

				const left = height_left + slope * slowed
				fall = (math.sqrt(lost * lost + 2 * gravity * left) - lost) / gravity
			end

			const coast = coast_distance(player, fall)
			if coast < remaining then
				const glide = remaining - coast
				return {
					Time = open + HOVER_TIME + glide / GLIDE_SPEED + fall,
					OpenTime = open,
					CoastDistance = coast,
					CloseHeight = height - glide * slope,
				}
			end

			return nil
		end

		if open >= peak_time then
			return nil
		end

		open = math.min(open + 0.04, peak_time)
	end
end

const function calculate_precise_flight(player: PlayerStats, distance: number, rise: number): (Flight?, number)
	const exact = calculate_precise_flight_exact(player, distance, rise)
	if exact then
		return exact, distance
	end

	-- Target is slightly past single-glide range (e.g. lower JumpPower across a wide field):
	-- glide as far as a single jump allows and walk the final few studs on the field.
	const peak_time = player.JumpSpeed / player.Gravity
	const peak_height = player.JumpSpeed * peak_time - player.Gravity / 2 * peak_time * peak_time - rise
	const slope = GLIDE_FALL_SPEED / GLIDE_SPEED
	const max_reach =
		math.floor(player.WalkSpeed * peak_time + math.max(0, (peak_height - PRECISE_HEIGHT_MARGIN) / slope) - 1)
	if max_reach >= 24 and max_reach < distance then
		const partial = calculate_precise_flight_exact(player, max_reach, rise)
		if partial then
			return partial, max_reach
		end
	end

	return nil, 0
end

const function is_precise_arc_clear(from: Vector3, glide_goal: Vector3, flight: Flight, player: PlayerStats): boolean
	const delta = Vector3.new(glide_goal.X - from.X, 0, glide_goal.Z - from.Z)
	if delta.Magnitude < 1 then
		return false
	end
	const direction = delta.Unit

	const function jump_position(t: number): Vector3
		const h = player.JumpSpeed * t - player.Gravity / 2 * t * t
		return from + direction * player.WalkSpeed * t + Vector3.new(0, h, 0)
	end

	const points = {
		jump_position(flight.OpenTime / 2),
		jump_position(flight.OpenTime),
		glide_goal - direction * flight.CoastDistance + Vector3.new(0, flight.CloseHeight, 0),
		glide_goal + Vector3.yAxis,
	}

	const rotation = CFrame.lookAlong(Vector3.zero, direction)
	const box_size = Vector3.new(3, 4, 3)
	local last = from

	for _, point in points do
		if workspace:Blockcast(rotation + last, box_size, point - last, params) then
			return false
		end
		last = point
	end

	return true
end

const function has_valuable_ground_token(start_pos: Vector3, target_pos: Vector3, field: string): boolean
	const fb = FieldBuckets[field]
	if not fb then
		return false
	end

	const sx, sz = start_pos.X, start_pos.Z
	const vx, vz = target_pos.X - sx, target_pos.Z - sz
	const seg_len_sq = vx * vx + vz * vz
	if seg_len_sq < 64 then
		return false
	end
	const seg_len = math.sqrt(seg_len_sq)
	const ux, uz = vx / seg_len, vz / seg_len

	const function on_corridor(pos: Vector3): boolean
		const dx, dz = pos.X - sx, pos.Z - sz
		const along = dx * ux + dz * uz
		if along < 4 or along > seg_len - 4 then
			return false
		end
		const perp = math.abs(dx * uz - dz * ux)
		return perp <= 5.5
	end

	for _, pos in fb.TokenLink do
		if on_corridor(pos) then
			return true
		end
	end

	for _, data in fb.BuffToken do
		if VALUABLE_GROUND_BUFFS[data.Name] and on_corridor(data.Pos) then
			return true
		end
	end

	return false
end

const function is_low_haste_glider_ready(player: PlayerStats): boolean
	if not StateConfig.precise_glider or os.clock() < disabled_until then
		return false
	end

	if player.WalkSpeed >= PRECISE_MAX_WALKSPEED then
		return false
	end

	const _, haste_combo = GetBuffInfo("Haste")
	return (haste_combo or 0) <= StateConfig.precise_glider_max_haste
end

const function EstimatePreciseTime(distance: number): number?
	if distance < PRECISE_MIN_DIST or distance > PRECISE_MAX_DIST then
		return nil
	end

	const player = get_player_stats()
	if not player or not is_low_haste_glider_ready(player) then
		return nil
	end

	const flight, covered = calculate_precise_flight(player, distance, 0)
	if not flight then
		return nil
	end

	const rem_walk = math.max(0, distance - covered - 3.5) / math.max(1, player.WalkSpeed)
	return flight.Time + rem_walk
end

const function ensure_glider_closed(humanoid: Humanoid, root: BasePart)
	humanoid.Jump = false
	const deadline = os.clock() + 0.3
	while root:FindFirstChild("SteeringVelocity") and os.clock() < deadline do
		if toggle_glider(humanoid, root, false) then
			break
		end
		PreRender:Wait()
	end
	humanoid.Jump = false
end

const function GlideToPrecise(
	target: Vector3,
	bucket: { [any]: any },
	id: number,
	target_end: number,
	next_pos: Vector3?,
	stay_in_disk: boolean?
): "touched" | "landed" | "skipped" | "cancelled"
	const humanoid, root = State.Humanoid, State.Root
	const player = get_player_stats()
	if not player or not is_low_haste_glider_ready(player) then
		return "skipped"
	end

	if Walk.InAir(State.Character, humanoid) or humanoid:GetState() ~= Enum.HumanoidStateType.Running then
		return "skipped"
	end

	const field = State.FieldName
	if not field then
		return "skipped"
	end

	const start_pos = root.Position
	const dist = horizontal_distance(start_pos, target)
	if dist < PRECISE_MIN_DIST or dist > PRECISE_MAX_DIST then
		return "skipped"
	end

	update_raycast_params()
	const landing = find_ground(target, LEDGE_HEIGHT, player.RootHeight)
		or Vector3.new(target.X, target.Y + player.RootHeight, target.Z)
	const rise = landing.Y - start_pos.Y
	if math.abs(rise) > 8 then
		return "skipped"
	end

	const flight, covered = calculate_precise_flight(player, dist, rise)
	if not flight then
		return "skipped"
	end

	const walk_speed = math.max(1, player.WalkSpeed)
	const walk_time = math.max(0, dist - 3.5) / walk_speed
	const glide_total = flight.Time + math.max(0, dist - covered - 3.5) / walk_speed
	const time_left = target_end - os.clock()

	const saves_time = glide_total + 0.18 < walk_time
	const saves_expiring = time_left < walk_time + 0.15 and glide_total + 0.10 <= time_left
	if not saves_time and not saves_expiring then
		return "skipped"
	end

	-- Don't fly over a Haste / Token Link / Precision / Melody token right along the walking line
	-- unless walking would risk missing this Precise target.
	if not saves_expiring and time_left > walk_time + 0.55 and has_valuable_ground_token(start_pos, target, field) then
		return "skipped"
	end

	const dir_vec = Vector3.new(landing.X - start_pos.X, 0, landing.Z - start_pos.Z)
	if dir_vec.Magnitude < 1 then
		return "skipped"
	end
	const direction = dir_vec.Unit

	const glide_goal = if covered < dist - 1
		then Vector3.new(start_pos.X + direction.X * covered, landing.Y, start_pos.Z + direction.Z * covered)
		else landing
	if covered < dist - 1 and FindField(glide_goal) ~= field then
		return "skipped"
	end

	if not is_precise_arc_clear(start_pos, glide_goal, flight, player) then
		return "skipped"
	end

	-- Temporarily yield Face controller (BodyGyro / ShiftLock) so LookVector steers straight at the target.
	const prev_status = State.Status
	State.Status = nil
	ShiftLock(false)

	for _ = 1, 2 do
		if not State.Gyro then
			break
		end
		Heartbeat:Wait()
	end

	-- Brief alignment step so the jump launches already facing the disk
	const align_end = os.clock() + 0.09
	while os.clock() < align_end do
		if Stopped(humanoid) or State.Context.Cancelled2 then
			State.Status = prev_status
			return "cancelled"
		end

		const cur = bucket[id]
		if not cur or cur.Touched then
			if cur and cur.Touched then
				Items.PreciseCollected[id] = true
			end
			State.Status = prev_status
			return "touched"
		end

		const to_goal = Vector3.new(glide_goal.X - root.Position.X, 0, glide_goal.Z - root.Position.Z)
		if to_goal.Magnitude < 4 then
			State.Status = prev_status
			return "landed"
		end
		const unit = to_goal.Unit
		humanoid:Move(unit, false)
		if root.CFrame.LookVector:Dot(unit) >= 0.88 then
			break
		end
		PreRender:Wait()
	end

	const started = os.clock()
	const end_time = started + flight.Time + 1.4
	const open_time = flight.OpenTime
	local opening, opened, closing, closed = false, false, false, false
	local result: "touched" | "landed" | "cancelled" = "landed"

	Walk.Jump()

	while os.clock() < end_time do
		if Stopped(humanoid) or State.Context.Cancelled2 then
			result = "cancelled"
			break
		end

		const cur = bucket[id]
		if not cur or cur.Touched then
			if cur and cur.Touched then
				Items.PreciseCollected[id] = true
			end
			result = "touched"
			break
		end

		const pos = root.Position
		const offset = Vector3.new(glide_goal.X - pos.X, 0, glide_goal.Z - pos.Z)
		const horiz = offset.Magnitude
		const remaining = offset:Dot(direction)
		const elapsed = os.clock() - started

		if elapsed > MIN_OPEN_TIME and humanoid.FloorMaterial ~= Enum.Material.Air then
			break
		end

		if not opened then
			if horiz > 1 then
				const unit = offset.Unit
				humanoid:Move(unit, false)
				const facing = root.CFrame.LookVector:Dot(unit) > 0.92
				opening = opening or (elapsed >= open_time and facing)
			end

			if opening then
				opened = toggle_glider(humanoid, root, true)
			end
		elseif not closed then
			if horiz > 2.2 then
				humanoid:Move(offset.Unit, false)
			else
				humanoid:Move(Vector3.zero, false)
			end

			const fall = fall_time(player, math.max(0, pos.Y - glide_goal.Y))
			const coast = coast_distance(player, fall)
			const target_horiz = horizontal_distance(pos, target)
			closing = closing
				or remaining <= coast + PRECISE_CLOSE_LEAD
				or target_horiz <= PRECISE_DISK_RADIUS
				or remaining <= 0

			if closing then
				closed = toggle_glider(humanoid, root, false)
			end
		else
			-- Glider closed: drop straight into the 4.25-stud Precise disk without overshooting
			const target_offset = Vector3.new(target.X - pos.X, 0, target.Z - pos.Z)
			const target_horiz = target_offset.Magnitude
			if target_horiz > 2.2 then
				humanoid:Move(target_offset.Unit, false)
			elseif not stay_in_disk and next_pos and cur.Touched then
				const nd = Vector3.new(next_pos.X - pos.X, 0, next_pos.Z - pos.Z)
				if nd.Magnitude > 1 then
					humanoid:Move(nd.Unit, false)
				else
					humanoid:Move(Vector3.zero, false)
				end
			else
				humanoid:Move(Vector3.zero, false)
			end
		end

		PreRender:Wait()
	end

	ensure_glider_closed(humanoid, root)
	State.Status = prev_status

	if result == "landed" and not opened and os.clock() - started > open_time + 0.5 then
		disabled_until = os.clock() + 30
	end

	return result
end

export type EvadeBounds = {
	MinX: number,
	MaxX: number,
	MinZ: number,
	MaxZ: number,
	GroundY: number,
	Field: string,
}

local evading_glider = false

const function CanEvade(): boolean
	return os.clock() >= disabled_until and Remotes.Cache().EquippedParachute == "Glider"
end

const function IsEvading(): boolean
	return evading_glider
end

const function is_evade_arc_clear(from: Vector3, to: Vector3, player: PlayerStats, bounds: EvadeBounds): boolean
	const delta = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
	if delta.Magnitude < 12 then
		return false
	end

	if not find_ground(to, 8, player.RootHeight) then
		return false
	end

	const direction = delta.Unit
	const cruise_y = math.max(from.Y + 1, bounds.GroundY + 6.0)
	const start_pt = Vector3.new(from.X, cruise_y, from.Z)
	const end_pt = Vector3.new(to.X, cruise_y, to.Z)
	const rotation = CFrame.lookAlong(Vector3.zero, direction)
	const box_size = Vector3.new(3, 3.5, 3)

	return workspace:Blockcast(rotation + start_pt, box_size, end_pt - start_pt, params) == nil
end

const function GlideEvade(
	target: Vector3,
	bounds: EvadeBounds,
	is_still_in_danger: ((pos: Vector3) -> boolean)?,
	retarget_fn: ((pos: Vector3) -> Vector3?)?
): "evaded" | "skipped" | "cancelled"
	const humanoid, root = State.Humanoid, State.Root
	const player = get_player_stats()
	if not player or os.clock() < disabled_until then
		return "skipped"
	end

	const start_pos = root.Position
	const dist = horizontal_distance(start_pos, target)
	if dist < 14 or dist > 78 then
		return "skipped"
	end

	const already_airborne = Walk.InAir(State.Character, humanoid) or humanoid.FloorMaterial == Enum.Material.Air
	if already_airborne then
		const alt = start_pos.Y - bounds.GroundY
		if alt < 3.0 and root.AssemblyLinearVelocity.Y < -20 then
			return "skipped"
		end
	elseif humanoid:GetState() ~= Enum.HumanoidStateType.Running then
		return "skipped"
	end

	update_raycast_params()
	if not is_evade_arc_clear(start_pos, target, player, bounds) then
		return "skipped"
	end

	evading_glider = true
	const prev_status = State.Status
	State.Status = nil
	ShiftLock(false)

	for _ = 1, 2 do
		if not State.Gyro then
			break
		end
		Heartbeat:Wait()
	end

	local cur_target = target
	const init_delta = Vector3.new(cur_target.X - root.Position.X, 0, cur_target.Z - root.Position.Z)
	if init_delta.Magnitude < 6 then
		State.Status = prev_status
		evading_glider = false
		return "skipped"
	end
	local direction = init_delta.Unit

	if not already_airborne then
		const align_end = os.clock() + 0.06
		while os.clock() < align_end do
			if Stopped(humanoid) then
				State.Status = prev_status
				evading_glider = false
				return "cancelled"
			end
			const to_goal = Vector3.new(cur_target.X - root.Position.X, 0, cur_target.Z - root.Position.Z)
			if to_goal.Magnitude < 4 then
				State.Status = prev_status
				evading_glider = false
				return "skipped"
			end
			const unit = to_goal.Unit
			humanoid:Move(unit, false)
			const look = root.CFrame.LookVector
			const hlook = Vector3.new(look.X, 0, look.Z)
			if hlook.Magnitude > 0.1 and hlook.Unit:Dot(unit) >= 0.85 then
				break
			end
			PreRender:Wait()
		end

		if Stopped(humanoid) then
			State.Status = prev_status
			evading_glider = false
			return "cancelled"
		end
		Walk.Jump()
	end

	const started = os.clock()
	const open_ready_at = if already_airborne then started else started + MIN_OPEN_TIME
	const end_time = started + 1.45
	local next_retarget = started + 0.12
	local opened = root:FindFirstChild("SteeringVelocity") ~= nil
	local closing = false
	local closed = false
	local result: "evaded" | "skipped" | "cancelled" = "evaded"

	while os.clock() < end_time do
		if Stopped(humanoid) then
			result = "cancelled"
			break
		end

		const now = os.clock()
		const elapsed = now - started
		const pos = root.Position

		if elapsed > 0.18 and humanoid.FloorMaterial ~= Enum.Material.Air then
			break
		end

		if retarget_fn and not closing and now >= next_retarget then
			next_retarget = now + 0.10
			const alt_target = retarget_fn(pos)
			if alt_target then
				const ad = Vector3.new(alt_target.X - pos.X, 0, alt_target.Z - pos.Z)
				if ad.Magnitude >= 8 then
					const au = ad.Unit
					const look = root.CFrame.LookVector
					const hlook = Vector3.new(look.X, 0, look.Z)
					if hlook.Magnitude < 0.1 or hlook.Unit:Dot(au) >= 0.25 then
						cur_target = alt_target
						direction = au
					end
				end
			end
		end

		const offset = Vector3.new(cur_target.X - pos.X, 0, cur_target.Z - pos.Z)
		const horiz = offset.Magnitude
		const unit = if horiz > 0.5 then offset.Unit else direction

		if not opened then
			humanoid:Move(unit, false)
			const look = root.CFrame.LookVector
			const hlook = Vector3.new(look.X, 0, look.Z)
			const facing = hlook.Magnitude > 0.1 and hlook.Unit:Dot(unit) >= 0.82

			if now >= open_ready_at and facing then
				opened = toggle_glider(humanoid, root, true)
			end

			if already_airborne and not opened and elapsed > 0.42 and pos.Y - bounds.GroundY < 3.2 then
				break
			end
		elseif not closed then
			if horiz > 2 then
				humanoid:Move(unit, false)
			else
				humanoid:Move(Vector3.zero, false)
			end

			const fall = fall_time(player, math.max(0, pos.Y - bounds.GroundY))
			const coast = coast_distance(player, fall)
			const look = root.CFrame.LookVector
			const hlook = Vector3.new(look.X, 0, look.Z)
			const look_dir = if hlook.Magnitude > 0.1 then hlook.Unit else unit
			const proj_x = pos.X + look_dir.X * (coast + 4)
			const proj_z = pos.Z + look_dir.Z * (coast + 4)

			const near_edge = proj_x < bounds.MinX - 2
				or proj_x > bounds.MaxX + 2
				or proj_z < bounds.MinZ - 2
				or proj_z > bounds.MaxZ + 2
			const out_of_field = FindField(pos) ~= bounds.Field
			const reached = horiz <= coast + 2.5 or offset:Dot(direction) <= 1
			const clear_enough = is_still_in_danger ~= nil and not is_still_in_danger(pos) and horiz <= coast + 4.5

			closing = closing or reached or near_edge or out_of_field or clear_enough
			if closing then
				closed = toggle_glider(humanoid, root, false)
			end
		else
			if horiz > 2.5 then
				humanoid:Move(unit, false)
			else
				humanoid:Move(Vector3.zero, false)
			end
		end

		PreRender:Wait()
	end

	ensure_glider_closed(humanoid, root)
	humanoid:Move(Vector3.zero, false)
	State.Status = prev_status
	evading_glider = false

	if not already_airborne and result == "evaded" and not opened and os.clock() - started > MIN_OPEN_TIME + 0.55 then
		disabled_until = os.clock() + 30
	end

	if result == "evaded" and not opened then
		return "skipped"
	end

	return result
end

return {
	GetRoute = GetRoute,
	Glide = Glide,
	GlideOnly = GlideOnly,
	EstimatePreciseTime = EstimatePreciseTime,
	GlideToPrecise = GlideToPrecise,
	CanEvade = CanEvade,
	IsEvading = IsEvading,
	GlideEvade = GlideEvade,
}
