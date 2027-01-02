const Types = require("@s/types")
const State = require("@s/state")
const StateConfig = require("@s/core/config").State

const FindField = require("@s/movement/field").Find
const Glide = require("@s/movement/pathfinding/glide")
const Walk = require("@s/movement/walk")
const DistanceSq = Walk.HorizontalDistanceSquared

const Items = require("@s/listeners/state").Items

const MAX_VERTICAL_DIFF = 14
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

export type CogThreat = {
	Pos: Vector3,
	Part: BasePart?,
	Dir: Vector3,
	Speed: number,
	MaxTravel: number,
	SweepEnd: Vector3,
}

export type CogStaticHazard = {
	Pos: Vector3,
	Part: BasePart?,
	Radius: number,
	DangerDist: number?,
}

export type CogSawHazard = {
	Start: Vector3,
	EndPos: Vector3,
	Radius: number,
}

export type CogShotHazard = {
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

const function HorizDist(a: Vector3, b: Vector3): number
	const dx = a.X - b.X
	const dz = a.Z - b.Z
	return math.sqrt(dx * dx + dz * dz)
end

const function PointSegDist(p: Vector3, a: Vector3, b: Vector3): number
	const vx, vz = b.X - a.X, b.Z - a.Z
	const len_sq = vx * vx + vz * vz
	if len_sq < 0.01 then
		return HorizDist(p, a)
	end
	const t = math.clamp(((p.X - a.X) * vx + (p.Z - a.Z) * vz) / len_sq, 0, 1)
	const cx = a.X + vx * t
	const cz = a.Z + vz * t
	const dx = p.X - cx
	const dz = p.Z - cz
	return math.sqrt(dx * dx + dz * dz)
end

const function HasAnyThreat(): boolean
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

const function CollectThreats(
	player_pos: Vector3,
	ground_y: number,
	field: string?,
	now: number
): ({ CogThreat }, { CogStaticHazard }, { CogSawHazard }, { CogShotHazard })
	const cogs: { CogThreat } = {}
	const turrets: { CogStaticHazard } = {}
	const saws: { CogSawHazard } = {}
	const shots: { CogShotHazard } = {}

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
			if PointSegDist(player_pos, s1, s2) <= 75 then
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

const function CollectActivePrecise(field: string?, now: number): { Vector3 }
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

const function GetEvadeBounds(): Glide.EvadeBounds?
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

const function PickAggroCog(cogs: { CogThreat }, player_pos: Vector3, preferred_pos: Vector3?): CogThreat?
	if #cogs == 0 then
		return nil
	end

	if preferred_pos then
		local best_pref: CogThreat? = nil
		local best_pref_d = 24
		for _, c in cogs do
			const d = HorizDist(c.Pos, preferred_pos)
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
	local nearest_d = HorizDist(player_pos, nearest.Pos)
	for i = 2, #cogs do
		const d = HorizDist(player_pos, cogs[i].Pos)
		if d < nearest_d then
			nearest_d = d
			nearest = cogs[i]
		end
	end
	return nearest
end

const function AssessDanger(
	pos: Vector3,
	cogs: { CogThreat },
	turrets: { CogStaticHazard },
	saws: { CogSawHazard },
	shots: { CogShotHazard },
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
		const d = HorizDist(pos, c.Pos)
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
			const td = HorizDist(pos, h.Pos)
			if td < d_limit then
				in_entry = true
				in_exit = true
			elseif td < d_limit + 2.0 then
				in_exit = true
			end
		end
	end

	for _, saw in saws do
		const sd = PointSegDist(pos, saw.Start, saw.EndPos)
		if sd < saw.Radius then
			in_entry = true
			in_exit = true
			urgent_escape = true
		elseif sd < saw.Radius + 2.0 then
			in_exit = true
		end
	end

	for _, shot in shots do
		const sd = HorizDist(pos, shot.Pos)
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

const function HasSafePreciseTarget(
	precise_list: { Vector3 },
	cogs: { CogThreat },
	saws: { CogSawHazard },
	shots: { CogShotHazard },
	keep_aggro: boolean
): boolean
	if #precise_list == 0 then
		return false
	end

	const body_r = if keep_aggro then COMBAT_BODY_RADIUS else ROAM_BODY_RADIUS
	for _, p in precise_list do
		local safe = true
		for _, c in cogs do
			if HorizDist(p, c.Pos) < body_r then
				safe = false
				break
			end
		end
		if safe then
			for _, saw in saws do
				if PointSegDist(p, saw.Start, saw.EndPos) < saw.Radius then
					safe = false
					break
				end
			end
		end
		if safe then
			for _, shot in shots do
				if shot.TimeLeft <= MECHSHOT_AVOID_WINDOW and HorizDist(p, shot.Pos) < shot.Radius then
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

const function ApplyAvoidMap(
	context: Types.Context,
	avoid: Types.AvoidMap?,
	player_pos: Vector3,
	ground_y: number,
	cogs: { CogThreat },
	turrets: { CogStaticHazard },
	saws: { CogSawHazard },
	shots: { CogShotHazard },
	keep_aggro: boolean,
	aggro_cog: CogThreat?,
	skip_regular: boolean
): (Types.AvoidMap?, boolean, boolean)
	const body_r = if keep_aggro then COMBAT_BODY_RADIUS else ROAM_BODY_RADIUS
	const corridor_r = if keep_aggro then COMBAT_CORRIDOR_RADIUS else ROAM_CORRIDOR_RADIUS

	local has_heavy = false
	local has_cog_in_field = false
	local close_cogs = 0

	for _, c in cogs do
		has_cog_in_field = true
		has_heavy = true

		if HorizDist(player_pos, c.Pos) <= COGMOWER_SWARM_DIST then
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

	return avoid, has_heavy, has_cog_in_field
end

return {
	GLIDE_EVADE_SPEED = GLIDE_EVADE_SPEED,
	COGMOWER_AGGRO_MIN = COGMOWER_AGGRO_MIN,
	COGMOWER_AGGRO_IDEAL = COGMOWER_AGGRO_IDEAL,
	COGMOWER_AGGRO_MAX = COGMOWER_AGGRO_MAX,
	COGMOWER_REENGAGE_DIST = COGMOWER_REENGAGE_DIST,
	COGMOWER_REENGAGE_FORCE_DIST = COGMOWER_REENGAGE_FORCE_DIST,
	COGMOWER_REENGAGE_STOP = COGMOWER_REENGAGE_STOP,
	COMBAT_BODY_RADIUS = COMBAT_BODY_RADIUS,
	COMBAT_CORRIDOR_RADIUS = COMBAT_CORRIDOR_RADIUS,
	COMBAT_JUMP_DIST = COMBAT_JUMP_DIST,
	ROAM_BODY_RADIUS = ROAM_BODY_RADIUS,
	ROAM_CORRIDOR_RADIUS = ROAM_CORRIDOR_RADIUS,
	ROAM_JUMP_DIST = ROAM_JUMP_DIST,

	HorizDist = HorizDist,
	PointSegDist = PointSegDist,
	HasAnyThreat = HasAnyThreat,
	CollectThreats = CollectThreats,
	CollectActivePrecise = CollectActivePrecise,
	GetEvadeBounds = GetEvadeBounds,
	PickAggroCog = PickAggroCog,
	AssessDanger = AssessDanger,
	HasSafePreciseTarget = HasSafePreciseTarget,
	ApplyAvoidMap = ApplyAvoidMap,
}
