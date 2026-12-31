const Types = require("@s/types")
const Walk = require("@s/movement/walk")
const PreRender = require("@s/services").RunService.PreRender

const STUCK_TIME = 4
const STUCK_RADIUS_SQ = 36
const TRACKER_IDLE_RESET = 8
const TEMP_BLOCK_TTL = 180
const SAFE_ENDPOINT_RADIUS_SQ = 81

const temp_edges: { [number]: { [number]: number? } } = {}
const temp_nodes: { [number]: number? } = {}

local anchor: Vector3?
local stuck_since = 0
local last_seen = 0
local current_tier = 0

const function dist_sq_3d(a: Vector3, b: Vector3): number
	const d = a - b
	return d:Dot(d)
end

const function prune(now: number)
	for from, row in temp_edges do
		for to, expires in row do
			if expires and expires <= now then
				row[to] = nil
			end
		end

		if not next(row) then
			temp_edges[from] = nil
		end
	end

	for id, expires in temp_nodes do
		if expires and expires <= now then
			temp_nodes[id] = nil
		end
	end
end

const function BlockEdge(from: number, to: number, both_ways: boolean?)
	const expires = os.clock() + TEMP_BLOCK_TTL

	local row = temp_edges[from]
	if not row then
		row = {}
		temp_edges[from] = row
	end
	row[to] = expires

	if both_ways then
		local rev = temp_edges[to]
		if not rev then
			rev = {}
			temp_edges[to] = rev
		end
		rev[from] = expires
	end
end

const function BlockNode(id: number)
	temp_nodes[id] = os.clock() + TEMP_BLOCK_TTL
end

const function BlockArea(
	waypoints: Types.Waypoints,
	center: Vector3,
	radius: number,
	start_pos: Vector3,
	dest_pos: Vector3
)
	const expires = os.clock() + TEMP_BLOCK_TTL
	const radius_sq = radius * radius

	for id, pos in waypoints do
		if
			dist_sq_3d(pos, center) <= radius_sq
			and dist_sq_3d(pos, start_pos) > SAFE_ENDPOINT_RADIUS_SQ
			and dist_sq_3d(pos, dest_pos) > SAFE_ENDPOINT_RADIUS_SQ
		then
			temp_nodes[id] = expires
		end
	end
end

const function ClearAll()
	table.clear(temp_edges)
	table.clear(temp_nodes)
end

const function HasTempBlocks(): boolean
	prune(os.clock())
	return next(temp_edges) ~= nil or next(temp_nodes) ~= nil
end

const function MergeBlocked(base: Types.Blocked?): Types.Blocked?
	const now = os.clock()
	prune(now)

	if not next(temp_edges) and not next(temp_nodes) then
		return base
	end

	const edges: Types.BlockedEdges = {}
	const nodes: Types.BlockedNodes = {}

	if base and base.Edges then
		for from, row in base.Edges do
			const copy: { [number]: boolean? } = {}
			for to, blocked in row do
				if blocked then
					copy[to] = true
				end
			end
			if next(copy) then
				edges[from] = copy
			end
		end
	end

	if base and base.Nodes then
		for id, blocked in base.Nodes do
			if blocked then
				nodes[id] = true
			end
		end
	end

	for from, row in temp_edges do
		local target = edges[from]
		if not target then
			target = {}
			edges[from] = target
		end

		for to in row do
			target[to] = true
		end
	end

	for id in temp_nodes do
		nodes[id] = true
	end

	const out_edges = if next(edges) then edges else nil
	const out_nodes = if next(nodes) then nodes else nil
	return if out_edges or out_nodes then { Edges = out_edges, Nodes = out_nodes } else nil
end

const function Update(pos: Vector3): number
	const now = os.clock()
	if not anchor or now - last_seen > TRACKER_IDLE_RESET or dist_sq_3d(pos, anchor) > STUCK_RADIUS_SQ then
		anchor = pos
		stuck_since = now
		current_tier = 0
	end

	last_seen = now
	return now - stuck_since
end

const function GetTier(pos: Vector3): number
	Update(pos)
	return current_tier
end

const function AdvanceTier(pos: Vector3): number
	const now = os.clock()
	anchor = pos
	stuck_since = now
	last_seen = now
	current_tier += 1
	return current_tier
end

const function Reset()
	anchor = nil
	stuck_since = 0
	last_seen = 0
	current_tier = 0
end

const function TryUnstick(humanoid: Humanoid, root: BasePart, blocked_target: Vector3?, attempt: number)
	if Walk.Stopped(humanoid) then
		return
	end

	local away = Vector3.new(0, 0, -1)
	if blocked_target then
		const delta = root.Position - blocked_target
		const flat = Vector3.new(delta.X, 0, delta.Z)
		if flat.Magnitude > 0.1 then
			away = flat.Unit
		end
	end

	const side = Vector3.new(-away.Z, 0, away.X)
	local dir: Vector3
	if attempt == 1 then
		dir = (away + side).Unit
	elseif attempt == 2 then
		dir = (away - side).Unit
	else
		dir = away
	end

	Walk.Jump()

	local remaining = 0.35
	while remaining > 0 and not Walk.Stopped(humanoid) do
		humanoid:Move(dir, false)
		remaining -= PreRender:Wait()
	end

	humanoid:Move(Vector3.zero, false)
end

return {
	STUCK_TIME = STUCK_TIME,
	BlockEdge = BlockEdge,
	BlockNode = BlockNode,
	BlockArea = BlockArea,
	ClearAll = ClearAll,
	HasTempBlocks = HasTempBlocks,
	MergeBlocked = MergeBlocked,

	Update = Update,
	GetTier = GetTier,
	AdvanceTier = AdvanceTier,
	Reset = Reset,
	TryUnstick = TryUnstick,
}
