const Manager = require("@s/core/manager")
const Listeners = require("@s/core/listeners")
const State = require("@s/state")
const StateConfig = require("@s/core/config").State

const Services = require("@s/services")
const Player = Services.LocalPlayer
const RunService = Services.RunService

const Combat = require("@s/features/combat")
const FindField = require("@s/movement/field").Find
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
const COGMOWER_JUMP_DIST_SQ = 11 * 11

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

		if next(Items.Cog) or next(Items.GoldCog) or next(Items.PartyCog) then
			for _, bucket in { Items.Cog, Items.GoldCog, Items.PartyCog } do
				for _, entry in bucket do
					const pos = Combat.GetFlyingEntityPos(entry)
					if
						pos
						and math.abs(pos.Y - ground_y) <= 12
						and DistanceSq(pos, player_pos) <= COGMOWER_JUMP_DIST_SQ
					then
						return true
					end
				end
			end
		end
	end

	return false
end

local last_jump = 0

Listeners.Add(
	"avoid_mobs_jump",
	RunService.Heartbeat:Connect(function()
		const in_ant_field = State.FieldName == "Ant Field"
		if not StateConfig.avoid_mobs and not in_ant_field then
			return
		end

		if not can_jump_dodge() then
			return
		end

		const now = os.clock()
		if now - last_jump < JUMP_DEBOUNCE then
			return
		end

		const character = State.Character
		const humanoid = State.Humanoid
		if Walk.InAir(character, humanoid) then
			return
		end

		const hum_state = humanoid:GetState()
		if hum_state ~= Enum.HumanoidStateType.Running and hum_state ~= Enum.HumanoidStateType.RunningNoPhysics then
			return
		end

		const player_pos = State.Root.Position
		const field_pos = State.FieldPosition
		const ground_y = if field_pos then field_pos.Y else player_pos.Y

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

	if not next(Mobs) and not next(Items.Aphid) then
		return true
	end

	const field = State.FieldName
	const root = State.Root
	const player_pos = root.Position
	const field_pos = State.FieldPosition
	const ground_y = if field_pos then field_pos.Y else player_pos.Y

	local avoid = context.Avoid
	local has_heavy = false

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

	if avoid then
		context.Avoid = avoid
		if has_heavy then
			AvoidContext(context)
		end
	end

	return true
end, { "NoField", "SkipAvoidMobs" })

Manager.EnabledTasks.avoid_mobs = StateConfig.avoid_mobs or nil
return nil
