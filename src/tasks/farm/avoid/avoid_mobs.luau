const Types = require("@s/types")
const Manager = require("@s/core/manager")
const Listeners = require("@s/core/listeners")
const State = require("@s/state")
const StateConfig = require("@s/core/config").State

const Services = require("@s/services")
const Player = Services.LocalPlayer
const RunService = Services.RunService

const FindField = require("@s/movement/field").Find
const Glide = require("@s/movement/pathfinding/glide")
const Walk = require("@s/movement/walk")
const DistanceSq = Walk.HorizontalDistanceSquared

const Items = require("@s/listeners/state").Items
const Mobs = Items.Mob
const AvoidContext = require("@s/tasks/farm/avoid/context")
const CogThreats = require("@s/tasks/farm/avoid/cog_threats")
const Cogmowers = require("@s/tasks/farm/avoid/cogmowers")

const HorizDist = CogThreats.HorizDist

const MAX_CHASE_DIST_SQ = 60 * 60
const MAX_VERTICAL_DIFF = 14
const JUMP_DEBOUNCE = 0.14
const LUNGE_HORIZ_SPEED_SQ = 30 * 30

const APHID_AVOID_RADIUS = 12
const APHID_JUMP_DIST_SQ = 12 * 12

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

local last_jump = 0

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

const function try_jump(now: number)
	if now - last_jump < JUMP_DEBOUNCE then
		return
	end
	const character = State.Character
	const humanoid = State.Humanoid
	if Walk.InAir(character, humanoid) then
		return
	end
	const hum_state = humanoid:GetState()
	if hum_state == Enum.HumanoidStateType.Running or hum_state == Enum.HumanoidStateType.RunningNoPhysics then
		last_jump = now
		Walk.Jump()
	end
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

const function collect_other_field_hazards(
	player_pos: Vector3,
	ground_y: number,
	field: string?,
	existing_avoid: Types.AvoidMap?
): { CogThreats.CogStaticHazard }
	const list: { CogThreats.CogStaticHazard } = {}

	if existing_avoid then
		for target, radius in existing_avoid do
			if type(radius) ~= "number" or radius <= 0 then
				continue
			end
			if typeof(target) == "Vector3" then
				if math.abs(target.Y - ground_y) <= MAX_VERTICAL_DIFF and HorizDist(target, player_pos) <= 90 then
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
					and HorizDist(p.Position, player_pos) <= 90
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
		if StateConfig.avoid_mobs and not isolated_arena and CogThreats.HasAnyThreat() then
			const cogs, turrets, saws, shots = CogThreats.CollectThreats(player_pos, ground_y, State.FieldName, now)
			if #cogs > 0 or #turrets > 0 or #saws > 0 or #shots > 0 then
				const keep_aggro = State.Context.CogAggro == true
				const jump_dist = if keep_aggro then CogThreats.COMBAT_JUMP_DIST else CogThreats.ROAM_JUMP_DIST
				const bounds = CogThreats.GetEvadeBounds()
				const in_entry, _, min_cog_dist, cog_imminent =
					CogThreats.AssessDanger(player_pos, cogs, turrets, saws, shots, bounds, keep_aggro)
				if in_entry then
					const t2 = State.Task2
					if t2 and t2.Name ~= "avoid_mobs" then
						State.Context.Cancelled2 = true
					end

					if min_cog_dist <= jump_dist or cog_imminent then
						try_jump(now)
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
	const has_cogs = not isolated_arena and CogThreats.HasAnyThreat()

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

	local avoid: Types.AvoidMap? = context.Avoid
	local has_heavy = false
	local has_cog_in_field = false

	if has_cogs then
		const cogs, turrets, saws, shots = CogThreats.CollectThreats(player_pos, ground_y, field, now)
		const keep_aggro = context.CogAggro == true
		const preferred_pos = context.CogAggroPos
		const aggro_cog = if keep_aggro then CogThreats.PickAggroCog(cogs, player_pos, preferred_pos) else nil
		const bounds = CogThreats.GetEvadeBounds()

		if (#cogs > 0 or #turrets > 0 or #saws > 0 or #shots > 0) and bounds then
			const in_entry = CogThreats.AssessDanger(player_pos, cogs, turrets, saws, shots, bounds, keep_aggro)
			if in_entry then
				Cogmowers.Evade(
					context,
					bounds,
					keep_aggro,
					if aggro_cog then aggro_cog.Pos else preferred_pos,
					collect_other_field_hazards,
					try_jump
				)
				return false
			end

			if keep_aggro and aggro_cog then
				const cur_d = HorizDist(player_pos, aggro_cog.Pos)
				if cur_d > CogThreats.COGMOWER_REENGAGE_DIST then
					const precise_list = CogThreats.CollectActivePrecise(field, now)
					const defer_to_precise = cur_d <= CogThreats.COGMOWER_REENGAGE_FORCE_DIST
						and CogThreats.HasSafePreciseTarget(precise_list, cogs, saws, shots, true)
					if not defer_to_precise then
						Cogmowers.Reengage(context, bounds, aggro_cog.Pos, collect_other_field_hazards, try_jump)
						return false
					end
				end
			end
		end

		local cog_heavy: boolean
		avoid, cog_heavy, has_cog_in_field = CogThreats.ApplyAvoidMap(
			context,
			avoid,
			player_pos,
			ground_y,
			cogs,
			turrets,
			saws,
			shots,
			keep_aggro,
			aggro_cog,
			skip_regular
		)
		if cog_heavy then
			has_heavy = true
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

			const map: Types.AvoidMap = avoid or {}
			avoid = map
			map[mob_root] = profile.AvoidRadius
		end

		if not Manager.EnabledTasks.avoid_aphid then
			for aphid, data in Items.Aphid do
				if not aphid.Parent or not data.Root.Parent or data.Field ~= field then
					continue
				end

				const map: Types.AvoidMap = avoid or {}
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
