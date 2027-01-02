const Manager = require("@s/core/manager")
const State = require("@s/state")

const Items = require("@s/listeners/state").Items
const AvoidContext = require("@s/tasks/farm/avoid/context")
const FarmParticle = require("@s/movement").FarmParticle
const Vicious = require("@s/features/vicious")

const VICIOUS_BODY_AVOID_RADIUS = 10
const AGGRO_RANGE = 30
const FIELD_INSET = 4

const function is_inside_any_avoid(pos: Vector3, avoid: { [BasePart | Vector3]: number? }): boolean
	for target, radius in avoid do
		if type(radius) ~= "number" or radius <= 0 then
			continue
		end

		local center: Vector3?
		if typeof(target) == "Vector3" then
			center = target
		elseif typeof(target) == "Instance" and target:IsA("BasePart") and target.Parent then
			center = target.Position
		end

		if center then
			const dx = pos.X - center.X
			const dz = pos.Z - center.Z
			if dx * dx + dz * dz < radius * radius then
				return true
			end
		end
	end

	return false
end

const function find_dodge_point(
	player_pos: Vector3,
	vicious_pos: Vector3,
	field_pos: Vector3,
	field_size: Vector3,
	avoid: { [BasePart | Vector3]: number? }
): Vector3?
	const half_x = math.max(2, field_size.X * 0.5 - FIELD_INSET)
	const half_z = math.max(2, field_size.Z * 0.5 - FIELD_INSET)
	const min_x, max_x = field_pos.X - half_x, field_pos.X + half_x
	const min_z, max_z = field_pos.Z - half_z, field_pos.Z + half_z

	local best_pos: Vector3? = nil
	local best_score = math.huge

	for _, dist in { 10, 15, 20, 26 } do
		for i = 0, 11 do
			const angle = i * (math.pi / 6)
			const cx = math.clamp(player_pos.X + math.cos(angle) * dist, min_x, max_x)
			const cz = math.clamp(player_pos.Z + math.sin(angle) * dist, min_z, max_z)
			const candidate = Vector3.new(cx, player_pos.Y, cz)

			if is_inside_any_avoid(candidate, avoid) then
				continue
			end

			const pdx = cx - player_pos.X
			const pdz = cz - player_pos.Z
			const vdx = cx - vicious_pos.X
			const vdz = cz - vicious_pos.Z
			const v_dist = math.sqrt(vdx * vdx + vdz * vdz)
			const aggro_penalty = if v_dist > AGGRO_RANGE then (v_dist - AGGRO_RANGE) * 4 else 0
			const score = math.sqrt(pdx * pdx + pdz * pdz) + aggro_penalty

			if score < best_score then
				best_score = score
				best_pos = candidate
			end
		end

		if best_pos then
			break
		end
	end

	return best_pos
end

const function find_field_thorn(field: string): BasePart?
	for thorn, thorn_field in Items.WaitingThorn do
		if thorn.Parent and thorn_field == field then
			return thorn
		end
	end

	const wts = workspace.Particles:FindFirstChild("WTs")
	if wts then
		for _, child in wts:GetChildren() do
			if child:IsA("BasePart") and Vicious.ResolveField(child.Position, 35) == field then
				return child
			end
		end
	end

	return nil
end

Manager.Add("avoid_vicious", function(context)
	const vicious = Items.Vicious

	if not vicious or not vicious.Instance.Parent or not vicious.Root.Parent then
		Manager.EnabledTasks.avoid_vicious = nil
		return true
	end

	if vicious.Field ~= State.FieldName then
		return true
	end

	const avoid = AvoidContext(context)
	for a, radius in Items.Avoid do
		avoid[a] = radius
	end
	avoid[vicious.Root] = VICIOUS_BODY_AVOID_RADIUS

	const vicious_pos = vicious.Root.Position
	context.Origin = vicious_pos
	context.Range = AGGRO_RANGE

	const thorn = find_field_thorn(vicious.Field)
	if thorn then
		context.NoFarm = true
		context.Origin = thorn.Position + Vector3.new(0, 0, 5)
		context.Range = 6
	end

	-- Actively step out immediately if currently standing inside a spike WarningDisk or Vicious hitbox
	const root = State.Root
	const field_pos = State.FieldPosition
	const field_size = State.FieldSize
	if root and field_pos and field_size and is_inside_any_avoid(root.Position, avoid) then
		const safe_pos = find_dodge_point(root.Position, vicious_pos, field_pos, field_size, avoid)
		if safe_pos then
			FarmParticle(safe_pos, 3)
			return false
		end
	end

	return true
end, { "NoField" })
return nil
