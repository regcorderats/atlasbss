const Types = require("@s/types")
const Manager = require("@s/core/manager")
const Listeners = require("@s/core/listeners")
const State = require("@s/state")
const StateConfig = require("@s/core/config").State

const Services = require("@s/services")
const Player = Services.LocalPlayer
const RunService = Services.RunService
const PreRender = RunService.PreRender

const FindField = require("@s/movement/field").Find
const Glide = require("@s/movement/pathfinding/glide")
const Walk = require("@s/movement/walk")
const DistanceSq = Walk.HorizontalDistanceSquared

const Items = require("@s/listeners/state").Items
const Mobs = Items.Mob
const AvoidContext = require("@s/tasks/farm/avoid/context")

const MAX_CHASE_DIST_SQ = 60 * 60
const MAX_VERTICAL_DIFF = 14
const JUMP_DEBOUNCE = 0.14
const LUNGE_HORIZ_SPEED_SQ = 30 * 30

const APHID_AVOID_RADIUS = 12
const APHID_JUMP_DIST_SQ = 12 * 12

const COGMOWER_RANGE_SQ = 78 * 78
const COGMOWER_SWEEP_TIME = 0.75
const COGMOWER_SWARM_DIST = 30
const COGTURRET_AVOID_RADIUS = 10.5
const COGTURRET_DANGER_DIST = 8.0
const MECH_LOW_BODY_HEIGHT = 7.5
const MECH_BODY_AVOID_RADIUS = 9.5
const COGSAW_AVOID_RADIUS = 9.0
const MECHSHOT_DANGER_WINDOW = 1.25
const MECHSHOT_IMMINENT_WINDOW = 0.45
const MECHSHOT_AVOID_WINDOW = 1.35
const FIELD_INSET = 5
const GRID_STEPS = 9
const GLIDE_EVADE_SPEED = 70

-- BSS Cogmower / Cogturret AggroDist = 28 studs, AttackRadius = 4.25 studs (~5.75 contact).
-- Calibrated to keep ~2x blade safety while leaving plenty of room for Precise targets & bee aggro.
const COGMOWER_AGGRO_MIN = 12.5
const COGMOWER_AGGRO_IDEAL = 19.5
const COGMOWER_AGGRO_MAX = 26.0
const COGMOWER_REENGAGE_DIST = 26.0
const COGMOWER_REENGAGE_FORCE_DIST = 34.0
const COGMOWER_REENGAGE_STOP = 22.5

const COMBAT_BODY_RADIUS = 11.5
const COMBAT_CORRIDOR_RADIUS = 9.5
const COMBAT_DANGER_DIST = 11.5
const COMBAT_SAFE_EXIT_DIST = 14.0
const COMBAT_JUMP_DIST = 9.5

const ROAM_BODY_RADIUS = 12.5
const ROAM_CORRIDOR_RADIUS = 10.5
const ROAM_DANGER_DIST = 12.5
const ROAM_SAFE_EXIT_DIST = 15.5
const ROAM_JUMP_DIST = 10.0

type MobProfile = {
	read Pattern: string,
	read AvoidRadius: number,
	read JumpDistSq: number,
	read LungeJumpDistSq: number,
	read RequireTarget: boolean,
	read Heavy: boolean,
	read AntOnly: boolean?,
}

-- Order matters: specific patterns (Giant Ant, Flying Ant) precede generic "Ant".
const MOB_PROFILES: { MobProfile } = {
	{
		Pattern = "Ladybug",
		AvoidRadius = 10,
		JumpDistSq = 16 * 16,
		LungeJumpDistSq = 20 * 20,
		RequireTarget = true,
		Heavy = false,
	},
	{
		Pattern = "Rhino",
		AvoidRadius = 10,
		JumpDistSq = 16 * 16,
		LungeJumpDistSq = 20 * 20,
		RequireTarget = true,
		Heavy = false,
	},
	{
		Pattern = "Scorpion",
		AvoidRadius = 13,
		JumpDistSq = 19 * 19,
		LungeJumpDistSq = 23 * 23,
		RequireTarget = true,
		Heavy = false,
	},
	{
		Pattern = "Mantis",
		AvoidRadius = 16,
		JumpDistSq = 20 * 20,
		LungeJumpDistSq = 26 * 26,
		RequireTarget = true,
		Heavy = true,
	},
	{
		Pattern = "Spider",
		AvoidRadius = 18,
		JumpDistSq = 22 * 22,
		LungeJumpDistSq = 26 * 26,
		RequireTarget = true,
		Heavy = true,
	},
	{
		Pattern = "Werewolf",
		AvoidRadius = 22,
		JumpDistSq = 24 * 24,
		LungeJumpDistSq = 30 * 30,
		RequireTarget = true,
		Heavy = true,
	},
	{
		Pattern = "Nymph",
		AvoidRadius = 10,
		JumpDistSq = 13 * 13,
		LungeJumpDistSq = 16 * 16,
		RequireTarget = false,
		Heavy = false,
	},
	{
		Pattern = "Giant Ant",
		AvoidRadius = 0,
		JumpDistSq = 18 * 18,
		LungeJumpDistSq = 22 * 22,
		RequireTarget = false,
		Heavy = false,
		AntOnly = true,
	},
	{
		Pattern = "Flying Ant",
		AvoidRadius = 0,
		JumpDistSq = 16 * 16,
		LungeJumpDistSq = 20 * 20,
		RequireTarget = false,
		Heavy = false,
		AntOnly = true,
	},
	{
		Pattern = "Ant",
		AvoidRadius = 0,
		JumpDistSq = 14 * 14,
		LungeJumpDistSq = 18 * 18,
		RequireTarget = false,
		Heavy = false,
		AntOnly = true,
	},
}

const FARM_TASK1_NAMES: { read [string]: boolean? } = {
	mobs = true,
	ant_challenge = true,
	rbc = true,
	puffshrooms = true,
	sprouts = true,
	rare = true,
	set_field = true,
	quests = true,
	quests_priority = true,
	combo_field = true,
	planter_field = true,
	field_boost = true,
	field_winds = true,
	guiding = true,
	follow = true,
}

const SKIP_JUMP_TASK2: { read [string]: boolean? } = {
	convert = true,
	mask = true,
	move_to_field = true,
	sprinklers = true,
}

const function get_profile(name: string, in_ant_field: boolean): MobProfile?
	for _, profile in MOB_PROFILES do
		if profile.AntOnly and not in_ant_field then
			continue
		end

		if string.find(name, profile.Pattern, 1, true) then
			return profile
		end
	end

	return nil
end

const function is_mob_lunging(mob: Model, mob_root: BasePart): boolean
	const vel = mob_root.AssemblyLinearVelocity
	if vel.Y > 6 or vel.X * vel.X + vel.Z * vel.Z > LUNGE_HORIZ_SPEED_SQ then
		return true
	end

	const mob_hum = mob:FindFirstChildOfClass("Humanoid")
	if mob_hum then
		const state = mob_hum:GetState()
		if state == Enum.HumanoidStateType.Jumping or state == Enum.HumanoidStateType.Freefall then
			return true
		end
	end

	return false
end

const function can_jump_dodge(): boolean
	if not State.Active or not StateConfig.autofarm then
		return false
	end

	const humanoid = State.Humanoid
	if humanoid.Health <= 0 then
		return false
	end

	const t2 = State.Task2
	if t2 and SKIP_JUMP_TASK2[t2.Name] then
		return false
	end

	if State.Status == "farm" then
		return true
	end

	const t1 = State.Task1
	const field_name = State.FieldName
	if t1 and field_name and FARM_TASK1_NAMES[t1.Name] then
		if field_name == "Ant Field" then
			return true
		end
		return FindField(State.Root.Position) == field_name
	end

	return false
end

const function should_jump_now(player_pos: Vector3, ground_y: number, in_ant_field: boolean): boolean
	for mob in Mobs do
		if not mob.Parent or not mob:IsA("Model") then
			continue
		end

		const profile = get_profile(mob.Name, in_ant_field)
		if not profile then
			continue
		end

		if profile.RequireTarget then
			const target = mob:FindFirstChild("Target")
			if not target or not target:IsA("ObjectValue") or target.Value ~= Player then
				continue
			end
		end

		const mob_root = mob:FindFirstChild("HumanoidRootPart")
		if not mob_root or not mob_root:IsA("BasePart") then
			continue
		end

		const mob_pos = mob_root.Position
		if math.abs(mob_pos.Y - ground_y) > MAX_VERTICAL_DIFF then
			continue
		end

		const dist_sq = DistanceSq(mob_pos, player_pos)
		if dist_sq <= profile.JumpDistSq then
			return true
		end

		if dist_sq <= profile.LungeJumpDistSq and is_mob_lunging(mob, mob_root) then
			return true
		end
	end

	if StateConfig.avoid_mobs then
		for aphid, data in Items.Aphid do
			if not aphid.Parent or not data.Root.Parent then
				continue
			end

			const pos = data.Root.Position
			if
				math.abs(pos.Y - ground_y) <= MAX_VERTICAL_DIFF
				and DistanceSq(pos, player_pos) <= APHID_JUMP_DIST_SQ
			then
				return true
			end
		end
	end

	return false
end

type CogThreat = {
	Pos: Vector3,
	Part: BasePart?,
	Dir: Vector3,
	Speed: number,
	MaxTravel: number,
	SweepEnd: Vector3,
}

type StaticHazard = {
	Pos: Vector3,
	Part: BasePart?,
	Radius: number,
	DangerDist: number?,
}

type SawHazard = {
	Start: Vector3,
	EndPos: Vector3,
	Radius: number,
}

type ShotHazard = {
	Pos: Vector3,
	Radius: number,
	TimeLeft: number,
}

type CogSample = {
	Pos: Vector3,
	Time: number,
	Dir: Vector3,
	Speed: number,
}

const prev_cog_samples: { [any]: CogSample } = setmetatable({}, { __mode = "k" }) :: any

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

const function has_any_cog_threat(): boolean
	return next(Items.Cog) ~= nil
		or next(Items.GoldCog) ~= nil
		or next(Items.PartyCog) ~= nil
		or next(Items.CogTurret) ~= nil
		or next(Items.PartyCogTurret) ~= nil
		or next(Items.Mech) ~= nil
		or next(Items.MegaMech) ~= nil
		or next(Items.PartyMech) ~= nil
		or next(Items.PartyMegaMech) ~= nil
		or next(Items.CogSaw) ~= nil
		or next(Items.MechShot) ~= nil
end

const function unwrap_entity(entry: unknown): (any?, Vector3?, BasePart?)
	if type(entry) ~= "table" then
		return nil, nil, nil
	end

	const raw = entry :: any
	const entity = if raw.Entity then raw.Entity else raw
	if type(entity) ~= "table" or entity.Alive == false then
		return nil, nil, nil
	end

	local part: BasePart? = nil
	if typeof(entity.Part) == "Instance" and (entity.Part :: Instance):IsA("BasePart") then
		const p = entity.Part :: BasePart
		if p.Parent then
			part = p
		end
	end

	local pos: Vector3? = nil
	if typeof(entity.Pos) == "Vector3" then
		pos = entity.Pos
	elseif part then
		pos = part.Position
	end

	return entity, pos, part
end

const function collect_cog_threats(
	player_pos: Vector3,
	ground_y: number,
	field: string?,
	now: number
): ({ CogThreat }, { StaticHazard }, { SawHazard }, { ShotHazard })
	const cogs: { CogThreat } = {}
	const turrets: { StaticHazard } = {}
	const saws: { SawHazard } = {}
	const shots: { ShotHazard } = {}

	if next(Items.Cog) or next(Items.GoldCog) or next(Items.PartyCog) then
		for _, bucket in { Items.Cog, Items.GoldCog, Items.PartyCog } do
			for _, entry in bucket do
				const entity, pos, part = unwrap_entity(entry)
				if not entity or not pos then
					continue
				end

				if math.abs(pos.Y - ground_y) > MAX_VERTICAL_DIFF then
					continue
				end

				const dist_sq = DistanceSq(pos, player_pos)
				if dist_sq > COGMOWER_RANGE_SQ and (not field or FindField(pos) ~= field) then
					continue
				end

				local dir = Vector3.zero
				local speed = 0
				local max_travel = 60

				if entity.Moving == true then
					const raw_speed = if type(entity.Movespeed) == "number" then entity.Movespeed else 32
					speed = math.clamp(raw_speed, 16, 65)

					const dest_part = entity.DestPart
					const pos_next = entity.PosNext
					if typeof(dest_part) == "Instance" and (dest_part :: Instance):IsA("BasePart") then
						const dpos = (dest_part :: BasePart).Position
						const dv = Vector3.new(dpos.X - pos.X, 0, dpos.Z - pos.Z)
						if dv.Magnitude > 0.25 then
							dir = dv.Unit
							max_travel = math.max(dv.Magnitude, 24)
						end
					elseif typeof(pos_next) == "Vector3" then
						const dv = Vector3.new(pos_next.X - pos.X, 0, pos_next.Z - pos.Z)
						if dv.Magnitude > 0.25 then
							dir = dv.Unit
							max_travel = dv.Magnitude
						end
					elseif typeof(entity.MoveDir) == "Vector3" then
						const mv = Vector3.new(entity.MoveDir.X, 0, entity.MoveDir.Z)
						if mv.Magnitude > 0.1 then
							dir = mv.Unit
						end
					elseif typeof(entity.LookDir) == "Vector3" then
						const lv = Vector3.new(entity.LookDir.X, 0, entity.LookDir.Z)
						if lv.Magnitude > 0.1 then
							dir = lv.Unit
						end
					end
				end

				const sample = prev_cog_samples[entity]
				if sample then
					const dt = now - sample.Time
					if dt >= 0.03 and dt <= 0.35 then
						const disp = Vector3.new(pos.X - sample.Pos.X, 0, pos.Z - sample.Pos.Z)
						const dmag = disp.Magnitude
						if dmag > 0.35 then
							const est_dir = disp / dmag
							const est_speed = math.clamp(dmag / dt, 10, 65)
							if dir.Magnitude < 0.1 then
								dir = est_dir
								speed = est_speed
							end
							prev_cog_samples[entity] = {
								Pos = pos,
								Time = now,
								Dir = est_dir,
								Speed = est_speed,
							}
						elseif dt >= 0.18 then
							prev_cog_samples[entity] = {
								Pos = pos,
								Time = now,
								Dir = Vector3.zero,
								Speed = 0,
							}
						end
					elseif dt > 0.35 then
						prev_cog_samples[entity] = {
							Pos = pos,
							Time = now,
							Dir = dir,
							Speed = speed,
						}
					elseif dir.Magnitude < 0.1 and sample.Speed > 4 then
						dir = sample.Dir
						speed = sample.Speed
					end
				else
					prev_cog_samples[entity] = {
						Pos = pos,
						Time = now,
						Dir = dir,
						Speed = speed,
					}
				end

				const sweep_dist = if dir.Magnitude > 0.1 and speed > 2
					then math.min(speed * COGMOWER_SWEEP_TIME, max_travel)
					else 0
				const sweep_end = if sweep_dist > 1
					then Vector3.new(pos.X + dir.X * sweep_dist, pos.Y, pos.Z + dir.Z * sweep_dist)
					else pos

				table.insert(cogs, {
					Pos = pos,
					Part = part,
					Dir = dir,
					Speed = if dir.Magnitude > 0.1 then speed else 0,
					MaxTravel = max_travel,
					SweepEnd = sweep_end,
				})
			end
		end
	end

	if next(Items.CogTurret) or next(Items.PartyCogTurret) then
		for _, bucket in { Items.CogTurret, Items.PartyCogTurret } do
			for _, entry in bucket do
				const entity, pos, part = unwrap_entity(entry)
				if not entity or not pos then
					continue
				end
				if math.abs(pos.Y - ground_y) > MAX_VERTICAL_DIFF then
					continue
				end
				if DistanceSq(pos, player_pos) > COGMOWER_RANGE_SQ and (not field or FindField(pos) ~= field) then
					continue
				end
				table.insert(turrets, {
					Pos = pos,
					Part = part,
					Radius = COGTURRET_AVOID_RADIUS,
					DangerDist = COGTURRET_DANGER_DIST,
				})
			end
		end
	end

	-- Low-flying Mechsquitos / Mega Mechsquitos (swooping near ground within contact height)
	if next(Items.Mech) or next(Items.MegaMech) or next(Items.PartyMech) or next(Items.PartyMegaMech) then
		for _, bucket in { Items.Mech, Items.MegaMech, Items.PartyMech, Items.PartyMegaMech } do
			for _, entry in bucket do
				const entity, pos, part = unwrap_entity(entry)
				if not entity or not pos then
					continue
				end
				if math.abs(pos.Y - ground_y) > MECH_LOW_BODY_HEIGHT then
					continue
				end
				if DistanceSq(pos, player_pos) > COGMOWER_RANGE_SQ and (not field or FindField(pos) ~= field) then
					continue
				end
				table.insert(turrets, {
					Pos = pos,
					Part = part,
					Radius = MECH_BODY_AVOID_RADIUS,
					DangerDist = MECH_BODY_AVOID_RADIUS,
				})
			end
		end
	end

	if next(Items.CogSaw) then
		for saw in Items.CogSaw do
			if saw.End <= now then
				continue
			end
			const s1, s2 = saw.Start, saw.EndPos
			if math.abs(s1.Y - ground_y) > MAX_VERTICAL_DIFF and math.abs(s2.Y - ground_y) > MAX_VERTICAL_DIFF then
				continue
			end
			if point_seg_dist(player_pos, s1, s2) <= 75 then
				table.insert(saws, {
					Start = s1,
					EndPos = s2,
					Radius = COGSAW_AVOID_RADIUS,
				})
			end
		end
	end

	if next(Items.MechShot) then
		for shot in Items.MechShot do
			const time_left = shot.End - now
			if time_left <= 0 then
				continue
			end
			const spos = shot.Pos
			if math.abs(spos.Y - ground_y) > MAX_VERTICAL_DIFF then
				continue
			end
			if DistanceSq(spos, player_pos) <= COGMOWER_RANGE_SQ or (field and FindField(spos) == field) then
				table.insert(shots, {
					Pos = spos,
					Radius = shot.Radius,
					TimeLeft = time_left,
				})
			end
		end
	end

	return cogs, turrets, saws, shots
end

const function collect_active_precise(field: string?, now: number): { Vector3 }
	const list: { Vector3 } = {}
	if not field or (not StateConfig.precise and not StateConfig.convert_precise_stand) then
		return list
	end

	const collected = Items.PreciseCollected
	for id, target in Items.Precise do
		if target.Field == field and not target.Touched and not collected[id] and target.End - now > 0.35 then
			table.insert(list, target.Position)
		end
	end
	return list
end

const function collect_other_field_hazards(
	player_pos: Vector3,
	ground_y: number,
	field: string?,
	existing_avoid: Types.AvoidMap?
): { StaticHazard }
	const list: { StaticHazard } = {}

	if existing_avoid then
		for target, radius in existing_avoid do
			if type(radius) ~= "number" or radius <= 0 then
				continue
			end
			if typeof(target) == "Vector3" then
				if math.abs(target.Y - ground_y) <= MAX_VERTICAL_DIFF and horiz_dist(target, player_pos) <= 90 then
					table.insert(list, {
						Pos = target,
						Part = nil,
						Radius = radius,
					})
				end
			elseif typeof(target) == "Instance" and (target :: Instance):IsA("BasePart") then
				const p = target :: BasePart
				if
					p.Parent
					and math.abs(p.Position.Y - ground_y) <= MAX_VERTICAL_DIFF
					and horiz_dist(p.Position, player_pos) <= 90
				then
					table.insert(list, {
						Pos = p.Position,
						Part = p,
						Radius = radius,
					})
				end
			end
		end
	end

	for mob in Mobs do
		if not mob.Parent or not mob:IsA("Model") then
			continue
		end

		const profile = get_profile(mob.Name, false)
		if not profile or profile.AvoidRadius <= 0 then
			continue
		end

		if profile.RequireTarget then
			const target = mob:FindFirstChild("Target")
			if not target or not target:IsA("ObjectValue") or target.Value ~= Player then
				continue
			end
		end

		const mob_root = mob:FindFirstChild("HumanoidRootPart")
		if not mob_root or not mob_root:IsA("BasePart") then
			continue
		end

		const mob_pos = mob_root.Position
		if math.abs(mob_pos.Y - ground_y) > MAX_VERTICAL_DIFF then
			continue
		end
		if DistanceSq(mob_pos, player_pos) > MAX_CHASE_DIST_SQ and (not field or FindField(mob_pos) ~= field) then
			continue
		end

		table.insert(list, {
			Pos = mob_pos,
			Part = mob_root,
			Radius = profile.AvoidRadius,
		})
	end

	for aphid, data in Items.Aphid do
		if aphid.Parent and data.Root.Parent and (not field or data.Field == field) then
			table.insert(list, {
				Pos = data.Root.Position,
				Part = data.Root,
				Radius = APHID_AVOID_RADIUS,
			})
		end
	end

	return list
end

const function get_evade_bounds(player_pos: Vector3): Glide.EvadeBounds?
	const field = State.FieldName
	const field_pos = State.FieldPosition
	const field_size = State.FieldSize
	if not field or not field_pos or not field_size then
		return nil
	end

	const half_x = math.max(8, field_size.X * 0.5 - FIELD_INSET)
	const half_z = math.max(8, field_size.Z * 0.5 - FIELD_INSET)
	return {
		MinX = field_pos.X - half_x,
		MaxX = field_pos.X + half_x,
		MinZ = field_pos.Z - half_z,
		MaxZ = field_pos.Z + half_z,
		GroundY = field_pos.Y,
		Field = field,
	}
end

const function pick_aggro_cog(cogs: { CogThreat }, player_pos: Vector3, preferred_pos: Vector3?): CogThreat?
	if #cogs == 0 then
		return nil
	end

	if preferred_pos then
		local best_pref: CogThreat? = nil
		local best_pref_d = 24
		for _, c in cogs do
			const d = horiz_dist(c.Pos, preferred_pos)
			if d < best_pref_d then
				best_pref_d = d
				best_pref = c
			end
		end
		if best_pref then
			return best_pref
		end
	end

	local nearest: CogThreat = cogs[1]
	local nearest_d = horiz_dist(player_pos, nearest.Pos)
	for i = 2, #cogs do
		const d = horiz_dist(player_pos, cogs[i].Pos)
		if d < nearest_d then
			nearest_d = d
			nearest = cogs[i]
		end
	end
	return nearest
end

const function assess_cog_danger(
	pos: Vector3,
	cogs: { CogThreat },
	turrets: { StaticHazard },
	saws: { SawHazard },
	shots: { ShotHazard },
	bounds: Glide.EvadeBounds?,
	keep_aggro: boolean
): (boolean, boolean, number, boolean, boolean)
	const danger_dist = if keep_aggro then COMBAT_DANGER_DIST else ROAM_DANGER_DIST
	const safe_exit_dist = if keep_aggro then COMBAT_SAFE_EXIT_DIST else ROAM_SAFE_EXIT_DIST
	const corridor_r = if keep_aggro then COMBAT_CORRIDOR_RADIUS else ROAM_CORRIDOR_RADIUS
	const jump_dist = if keep_aggro then COMBAT_JUMP_DIST else ROAM_JUMP_DIST

	local in_entry = false
	local in_exit = false
	local min_dist = math.huge
	local cog_imminent = false
	local urgent_escape = false

	if bounds then
		if pos.X < bounds.MinX - 2 or pos.X > bounds.MaxX + 2 or pos.Z < bounds.MinZ - 2 or pos.Z > bounds.MaxZ + 2 then
			in_exit = true
		end
	end

	for _, c in cogs do
		const d = horiz_dist(pos, c.Pos)
		if d < min_dist then
			min_dist = d
		end

		if d <= danger_dist then
			in_entry = true
			in_exit = true
		elseif d <= safe_exit_dist then
			in_exit = true
		end

		if d <= jump_dist then
			cog_imminent = true
			urgent_escape = true
		end

		if c.Speed > 2 then
			const vx = c.Dir.X * c.Speed
			const vz = c.Dir.Z * c.Speed
			const v_sq = vx * vx + vz * vz
			const rx = pos.X - c.Pos.X
			const rz = pos.Z - c.Pos.Z
			const max_t = math.min(COGMOWER_SWEEP_TIME, c.MaxTravel / math.max(1, c.Speed))
			const t_cpa = math.clamp((rx * vx + rz * vz) / v_sq, 0, max_t)

			if t_cpa > 0 then
				const mx = rx - vx * t_cpa
				const mz = rz - vz * t_cpa
				const miss = math.sqrt(mx * mx + mz * mz)

				if t_cpa <= 0.60 and miss < corridor_r then
					in_entry = true
					in_exit = true
				elseif t_cpa <= 0.72 and miss < corridor_r + 2.0 then
					in_exit = true
				end

				if t_cpa <= 0.34 and miss < jump_dist then
					cog_imminent = true
					urgent_escape = true
				end
			end
		end
	end

	for _, h in turrets do
		const d_limit = h.DangerDist
		if d_limit then
			const td = horiz_dist(pos, h.Pos)
			if td < d_limit then
				in_entry = true
				in_exit = true
			elseif td < d_limit + 2.0 then
				in_exit = true
			end
		end
	end

	for _, saw in saws do
		const sd = point_seg_dist(pos, saw.Start, saw.EndPos)
		if sd < saw.Radius then
			in_entry = true
			in_exit = true
			urgent_escape = true
		elseif sd < saw.Radius + 2.0 then
			in_exit = true
		end
	end

	for _, shot in shots do
		const sd = horiz_dist(pos, shot.Pos)
		if sd < shot.Radius then
			if shot.TimeLeft <= MECHSHOT_DANGER_WINDOW then
				in_entry = true
				in_exit = true
			end
			if shot.TimeLeft <= MECHSHOT_IMMINENT_WINDOW and sd < shot.Radius - 2.0 then
				urgent_escape = true
			end
		elseif sd < shot.Radius + 1.8 and shot.TimeLeft <= MECHSHOT_DANGER_WINDOW then
			in_exit = true
		end
	end

	return in_entry, in_exit, min_dist, cog_imminent, urgent_escape
end

const function has_safe_precise_target(
	precise_list: { Vector3 },
	cogs: { CogThreat },
	saws: { SawHazard },
	shots: { ShotHazard },
	keep_aggro: boolean
): boolean
	if #precise_list == 0 then
		return false
	end

	const body_r = if keep_aggro then COMBAT_BODY_RADIUS else ROAM_BODY_RADIUS
	for _, p in precise_list do
		local safe = true
		for _, c in cogs do
			if horiz_dist(p, c.Pos) < body_r then
				safe = false
				break
			end
		end
		if safe then
			for _, saw in saws do
				if point_seg_dist(p, saw.Start, saw.EndPos) < saw.Radius then
					safe = false
					break
				end
			end
		end
		if safe then
			for _, shot in shots do
				if shot.TimeLeft <= MECHSHOT_AVOID_WINDOW and horiz_dist(p, shot.Pos) < shot.Radius then
					safe = false
					break
				end
			end
		end
		if safe then
			return true
		end
	end

	return false
end

const function find_best_cog_safe_point(
	player_pos: Vector3,
	cogs: { CogThreat },
	turrets: { StaticHazard },
	saws: { SawHazard },
	shots: { ShotHazard },
	others: { StaticHazard },
	precise_list: { Vector3 },
	bounds: Glide.EvadeBounds,
	move_speed: number,
	allow_vault: boolean,
	keep_aggro: boolean,
	aggro_cog: CogThreat?
): (Vector3, number, number)
	const body_r = if keep_aggro then COMBAT_BODY_RADIUS else ROAM_BODY_RADIUS
	const corridor_r = if keep_aggro then COMBAT_CORRIDOR_RADIUS else ROAM_CORRIDOR_RADIUS
	const path_r = if keep_aggro then 10.0 else 11.5

	const min_x, max_x = bounds.MinX, bounds.MaxX
	const min_z, max_z = bounds.MinZ, bounds.MaxZ
	const span_x = max_x - min_x
	const span_z = max_z - min_z
	const ground_y = bounds.GroundY
	const eff_speed = math.max(16, move_speed)

	local best_pos =
		Vector3.new(math.clamp(player_pos.X, min_x, max_x), ground_y, math.clamp(player_pos.Z, min_z, max_z))
	local best_score = -math.huge
	local best_margin = -math.huge

	for ix = 0, GRID_STEPS - 1 do
		const px = min_x + span_x * (ix / (GRID_STEPS - 1))

		for iz = 0, GRID_STEPS - 1 do
			const pz = min_z + span_z * (iz / (GRID_STEPS - 1))
			const cand = Vector3.new(px, ground_y, pz)
			const move_vec = Vector3.new(px - player_pos.X, 0, pz - player_pos.Z)
			const move_dist = move_vec.Magnitude
			const move_unit = if move_dist > 0.5 then move_vec / move_dist else Vector3.zero
			const t_arrive = math.clamp(move_dist / eff_speed, 0.12, 0.90)

			local min_margin = math.huge
			local overlap_penalty = 0
			local path_penalty = 0
			local has_secondary_aggro = false

			for _, c in cogs do
				const d_now = horiz_dist(cand, c.Pos)
				const m_now = d_now - body_r
				if m_now < min_margin then
					min_margin = m_now
				end
				if m_now < 0 then
					overlap_penalty += -m_now * 62
				end

				local d_fut = d_now
				if c.Speed > 2 then
					const d_sweep = point_seg_dist(cand, c.Pos, c.SweepEnd)
					const m_sweep = d_sweep - corridor_r
					if m_sweep < min_margin then
						min_margin = m_sweep
					end
					if m_sweep < 0 then
						overlap_penalty += -m_sweep * 55
					end

					const fut_dist = math.min(c.Speed * t_arrive, c.MaxTravel)
					const fut_pos = Vector3.new(c.Pos.X + c.Dir.X * fut_dist, c.Pos.Y, c.Pos.Z + c.Dir.Z * fut_dist)
					d_fut = horiz_dist(cand, fut_pos)
					const m_fut = d_fut - (body_r - 0.5)
					if m_fut < min_margin then
						min_margin = m_fut
					end
					if m_fut < 0 then
						overlap_penalty += -m_fut * 58
					end

					-- Strongly discourage running in the same direction along a Cogmower's mowing lane
					if not allow_vault and move_unit.Magnitude > 0.5 then
						const same_dir = move_unit:Dot(c.Dir)
						if same_dir > 0.55 and d_sweep < corridor_r + 3.0 then
							path_penalty += same_dir * 165
						end
					end
				end

				if keep_aggro and c ~= aggro_cog then
					const eff_d = math.max(d_now, d_fut)
					if eff_d >= COGMOWER_AGGRO_MIN and eff_d <= COGMOWER_AGGRO_MAX then
						has_secondary_aggro = true
					end
				end

				const seg_now = point_seg_dist(c.Pos, player_pos, cand)
				local min_seg = seg_now
				if c.Speed > 2 then
					const mid_dist = math.min(c.Speed * 0.28, c.MaxTravel)
					const mid_pos = Vector3.new(c.Pos.X + c.Dir.X * mid_dist, c.Pos.Y, c.Pos.Z + c.Dir.Z * mid_dist)
					const seg_mid = point_seg_dist(mid_pos, player_pos, cand)
					if seg_mid < min_seg then
						min_seg = seg_mid
					end
				end

				const start_d = horiz_dist(player_pos, c.Pos)
				if allow_vault then
					-- Glider vaults 6-14 studs above ground blades; only lightly guard immediate takeoff clip
					if start_d >= 9.0 and min_seg < 7.5 then
						path_penalty += (7.5 - min_seg) * 3.5
					end
				else
					if start_d >= 8.0 and min_seg < path_r then
						path_penalty += (path_r - min_seg) * 36
					end
				end
			end

			for _, h in turrets do
				const d = horiz_dist(cand, h.Pos)
				const m = d - h.Radius
				if m < min_margin then
					min_margin = m
				end
				if m < 0 then
					overlap_penalty += -m * 42
				end
				if not allow_vault and horiz_dist(player_pos, h.Pos) >= h.Radius * 0.8 then
					const sd = point_seg_dist(h.Pos, player_pos, cand)
					if sd < h.Radius * 0.85 then
						path_penalty += (h.Radius * 0.85 - sd) * 18
					end
				end
			end

			for _, saw in saws do
				const sd = point_seg_dist(cand, saw.Start, saw.EndPos)
				const m = sd - saw.Radius
				if m < min_margin then
					min_margin = m
				end
				if m < 0 then
					overlap_penalty += -m * 50
				end
			end

			for _, shot in shots do
				const d = horiz_dist(cand, shot.Pos)
				const m = d - shot.Radius
				if m < min_margin then
					min_margin = m
				end
				if m < 0 then
					const w = if shot.TimeLeft <= 0.8 then 60 else 44
					overlap_penalty += -m * w
				end
				if
					not allow_vault
					and shot.TimeLeft <= 0.65
					and horiz_dist(player_pos, shot.Pos) >= shot.Radius * 0.85
				then
					const sd = point_seg_dist(shot.Pos, player_pos, cand)
					if sd < shot.Radius * 0.8 then
						path_penalty += (shot.Radius * 0.8 - sd) * 20
					end
				end
			end

			for _, h in others do
				const d = horiz_dist(cand, h.Pos)
				const m = d - h.Radius
				if m < min_margin then
					min_margin = m
				end
				if m < 0 then
					overlap_penalty += -m * 35
				end
				if not allow_vault and horiz_dist(player_pos, h.Pos) >= h.Radius * 0.8 then
					const sd = point_seg_dist(h.Pos, player_pos, cand)
					if sd < h.Radius * 0.8 then
						path_penalty += (h.Radius * 0.8 - sd) * 14
					end
				end
			end

			const margin_cap = if keep_aggro then 13 else 16
			local score = math.min(min_margin, margin_cap) * 3.4 - overlap_penalty - path_penalty

			-- Keep bees inside Cogmower's 28-stud AggroDist whenever safely possible (safety always dominates)
			if keep_aggro and aggro_cog then
				const d_now = horiz_dist(cand, aggro_cog.Pos)
				local d_fut = d_now
				if aggro_cog.Speed > 2 then
					const fut_dist = math.min(aggro_cog.Speed * t_arrive, aggro_cog.MaxTravel)
					const fut_pos = Vector3.new(
						aggro_cog.Pos.X + aggro_cog.Dir.X * fut_dist,
						aggro_cog.Pos.Y,
						aggro_cog.Pos.Z + aggro_cog.Dir.Z * fut_dist
					)
					d_fut = horiz_dist(cand, fut_pos)
				end
				const d_aggro = math.max(d_now, d_fut)

				if d_aggro >= COGMOWER_AGGRO_MIN and d_aggro <= COGMOWER_AGGRO_MAX then
					score += 52 - math.abs(d_aggro - COGMOWER_AGGRO_IDEAL) * 1.4
				elseif d_aggro > COGMOWER_AGGRO_MAX then
					score -= (d_aggro - COGMOWER_AGGRO_MAX) * 6.5
					if has_secondary_aggro then
						score += 22
					end
				end
			end

			-- Among strictly safe pockets, prefer sidestepping toward an active Precise target for honey & DPS
			if overlap_penalty == 0 and min_margin >= 1.5 and #precise_list > 0 then
				local best_pd = math.huge
				for _, ppos in precise_list do
					const pd = horiz_dist(cand, ppos)
					if pd < best_pd then
						best_pd = pd
					end
				end
				if best_pd < 38 then
					score += (38 - best_pd) * 0.45
				end
			end

			-- Anti-corner preference: stay away from tight field edges so multiple threats cannot trap us
			const edge_dist = math.min(px - min_x, max_x - px, pz - min_z, max_z - pz)
			score += math.min(edge_dist, 12) * 0.65

			if allow_vault then
				const ideal_vault = if keep_aggro then 23 else 28
				score -= math.abs(move_dist - ideal_vault) * 0.14
			else
				score -= move_dist * 0.35
			end

			if score > best_score then
				best_score = score
				best_pos = cand
				best_margin = min_margin
			end
		end
	end

	return best_pos, best_score, best_margin
end

local last_jump = 0
local next_glide_try = 0

const function evade_cogmowers(
	context: Types.Context,
	bounds: Glide.EvadeBounds,
	keep_aggro: boolean,
	preferred_pos: Vector3?
): boolean
	const character = State.Character
	const humanoid = State.Humanoid
	const root = State.Root
	const deadline = os.clock() + 1.9
	const jump_dist = if keep_aggro then COMBAT_JUMP_DIST else ROAM_JUMP_DIST

	local next_recalc = 0
	local ground_pos = root.Position
	local ground_score = -math.huge
	local glide_pos = root.Position
	local glide_score = -math.huge
	local glide_margin = -math.huge

	while
		State.Active
		and StateConfig.autofarm
		and StateConfig.avoid_mobs
		and humanoid.Health > 0
		and not context.Cancelled
		and os.clock() < deadline
	do
		const now = os.clock()
		const pos = root.Position
		const cogs, turrets, saws, shots = collect_cog_threats(pos, bounds.GroundY, bounds.Field, now)
		if #cogs == 0 and #turrets == 0 and #saws == 0 and #shots == 0 then
			break
		end

		const in_entry, in_exit, min_cog_dist, cog_imminent, urgent_escape =
			assess_cog_danger(pos, cogs, turrets, saws, shots, bounds, keep_aggro)
		if not in_exit then
			break
		end

		const aggro_cog = if keep_aggro then pick_aggro_cog(cogs, pos, preferred_pos) else nil

		if now >= next_recalc or horiz_dist(pos, ground_pos) < 2.5 then
			const others = collect_other_field_hazards(pos, bounds.GroundY, bounds.Field, context.Avoid)
			const precise_list = collect_active_precise(bounds.Field, now)
			ground_pos, ground_score = find_best_cog_safe_point(
				pos,
				cogs,
				turrets,
				saws,
				shots,
				others,
				precise_list,
				bounds,
				humanoid.WalkSpeed,
				false,
				keep_aggro,
				aggro_cog
			)
			if Glide.CanEvade() then
				glide_pos, glide_score, glide_margin = find_best_cog_safe_point(
					pos,
					cogs,
					turrets,
					saws,
					shots,
					others,
					precise_list,
					bounds,
					GLIDE_EVADE_SPEED,
					true,
					keep_aggro,
					aggro_cog
				)
			end
			next_recalc = now + 0.08
		end

		-- If no point can clear the wider exit hysteresis (e.g. heavy swarm), stop once safe at best pocket
		if not in_entry and horiz_dist(pos, ground_pos) < 3.0 then
			break
		end

		const already_airborne = Walk.InAir(character, humanoid) or humanoid.FloorMaterial == Enum.Material.Air
		if Glide.CanEvade() and now >= next_glide_try and glide_margin >= 1.5 then
			const glide_dist = horiz_dist(pos, glide_pos)
			const want_air_glide = already_airborne
				and (humanoid.WalkSpeed < 64 or glide_score > ground_score + 45 or min_cog_dist < jump_dist + 3)
			const want_vault_glide = glide_score > ground_score + 135
			const want_urgent_glide = (urgent_escape or min_cog_dist < jump_dist + 2.0)
				and humanoid.WalkSpeed < 56
				and glide_dist >= 16

			if glide_dist >= 14 and glide_dist <= 65 and (want_air_glide or want_vault_glide or want_urgent_glide) then
				next_glide_try = now + 0.55
				const g_res = Glide.GlideEvade(glide_pos, bounds, function(cur_pos: Vector3): boolean
					const tnow = os.clock()
					const tc, tt, ts, tsh = collect_cog_threats(cur_pos, bounds.GroundY, bounds.Field, tnow)
					const d_entry = assess_cog_danger(cur_pos, tc, tt, ts, tsh, bounds, keep_aggro)
					return d_entry
				end, function(cur_pos: Vector3): Vector3?
					const tnow = os.clock()
					const tc, tt, ts, tsh = collect_cog_threats(cur_pos, bounds.GroundY, bounds.Field, tnow)
					if #tc == 0 and #tt == 0 and #ts == 0 and #tsh == 0 then
						return nil
					end
					const tothers = collect_other_field_hazards(cur_pos, bounds.GroundY, bounds.Field, context.Avoid)
					const tprec = collect_active_precise(bounds.Field, tnow)
					const taggro = if keep_aggro then pick_aggro_cog(tc, cur_pos, preferred_pos) else nil
					const best_p, _, best_m = find_best_cog_safe_point(
						cur_pos,
						tc,
						tt,
						ts,
						tsh,
						tothers,
						tprec,
						bounds,
						GLIDE_EVADE_SPEED,
						true,
						keep_aggro,
						taggro
					)
					return if best_m >= 0 then best_p else nil
				end)

				if g_res == "cancelled" then
					return false
				elseif g_res == "evaded" then
					next_recalc = 0
					continue
				end
			end
		end

		if
			not already_airborne
			and (min_cog_dist <= jump_dist or cog_imminent)
			and now - last_jump >= JUMP_DEBOUNCE
		then
			const hum_state = humanoid:GetState()
			if hum_state == Enum.HumanoidStateType.Running or hum_state == Enum.HumanoidStateType.RunningNoPhysics then
				last_jump = now
				Walk.Jump()
			end
		end

		const dx = ground_pos.X - pos.X
		const dz = ground_pos.Z - pos.Z
		if dx * dx + dz * dz > 1 then
			humanoid:Move(Vector3.new(dx, 0, dz).Unit, false)
		else
			humanoid:Move(Vector3.zero, false)
		end

		PreRender:Wait()
	end

	humanoid:Move(Vector3.zero, false)
	return not context.Cancelled
end

-- Safely step back into the 15-26 stud AggroDist sweet spot when bees drop aggro on a fleeing Cogmower
const function reengage_cogmower(context: Types.Context, bounds: Glide.EvadeBounds, preferred_pos: Vector3?): boolean
	const humanoid = State.Humanoid
	const root = State.Root
	const deadline = os.clock() + 1.0
	local next_recalc = 0
	local target_pos = root.Position

	while
		State.Active
		and StateConfig.autofarm
		and StateConfig.avoid_mobs
		and humanoid.Health > 0
		and not context.Cancelled
		and os.clock() < deadline
	do
		const now = os.clock()
		const pos = root.Position
		const cogs, turrets, saws, shots = collect_cog_threats(pos, bounds.GroundY, bounds.Field, now)
		const aggro_cog = pick_aggro_cog(cogs, pos, preferred_pos)
		if not aggro_cog then
			break
		end

		const in_entry = assess_cog_danger(pos, cogs, turrets, saws, shots, bounds, true)
		if in_entry then
			return evade_cogmowers(context, bounds, true, aggro_cog.Pos)
		end

		const cur_dist = horiz_dist(pos, aggro_cog.Pos)
		if cur_dist <= COGMOWER_REENGAGE_STOP then
			break
		end

		if now >= next_recalc or horiz_dist(pos, target_pos) < 2.5 then
			const others = collect_other_field_hazards(pos, bounds.GroundY, bounds.Field, context.Avoid)
			const precise_list = collect_active_precise(bounds.Field, now)
			local margin: number
			target_pos, _, margin = find_best_cog_safe_point(
				pos,
				cogs,
				turrets,
				saws,
				shots,
				others,
				precise_list,
				bounds,
				humanoid.WalkSpeed,
				false,
				true,
				aggro_cog
			)
			-- If every closer point is blocked by swarming Cogmowers, wait safely instead of diving in
			if margin < 0 or horiz_dist(target_pos, aggro_cog.Pos) >= cur_dist - 1.5 then
				break
			end
			next_recalc = now + 0.12
		end

		const dx = target_pos.X - pos.X
		const dz = target_pos.Z - pos.Z
		if dx * dx + dz * dz > 1 then
			humanoid:Move(Vector3.new(dx, 0, dz).Unit, false)
		else
			break
		end

		PreRender:Wait()
	end

	humanoid:Move(Vector3.zero, false)
	return not context.Cancelled
end

Listeners.Add(
	"avoid_mobs_jump",
	RunService.Heartbeat:Connect(function()
		const in_ant_field = State.FieldName == "Ant Field"
		if not StateConfig.avoid_mobs and not in_ant_field then
			return
		end

		if Glide.IsEvading() or not can_jump_dodge() then
			return
		end

		const now = os.clock()
		const character = State.Character
		const humanoid = State.Humanoid
		const player_pos = State.Root.Position
		const field_pos = State.FieldPosition
		const ground_y = if field_pos then field_pos.Y else player_pos.Y

		-- Real-time multi-Cogmower, CogSaw, MechsquitoShot & low Mechsquito watchdog
		const t1 = State.Task1
		const isolated_arena = t1 ~= nil and (t1.Name == "crab" or t1.Name == "ant_challenge")
		if StateConfig.avoid_mobs and not isolated_arena and has_any_cog_threat() then
			const cogs, turrets, saws, shots = collect_cog_threats(player_pos, ground_y, State.FieldName, now)
			if #cogs > 0 or #turrets > 0 or #saws > 0 or #shots > 0 then
				const keep_aggro = State.Context.CogAggro == true
				const jump_dist = if keep_aggro then COMBAT_JUMP_DIST else ROAM_JUMP_DIST
				const bounds = get_evade_bounds(player_pos)
				const in_entry, _, min_cog_dist, cog_imminent =
					assess_cog_danger(player_pos, cogs, turrets, saws, shots, bounds, keep_aggro)
				if in_entry then
					const t2 = State.Task2
					if t2 and t2.Name ~= "avoid_mobs" then
						State.Context.Cancelled2 = true
					end

					if
						(min_cog_dist <= jump_dist or cog_imminent)
						and now - last_jump >= JUMP_DEBOUNCE
						and not Walk.InAir(character, humanoid)
					then
						const hum_state = humanoid:GetState()
						if
							hum_state == Enum.HumanoidStateType.Running
							or hum_state == Enum.HumanoidStateType.RunningNoPhysics
						then
							last_jump = now
							Walk.Jump()
						end
					end
					return
				end
			end
		end

		if now - last_jump < JUMP_DEBOUNCE then
			return
		end

		if Walk.InAir(character, humanoid) then
			return
		end

		const hum_state = humanoid:GetState()
		if hum_state ~= Enum.HumanoidStateType.Running and hum_state ~= Enum.HumanoidStateType.RunningNoPhysics then
			return
		end

		if should_jump_now(player_pos, ground_y, in_ant_field) then
			last_jump = now
			Walk.Jump()
		end
	end)
)

Manager.Add("avoid_mobs", function(context)
	if not StateConfig.avoid_mobs then
		Manager.EnabledTasks.avoid_mobs = nil
		return true
	end

	const t1 = State.Task1
	const isolated_arena = t1 ~= nil and (t1.Name == "crab" or t1.Name == "ant_challenge")
	const skip_regular = context.SkipAvoidMobs == true
	const has_cogs = not isolated_arena and has_any_cog_threat()

	if skip_regular and not has_cogs then
		return true
	end

	if not next(Mobs) and not next(Items.Aphid) and not has_cogs then
		return true
	end

	const field = State.FieldName
	const root = State.Root
	const player_pos = root.Position
	const field_pos = State.FieldPosition
	const ground_y = if field_pos then field_pos.Y else player_pos.Y
	const now = os.clock()

	local avoid = context.Avoid
	local has_heavy = false
	local has_cog_in_field = false

	if has_cogs then
		const cogs, turrets, saws, shots = collect_cog_threats(player_pos, ground_y, field, now)
		const keep_aggro = context.CogAggro == true
		const preferred_pos = context.CogAggroPos
		const aggro_cog = if keep_aggro then pick_aggro_cog(cogs, player_pos, preferred_pos) else nil
		const bounds = get_evade_bounds(player_pos)

		if (#cogs > 0 or #turrets > 0 or #saws > 0 or #shots > 0) and bounds then
			const in_entry = assess_cog_danger(player_pos, cogs, turrets, saws, shots, bounds, keep_aggro)
			if in_entry then
				evade_cogmowers(context, bounds, keep_aggro, if aggro_cog then aggro_cog.Pos else preferred_pos)
				return false
			end

			if keep_aggro and aggro_cog then
				const cur_d = horiz_dist(player_pos, aggro_cog.Pos)
				if cur_d > COGMOWER_REENGAGE_DIST then
					const precise_list = collect_active_precise(field, now)
					const defer_to_precise = cur_d <= COGMOWER_REENGAGE_FORCE_DIST
						and has_safe_precise_target(precise_list, cogs, saws, shots, true)
					if not defer_to_precise then
						reengage_cogmower(context, bounds, aggro_cog.Pos)
						return false
					end
				end
			end
		end

		const body_r = if keep_aggro then COMBAT_BODY_RADIUS else ROAM_BODY_RADIUS
		const corridor_r = if keep_aggro then COMBAT_CORRIDOR_RADIUS else ROAM_CORRIDOR_RADIUS

		local close_cogs = 0
		for _, c in cogs do
			has_cog_in_field = true
			has_heavy = true

			if horiz_dist(player_pos, c.Pos) <= COGMOWER_SWARM_DIST then
				close_cogs += 1
			end

			const map = avoid or {}
			avoid = map
			if c.Part then
				map[c.Part] = body_r
			else
				map[c.Pos] = body_r
			end

			-- Focused forward-sweep spheres so unsafe tokens along the Cogmower's path are skipped
			-- without needlessly locking out safe Precise targets elsewhere on the field.
			if c.Speed > 2 then
				const y_lvl = ground_y + 2
				const s1 = math.min(8, c.MaxTravel)
				if s1 >= 4 then
					map[Vector3.new(c.Pos.X + c.Dir.X * s1, y_lvl, c.Pos.Z + c.Dir.Z * s1)] = corridor_r + 0.5
				end
				if c.Speed >= 24 then
					const s2 = math.min(16, c.MaxTravel)
					if s2 >= 11 then
						map[Vector3.new(c.Pos.X + c.Dir.X * s2, y_lvl, c.Pos.Z + c.Dir.Z * s2)] = corridor_r - 1.0
					end
				end
			end
		end

		for _, t in turrets do
			has_cog_in_field = true
			const map = avoid or {}
			avoid = map
			if t.Part then
				map[t.Part] = t.Radius
			else
				map[t.Pos] = t.Radius
			end
		end

		for _, saw in saws do
			has_cog_in_field = true
			has_heavy = true
			const map = avoid or {}
			avoid = map
			const mid = saw.Start:Lerp(saw.EndPos, 0.5)
			map[Vector3.new(mid.X, ground_y + 2, mid.Z)] = saw.Radius + 0.5
			map[Vector3.new(saw.EndPos.X, ground_y + 2, saw.EndPos.Z)] = saw.Radius + 0.5
		end

		for _, shot in shots do
			if shot.TimeLeft <= MECHSHOT_AVOID_WINDOW then
				has_cog_in_field = true
				has_heavy = true
				const map = avoid or {}
				avoid = map
				map[Vector3.new(shot.Pos.X, ground_y + 2, shot.Pos.Z)] = shot.Radius
			end
		end

		-- When multiple Cogmowers swarm nearby, avoid random flower wandering / overlap clumping
		-- while STILL allowing safe Precise targets (10x Precision) & safe tokens outside Avoid.
		if close_cogs >= 2 then
			context.SkipFlower = true
			context.SkipOverlap = true
		end

		-- In combat mode, keep Origin/Range centered at 26 studs of live Cogmower for tokens,
		-- while Precise targets remain free across the field via context.Avoid filtering.
		if keep_aggro and aggro_cog then
			context.Origin = aggro_cog.Pos
			context.Range = COGMOWER_AGGRO_MAX
		elseif #cogs > 0 and not skip_regular then
			context.Origin = nil
			context.Range = nil
		end
	end

	if not skip_regular then
		for mob in Mobs do
			if not mob.Parent or not mob:IsA("Model") then
				continue
			end

			const profile = get_profile(mob.Name, false)
			if not profile or profile.AvoidRadius <= 0 then
				continue
			end

			if profile.RequireTarget then
				const target = mob:FindFirstChild("Target")
				if not target or not target:IsA("ObjectValue") or target.Value ~= Player then
					continue
				end
			end

			const mob_root = mob:FindFirstChild("HumanoidRootPart")
			if not mob_root or not mob_root:IsA("BasePart") then
				continue
			end

			const mob_pos = mob_root.Position
			if math.abs(mob_pos.Y - ground_y) > MAX_VERTICAL_DIFF then
				continue
			end

			const dist_sq = DistanceSq(mob_pos, player_pos)
			if dist_sq > MAX_CHASE_DIST_SQ and FindField(mob_pos) ~= field then
				continue
			end

			if profile.Heavy then
				has_heavy = true
			end

			const map = avoid or {}
			avoid = map
			map[mob_root] = profile.AvoidRadius
		end

		if not Manager.EnabledTasks.avoid_aphid then
			for aphid, data in Items.Aphid do
				if not aphid.Parent or not data.Root.Parent or data.Field ~= field then
					continue
				end

				const map = avoid or {}
				avoid = map
				map[data.Root] = APHID_AVOID_RADIUS
			end
		end
	end

	if avoid then
		context.Avoid = avoid
		if has_heavy and not skip_regular then
			const keep_gumdrops = has_cog_in_field and context.Gumdrops == true
			AvoidContext(context)
			if keep_gumdrops then
				context.SkipMats = nil
			end
		end
	end

	return true
end, { "NoField" })

Manager.EnabledTasks.avoid_mobs = StateConfig.avoid_mobs or nil
return nil
