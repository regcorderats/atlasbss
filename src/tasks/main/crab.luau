const Types = require("@s/types")
const Manager = require("@s/core/manager")
const Listeners = require("@s/core/listeners")
const Config = require("@s/core/config")
const StateConfig = Config.State

const State = require("@s/state")
const Context = State.Context
const Items = require("@s/listeners/state").Items

const Services = require("@s/services")
const Heartbeat = Services.RunService.Heartbeat
const PreRender = Services.RunService.PreRender
const WaitWhile = Services.WaitWhile

const Field = require("@s/movement/field")
const SetField = Field.Set
const FindField = Field.Find

const Combat = require("@s/features/combat")
const Materials = require("@s/features/materials").Run
const Move = require("@s/movement").Move
const Walk = require("@s/movement/walk")
const Farm = require("@s/tasks").Farm

const SPAWNER = "CoconutCrab"
const FIELD = "Coconut Field"
const CRAB_BODY_RADIUS = 31
const CRAB_LIMB_RADIUS = 22
const CRAB_LUNGE_SPEED = 12
const CRAB_JUMP_DIST = 24
const COCONUT_PAD = 4.5
const FIELD_INSET = 6
const GRID_X = 7
const GRID_Z = 5
const RETRY_COOLDOWN = 60

local retry_at = 0

type Hazard = {
	Pos: Vector3,
	Radius: number,
	Weight: number,
	IsCrab: boolean,
}

const function horiz_dist(a: Vector3, b: Vector3): number
	const dx = a.X - b.X
	const dz = a.Z - b.Z
	return math.sqrt(dx * dx + dz * dz)
end

const function point_seg_dist(p: Vector3, a: Vector3, b: Vector3): number
	const vx, vz = b.X - a.X, b.Z - a.Z
	const len_sq = vx * vx + vz * vz
	if len_sq < 0.01 then
		return horiz_dist(p, a)
	end
	const t = math.clamp(((p.X - a.X) * vx + (p.Z - a.Z) * vz) / len_sq, 0, 1)
	const cx = a.X + vx * t
	const cz = a.Z + vz * t
	const dx = p.X - cx
	const dz = p.Z - cz
	return math.sqrt(dx * dx + dz * dz)
end

const function get_crab_root(crab: Model): BasePart?
	const root = crab:FindFirstChild("HumanoidRootPart") or crab.PrimaryPart
	return if root and root:IsA("BasePart") then root else nil
end

const function collect_hazards(crab: Model, now: number): ({ Hazard }, BasePart?)
	const hazards: { Hazard } = {}
	const crab_root = get_crab_root(crab)

	if crab_root and crab_root.Parent then
		const cpos = crab_root.Position
		table.insert(hazards, {
			Pos = cpos,
			Radius = CRAB_BODY_RADIUS,
			Weight = 1.25,
			IsCrab = true,
		})

		-- Predict Crab's charge / lunge path from live horizontal velocity so we sidestep early
		const vel = crab_root.AssemblyLinearVelocity
		const horiz_vel = Vector3.new(vel.X, 0, vel.Z)
		const hspeed = horiz_vel.Magnitude
		if hspeed > CRAB_LUNGE_SPEED then
			const dir = horiz_vel / hspeed
			table.insert(hazards, {
				Pos = cpos + dir * 14,
				Radius = 28,
				Weight = 1.35,
				IsCrab = true,
			})
			table.insert(hazards, {
				Pos = cpos + dir * 26,
				Radius = 24,
				Weight = 1.15,
				IsCrab = true,
			})
		end

		-- Also guard any extended Crab claws/limbs offset from HumanoidRootPart
		for _, child in crab:GetChildren() do
			if child ~= crab_root and child:IsA("BasePart") and child.Size.Magnitude >= 4 then
				if horiz_dist(child.Position, cpos) > 6 then
					table.insert(hazards, {
						Pos = child.Position,
						Radius = CRAB_LIMB_RADIUS,
						Weight = 1.1,
						IsCrab = true,
					})
				end
			end
		end
	end

	for pos, cdata in Items.CrabCoconut do
		if cdata and now < cdata.End then
			const time_left = cdata.End - now
			table.insert(hazards, {
				Pos = pos,
				Radius = (cdata.Radius or 22) + COCONUT_PAD,
				Weight = if time_left < 1.2 then 1.6 else 1.1,
				IsCrab = false,
			})
		end
	end

	return hazards, crab_root
end

const function build_avoid(crab_root: BasePart?, hazards: { Hazard }): Types.AvoidMap
	const avoid: Types.AvoidMap = {}

	if crab_root and crab_root.Parent then
		avoid[crab_root] = CRAB_BODY_RADIUS + 1
	end

	for _, h in hazards do
		if not h.IsCrab or (crab_root == nil or h.Pos ~= crab_root.Position) then
			avoid[h.Pos] = h.Radius
		end
	end

	return avoid
end

const function get_safe_bounds(field_pos: Vector3, field_size: Vector3): (number, number, number, number)
	const half_x = math.max(0, field_size.X * 0.5 - FIELD_INSET)
	const half_z = math.max(0, field_size.Z * 0.5 - FIELD_INSET)
	return field_pos.X - half_x, field_pos.X + half_x, field_pos.Z - half_z, field_pos.Z + half_z
end

const function is_out_of_bounds(pos: Vector3, min_x: number, max_x: number, min_z: number, max_z: number): boolean
	return pos.X < min_x - 1 or pos.X > max_x + 1 or pos.Z < min_z - 1 or pos.Z > max_z + 1
end

const function is_in_danger(
	pos: Vector3,
	hazards: { Hazard },
	min_x: number,
	max_x: number,
	min_z: number,
	max_z: number
): boolean
	if is_out_of_bounds(pos, min_x, max_x, min_z, max_z) then
		return true
	end

	for _, h in hazards do
		if horiz_dist(pos, h.Pos) < h.Radius then
			return true
		end
	end

	return false
end

const function find_safe_point(
	player_pos: Vector3,
	crab_pos: Vector3?,
	hazards: { Hazard },
	min_x: number,
	max_x: number,
	min_z: number,
	max_z: number,
	ground_y: number
): Vector3
	local best_pos =
		Vector3.new(math.clamp(player_pos.X, min_x, max_x), ground_y, math.clamp(player_pos.Z, min_z, max_z))
	local best_score = -math.huge

	const span_x = max_x - min_x
	const span_z = max_z - min_z
	const center_x = (min_x + max_x) * 0.5
	const center_z = (min_z + max_z) * 0.5

	for ix = 0, GRID_X - 1 do
		const fx = if GRID_X > 1 then ix / (GRID_X - 1) else 0.5
		const px = min_x + span_x * fx

		for iz = 0, GRID_Z - 1 do
			const fz = if GRID_Z > 1 then iz / (GRID_Z - 1) else 0.5
			const pz = min_z + span_z * fz
			const cand = Vector3.new(px, ground_y, pz)

			local min_margin = math.huge
			local overlap_penalty = 0
			local path_penalty = 0

			for _, h in hazards do
				const d = horiz_dist(cand, h.Pos)
				const margin = d - h.Radius
				if margin < min_margin then
					min_margin = margin
				end
				if margin < 0 then
					overlap_penalty += -margin * 45 * h.Weight
				end

				-- Penalize escape lines that cut right across Crab's body or an imminent coconut
				const seg_d = point_seg_dist(h.Pos, player_pos, cand)
				const start_d = horiz_dist(player_pos, h.Pos)
				if start_d >= h.Radius * 0.85 and seg_d < h.Radius * 0.8 then
					path_penalty += (h.Radius * 0.8 - seg_d) * (if h.IsCrab then 22 else 10) * h.Weight
				end
			end

			local score = math.min(min_margin, 14) * 3 - overlap_penalty - path_penalty

			-- Prefer keeping Crab at optimal mid-range so bees stay attacking while leaving dodge room
			if crab_pos then
				const cd = horiz_dist(cand, crab_pos)
				if cd >= 35 and cd <= 62 then
					score += 12
				elseif cd > 62 then
					score -= (cd - 62) * 0.4
				end
			end

			-- Slight anti-corner bias so we keep multiple escape routes open for the next attack wave
			const edge_dist = math.min(px - min_x, max_x - px, pz - min_z, max_z - pz)
			score += math.min(edge_dist, 12) * 0.4

			-- Prefer closer safe pockets for crisp movement without zigzagging across the entire field
			const move_dist = horiz_dist(player_pos, cand)
			score -= move_dist * 0.45

			-- Mild preference toward central horizontal lane when scores tie
			score -= math.abs(px - center_x) * 0.05 + math.abs(pz - center_z) * 0.05

			if score > best_score then
				best_score = score
				best_pos = cand
			end
		end
	end

	return best_pos
end

const function dodge_to_safety(
	crab: Model,
	field_pos: Vector3,
	min_x: number,
	max_x: number,
	min_z: number,
	max_z: number
)
	const humanoid = State.Humanoid
	const root = State.Root
	const deadline = os.clock() + 2.4
	local next_recalc = 0
	local safe_pos = root.Position

	while
		State.Active
		and StateConfig.autofarm
		and StateConfig.crab
		and humanoid.Health > 0
		and not Context.Cancelled
		and os.clock() < deadline
	do
		if not crab.Parent or Items.CocoCrab ~= crab then
			break
		end

		const now = os.clock()
		const hazards, crab_root = collect_hazards(crab, now)
		const pos = root.Position

		if not is_in_danger(pos, hazards, min_x, max_x, min_z, max_z) then
			break
		end

		if now >= next_recalc or horiz_dist(pos, safe_pos) < 3 then
			const crab_pos = if crab_root then crab_root.Position else nil
			safe_pos = find_safe_point(pos, crab_pos, hazards, min_x, max_x, min_z, max_z, field_pos.Y)
			next_recalc = now + 0.12
		end

		if
			crab_root
			and horiz_dist(pos, crab_root.Position) < CRAB_JUMP_DIST
			and not Walk.InAir(State.Character, humanoid)
		then
			Walk.Jump()
		end

		const dx = safe_pos.X - pos.X
		const dz = safe_pos.Z - pos.Z
		if dx * dx + dz * dz > 1 then
			humanoid:Move(Vector3.new(dx, 0, dz).Unit, false)
		else
			humanoid:Move(Vector3.zero, false)
		end

		PreRender:Wait()
	end
end

Manager.Add("crab", function(context)
	if State.Bees < 35 or os.clock() < retry_at or not Combat.IsReady(SPAWNER) then
		return true
	end

	if not Combat.CheckBabyLove("Coconut Crab") then
		return true
	end

	const console = assert(State.Console)
	console.Status(true, "Killing", "Coconut Crab")
	SetField(FIELD, true)

	const field_pos = State.FieldPosition
	const field_size = State.FieldSize
	if not field_pos or not field_size then
		return true
	end

	const entry_pos = field_pos + Vector3.new(0, 0, -10)
	if FindField(State.Root.Position) ~= FIELD and not Move(entry_pos, "Coconut Crab") then
		if not Context.Cancelled then
			retry_at = os.clock() + RETRY_COOLDOWN
		end
		return false
	end

	if not Items.CocoCrab then
		WaitWhile(function()
			return not Context.Cancelled and State.Humanoid.Health > 0 and Items.CocoCrab == nil
		end, 5)
	end

	if not Items.CocoCrab then
		if not Context.Cancelled and State.Humanoid.Health > 0 and Combat.IsReady(SPAWNER) then
			retry_at = os.clock() + RETRY_COOLDOWN
		end
		return false
	end

	const min_x, max_x, min_z, max_z = get_safe_bounds(field_pos, field_size)
	const options: Types.Context = {
		SkipConvert = true,
		SkipSprinklers = true,
		SkipMask = true,
		SkipMats = true,
		SkipAvoidMobs = true,
		SkipStatus = true,
	}

	-- Real-time watchdog: instantly cancels Farm(options) the moment Crab lunges too close
	-- or a hostile falling coconut spawns over us.
	Listeners.Add(
		"crab_dodge",
		Heartbeat:Connect(function()
			const active_crab = Items.CocoCrab
			if not active_crab or not active_crab.Parent or State.Humanoid.Health <= 0 then
				return
			end

			const hazards = collect_hazards(active_crab, os.clock())
			if is_in_danger(State.Root.Position, hazards, min_x, max_x, min_z, max_z) then
				Context.Cancelled2 = true
			end
		end)
	)

	while
		State.Active
		and StateConfig.autofarm
		and StateConfig.crab
		and State.Humanoid.Health > 0
		and not Context.Cancelled
	do
		const crab = Items.CocoCrab
		if not crab or not crab.Parent then
			break
		end

		Combat.UseMaterials(context, "Coconut Crab")
		if StateConfig.crab_oil then
			Materials(context, { Skip = true, Oil = true })
		end

		const now = os.clock()
		const hazards, crab_root = collect_hazards(crab, now)
		const pos = State.Root.Position

		if is_in_danger(pos, hazards, min_x, max_x, min_z, max_z) then
			dodge_to_safety(crab, field_pos, min_x, max_x, min_z, max_z)
			continue
		end

		const crab_pos = if crab_root then crab_root.Position else nil
		const safe_anchor = find_safe_point(pos, crab_pos, hazards, min_x, max_x, min_z, max_z, field_pos.Y)
		options.Avoid = build_avoid(crab_root, hazards)
		options.Origin = safe_anchor
		options.Range = 26

		Farm(options)
		Heartbeat:Wait()
	end

	Listeners.Disconnect("crab_dodge")

	if not Items.CocoCrab and State.Humanoid.Health > 0 and not Context.Cancelled then
		console.Status(true, "Collecting", "Coconut Crab loot")
		Combat.CollectLoot(field_pos, FIELD, nil, 15)
	elseif not Context.Cancelled and State.Humanoid.Health > 0 and Combat.IsReady(SPAWNER) then
		retry_at = os.clock() + RETRY_COOLDOWN
	end

	return false
end, { "Passive" })

const function refresh()
	retry_at = 0
	Manager.Cancel("crab", StateConfig.crab, State.Task1, "Cancelled", true)
end

refresh()
Config.OnChange("crab", refresh)
return nil
