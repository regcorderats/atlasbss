const Types = require("@s/types")
const Manager = require("@s/core/manager")
const Config = require("@s/core/config")
const StateConfig = Config.State

const State = require("@s/state")
const Context = State.Context
const Items = require("@s/listeners/state").Items

const Services = require("@s/services")
const Player = Services.LocalPlayer
const Heartbeat = Services.RunService.Heartbeat
const WaitWhile = Services.WaitWhile

const Remotes = require("@s/remotes")
const Toys = require("@s/features/toys")
const Combat = require("@s/features/combat")
const FlowersToggle = require("@s/listeners/events/flowers")

const Move = require("@s/movement").Move
const Walk = require("@s/movement/walk")
const DistanceSq = Walk.HorizontalDistanceSquared
const Farm = require("@s/tasks").Farm

const ANT_SIZE_OFFSET = Vector3.new(1, 0, 9)
const MAX_DURATION = 320
const RETRY_COOLDOWN = 30

local retry_at = 0

const function get_ant_field(): BasePart?
	const zone = workspace.FlowerZones:FindFirstChild("Ant Field")
	return if zone and zone:IsA("BasePart") then zone else nil
end

const function in_ant_field(pos: Vector3, field: BasePart): boolean
	const center = field.Position
	const half = field.Size * 0.5 + Vector3.new(8, 50, 12)
	return math.abs(pos.X - center.X) <= half.X
		and math.abs(pos.Y - center.Y) <= half.Y
		and math.abs(pos.Z - center.Z) <= half.Z
end

const function use_toy_by_name(name: string): boolean
	const toy = workspace.Toys:FindFirstChild(name)
	const platform = if toy then toy:FindFirstChild("Platform") else nil
	if not toy or not platform or not platform:IsA("BasePart") then
		return false
	end

	return Toys.DoToy(name, { Instance = toy, Position = platform.Position })
end

const function ensure_ant_pass(): boolean
	const data = Remotes.Cache()
	if (data.Eggs.AntPass or 0) > 0 then
		return true
	end

	const free_toy = workspace.Toys:FindFirstChild("Free Ant Pass Dispenser")
	if free_toy and Toys.GetCooldown("Free Ant Pass Dispenser", free_toy, data) <= 0 then
		if use_toy_by_name("Free Ant Pass Dispenser") and (Remotes.Cache().Eggs.AntPass or 0) > 0 then
			return true
		end
	end

	if StateConfig.ant_buy_pass and (Remotes.Cache().Eggs.Ticket or 0) >= 20 then
		const buy_toy = workspace.Toys:FindFirstChild("Ant Pass Dispenser")
		if buy_toy and Toys.GetCooldown("Ant Pass Dispenser", buy_toy, Remotes.Cache()) <= 0 then
			if use_toy_by_name("Ant Pass Dispenser") and (Remotes.Cache().Eggs.AntPass or 0) > 0 then
				return true
			end
		end
	end

	return (Remotes.Cache().Eggs.AntPass or 0) > 0
end

const function build_ant_avoid(field: BasePart): (Types.AvoidMap?, boolean)
	local avoid: Types.AvoidMap?
	local should_jump = false
	const player_pos = State.Root.Position

	for mob in Items.Mob do
		if not mob.Parent or not mob:IsA("Model") then
			continue
		end

		if not string.find(mob.Name, "Ant", 1, true) then
			continue
		end

		const mob_root = mob:FindFirstChild("HumanoidRootPart")
		if not mob_root or not mob_root:IsA("BasePart") then
			continue
		end

		const pos = mob_root.Position
		if not in_ant_field(pos, field) then
			continue
		end

		const is_big = string.find(mob.Name, "Giant", 1, true) ~= nil
			or string.find(mob.Name, "Army", 1, true) ~= nil
			or string.find(mob.Name, "Fire", 1, true) ~= nil
		const radius = if is_big then 22 else 16

		const map = avoid or {}
		avoid = map
		map[mob_root] = radius

		if DistanceSq(pos, player_pos) < (radius - 2) * (radius - 2) then
			should_jump = true
		end
	end

	for fire in Items.AntFire do
		if fire.Parent and fire:IsA("BasePart") and in_ant_field(fire.Position, field) then
			const map = avoid or {}
			avoid = map
			map[fire.Position] = 10
		end
	end

	return avoid, should_jump
end

Manager.Add("ant_challenge", function(context)
	if State.Bees < 20 or not StateConfig.ant then
		return true
	end

	const ant_field = get_ant_field()
	if not ant_field then
		return true
	end

	const console = assert(State.Console)

	if not in_ant_field(State.Root.Position, ant_field) then
		if os.clock() < retry_at then
			return true
		end

		const toy = workspace.Toys:FindFirstChild("Ant Challenge")
		const platform = if toy then toy:FindFirstChild("Platform") else nil
		const busy = if toy then toy:FindFirstChild("Busy") else nil

		if
			not toy
			or not platform
			or not platform:IsA("BasePart")
			or (busy and busy:IsA("BoolValue") and busy.Value)
		then
			retry_at = os.clock() + 10
			return true
		end

		if not ensure_ant_pass() then
			retry_at = os.clock() + RETRY_COOLDOWN
			return true
		end

		console.Status(true, "Starting", "Ant Challenge")
		if not Move(platform.Position, "Ant Challenge") then
			if not Context.Cancelled then
				retry_at = os.clock() + RETRY_COOLDOWN
			end
			return false
		end

		const _text, color = Remotes.Button("Toys", true, Player, toy)
		if color == "Red" then
			retry_at = os.clock() + RETRY_COOLDOWN
			return false
		end

		Remotes.Button("Toys", nil, Player, toy)
		WaitWhile(function()
			return not Context.Cancelled
				and State.Humanoid.Health > 0
				and not in_ant_field(State.Root.Position, ant_field)
		end, 5)

		if not in_ant_field(State.Root.Position, ant_field) then
			if not Context.Cancelled then
				retry_at = os.clock() + RETRY_COOLDOWN
			end
			return false
		end
	end

	console.Status(true, "Running", "Ant Challenge")
	State.Field = ant_field
	State.FieldPosition = ant_field.Position
	State.FieldName = "Ant Field"
	State.FieldSize = Vector3.new(ant_field.Size.X + ANT_SIZE_OFFSET.X, 0, ant_field.Size.Z + ANT_SIZE_OFFSET.Z)

	const options: Types.Context = {
		Origin = ant_field.Position,
		Range = 60,
		NoField = true,
		IgnorePrio = true,
		SkipConvert = true,
		SkipSprinklers = true,
		SkipMask = true,
		SkipMats = true,
		SkipAvoidMobs = true,
		SkipStatus = true,
	}

	const end_time = os.clock() + MAX_DURATION
	while
		State.Active
		and StateConfig.autofarm
		and State.Humanoid.Health > 0
		and not Context.Cancelled
		and in_ant_field(State.Root.Position, ant_field)
		and os.clock() < end_time
	do
		Combat.UseMaterials(context, "Ant Challenge")

		const avoid, should_jump = build_ant_avoid(ant_field)
		options.Avoid = avoid

		if should_jump and not Walk.InAir(State.Character, State.Humanoid) then
			Walk.Jump()
		end

		Farm(options)
		Heartbeat:Wait()
	end

	State.Field = nil
	State.FieldPosition = nil
	State.FieldName = nil
	State.FieldSize = nil
	return false
end, { "Passive" })

const function refresh()
	retry_at = 0
	FlowersToggle()
	Manager.Cancel("ant_challenge", StateConfig.ant, State.Task1, "Cancelled", true)
end

refresh()
Config.OnChange("ant", refresh)
return nil
