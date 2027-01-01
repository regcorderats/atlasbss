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

const Combat = require("@s/features/combat")
const Move = require("@s/movement").Move
const Walk = require("@s/movement/walk")
const DistanceSq = Walk.HorizontalDistanceSquared

const SPAWNER = "TunnelBear"
const TUNNEL_START = Vector3.new(284, 6, -46)
const TUNNEL_AGGRO = Vector3.new(300, 6, -41)
const TUNNEL_EXIT = Vector3.new(415, 6, -37)

const TUNNEL_MIN_X = 290
const TUNNEL_MAX_X = 398
const TUNNEL_CENTER_Z = -41
const SAFE_DIST = 34
const FIGHT_TIMEOUT = 155
const RETRY_COOLDOWN = 60

local retry_at = 0

const function in_tunnel(pos: Vector3): boolean
	return pos.Y < 25 and pos.X > 260 and pos.X < 460 and pos.Z > -65 and pos.Z < -15
end

const function exit_tunnel()
	const humanoid = State.Humanoid
	const root = State.Root

	if humanoid.Health == 0 or not in_tunnel(root.Position) then
		return
	end

	const exit_end = os.clock() + 5
	while humanoid.Health > 0 and not Context.Cancelled and in_tunnel(root.Position) and os.clock() < exit_end do
		const pos = root.Position
		const dx, dz = TUNNEL_EXIT.X - pos.X, TUNNEL_EXIT.Z - pos.Z
		if dx * dx + dz * dz < 9 then
			break
		end
		humanoid:Move(Vector3.new(dx, 0, dz).Unit, false)
		PreRender:Wait()
	end
	humanoid:Move(Vector3.zero, false)

	if humanoid.Health > 0 and not Context.Cancelled and in_tunnel(root.Position) then
		humanoid.Health = 0
		Player.CharacterAdded:Wait()
		Context.Cancelled = nil
		task.wait(1)
	end
end

Manager.Add("tunnel_bear", function(context)
	if State.Bees < 10 or os.clock() < retry_at or not Combat.IsReady(SPAWNER) then
		return true
	end

	if not Combat.CheckBabyLove("Tunnel Bear") then
		return true
	end

	const console = assert(State.Console)
	console.Status(true, "Killing", "Tunnel Bear")

	if not Move(TUNNEL_START, "Tunnel Bear") then
		if not Context.Cancelled then
			retry_at = os.clock() + RETRY_COOLDOWN
			exit_tunnel()
		end
		return false
	end

	const humanoid = State.Humanoid
	const root = State.Root

	if not Items.TunnelBear then
		Walk.WalkTo(humanoid, root, TUNNEL_AGGRO, 4, false)
		WaitWhile(function()
			return not Context.Cancelled and humanoid.Health > 0 and Items.TunnelBear == nil
		end, 4)
	end

	if not Items.TunnelBear then
		if not Context.Cancelled and humanoid.Health > 0 and Combat.IsReady(SPAWNER) then
			retry_at = os.clock() + RETRY_COOLDOWN
		end
		exit_tunnel()
		return false
	end

	local last_pos = root.Position
	local bypass_until = 0
	local bypass_z = -46
	const fight_end = os.clock() + FIGHT_TIMEOUT

	while
		State.Active
		and StateConfig.autofarm
		and humanoid.Health > 0
		and not Context.Cancelled
		and os.clock() < fight_end
	do
		const bear = Items.TunnelBear
		if not bear or not bear.Parent then
			break
		end

		Combat.UseMaterials(context, "Tunnel Bear")

		const bear_root = bear:FindFirstChild("HumanoidRootPart")
		if bear_root and bear_root:IsA("BasePart") then
			const bear_pos = bear_root.Position
			const pos = root.Position
			last_pos = bear_pos

			const now = os.clock()
			if bear_pos.X >= TUNNEL_MAX_X - 24 and pos.X >= bear_pos.X - 6 and now >= bypass_until then
				bypass_until = now + 3
				bypass_z = if bear_pos.Z > TUNNEL_CENTER_Z then -46 else -36
				Walk.Jump()
			end

			local target: Vector3
			if now < bypass_until then
				target = Vector3.new(TUNNEL_MIN_X, 6, bypass_z)
				if DistanceSq(pos, bear_pos) < 400 and not Walk.InAir(State.Character, humanoid) then
					Walk.Jump()
				end
			elseif pos.X < bear_pos.X - 6 then
				const desired_x = math.clamp(bear_pos.X - SAFE_DIST, TUNNEL_MIN_X, TUNNEL_MAX_X)
				target = Vector3.new(desired_x, 6, TUNNEL_CENTER_Z)
			else
				const desired_x = math.clamp(bear_pos.X + SAFE_DIST, TUNNEL_MIN_X, TUNNEL_MAX_X)
				target = Vector3.new(desired_x, 6, TUNNEL_CENTER_Z)
			end

			const dx, dz = target.X - pos.X, target.Z - pos.Z
			if dx * dx + dz * dz > 9 then
				humanoid:Move(Vector3.new(dx, 0, dz).Unit, false)
			else
				humanoid:Move(Vector3.zero, false)
			end
		end

		PreRender:Wait()
	end

	humanoid:Move(Vector3.zero, false)

	if not Items.TunnelBear and humanoid.Health > 0 and not Context.Cancelled then
		Combat.CollectLoot(last_pos, nil, 55, 8)
	elseif not Context.Cancelled and humanoid.Health > 0 then
		retry_at = os.clock() + RETRY_COOLDOWN
	end

	exit_tunnel()
	return false
end, { "Passive" })

const function refresh()
	retry_at = 0
	Manager.Cancel("tunnel_bear", StateConfig.tunnel_bear, State.Task1, "Cancelled", true)
end

refresh()
Config.OnChange("tunnel_bear", refresh)
return nil
