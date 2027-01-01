const Types = require("@s/types")
const Manager = require("@s/core/manager")
const Items = require("@s/listeners/state").Items

const State = require("@s/state")
const Context = State.Context

const Services = require("@s/services")
const RunService = Services.RunService
const Player = Services.LocalPlayer
const WaitWhile = Services.WaitWhile

const Remotes = require("@s/remotes")
const Shops = require("@s/movement/shops")

const Pathfind = require("@s/movement/pathfinding").Pathfind
const Walk = require("@s/movement/walk")
const Stopped = Walk.Stopped

const Dialog = require("@s/features/dialog")
const DoDialog = Dialog.Run

const CAVE_RANGE = 500
const JUMP_POS = Vector3.new(-2, 0, 8)

const params = RaycastParams.new()
params.IncludeInstances = { workspace.Cave }

local GummyLeave: () -> boolean
local MoveToGlueDispenser: (Vector3) -> boolean

--todo pathfinding to glue dispenser > use cannon
--todo if glider is active, disable it
--todo use glider for movement

const function Move(waypoint: Vector3, name: string?, waypoints: { Types.Waypoint }?, skip_cave_exit: boolean?): boolean
	if name == "Glue Dispenser" or name == "Gummy Mask" or name == "Gummyballer" then
		return MoveToGlueDispenser(waypoint)
	end

	if not skip_cave_exit and (State.Root.Position - waypoint).Magnitude > 9 and not GummyLeave() then
		return false
	end

	const root = State.Root
	if (root.Position - waypoint).Magnitude > 9 then
		if not Pathfind(waypoint, name, waypoints) then
			return false
		end

		WaitWhile(function()
			return root.AssemblyLinearVelocity.Magnitude > 0.1
		end, 2)

		if (root.Position - waypoint).Magnitude > 9 then
			return false
		end
	end
	return true
end

--todo update glue dispenser
MoveToGlueDispenser = function(waypoint: Vector3): boolean
	const character = State.Character
	const humanoid = State.Humanoid
	const root = State.Root

	if (root.Position - waypoint).Magnitude > CAVE_RANGE then
		const claimer = workspace.Toys:FindFirstChild("Gummy Bee Claimer")
		const platform = if claimer then claimer:FindFirstChild("Platform") else nil

		if
			not platform
			or not platform:IsA("BasePart")
			or not Move(platform.Position + JUMP_POS, "Gummy Bee Claimer", nil, true)
		then
			return false
		end

		const now = workspace:GetServerTimeNow()
		const last = Remotes.Cache().PlayerActiveTimes.Gumdrops
		local cooldown = if type(last) == "number" then math.clamp(2 - (now - last), 0, 2) else 0

		while cooldown > 0 and not Stopped(humanoid) do
			cooldown -= RunService.Heartbeat:Wait()
		end

		if not Walk.WaitUntilLanded(character, humanoid) then
			return false
		end

		Walk.Jump()
		const end_time = os.clock() + 4

		while not Items.GummyBee and os.clock() < end_time and RunService.Heartbeat:Wait() do
			if Stopped(humanoid) then
				return false
			end
		end

		Remotes.Event.PlayerActivesCommand({
			Name = "Gumdrops",
		})

		if
			not WaitWhile(function()
				return not Stopped(humanoid) and (root.Position - waypoint).Magnitude > CAVE_RANGE
			end, 4) or Stopped(humanoid)
		then
			return false
		end

		if not Walk.WaitUntilLanded(character, humanoid) then
			return false
		end
	end

	return Walk.WalkTo(humanoid, root, waypoint, 8, true)
end

GummyLeave = function(): boolean
	if (State.Root.Position - Shops.GummyBearShop).Magnitude >= CAVE_RANGE then
		return true
	end

	if table.find(Remotes.Cache().Accessories, "Gummy Mask") then
		const npc = workspace.NPCs["Gummy Bear"]
		if not Move(npc.Platform.Position, "Gummy Bear", nil, true) then
			return false
		end

		-- stylua: ignore start
		Remotes.Button("NPCs", nil, Player, npc)
		const visible = WaitWhile(function() return not Dialog.Gui.Visible end, 4)
		-- stylua: ignore end

		if not visible then
			return false
		end

		const root = State.Root
		const ok = DoDialog()

		if not ok then
			return false
		end

		if
			not WaitWhile(function()
				return (root.Position - npc.Platform.Position).Magnitude < CAVE_RANGE
			end, 4)
		then
			return false
		end
	else
		State.Humanoid.Health = 0
		Player.CharacterAdded:Wait()
		task.wait(1)
	end

	return not Context.Cancelled
end

const CLOUD_BOOSTS = {
	"Cloud Boost",
	"Cloud Boost+",
}

const DISK_ENTER_SQ = 4.0 * 4.0
const CENTER_PASS_SQ = 2.2 * 2.2
const EXIT_HOLD_SQ = 3.5 * 3.5
const PRECISE_MIN_DWELL = 0.11
const PRECISE_MAX_HOLD = 0.16

const function FarmParticle<K, V>(
	target: Vector3 | BasePart,
	range: number,
	bucket: ({ [K]: V? } | Types.TokenBucket)?,
	id: K?,
	remove: boolean?,
	collect: boolean?,
	moving: boolean?,
	cloud: boolean?,
	next_pos: Vector3?,
	stay_in_disk: boolean?
): boolean
	const root = State.Root
	const humanoid = State.Humanoid

	const range_sq = range * range
	const start = os.clock()

	local last, walking = root.Position, nil
	local stuck = 0
	local near_since: number? = nil
	local passed_center = false

	while true do
		if Context.Cancelled or Context.Cancelled2 or bucket and id and not bucket[id] then
			return false
		end

		const player_pos = root.Position
		const pos: Vector3 = if moving then (target :: BasePart).Position else target :: Vector3

		const dx = pos.X - player_pos.X
		const dz = pos.Z - player_pos.Z
		const distance = dx * dx + dz * dz

		if collect and id then
			const entry = if bucket then (bucket :: any)[id] else nil
			if entry and entry.Touched then
				Items.PreciseCollected[id] = true
				return true
			end

			if distance <= DISK_ENTER_SQ then
				const now = os.clock()
				const enter = near_since or now
				near_since = enter

				if distance <= CENTER_PASS_SQ then
					passed_center = true
				end

				const dwell = now - enter
				if (passed_center and dwell >= PRECISE_MIN_DWELL) or dwell >= PRECISE_MAX_HOLD then
					Items.PreciseCollected[id] = true

					if entry and not entry.Touched and type(id) == "number" then
						const target_id = id
						task.delay(0.45, function()
							const cur = Items.Precise[target_id]
							if cur and not cur.Touched and Items.PreciseCollected[target_id] then
								Items.PreciseCollected[target_id] = nil
								const t2 = State.Task2
								if not t2 or (t2.Name ~= "precise" and t2.Name ~= "precise_maintain") then
									Manager.CancelTask2("precise_maintain")
								end
							end
						end)
					end

					return true
				end

				if passed_center then
					if stay_in_disk then
						humanoid:Move(Vector3.zero, false)
					elseif next_pos and distance <= EXIT_HOLD_SQ then
						const ndx = next_pos.X - player_pos.X
						const ndz = next_pos.Z - player_pos.Z
						if ndx * ndx + ndz * ndz > 1 then
							humanoid:Move(Vector3.new(ndx, 0, ndz).Unit, false)
						else
							humanoid:Move(Vector3.zero, false)
						end
					elseif not next_pos and distance <= EXIT_HOLD_SQ then
						const vel = root.AssemblyLinearVelocity
						const h_vel = Vector3.new(vel.X, 0, vel.Z)
						if h_vel.Magnitude > 2 then
							humanoid:Move(h_vel.Unit, false)
						else
							humanoid:Move(Vector3.zero, false)
						end
					else
						humanoid:Move(Vector3.zero, false)
					end
				else
					humanoid:Move(Vector3.new(dx, 0, dz).Unit, false)
				end

				RunService.PreRender:Wait()
				continue
			else
				near_since = nil
				passed_center = false
			end
		elseif distance < range_sq then
			if cloud then
				const now = workspace:GetServerTimeNow()
				for _, v in CLOUD_BOOSTS do
					const started = Remotes.GetBuffInfo(v)
					if started and now - started < 1 then
						cloud = nil
						break
					end
				end

				if not (walking and distance > 9) then
					walking = nil
					RunService.Heartbeat:Wait()
					continue
				end
			elseif remove and bucket and id then
				const dy = if pos.Y ~= 0 then math.abs(player_pos.Y - pos.Y) else 0
				if dy > 4.2 then
					const now = os.clock()
					const since = near_since or now
					near_since = since

					if now - since < 0.45 then
						if distance > 2.25 then
							humanoid:Move(Vector3.new(dx, 0, dz).Unit, false)
						else
							humanoid:Move(Vector3.zero, false)
						end
						RunService.PreRender:Wait()
						continue
					end
				end

				bucket[id] = nil
				if type(id) == "number" then
					const token = Items.TokensIdMap[id]
					if token and (token.Bucket1 == bucket or token.Bucket2 == bucket) then
						token.Bucket1[id] = nil
						const bucket2 = token.Bucket2
						if bucket2 then
							bucket2[id] = nil
						end
					end
				end
				return true
			else
				return true
			end
		else
			near_since = nil
		end

		walking = true
		humanoid:Move(Vector3.new(dx, 0, dz).Unit, false)
		const dt = RunService.PreRender:Wait()

		if os.clock() - start > 0.25 and (root.Position - last).Magnitude < 0.1 then
			stuck += dt
			if stuck > 0.35 then
				return false
			end
		else
			last = root.Position
			stuck = 0
		end
	end
end

return {
	Move = Move,
	GummyLeave = GummyLeave,
	FarmParticle = FarmParticle,
}
