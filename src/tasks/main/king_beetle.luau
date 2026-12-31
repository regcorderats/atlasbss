const Manager = require("@s/core/manager")
const Config = require("@s/core/config")
const StateConfig = Config.State

const State = require("@s/state")
const Context = State.Context
const Items = require("@s/listeners/state").Items

const Services = require("@s/services")
const PreRender = Services.RunService.PreRender
const WaitWhile = Services.WaitWhile

const Combat = require("@s/features/combat")
const Move = require("@s/movement").Move
const Walk = require("@s/movement/walk")
const DistanceSq = Walk.HorizontalDistanceSquared

const SPAWNER = "King Beetle Cave"
const LAIR_CENTER = Vector3.new(173, 2, 195)
const CORNERS = {
	Vector3.new(134, 2, 160),
	Vector3.new(212, 2, 160),
	Vector3.new(212, 2, 230),
	Vector3.new(134, 2, 230),
}

const SAFE_DIST_SQ = 34 * 34
const STOP_DIST_SQ = 42 * 42
const DANGER_DIST_SQ = 24 * 24
const FIGHT_TIMEOUT = 180
const RETRY_COOLDOWN = 60

local retry_at = 0

const function farthest_corner(pos: Vector3): number
	local best = 1
	local best_dist = -1

	for i, corner in CORNERS do
		const d = DistanceSq(corner, pos)
		if d > best_dist then
			best = i
			best_dist = d
		end
	end

	return best
end

const function next_corner(current: number, beetle_pos: Vector3): number
	const cw = (current % #CORNERS) + 1
	const ccw = ((current - 2) % #CORNERS) + 1
	return if DistanceSq(CORNERS[cw], beetle_pos) >= DistanceSq(CORNERS[ccw], beetle_pos) then cw else ccw
end

const function get_loot_pos(fallback: Vector3): Vector3
	const spawner = workspace.MonsterSpawners:FindFirstChild(SPAWNER)
	const loot = if spawner then spawner:FindFirstChild("LootPos") else nil

	if loot and loot:IsA("Attachment") then
		return loot.WorldPosition
	end

	return fallback
end

Manager.Add("king_beetle", function(context)
	if os.clock() < retry_at or not Combat.IsReady(SPAWNER) then
		return true
	end

	if not Combat.CheckBabyLove("King Beetle") then
		return true
	end

	const console = assert(State.Console)
	console.Status(true, "Killing", "King Beetle")

	if not Move(LAIR_CENTER, "King Beetle") then
		if not Context.Cancelled then
			retry_at = os.clock() + RETRY_COOLDOWN
		end
		return false
	end

	const humanoid = State.Humanoid
	const root = State.Root

	WaitWhile(function()
		return not Context.Cancelled and humanoid.Health > 0 and Items.KingBeetle == nil
	end, 5)

	if not Items.KingBeetle then
		if not Context.Cancelled and humanoid.Health > 0 and Combat.IsReady(SPAWNER) then
			retry_at = os.clock() + RETRY_COOLDOWN
		end
		return false
	end

	local corner_idx = farthest_corner(root.Position)
	local last_pos = LAIR_CENTER
	const fight_end = os.clock() + FIGHT_TIMEOUT

	while
		State.Active
		and StateConfig.autofarm
		and humanoid.Health > 0
		and not Context.Cancelled
		and os.clock() < fight_end
	do
		const beetle = Items.KingBeetle
		if not beetle or not beetle.Parent then
			break
		end

		Combat.UseMaterials(context, "King Beetle")

		const beetle_root = beetle:FindFirstChild("HumanoidRootPart")
		if beetle_root and beetle_root:IsA("BasePart") then
			const beetle_pos = beetle_root.Position
			const pos = root.Position
			last_pos = beetle_pos

			const dist_sq = DistanceSq(pos, beetle_pos)
			if dist_sq < DANGER_DIST_SQ and not Walk.InAir(State.Character, humanoid) then
				Walk.Jump()
			end

			if dist_sq < SAFE_DIST_SQ then
				if
					DistanceSq(pos, CORNERS[corner_idx]) < 64
					or DistanceSq(CORNERS[corner_idx], beetle_pos) < SAFE_DIST_SQ
				then
					corner_idx = next_corner(corner_idx, beetle_pos)
				end
			end

			const target = CORNERS[corner_idx]
			const dx, dz = target.X - pos.X, target.Z - pos.Z
			if dx * dx + dz * dz > 16 and dist_sq < STOP_DIST_SQ then
				humanoid:Move(Vector3.new(dx, 0, dz).Unit, false)
			else
				humanoid:Move(Vector3.zero, false)
			end
		end

		PreRender:Wait()
	end

	humanoid:Move(Vector3.zero, false)

	if not Items.KingBeetle and humanoid.Health > 0 and not Context.Cancelled then
		Combat.CollectLoot(get_loot_pos(last_pos), nil, 55, 8)
	elseif not Context.Cancelled and humanoid.Health > 0 then
		retry_at = os.clock() + RETRY_COOLDOWN
	end

	return false
end, { "Passive" })

const function refresh()
	retry_at = 0
	Manager.Cancel("king_beetle", StateConfig.king_beetle, State.Task1, "Cancelled", true)
end

refresh()
Config.OnChange("king_beetle", refresh)
return nil
