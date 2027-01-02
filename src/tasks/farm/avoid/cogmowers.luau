const Types = require("@s/types")
const State = require("@s/state")
const StateConfig = require("@s/core/config").State

const Services = require("@s/services")
const PreRender = Services.RunService.PreRender

const Glide = require("@s/movement/pathfinding/glide")
const Walk = require("@s/movement/walk")
const CogThreats = require("@s/tasks/farm/avoid/cog_threats")

const HorizDist = CogThreats.HorizDist
const PointSegDist = CogThreats.PointSegDist

const GRID_STEPS = 9
const GLIDE_EVADE_SPEED = CogThreats.GLIDE_EVADE_SPEED
const COGMOWER_AGGRO_MIN = CogThreats.COGMOWER_AGGRO_MIN
const COGMOWER_AGGRO_IDEAL = CogThreats.COGMOWER_AGGRO_IDEAL
const COGMOWER_AGGRO_MAX = CogThreats.COGMOWER_AGGRO_MAX
const COGMOWER_REENGAGE_STOP = CogThreats.COGMOWER_REENGAGE_STOP
const COMBAT_BODY_RADIUS = CogThreats.COMBAT_BODY_RADIUS
const COMBAT_CORRIDOR_RADIUS = CogThreats.COMBAT_CORRIDOR_RADIUS
const COMBAT_JUMP_DIST = CogThreats.COMBAT_JUMP_DIST
const ROAM_BODY_RADIUS = CogThreats.ROAM_BODY_RADIUS
const ROAM_CORRIDOR_RADIUS = CogThreats.ROAM_CORRIDOR_RADIUS
const ROAM_JUMP_DIST = CogThreats.ROAM_JUMP_DIST

type CogThreat = CogThreats.CogThreat
type CogStaticHazard = CogThreats.CogStaticHazard
type CogSawHazard = CogThreats.CogSawHazard
type CogShotHazard = CogThreats.CogShotHazard
type OtherHazardsFn = (Vector3, number, string?, Types.AvoidMap?) -> { CogStaticHazard }

local next_glide_try = 0

const function find_best_cog_safe_point(
	player_pos: Vector3,
	cogs: { CogThreat },
	turrets: { CogStaticHazard },
	saws: { CogSawHazard },
	shots: { CogShotHazard },
	others: { CogStaticHazard },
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
				const d_now = HorizDist(cand, c.Pos)
				const m_now = d_now - body_r
				if m_now < min_margin then
					min_margin = m_now
				end
				if m_now < 0 then
					overlap_penalty += -m_now * 62
				end

				local d_fut = d_now
				if c.Speed > 2 then
					const d_sweep = PointSegDist(cand, c.Pos, c.SweepEnd)
					const m_sweep = d_sweep - corridor_r
					if m_sweep < min_margin then
						min_margin = m_sweep
					end
					if m_sweep < 0 then
						overlap_penalty += -m_sweep * 55
					end

					const fut_dist = math.min(c.Speed * t_arrive, c.MaxTravel)
					const fut_pos = Vector3.new(c.Pos.X + c.Dir.X * fut_dist, c.Pos.Y, c.Pos.Z + c.Dir.Z * fut_dist)
					d_fut = HorizDist(cand, fut_pos)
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

				const seg_now = PointSegDist(c.Pos, player_pos, cand)
				local min_seg = seg_now
				if c.Speed > 2 then
					const mid_dist = math.min(c.Speed * 0.28, c.MaxTravel)
					const mid_pos = Vector3.new(c.Pos.X + c.Dir.X * mid_dist, c.Pos.Y, c.Pos.Z + c.Dir.Z * mid_dist)
					const seg_mid = PointSegDist(mid_pos, player_pos, cand)
					if seg_mid < min_seg then
						min_seg = seg_mid
					end
				end

				const start_d = HorizDist(player_pos, c.Pos)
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
				const d = HorizDist(cand, h.Pos)
				const m = d - h.Radius
				if m < min_margin then
					min_margin = m
				end
				if m < 0 then
					overlap_penalty += -m * 42
				end
				if not allow_vault and HorizDist(player_pos, h.Pos) >= h.Radius * 0.8 then
					const sd = PointSegDist(h.Pos, player_pos, cand)
					if sd < h.Radius * 0.85 then
						path_penalty += (h.Radius * 0.85 - sd) * 18
					end
				end
			end

			for _, saw in saws do
				const sd = PointSegDist(cand, saw.Start, saw.EndPos)
				const m = sd - saw.Radius
				if m < min_margin then
					min_margin = m
				end
				if m < 0 then
					overlap_penalty += -m * 50
				end
			end

			for _, shot in shots do
				const d = HorizDist(cand, shot.Pos)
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
					and HorizDist(player_pos, shot.Pos) >= shot.Radius * 0.85
				then
					const sd = PointSegDist(shot.Pos, player_pos, cand)
					if sd < shot.Radius * 0.8 then
						path_penalty += (shot.Radius * 0.8 - sd) * 20
					end
				end
			end

			for _, h in others do
				const d = HorizDist(cand, h.Pos)
				const m = d - h.Radius
				if m < min_margin then
					min_margin = m
				end
				if m < 0 then
					overlap_penalty += -m * 35
				end
				if not allow_vault and HorizDist(player_pos, h.Pos) >= h.Radius * 0.8 then
					const sd = PointSegDist(h.Pos, player_pos, cand)
					if sd < h.Radius * 0.8 then
						path_penalty += (h.Radius * 0.8 - sd) * 14
					end
				end
			end

			const margin_cap = if keep_aggro then 13 else 16
			local score = math.min(min_margin, margin_cap) * 3.4 - overlap_penalty - path_penalty

			-- Keep bees inside Cogmower's 28-stud AggroDist whenever safely possible (safety always dominates)
			if keep_aggro and aggro_cog then
				const d_now = HorizDist(cand, aggro_cog.Pos)
				local d_fut = d_now
				if aggro_cog.Speed > 2 then
					const fut_dist = math.min(aggro_cog.Speed * t_arrive, aggro_cog.MaxTravel)
					const fut_pos = Vector3.new(
						aggro_cog.Pos.X + aggro_cog.Dir.X * fut_dist,
						aggro_cog.Pos.Y,
						aggro_cog.Pos.Z + aggro_cog.Dir.Z * fut_dist
					)
					d_fut = HorizDist(cand, fut_pos)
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
					const pd = HorizDist(cand, ppos)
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

const function Evade(
	context: Types.Context,
	bounds: Glide.EvadeBounds,
	keep_aggro: boolean,
	preferred_pos: Vector3?,
	collect_other_hazards: OtherHazardsFn,
	try_jump: (number) -> ()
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
		const cogs, turrets, saws, shots = CogThreats.CollectThreats(pos, bounds.GroundY, bounds.Field, now)
		if #cogs == 0 and #turrets == 0 and #saws == 0 and #shots == 0 then
			break
		end

		const in_entry, in_exit, min_cog_dist, cog_imminent, urgent_escape =
			CogThreats.AssessDanger(pos, cogs, turrets, saws, shots, bounds, keep_aggro)
		if not in_exit then
			break
		end

		const aggro_cog = if keep_aggro then CogThreats.PickAggroCog(cogs, pos, preferred_pos) else nil

		if now >= next_recalc or HorizDist(pos, ground_pos) < 2.5 then
			const others = collect_other_hazards(pos, bounds.GroundY, bounds.Field, context.Avoid)
			const precise_list = CogThreats.CollectActivePrecise(bounds.Field, now)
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
		if not in_entry and HorizDist(pos, ground_pos) < 3.0 then
			break
		end

		const already_airborne = Walk.InAir(character, humanoid) or humanoid.FloorMaterial == Enum.Material.Air
		if Glide.CanEvade() and now >= next_glide_try and glide_margin >= 1.5 then
			const glide_dist = HorizDist(pos, glide_pos)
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
					const tc, tt, ts, tsh = CogThreats.CollectThreats(cur_pos, bounds.GroundY, bounds.Field, tnow)
					const d_entry = CogThreats.AssessDanger(cur_pos, tc, tt, ts, tsh, bounds, keep_aggro)
					return d_entry
				end, function(cur_pos: Vector3): Vector3?
					const tnow = os.clock()
					const tc, tt, ts, tsh = CogThreats.CollectThreats(cur_pos, bounds.GroundY, bounds.Field, tnow)
					if #tc == 0 and #tt == 0 and #ts == 0 and #tsh == 0 then
						return nil
					end
					const tothers = collect_other_hazards(cur_pos, bounds.GroundY, bounds.Field, context.Avoid)
					const tprec = CogThreats.CollectActivePrecise(bounds.Field, tnow)
					const taggro = if keep_aggro then CogThreats.PickAggroCog(tc, cur_pos, preferred_pos) else nil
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

		if not already_airborne and (min_cog_dist <= jump_dist or cog_imminent) then
			try_jump(now)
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
const function Reengage(
	context: Types.Context,
	bounds: Glide.EvadeBounds,
	preferred_pos: Vector3?,
	collect_other_hazards: OtherHazardsFn,
	try_jump: (number) -> ()
): boolean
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
		const cogs, turrets, saws, shots = CogThreats.CollectThreats(pos, bounds.GroundY, bounds.Field, now)
		const aggro_cog = CogThreats.PickAggroCog(cogs, pos, preferred_pos)
		if not aggro_cog then
			break
		end

		const in_entry = CogThreats.AssessDanger(pos, cogs, turrets, saws, shots, bounds, true)
		if in_entry then
			return Evade(context, bounds, true, aggro_cog.Pos, collect_other_hazards, try_jump)
		end

		const cur_dist = HorizDist(pos, aggro_cog.Pos)
		if cur_dist <= COGMOWER_REENGAGE_STOP then
			break
		end

		if now >= next_recalc or HorizDist(pos, target_pos) < 2.5 then
			const others = collect_other_hazards(pos, bounds.GroundY, bounds.Field, context.Avoid)
			const precise_list = CogThreats.CollectActivePrecise(bounds.Field, now)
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
			if margin < 0 or HorizDist(target_pos, aggro_cog.Pos) >= cur_dist - 1.5 then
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

return {
	Evade = Evade,
	Reengage = Reengage,
}
