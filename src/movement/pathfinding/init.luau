const Types = require("@s/types")
const State = require("@s/state")
const StateConfig = require("@s/core/config").State

const Search = require("@s/movement/pathfinding/search")
const Blocked = require("@s/movement/pathfinding/route_rules")
const Failsafe = require("@s/movement/pathfinding/failsafe")
const RunCustomPath = require("@s/movement/pathfinding/paths")
const GetGliderRoute = require("@s/movement/pathfinding/glide").GetRoute

const FindNodesModule = require("@s/movement/pathfinding/find_nodes")
const FindNodes = FindNodesModule.Find
const HasObstacle = FindNodesModule.HasObstacle

const Walk = require("@s/movement/walk")
const DistanceSq = Walk.HorizontalDistanceSquared
const Stopped = Walk.Stopped
const InAir = Walk.InAir
const Jump = Walk.Jump
const WalkRoute = Walk.WalkRoute

const Services = require("@s/services")
const PreRender = Services.RunService.PreRender
const WaitWhile = Services.WaitWhile
const Player = Services.LocalPlayer

export type Waypoint = {
	read Position: Vector3,
	read Label: string,
	read Id: number?,
}

export type Path = { Waypoint }
export type Connections = { [number]: { [number]: string? } }
export type Waypoints = { Vector3 }

const Waypoints: Waypoints = require("@s/movement/pathfinding/mesh_data/waypoints")
const Connections = require("@s/movement/pathfinding/mesh_data/connections") :: Connections
const EdgeRules = require("@s/movement/pathfinding/mesh_data/edge_rules") :: Types.EdgeRules
const NodeRules = require("@s/movement/pathfinding/mesh_data/node_rules") :: Types.NodeRules
const CannonLinks = require("@s/movement/pathfinding/mesh_data/cannonlinks") :: Connections
const JumpLinks = require("@s/movement/pathfinding/mesh_data/jumplinks") :: Connections

local cannon_enabled = false
local jump_enabled = false

const function apply_links(links: Connections, enabled: boolean)
	for from, edges in links do
		const neighbors = Connections[from]

		for to, label in edges do
			neighbors[to] = if enabled then label else nil
		end
	end
end

const function GetPath(
	start: Vector3,
	destination: Vector3,
	cannon: boolean?,
	jump_shortcuts: boolean?,
	custom_waypoints: Waypoints?,
	custom_connections: Connections?,
	ignore_temp_blocks: boolean?
): Path?
	if not custom_connections then
		const use_cannon = cannon == true
		if cannon_enabled ~= use_cannon then
			cannon_enabled = use_cannon
			apply_links(CannonLinks, use_cannon)
		end

		const use_jump = jump_shortcuts == true
		if jump_enabled ~= use_jump then
			jump_enabled = use_jump
			apply_links(JumpLinks, use_jump)
		end
	end

	const waypoints = custom_waypoints or Waypoints
	const connections = custom_connections or Connections
	const base_blocked = if not custom_connections then Blocked(EdgeRules, NodeRules) else nil
	const blocked = if not custom_connections and not ignore_temp_blocks
		then Failsafe.MergeBlocked(base_blocked)
		else base_blocked

	-- stylua: ignore start
	const from, to = FindNodes(start, destination, waypoints, blocked and blocked.Nodes)
	if not from or not to then return nil end
	-- stylua: ignore end

	const cannon_links = if cannon and not custom_connections then CannonLinks else nil
	const start_blocked = if not custom_connections
		then function(first_pos: Vector3): boolean
			return HasObstacle(start, first_pos)
		end
		else nil

	return Search(waypoints, connections, from, to, start, destination, cannon_links, blocked, start_blocked)
end

const function reset_character(humanoid: Humanoid, root: BasePart)
	if DistanceSq(root.Position, Player.SpawnPos.Value.Position) > 81 then
		humanoid.Health = 0
		Player.CharacterAdded:Wait()

		--dying cancels the current task but this task failed and not cancelled
		State.Context.Cancelled = nil
	end

	task.wait(1)
end

const function compute_path(
	start: Vector3,
	waypoint: Vector3,
	use_cannon: boolean,
	use_jump: boolean,
	ignore_temp_blocks: boolean
): Path?
	local walk_path = GetPath(start, waypoint, use_cannon, use_jump, nil, nil, ignore_temp_blocks)
	if walk_path then
		return walk_path
	end

	if not ignore_temp_blocks and Failsafe.HasTempBlocks() then
		Failsafe.ClearAll()
		walk_path = GetPath(start, waypoint, false, false, nil, nil, true)
		if walk_path then
			return walk_path
		end
	end

	if use_cannon or use_jump then
		return GetPath(start, waypoint, false, false, nil, nil, true)
	end

	return nil
end

const function Pathfind(waypoint: Vector3, name: string?, waypoints: Path?): boolean
	const character = State.Character
	const humanoid = State.Humanoid
	const root = State.Root

	-- stylua: ignore start
	Walk.WaitUntilLanded(character, humanoid)
	if Stopped(humanoid) then return false end
	-- stylua: ignore end

	const draw_route = if _G.dev and StateConfig.dev_draw_paths
		then require("@s/movement/pathfinding/draw_route")
		else nil

	const initial_tier = Failsafe.GetTier(root.Position)
	local use_cannon = StateConfig.cannon and initial_tier == 0
	local use_jump = StateConfig.jump_shortcuts and initial_tier == 0
	local use_glider = StateConfig.glider and initial_tier == 0
	local ignore_temp_blocks = initial_tier >= 3
	local current_waypoints = if initial_tier == 0 then waypoints else nil

	while not Stopped(humanoid) do
		const walk_path = current_waypoints
			or compute_path(root.Position, waypoint, use_cannon, use_jump, ignore_temp_blocks)
		current_waypoints = nil

		if not walk_path then
			const notify = assert(State.Notify)
			notify("No path found", name or "<no name>", { Type = "error" })

			reset_character(humanoid, root)
			Failsafe.Reset()
			return false
		end

		const path = if use_glider then GetGliderRoute(root.Position, walk_path) else walk_path
		const overlay = if draw_route then draw_route.Draw(root.Position, path) else nil

		local success = true
		local prev_id: number?
		local failed_point: Waypoint?
		local failed_prev_id: number?

		for i, point in path do
			if Stopped(humanoid) then
				success = false
				break
			end

			if i > 1 and Failsafe.Update(root.Position) >= Failsafe.STUCK_TIME then
				failed_point = point
				failed_prev_id = prev_id
				success = false
				break
			end

			const label = point.Label
			const should_jump = label == "Jump" or label == "Jump1"

			if label ~= "" and not should_jump then
				if RunCustomPath(label, point.Position) == false then
					failed_point = point
					failed_prev_id = prev_id
					success = false
					break
				end
			else
				const target = point.Position
				const start_y = root.Position.Y

				if should_jump then
					if StateConfig.movement_safe_turns then
						humanoid:Move(Vector3.zero, false)
					elseif label == "Jump1" and humanoid.WalkSpeed > 55 then
						task.wait(0.1)
					end

					local distance: number

					WaitWhile(function()
						distance = DistanceSq(root.Position, target)
						return distance > 16 and not Stopped(humanoid) and InAir(character, humanoid)
					end, 4)

					if Stopped(humanoid) then
						success = false
						break
					end

					if StateConfig.movement_safe_turns and (label == "Jump1" or humanoid.WalkSpeed > 42) then
						const cur_pos = root.Position
						const aim = Vector3.new(target.X - cur_pos.X, 0, target.Z - cur_pos.Z)
						const aim_dir = if aim.Magnitude > 0.1 then aim.Unit else nil
						Walk.BrakeMomentum(humanoid, root, aim_dir, 0.14)
						if aim_dir and not Stopped(humanoid) then
							humanoid:Move(aim_dir, false)
							PreRender:Wait()
						end
					end

					if distance > 16 or math.abs(start_y - target.Y) > 2 then
						Jump()
					end
				end

				const next_point = path[i + 1]
				const next_label = if next_point then next_point.Label else ""
				const next_needs_brake = next_label == "Jump"
					or next_label == "Jump1"
					or next_label == "Glide"
					or next_label == "MultiJump"
					or next_label == "CoconutJump"
					or next_label == "TunnelBearDrop"
				if
					not WalkRoute(humanoid, root, target, next_point and next_point.Position, start_y, next_needs_brake)
				then
					failed_point = point
					failed_prev_id = prev_id
					success = false
					break
				end
			end

			if point.Id then
				prev_id = point.Id
			end
		end

		humanoid:Move(Vector3.zero, false)

		if draw_route then
			draw_route.Clear(overlay)
		end

		if success then
			const height_ok = math.abs(root.Position.Y - waypoint.Y) <= 14
			if height_ok then
				if DistanceSq(root.Position, waypoint) <= 81 then
					Failsafe.Reset()
				end
				return true
			end

			failed_point = path[#path]
		end

		if Stopped(humanoid) then
			return false
		end

		const stuck_for = Failsafe.Update(root.Position)
		if stuck_for < Failsafe.STUCK_TIME then
			WaitWhile(function()
				return not Stopped(humanoid)
			end, 0.25)

			if Stopped(humanoid) then
				return false
			end

			if not InAir(character, humanoid) then
				Jump()
			end
			continue
		end

		const tier = Failsafe.AdvanceTier(root.Position)
		const console = State.Console
		const failed_pos = if failed_point then failed_point.Position else nil
		const failed_id = if failed_point then failed_point.Id else nil
		const failed_label = if failed_point then failed_point.Label else ""

		if tier == 1 then
			if failed_label ~= "" then
				if console then
					console.Warn("Pathfinding stuck on shortcut, switching to normal route")
				end

				if failed_prev_id and failed_id and failed_prev_id ~= failed_id then
					Failsafe.BlockEdge(failed_prev_id, failed_id, false)
				end

				use_cannon = false
				use_jump = false
				use_glider = false
			else
				if console then
					console.Warn("Pathfinding stuck, taking detour")
				end

				if failed_prev_id and failed_id and failed_prev_id ~= failed_id then
					Failsafe.BlockEdge(failed_prev_id, failed_id, true)
				elseif failed_id and failed_pos and DistanceSq(failed_pos, waypoint) > 81 then
					Failsafe.BlockNode(failed_id)
				else
					use_cannon = false
					use_jump = false
				end

				use_glider = false
			end

			Failsafe.TryUnstick(humanoid, root, failed_pos, 1)
		elseif tier == 2 then
			if console then
				console.Warn("Pathfinding still stuck, taking wider normal route")
			end

			use_cannon = false
			use_jump = false
			use_glider = false

			if failed_pos then
				Failsafe.BlockArea(Waypoints, failed_pos, 10, root.Position, waypoint)
			end

			Failsafe.TryUnstick(humanoid, root, failed_pos, 2)
		elseif tier == 3 then
			if console then
				console.Warn("Pathfinding stuck, retrying clean normal route")
			end

			Failsafe.ClearAll()
			ignore_temp_blocks = true
			use_cannon = false
			use_jump = false
			use_glider = false

			Failsafe.TryUnstick(humanoid, root, failed_pos, 3)
		else
			if console then
				console.Warn("Pathfinding stuck, resetting character")
			end

			reset_character(humanoid, root)
			Failsafe.Reset()
			return false
		end
	end

	return false
end

return {
	GetPath = GetPath,
	Pathfind = Pathfind,
}
