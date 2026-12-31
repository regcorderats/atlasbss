const Manager = require("@s/core/manager")
const State = require("@s/state")
const StateConfig = require("@s/core/config").State

const Player = require("@s/services").LocalPlayer
const FindField = require("@s/movement/field").Find
const Walk = require("@s/movement/walk")
const DistanceSq = Walk.HorizontalDistanceSquared

const Mobs = require("@s/listeners/state").Items.Mob
const AvoidContext = require("@s/tasks/farm/avoid/context")

const MAX_CHASE_DIST_SQ = 60 * 60

const function get_radius(name: string): number?
	if string.find(name, "Ladybug", 1, true) or string.find(name, "Rhino", 1, true) then
		return 16
	elseif string.find(name, "Scorpion", 1, true) or string.find(name, "Mantis", 1, true) then
		return 20
	elseif name == "Spider (Lvl 4)" or name == "Werewolf (Lvl 7)" then
		return 24
	end

	return nil
end

Manager.Add("avoid_mobs", function(context)
	if not StateConfig.avoid_mobs then
		Manager.EnabledTasks.avoid_mobs = nil
		return true
	end

	const field = State.FieldName
	const root = State.Root
	const player_pos = root.Position

	local avoid
	local should_jump = false

	for mob in Mobs do
		if not mob.Parent or not mob:IsA("Model") then
			continue
		end

		const radius = get_radius(mob.Name)
		if not radius then
			continue
		end

		const target = mob:FindFirstChild("Target")
		const mob_root = mob:FindFirstChild("HumanoidRootPart")

		if
			not target
			or not target:IsA("ObjectValue")
			or target.Value ~= Player
			or not mob_root
			or not mob_root:IsA("BasePart")
		then
			continue
		end

		const mob_pos = mob_root.Position
		const dist_sq = DistanceSq(mob_pos, player_pos)
		if dist_sq > MAX_CHASE_DIST_SQ and FindField(mob_pos) ~= field then
			continue
		end

		const map = avoid or AvoidContext(context)
		avoid = map

		map[mob_root] = radius
		if dist_sq < (radius - 2) * (radius - 2) then
			should_jump = true
		end
	end

	if not avoid then
		Manager.EnabledTasks.avoid_mobs = nil
		return true
	end

	if should_jump and not Walk.InAir(State.Character, State.Humanoid) then
		Walk.Jump()
	end

	return true
end, { "NoField", "SkipAvoidMobs" })
return nil
