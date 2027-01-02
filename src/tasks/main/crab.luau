const Manager = require("@s/core/manager")
const Config = require("@s/core/config")
const StateConfig = Config.State

const State = require("@s/state")
const Context = State.Context
const Items = require("@s/listeners/state").Items

const Services = require("@s/services")
const Player = Services.LocalPlayer
const PreRender = Services.RunService.PreRender
const WaitWhile = Services.WaitWhile

const Field = require("@s/movement/field")
const SetField = Field.Set
const FindField = Field.Find

const Combat = require("@s/features/combat")
const Materials = require("@s/features/materials").Run
const Move = require("@s/movement").Move
const Walk = require("@s/movement/walk")

const SPAWNER = "CoconutCrab"
const FIELD = "Coconut Field"
const CRAB_BODY_RADIUS = 25
const CRAB_LIMB_RADIUS = 18
const CRAB_LUNGE_SPEED = 8
const CRAB_JUMP_DIST = 24
const COCONUT_PAD = 4
const FIELD_INSET = 5
const GRID_X = 11
const GRID_Z = 7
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

const function find_player_crab(): Model?
	const cached = Items.CocoCrab
	if cached and cached.Parent then
		return cached
	end

	const monsters = workspace:FindFirstChild("Monsters")
	if not monsters then
		return nil
	end

	for _, child in monsters:GetChildren() do
		if child:IsA("Model") and string.find(child.Name, "Coconut Crab", 1, true) then
			const target = child:FindFirstChild("Target")
			if target and target:IsA("ObjectValue") and target.Value == Player then
				Items.CocoCrab = child
				return child
			end
		end
	end

	return nil
end

const function get_crab_root(crab: Model): BasePart?
	const root = crab:FindFirstChild("HumanoidRootPart")
		or crab.PrimaryPart
		or crab:FindFirstChild("Torso")
		or crab:FindFirstChildWhichIsA("BasePart")
	return if root and root:IsA("BasePart") then root else nil
end

const function is_friendly_green_disk(part: BasePart): boolean
	const col = part.Color
	return col.G > 0.7 and col.R < 0.65 and col.B < 0.65
end

const function collect_hazards(
	crab: Model,
	now: number,
	min_x: number,
	max_x: number,
	min_z: number,
	max_z: number,
	field_y: number
): ({ Hazard }, BasePart?)
	const hazards: { Hazard } = {}
	const crab_root = get_crab_root(crab)

	if crab_root and crab_root.Parent then
		const cpos = crab_root.Position
		table.insert(hazards, {
			Pos = cpos,
			Radius = CRAB_BODY_RADIUS,
			Weight = 1.4,
			IsCrab = true,
		})

		-- Predict Crab's charge / lunge path from live horizontal velocity so we sidestep early
		const vel = crab_root.AssemblyLinearVelocity
		const horiz_vel = Vector3.new(vel.X, 0, vel.Z)
		const hspeed = horiz_vel.Magnitude
		if hspeed > CRAB_LUNGE_SPEED then
			const dir = horiz_vel / hspeed
			table.insert(hazards, {
				Pos = cpos + dir * 13,
				Radius = 24,
				Weight = 1.5,
				IsCrab = true,
			})
			table.insert(hazards, {
				Pos = cpos + dir * 25,
				Radius = 21,
				Weight = 1.25,
				IsCrab = true,
			})
		end

		-- Guard extended Crab claws/arms (check GetDescendants so nested claw models are covered!)
		for _, desc in crab:GetDescendants() do
			if desc ~= crab_root and desc:IsA("BasePart") and desc.Size.Magnitude >= 4 then
				const dpos = desc.Position
				if horiz_dist(dpos, cpos) > 7 then
					table.insert(hazards, {
						Pos = dpos,
						Radius = CRAB_LIMB_RADIUS,
						Weight = 1.2,
						IsCrab = true,
					})
				end
			end
		end
	end

	-- 1. Hostile coconuts captured from LocalFX.FallingCoconut hook
	for pos, cdata in Items.CrabCoconut do
		if cdata and now < cdata.End then
			const time_left = cdata.End - now
			table.insert(hazards, {
				Pos = pos,
				Radius = (cdata.Radius or 14) + COCONUT_PAD,
				Weight = if time_left < 1.2 then 1.8 else 1.25,
				IsCrab = false,
			})
		end
	end

	-- 2. Live workspace.Particles WarningDisk fallback (catches every red hostile coconut disk on field!)
	const particles = workspace:FindFirstChild("Particles")
	if particles then
		for _, child in particles:GetChildren() do
			if child.Name == "WarningDisk" and child:IsA("BasePart") and not is_friendly_green_disk(child) then
				const p = child.Position
				if
					math.abs(p.Y - field_y) <= 25
					and p.X >= min_x - 25
					and p.X <= max_x + 25
					and p.Z >= min_z - 25
					and p.Z <= max_z + 25
				then
					const disk_radius = math.max(8, child.Size.X * 0.5) + COCONUT_PAD
					local duplicate = false
					for _, h in hazards do
						if not h.IsCrab and horiz_dist(h.Pos, p) < 4 then
							if disk_radius > h.Radius then
								h.Radius = disk_radius
							end
							duplicate = true
							break
						end
					end
					if not duplicate then
						table.insert(hazards, {
							Pos = p,
							Radius = disk_radius,
							Weight = 1.5,
							IsCrab = false,
						})
					end
				end
			end
		end
	end

	return hazards, crab_root
end

const function get_safe_bounds(field_pos: Vector3, field_size: Vector3): (number, number, number, number)
	const half_x = math.max(0, field_size.X * 0.5 - FIELD_INSET)
	const half_z = math.max(0, field_size.Z * 0.5 - FIELD_INSET)
	return field_pos.X - half_x, field_pos.X + half_x, field_pos.Z - half_z, field_pos.Z + half_z
end

const function is_out_of_bounds(pos: Vector3, min_x: number, max_x: number, min_z: number, max_z: number): boolean
	return pos.X < min_x - 1.5 or pos.X > max_x + 1.5 or pos.Z < min_z - 1.5 or pos.Z > max_z + 1.5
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

const function is_token_path_safe(
	player_pos: Vector3,
	token_pos: Vector3,
	hazards: { Hazard },
	min_x: number,
	max_x: number,
	min_z: number,
	max_z: number
): boolean
	if is_out_of_bounds(token_pos, min_x, max_x, min_z, max_z) then
		return false
	end

	for _, h in hazards do
		const buffer = if h.IsCrab then 4 else 3
		if horiz_dist(token_pos, h.Pos) < h.Radius + buffer then
			return false
		end
		if point_seg_dist(h.Pos, player_pos, token_pos) < h.Radius + 1.5 then
			return false
		end
	end

	return true
end

const function find_safe_token(
	player_pos: Vector3,
	hazards: { Hazard },
	min_x: number,
	max_x: number,
	min_z: number,
	max_z: number
): Vector3?
	const bucket = Items.Field[FIELD]
	if not bucket then
		return nil
	end

	local best_pos: Vector3? = nil
	local best_score = -math.huge

	const function consider(pos: Vector3, priority_bonus: number)
		if not is_token_path_safe(player_pos, pos, hazards, min_x, max_x, min_z, max_z) then
			return
		end
		const d = horiz_dist(player_pos, pos)
		if d > 45 then
			return
		end
		const score = priority_bonus - d
		if score > best_score then
			best_score = score
			best_pos = pos
		end
	end

	for _, pos in bucket.TokenLink do
		if pos then
			consider(pos, 50)
		end
	end
	for _, pos in bucket.PriorityToken do
		if pos then
			consider(pos, 40)
		end
	end
	for _, buff in bucket.BuffToken do
		if buff then
			consider(buff.Pos, 35)
		end
	end
	for _, pos in bucket.Token do
		if pos then
			consider(pos, 15)
		end
	end

	return best_pos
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
					overlap_penalty += -margin * 55 * h.Weight
				end

				-- Penalize escape lines that cut right across Crab's body or an imminent coconut
				const seg_d = point_seg_dist(h.Pos, player_pos, cand)
				const start_d = horiz_dist(player_pos, h.Pos)
				if start_d >= h.Radius * 0.85 and seg_d < h.Radius * 0.85 then
					path_penalty += (h.Radius * 0.85 - seg_d) * (if h.IsCrab then 26 else 12) * h.Weight
				end
			end

			local score = math.min(min_margin, 16) * 3.5 - overlap_penalty - path_penalty

			-- Prefer keeping Crab at optimal mid-range so bees stay attacking while leaving dodge room
			if crab_pos then
				const cd = horiz_dist(cand, crab_pos)
				if cd >= 30 and cd <= 58 then
					score += 14
				elseif cd > 58 then
					score -= (cd - 58) * 0.45
				end
			end

			-- Anti-corner bias so multiple escape routes stay open for the next coconut wave
			const edge_dist = math.min(px - min_x, max_x - px, pz - min_z, max_z - pz)
			score += math.min(edge_dist, 12) * 0.45

			-- Prefer closer safe pockets for crisp movement without zigzagging across the entire field
			const move_dist = horiz_dist(player_pos, cand)
			score -= move_dist * 0.4

			-- Mild preference toward central horizontal lane when scores tie
			score -= math.abs(px - center_x) * 0.04 + math.abs(pz - center_z) * 0.04

			if score > best_score then
				best_score = score
				best_pos = cand
			end
		end
	end

	return best_pos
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

	if not find_player_crab() then
		WaitWhile(function()
			return not Context.Cancelled and State.Humanoid.Health > 0 and find_player_crab() == nil
		end, 5)
	end

	if not find_player_crab() then
		if not Context.Cancelled and State.Humanoid.Health > 0 and Combat.IsReady(SPAWNER) then
			retry_at = os.clock() + RETRY_COOLDOWN
		end
		return false
	end

	const min_x, max_x, min_z, max_z = get_safe_bounds(field_pos, field_size)
	local next_mats = 0
	local next_recalc = 0
	local goal_pos = State.Root.Position

	-- 100% frame-by-frame reactive Coconut Crab combat & dodge loop (no blocking Farm() calls!)
	while
		State.Active
		and StateConfig.autofarm
		and StateConfig.crab
		and State.Humanoid.Health > 0
		and not Context.Cancelled
	do
		const crab = find_player_crab()
		if not crab or not crab.Parent then
			break
		end

		const now = os.clock()
		if now >= next_mats then
			next_mats = now + 0.5
			Combat.UseMaterials(context, "Coconut Crab")
			if StateConfig.crab_oil then
				Materials(context, { Skip = true, Oil = true })
			end
		end

		const humanoid = State.Humanoid
		const root = State.Root
		const pos = root.Position
		const hazards, crab_root = collect_hazards(crab, now, min_x, max_x, min_z, max_z, field_pos.Y)
		const crab_pos = if crab_root then crab_root.Position else nil
		const danger = is_in_danger(pos, hazards, min_x, max_x, min_z, max_z)

		if danger then
			if now >= next_recalc or horiz_dist(pos, goal_pos) < 3 then
				goal_pos = find_safe_point(pos, crab_pos, hazards, min_x, max_x, min_z, max_z, field_pos.Y)
				next_recalc = now + 0.08
			end

			if
				crab_pos
				and horiz_dist(pos, crab_pos) < CRAB_JUMP_DIST
				and not Walk.InAir(State.Character, humanoid)
			then
				Walk.Jump()
			end
		else
			if now >= next_recalc or horiz_dist(pos, goal_pos) < 3 then
				const token_pos = find_safe_token(pos, hazards, min_x, max_x, min_z, max_z)
				if token_pos then
					goal_pos = token_pos
					next_recalc = now + 0.12
				else
					goal_pos = find_safe_point(pos, crab_pos, hazards, min_x, max_x, min_z, max_z, field_pos.Y)
					next_recalc = now + 0.2
				end
			end
		end

		const dx = goal_pos.X - pos.X
		const dz = goal_pos.Z - pos.Z
		if dx * dx + dz * dz > 1.5 then
			humanoid:Move(Vector3.new(dx, 0, dz).Unit, false)
		else
			humanoid:Move(Vector3.zero, false)
		end

		PreRender:Wait()
	end

	if State.Humanoid.Health > 0 then
		State.Humanoid:Move(Vector3.zero, false)
	end

	if not find_player_crab() and State.Humanoid.Health > 0 and not Context.Cancelled then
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
